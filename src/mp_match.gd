extends Node
## Runs one multiplayer match inside a level scene (added by Net after the level loads).
##
## Model:
##  * every player simulates + owns their own sheep and streams its transform (20 Hz)
##  * other players are kinematic puppets (remote_player.tscn) -> you can still ram them
##  * the HOST simulates the bots (the normal AI sheep) and streams them to the clients
##  * deaths are announced by the owner (fence / flipping) or by the host (bots)
##  * the HOST decides when the match is over

const BOT_CHUNK := 40
const PUPPET_SCENE := "res://remote_player.tscn"
const HUD_SCENE := "res://mp_hud.tscn"
const SharedLevel := preload("res://shared_level.gd")
const REMOTE_SHOT_AUDIO := preload("res://gunshot.mp3")

# --- player-vs-player ramming (tune these!) ---------------------------------
# Remote players are "ghosts" that do not collide physically (Godot's kinematic bodies
# tunnel through the heavy sheep vehicles). Instead, when a ghost touches one of OUR bodies
# we apply a ram impulse that depends on the closing speed.
const RAM_RADIUS := 1.45        # contact distance between two sheep (m)
const RAM_MIN_CLOSING := 1.5    # slower bumps only push (m/s)
const RAM_SHOVE := 0.85         # share of the closing speed given to the hit sheep
const RAM_LIFT := 0.33          # upward kick: lets the sheep leave the ground so it can roll over
const RAM_TIP := 0.7            # roll (rad/s) added per m/s of closing speed, side hits tip most
const RAM_COOLDOWN := 0.25      # seconds before the same pair can ram again
const RAM_SEPARATION := 4000.0  # soft push-apart force while overlapping (N per m)

var settings: Dictionary = {}
var ids: Array = []
var level: SharedLevel
var player_root: Node3D
var player_vb
var pool: Array = []              # spawn transforms taken from the level
var assign: Dictionary = {}       # peer id -> index into pool
var bot_slots: Array = []         # pool indices used by bots
var puppets: Dictionary = {}      # peer id -> remote_player
var bot_puppets: Dictionary = {}  # bot id -> remote_player   (clients)
var bots: Dictionary = {}         # bot id -> {root, vb, dead}  (host)
var alive: Dictionary = {}        # peer id -> bool
var bots_alive := 0
var running := false
var finished := false
var my_dead := false
var my_id := 0
var br := false
var pvb := false
var hud: Node

var _tick := 0
var _count_left := -1.0
var _info_t := 0.0
var _check_t := 0.0
var _bot_prev: Dictionary = {}
var ram_count := 0
var _ram_cd: Dictionary = {}
var _ram_latch: Dictionary = {}   # pairs that already rammed and have not separated yet
var _spec_cam: Camera3D = null
var _spec_pid := -1
var _spec_local := Transform3D.IDENTITY
var _list_t := 0.0
var _idle_remote_audio: Array[AudioStreamPlayer3D] = []


func setup(s: Dictionary, sd: int, p_ids: Array) -> void:
	settings = s
	ids = p_ids
	level = get_parent() as SharedLevel
	if level == null:
		Net.leave("This map is missing its shared level script.", true)
		return
	my_id = multiplayer.get_unique_id()
	br = String(s.mode) == "br"
	pvb = String(s.teams) == "pvb"

	for c in level.get_children():
		var vb = c.get_node_or_null("VehicleBody3D")
		if vb != null and vb.get("iswinstate") != null:
			player_root = c
			player_vb = vb
			break
	if player_vb == null:
		Net.leave("This level has no player start.\nSome game files are probably missing from this build (e.g. sheep.glb).\nCheck the export, see README_MULTIPLAYER.md.", true)
		return

	pool.append(player_root.global_transform)
	for marker in level.get_sheep_spawns():
		pool.append(marker.global_transform)
	if pool.size() < ids.size():
		Net.leave("This map has too few spawn points for the lobby.", true)
		return

	# deterministic shuffle (same seed on every peer)
	var rng := RandomNumberGenerator.new()
	rng.seed = sd
	var order := range(pool.size())
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = order[i]
		order[i] = order[j]
		order[j] = tmp
	for i in ids.size():
		assign[ids[i]] = order[i]
		alive[ids[i]] = true
	var nb := 0
	if pvb:
		nb = clampi(int(settings.bots), 0, pool.size() - ids.size())
	for k in nb:
		bot_slots.append(order[ids.size() + k])
	bots_alive = nb

	# place the local player
	var t: Transform3D = pool[assign[my_id]]
	player_root.global_transform = t
	PhysicsServer3D.body_set_state(player_vb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, t)
	player_vb.global_transform = t
	player_vb.linear_velocity = Vector3.ZERO
	player_vb.doamovespeed = 0      # frozen until the countdown ends

	# puppets for the other players
	var pscene := load(PUPPET_SCENE) as PackedScene
	for id in ids:
		if id == my_id:
			continue
		var p = pscene.instantiate()
		level.add_child(p)
		p.setup_player(id, String(Net.players.get(id, {}).get("name", "Player")), pool[assign[id]], br)
		puppets[id] = p

	hud = (load(HUD_SCENE) as PackedScene).instantiate()
	level.add_child(hud)
	_hud_text("Code", "ROOM  " + Net.room_code)
	_hud_text("Spectate", "")
	var cam := player_vb.get_node_or_null("Camera3D") as Camera3D
	if cam:
		_spec_local = cam.transform
	_prepare_labels()
	_say_win("WAITING...")
	_update_player_list()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	Net.report_loaded()
	if Net.go_pending >= 0.0:
		go(Net.go_pending)


func _hud_text(node_name: String, text: String) -> void:
	if hud == null:
		return
	var l := hud.get_node_or_null("%" + node_name) as Label
	if l:
		l.text = text
		l.visible = text != ""


# ---------------------------------------------------------------- round flow
func go(seconds: float) -> void:
	_count_left = seconds


func _start_round() -> void:
	running = true
	player_vb.doamovespeed = 100
	if player_vb.has_method("rearm_spawn_protection"):
		player_vb.rearm_spawn_protection()
	_say_win("GO!")
	get_tree().create_timer(1.0).timeout.connect(func(): _hide_label("RichTextLabel5"))
	if Net.is_host:
		_host_spawn_bots()


func _host_spawn_bots() -> void:
	if bot_slots.is_empty():
		return
	Global.sheepnum = 0
	var transforms := []
	var to_level := level.global_transform.affine_inverse()
	for k in bot_slots.size():
		var spawn: Transform3D = pool[bot_slots[k]]
		var inst := level.sheep_scene.instantiate() as Node3D
		inst.transform = to_level * spawn
		if inst.has_signal(&"bleated"):
			inst.connect(&"bleated", Net.broadcast_bot_bleat.bind(k))
		level.add_child(inst)
		var bvb = inst.get_node("VehicleBody3D")
		for c in bvb.get_children():
			if c is ShapeCast3D and c.name != "detect_dead":
				c.set_collision_mask_value(2, true)   # player ghosts live on layer 2
		bots[k] = {"root": inst, "vb": bvb, "dead": false}
		transforms.append(spawn)
	bots_alive = bots.size()
	Net._spawn_bots.rpc(transforms)


func spawn_bot_puppets(transforms: Array) -> void:
	var pscene := load(PUPPET_SCENE) as PackedScene
	for k in transforms.size():
		var p = pscene.instantiate()
		level.add_child(p)
		p.setup_bot(k, transforms[k], br)
		bot_puppets[k] = p
	bots_alive = transforms.size()


# ------------------------------------------------------------------ per frame
func _process(delta: float) -> void:
	if _count_left >= 0.0 and not running:
		_count_left -= delta
		if _count_left <= 0.0:
			_start_round()
		else:
			_say_win(str(ceili(_count_left)))
	_update_spectate(delta)
	_info_t += delta
	if _info_t >= 0.25:
		_info_t = 0.0
		_update_info()
		_update_player_list()
		if Net.is_host and running and not finished:
			_check_end()


func _physics_process(delta: float) -> void:
	if player_vb == null or not is_instance_valid(player_vb):
		return
	_apply_hits(delta)
	_tick += 1
	if _tick % 3 == 0:
		if not my_dead:
			var q: Quaternion = player_vb.global_transform.basis.get_rotation_quaternion()
			Net._ps.rpc(player_vb.global_position, q, player_vb.linear_velocity)
		if Net.is_host and running:
			_send_bots()
	if not my_dead and player_vb.isdead:
		_local_died()
	if Net.is_host:
		_poll_bots()


func _update_info() -> void:
	var alive_n := 0
	for id in ids:
		if alive.get(id, false):
			alive_n += 1
	if pvb:
		_hud_text("Status", "PLAYERS %d/%d ALIVE   |   BOTS LEFT %d" % [alive_n, ids.size(), bots_alive])
		Global.global_sheep = bots_alive
	else:
		_hud_text("Status", "%d/%d PLAYERS ALIVE" % [alive_n, ids.size()])
		Global.global_sheep = maxi(alive_n - (0 if my_dead else 1), 0)


# ---------------------------------------------------------- state replication
func on_player_state(pid: int, pos: Vector3, quat: Quaternion, vel: Vector3) -> void:
	var p = puppets.get(pid)
	if p != null and is_instance_valid(p):
		p.set_state(pos, quat, vel)


func _send_bots() -> void:
	var chunk := PackedByteArray()
	var n := 0
	for k in bots:
		var b = bots[k]
		if b.dead or not is_instance_valid(b.vb):
			continue
		var buf := PackedByteArray()
		buf.resize(30)
		var pos: Vector3 = b.vb.global_position
		var q: Quaternion = b.vb.global_transform.basis.get_rotation_quaternion()
		buf.encode_u16(0, k)
		buf.encode_float(2, pos.x)
		buf.encode_float(6, pos.y)
		buf.encode_float(10, pos.z)
		buf.encode_float(14, q.x)
		buf.encode_float(18, q.y)
		buf.encode_float(22, q.z)
		buf.encode_float(26, q.w)
		chunk.append_array(buf)
		n += 1
		if n >= BOT_CHUNK:
			Net._bots.rpc(chunk)
			chunk = PackedByteArray()
			n = 0
	if n > 0:
		Net._bots.rpc(chunk)


func on_bots(data: PackedByteArray) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for i in range(data.size() / 30):
		var o := i * 30
		var id := data.decode_u16(o)
		var p = bot_puppets.get(id)
		if p == null or not is_instance_valid(p):
			continue
		var pos := Vector3(data.decode_float(o + 2), data.decode_float(o + 6), data.decode_float(o + 10))
		var q := Quaternion(data.decode_float(o + 14), data.decode_float(o + 18), data.decode_float(o + 22), data.decode_float(o + 26))
		var vel := Vector3.ZERO
		if _bot_prev.has(id):
			var prev: Array = _bot_prev[id]
			var dt := maxf(now - prev[1], 0.016)
			vel = ((pos - prev[0]) / dt).limit_length(30.0)
		_bot_prev[id] = [pos, now]
		p.set_state(pos, q, vel)


# ------------------------------------------------------------------- deaths
func _local_died() -> void:
	my_dead = true
	alive[my_id] = false
	Net._player_died.rpc()
	if Net.is_host and running:
		_check_end()


func on_player_died(pid: int) -> void:
	alive[pid] = false
	var p = puppets.get(pid)
	if p != null and is_instance_valid(p):
		p.explode()
	Global.eliminated = "[pulse]%s has been eliminated." % String(Net.players.get(pid, {}).get("name", "A player"))
	if Net.is_host and running:
		_check_end()


func on_player_left(pid: int) -> void:
	alive[pid] = false
	var nm := String(Net.players.get(pid, {}).get("name", "A player"))
	var p = puppets.get(pid)
	if p != null and is_instance_valid(p):
		p.explode(false)
	Global.eliminated = "[pulse]%s left the game." % nm
	if Net.is_host and running:
		_check_end()


func _poll_bots() -> void:
	for k in bots:
		var b = bots[k]
		if b.dead:
			continue
		if not is_instance_valid(b.root) or b.root.isdead:
			b.dead = true
			bots_alive -= 1
			Net._bot_dead.rpc(k)


func host_kill_bot(id: int) -> void:
	if not bots.has(id):
		return
	var b = bots[id]
	if b.dead or not is_instance_valid(b.root):
		return
	if b.root.has_method("die_from_shot"):
		b.root.die_from_shot()


func on_bot_dead(id: int) -> void:
	var p = bot_puppets.get(id)
	if p != null and is_instance_valid(p):
		p.explode()
		Global.eliminated = "[pulse]Sheep No. %d has been eliminated." % id
	bots_alive = maxi(bots_alive - 1, 0)


# --------------------------------------------------------------- match result
func _check_end() -> void:
	if finished:
		return
	var alive_ids := []
	for id in ids:
		if alive.get(id, false):
			alive_ids.append(id)
	if pvb:
		if bots_alive <= 0 and bots.size() > 0:
			_finish("PLAYERS WIN!", ids.duplicate())
		elif alive_ids.is_empty():
			_finish("THE BOTS WIN!", [])
	else:
		if alive_ids.size() <= 1 and ids.size() >= 2:
			if alive_ids.size() == 1:
				var nm := String(Net.players.get(alive_ids[0], {}).get("name", "Player"))
				_finish("%s WINS!" % nm.to_upper(), alive_ids)
			else:
				_finish("NOBODY WINS", [])


func _finish(text: String, winners: Array) -> void:
	finished = true
	Net.host_finish(text, winners)


func end_match(text: String, winners: Array) -> void:
	finished = true
	running = false
	if player_vb == null or not is_instance_valid(player_vb):
		return
	if winners.has(my_id):
		_hide_label("RichTextLabel2")
		_say_win(text)
		if not my_dead and not player_vb.iswinstate:
			player_vb.win()
	else:
		_hide_label("RichTextLabel5")
		_say_dead(text)


# --------------------------------------------- messages (playernode's own labels)
# RichTextLabel5 = green "you won!" label, RichTextLabel2 = red "you are dead!" label
# (both live under VehicleBody3D/detect_dead in playernode / usaplayernode).
func _esc(t: String) -> String:
	return t.replace("[", "[lb]")


func _label(node_name: String) -> RichTextLabel:
	if player_vb == null or not is_instance_valid(player_vb):
		return null
	return player_vb.get_node_or_null("detect_dead/" + node_name) as RichTextLabel


func _hide_label(node_name: String) -> void:
	var l := _label(node_name)
	if l:
		l.hide()


# The original labels are anchored at the right edge and shifted with spaces/tabs, so their
# text is not centered. In multiplayer we re-anchor them to the middle of the screen
# (taking their scale into account) and use [center] for the text.
func _center_label(l: RichTextLabel) -> void:
	var w := l.offset_right - l.offset_left
	var h := l.offset_bottom - l.offset_top
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		l.set_anchor(side, 0.5, false, false)
	l.offset_left = -w * l.scale.x * 0.5
	l.offset_right = l.offset_left + w
	l.offset_top = -h * l.scale.y * 0.5
	l.offset_bottom = l.offset_top + h
	# the text sits on the 3rd line (2 blank lines above it): shift the box so that
	# line - not the box - is exactly in the middle of the screen
	var font := l.get_theme_font("normal_font")
	var lh: float = font.get_height(l.get_theme_font_size("normal_font_size")) + l.get_theme_constant("line_separation")
	var shift := (h * 0.5 - 2.5 * lh) * l.scale.y
	l.offset_top += shift
	l.offset_bottom += shift


func _prepare_labels() -> void:
	var w := _label("RichTextLabel5")
	if w:
		_center_label(w)
		w.text = _fmt("[color=green][tornado radius=7 freq=4]%s[/tornado][/color]", "you won!")
	var d := _label("RichTextLabel2")
	if d:
		_center_label(d)
		d.text = _fmt("[color=red][tornado radius=5 freq=5]%s[/tornado][/color]", "you are dead!")


# two blank lines put the single text line in the vertical middle of the label box
func _fmt(pattern: String, text: String) -> String:
	return "\n\n[center]" + (pattern % _esc(text)) + "[/center]"


func _say_win(text: String) -> void:
	var l := _label("RichTextLabel5")
	if l:
		_center_label(l)
		l.text = _fmt("[color=green][tornado radius=7 freq=4]%s[/tornado][/color]", text)
		l.show()


func _say_dead(text: String) -> void:
	var l := _label("RichTextLabel2")
	if l:
		_center_label(l)
		l.text = _fmt("[color=red][tornado radius=5 freq=5]%s[/tornado][/color]", text)
		l.show()


# ------------------------------------------------------------------ player list
func _update_player_list() -> void:
	if hud == null:
		return
	var rt := hud.get_node_or_null("%PlayerList") as RichTextLabel
	if rt == null:
		return
	var out := "[right][color=#FFC832]PLAYERS[/color]\n"
	for id in ids:
		var nm := _esc(String(Net.players.get(id, {}).get("name", "Player")))
		if id == my_id:
			nm += " (you)"
		if alive.get(id, false):
			out += "[color=#8CFF8C]%s[/color]\n" % nm
		else:
			out += "[color=#777777][s]%s[/s][/color]\n" % nm
	rt.text = out


# ------------------------------------------------------------------- ramming
static func apply_ram(body: RigidBody3D, n: Vector3, closing: float) -> void:
	# how "side-on" the hit is for THIS sheep: a T-bone tips it over, front/back hits mostly push
	var side := absf(n.dot(body.global_transform.basis.x))
	var f := lerpf(0.2, 1.0, side)
	var dv := n * closing * RAM_SHOVE + Vector3.UP * closing * RAM_LIFT * f
	body.apply_central_impulse(dv * body.mass)
	body.angular_velocity += Vector3.UP.cross(n) * closing * RAM_TIP * f


func _apply_hits(delta: float) -> void:
	if not running or finished:
		return
	for k in _ram_cd.keys():
		_ram_cd[k] -= delta
		if _ram_cd[k] <= 0.0:
			_ram_cd.erase(k)
	# sources = ghosts (remote players; on clients also the bot ghosts)
	var sources := []
	for id in puppets:
		var p = puppets[id]
		if is_instance_valid(p) and not p.isdead:
			sources.append(["p%d" % id, p.global_position, p.velocity(), p])
	if not Net.is_host:
		for id in bot_puppets:
			var p = bot_puppets[id]
			if is_instance_valid(p) and not p.isdead:
				sources.append(["b%d" % id, p.global_position, p.velocity(), p])
	if sources.is_empty():
		return
	# bodies we simulate ourselves: our sheep (+ the bots on the host)
	var bodies := []
	if not my_dead and not player_vb.isdead and not player_vb.iswinstate:
		bodies.append(["me", player_vb])
	if Net.is_host:
		for k in bots:
			var b = bots[k]
			if not b.dead and is_instance_valid(b.vb):
				bodies.append(["b%d" % k, b.vb])
	for bd in bodies:
		var body: RigidBody3D = bd[1]
		for src in sources:
			_ram_pair(bd[0], body, src)


func _ram_pair(bkey: String, body: RigidBody3D, src: Array) -> void:
	var key: String = bkey + "|" + String(src[0])
	var d: Vector3 = body.global_position - src[1]
	var far := absf(d.y) > 1.3
	d.y = 0.0
	var dist := d.length()
	if far or dist > RAM_RADIUS:
		if far or dist > RAM_RADIUS * 1.3:
			_ram_latch.erase(key)      # separated: allowed to ram again
		return
	var vel: Vector3 = src[2]
	var n := Vector3.RIGHT
	if dist > 0.05:
		n = d / dist
	elif Vector3(vel.x, 0.0, vel.z).length() > 0.1:
		n = Vector3(vel.x, 0.0, vel.z).normalized()
	# soft push-apart so slow contact does not let sheep sink into each other
	var overlap := RAM_RADIUS * 0.85 - dist
	if overlap > 0.0:
		body.apply_central_force(n * minf(overlap * RAM_SEPARATION, 2500.0))
	if _ram_latch.has(key) or _ram_cd.has(key):
		return
	var closing: float = src[3].best_closing(n, body.linear_velocity)
	if closing < RAM_MIN_CLOSING:
		return
	_ram_cd[key] = RAM_COOLDOWN
	_ram_latch[key] = true
	ram_count += 1
	apply_ram(body, n, closing)


# ----------------------------------------------------------------- spectating
func _input(event: InputEvent) -> void:
	if not my_dead:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_A or event.physical_keycode == KEY_LEFT:
			_spec_step(-1)
		elif event.physical_keycode == KEY_D or event.physical_keycode == KEY_RIGHT:
			_spec_step(1)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_spec_step(1)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_spec_step(-1)


func _spec_candidates() -> Array:
	var out := []
	for id in ids:
		if id != my_id and alive.get(id, false):
			var p = puppets.get(id)
			if p != null and is_instance_valid(p) and not p.isdead:
				out.append(id)
	return out


func _spec_step(dir: int) -> void:
	var c := _spec_candidates()
	if c.is_empty():
		return
	var i := c.find(_spec_pid)
	if i < 0:
		_spec_pid = c[0]
	else:
		_spec_pid = c[(i + dir + c.size()) % c.size()]


func _update_spectate(delta: float) -> void:
	if not my_dead or player_vb == null or not is_instance_valid(player_vb):
		return
	var c := _spec_candidates()
	if c.is_empty():
		if _spec_cam != null:
			_spec_cam.queue_free()
			_spec_cam = null
			player_vb.freeCam()     # nobody left to watch: normal free camera
		_spec_pid = -1
		_hud_text("Spectate", "")
		return
	if not c.has(_spec_pid):
		_spec_pid = c[0]
	var target = puppets[_spec_pid]
	var goal: Transform3D = target.global_transform * _spec_local
	if _spec_cam == null:
		_spec_cam = Camera3D.new()
		_spec_cam.fov = 110.0
		level.add_child(_spec_cam)
		_spec_cam.global_transform = goal
		var listener := AudioListener3D.new()
		_spec_cam.add_child(listener)
		listener.make_current()
		_spec_cam.make_current()
	var k := 1.0 - exp(-9.0 * delta)
	var cur := _spec_cam.global_transform
	if cur.origin.distance_to(goal.origin) > 40.0:
		_spec_cam.global_transform = goal
	else:
		_spec_cam.global_transform = Transform3D(
			Basis(cur.basis.get_rotation_quaternion().slerp(goal.basis.get_rotation_quaternion(), k)),
			cur.origin.lerp(goal.origin, k))
	if get_viewport().get_camera_3d() != _spec_cam:
		_spec_cam.make_current()
	_hud_text("Spectate", "SPECTATING: %s\n[A] / [D] switch player" % String(Net.players.get(_spec_pid, {}).get("name", "")))


# -------------------------------------------------------------------- shooting
func on_remote_shot(origin: Vector3, target: Vector3) -> void:
	Shooting.spawn_tracer(self, origin, target, Color(1.0, 0.82, 0.12, 1.0))
	var snd: AudioStreamPlayer3D
	if _idle_remote_audio.is_empty():
		snd = AudioStreamPlayer3D.new()
		snd.stream = REMOTE_SHOT_AUDIO
		snd.volume_db = -6.0
		add_child(snd)
		snd.finished.connect(_recycle_remote_audio.bind(snd))
	else:
		snd = _idle_remote_audio.pop_back()
	snd.global_position = origin
	snd.play()


func _recycle_remote_audio(snd: AudioStreamPlayer3D) -> void:
	_idle_remote_audio.append(snd)


func on_player_bleat(pid: int, pitch: float) -> void:
	var puppet = puppets.get(pid)
	if is_instance_valid(puppet):
		puppet.play_bleat(pitch)


func on_bot_bleat(bot_id: int, pitch: float) -> void:
	var puppet = bot_puppets.get(bot_id)
	if is_instance_valid(puppet):
		puppet.play_bleat(pitch)


func local_hit() -> void:
	if player_vb != null and is_instance_valid(player_vb) and not my_dead:
		player_vb.take_shot()


func shot_exclusions() -> Array:
	var out := []
	if pvb:
		for p in puppets.values():
			if is_instance_valid(p):
				out.append(p.get_rid())
	return out


func nearest_target(pos: Vector3):
	var best = null
	var best_d := INF
	if player_vb != null and is_instance_valid(player_vb) and not player_vb.isdead and not player_vb.iswinstate:
		best = player_vb
		best_d = pos.distance_to(player_vb.global_position)
	for p in puppets.values():
		if is_instance_valid(p) and not p.isdead:
			var d := pos.distance_to(p.global_position)
			if d < best_d:
				best = p
				best_d = d
	return best
