extends AnimatableBody3D
## Puppet used for other players (and, on clients, for the host's bots).
## It is a kinematic body: you collide with it physically, but its movement
## comes from the network. Edit remote_player.tscn freely (mesh, label, colours...).

var pid := 0                 # network id of the player this puppet represents
var bot_id := -1             # >= 0 when it represents a bot
var is_bot := false
var display_name := ""
var isdead := false
var iswinstate := false      # (the AI scripts look for these two properties)

var _tpos := Vector3.ZERO
var _tquat := Quaternion.IDENTITY
var _tvel := Vector3.ZERO
var _trecv := 0.0
var _has_state := false
var _vel_hist: Array = []   # recent [time, velocity] samples (for ram detection)
var _cpos := Vector3.ZERO
var _cquat := Quaternion.IDENTITY


func setup_player(p_pid: int, p_name: String, spawn: Transform3D, br_mode: bool) -> void:
	pid = p_pid
	display_name = p_name
	is_bot = false
	global_transform = spawn
	_finish_setup(p_name, br_mode)


func setup_bot(p_id: int, spawn: Transform3D, br_mode: bool) -> void:
	bot_id = p_id
	is_bot = true
	display_name = str(p_id)
	global_transform = spawn
	_finish_setup(str(p_id), br_mode)


func _finish_setup(label: String, br_mode: bool) -> void:
	_tpos = global_position
	_tquat = global_transform.basis.get_rotation_quaternion()
	var l := get_node_or_null("NameLabel") as Label3D
	if l:
		l.text = label
	var gun := get_node_or_null("sheep/gun") as Node3D
	if gun:
		gun.visible = br_mode
	if is_bot:
		$Bleat.max_distance = 31.03
		$Bleat.volume_db = -15.909


func play_bleat(pitch: float) -> void:
	if isdead or not is_finite(pitch):
		return
	$Bleat.pitch_scale = clampf(pitch, 0.7, 1.3)
	$Bleat.play()


func velocity() -> Vector3:
	return _tvel


# Best closing speed (m/s) towards direction n over the last ~0.4 s. The newest sample
# may already show the sheep slowing down from the impact, the older ones still show the ram.
func best_closing(n: Vector3, body_vel: Vector3) -> float:
	var best := (_tvel - body_vel).dot(n)
	for h in _vel_hist:
		best = maxf(best, (h[1] - body_vel).dot(n))
	return best


func set_state(pos: Vector3, quat: Quaternion, vel: Vector3) -> void:
	_tpos = pos
	_tquat = quat
	_tvel = vel
	_trecv = Time.get_ticks_msec() / 1000.0
	_vel_hist.append([_trecv, vel])
	while _vel_hist.size() > 0 and _trecv - _vel_hist[0][0] > 0.4:
		_vel_hist.pop_front()
	if not _has_state:
		_has_state = true
		_cpos = pos
		_cquat = quat
		global_transform = Transform3D(Basis(quat), pos)


func _physics_process(delta: float) -> void:
	if isdead or not _has_state:
		return
	# we keep our own interpolated pose and assign the whole transform at once
	# (a kinematic body syncs its transform to the physics step, so never read it back)
	var age := minf(Time.get_ticks_msec() / 1000.0 - _trecv, 0.25)
	var target := _tpos + _tvel * age
	var k := 1.0 - exp(-18.0 * delta)
	if _cpos.distance_to(target) > 25.0:
		_cpos = target
		_cquat = _tquat
	else:
		_cpos = _cpos.lerp(target, k)
		_cquat = _cquat.slerp(_tquat, k)
	global_transform = Transform3D(Basis(_cquat), _cpos)


# Called by the AI scripts when a bot's bullet hits this puppet (host only).
func take_shot() -> void:
	if isdead or is_bot:
		return
	Net.request_player_hit(pid)


# Called by the local shooter when its bullet hits this puppet.
func die_from_shot() -> void:
	if isdead:
		return
	if is_bot:
		Net.request_bot_kill(bot_id)
	else:
		Net.request_player_hit(pid)


func explode(show_effect: bool = true) -> void:
	if isdead:
		return
	isdead = true
	$Bleat.stop()
	if show_effect:
		var snd := get_node_or_null("Explode") as AudioStreamPlayer3D
		if snd:
			snd.play()
		var fx := get_node_or_null("explosion") as AnimatedSprite3D
		if fx:
			fx.play()
	var mesh := get_node_or_null("sheep")
	if mesh:
		mesh.queue_free()
	var lbl := get_node_or_null("NameLabel")
	if lbl:
		lbl.queue_free()
	var col := get_node_or_null("CollisionShape3D")
	if col:
		col.queue_free()
	get_tree().create_timer(2.5).timeout.connect(queue_free)
