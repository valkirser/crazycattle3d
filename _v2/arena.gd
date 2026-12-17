extends Node3D

const Racer = preload("res://racer.gd")
const Scenery = preload("res://scenery.gd")
@export var level_id: String
@export var sheep_scene: PackedScene
@export var spawns: Array[Transform3D]
@export var grass: PackedVector3Array
@export var tuft: Texture2D

var racers: Array[Racer] = []
var flock := preload("res://flock.gd").new()
var local: Racer
var humans := 1
var remaining := 0
var people := 1
var finished := false
var protection := 0.0
var god_mode := false
var jump := false
var multiplier := 1.0
var stampede := false
var menu
var countdown := 0.0
var roster: CanvasLayer
var watching := -1
var elapsed := 0.0
var sync_time := 0.0
var burst_count := 0
var tracers := []
var lines := ImmediateMesh.new()
var ink := StandardMaterial3D.new()
@onready var player: VehicleBody3D = $Node3D/VehicleBody3D
@onready var hud: ShapeCast3D = player.get_node("detect_dead")
@onready var spectator = player.get_node("Node/Camera3D3")
@onready var battle := level_id == "chicago"
@onready var replica := Room.active and not Room.host

func _ready():
	if OS.has_feature("web") and JavaScriptBridge.eval("window.matchMedia('(pointer:coarse)').matches"):
		add_child(preload("res://touch.gd").new())
		hud.get_node("RichTextLabel3").position.y = 352
	Scenery.plant(self, grass, tuft, Profile.quality)
	get_viewport().scaling_3d_scale = [1.0,1.0,0.8,0.6][Profile.quality]
	var ids: Array = Room.order if Room.active else [1]
	humans = ids.size()
	people = humans
	remaining = mini(Room.bot_count(), spawns.size() - humans + 1) if Room.active else spawns.size()
	var start := $Node3D.transform as Transform3D
	var bubble := Scenery.bubble()
	for i in humans + remaining:
		var mine: bool = i < humans and ids[i] == Room.me
		var placement := start if i == 0 else spawns[i - 1]
		var body := player
		if mine:
			$Node3D.transform = placement
		else:
			var actor := sheep_scene.instantiate() as Node3D
			actor.transform = placement
			add_child(actor)
			body = actor.get_node("VehicleBody3D")
		var pid := int(ids[i]) if i < humans else 0
		var label := str(Room.players.get(pid, Profile.nickname)) if pid else str(i - humans + 1)
		var r := Racer.new(body, pid, label, mine)
		body.set_meta("index", i)
		racers.append(r)
		if mine:
			local = r
		if not mine:
			var distance: float = [85.0,42.0,30.0,16.0][Profile.quality]
			var tag := r.model.get_node("Label3D") as Label3D
			tag.visibility_range_end = distance
			tag.get_node("Label3D2").visibility_range_end = distance
			if battle:
				for mesh in r.model.get_node("gun").find_children("*","MeshInstance3D",true,false):
					mesh.visibility_range_end = distance
					mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if replica:
			body.freeze = true
			body.collision_layer = 0
			body.collision_mask = 0
			r.sensor.enabled = false
		if battle and pid:
			r.protect(bubble)
	if battle:
		protection = 4.0
		ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ink.albedo_color = Color.GOLD
		var streaks := MeshInstance3D.new()
		streaks.mesh = lines
		add_child(streaks)
	hud.get_node("RichTextLabel").text = local.title.replace("[","[lb]")
	hud.get_node("RichTextLabel4").text = ""
	_count()
	if Profile.cheats and not Room.active:
		menu = preload("res://cheat_menu.tscn").instantiate()
		add_child(menu)
	if Room.active:
		roster = preload("res://mp_hud.tscn").instantiate()
		add_child(roster)
		roster.get_node("%Code").text = Room.code
		_roster()
		for r in racers:
			r.body.freeze = true
		Room.attach(self)
		_hint("Waiting for players...")

func _hint(message: String):
	hud.get_node("RichTextLabel4").text = message.replace("[","[lb]")

func _count():
	hud.get_node("RichTextLabel3").text = "%d remain." % (remaining + people)

func _physics_process(delta):
	if finished and not Room.active and Input.is_action_just_pressed("horn"):
		Profile.go("modeselect")
		return
	if finished or (Room.active and not Room.running):
		return
	if countdown > 0:
		countdown -= delta
		_hint("Ready... %d" % ceili(countdown))
		if countdown <= 0:
			_hint("")
			for r in racers:
				r.body.freeze = replica
		return
	elapsed += delta
	burst_count = 0
	var paused: bool = $Node3D/PauseMenu/Panel.visible or (menu != null and menu.visible)
	var controls := Vector2.ZERO if paused else Vector2(Input.get_axis("right","left"),Input.get_axis("back","forward"))
	var horn := not paused and Input.is_action_just_pressed("horn")
	if horn and not local.alive and not Room.active:
		get_tree().reload_current_scene()
		return
	if protection > 0:
		protection -= delta
		if protection <= 0:
			for r in racers:
				if is_instance_valid(r.shield):
					r.shield.queue_free()
	if replica:
		Room.send_controls(controls, horn, delta)
		for r in racers:
			if r.alive:
				r.body.global_transform = r.body.global_transform.interpolate_with(r.target, 1.0 - exp(-27 * delta))
		return
	flock.update(racers, humans, [4,6,8,10][Profile.quality], $fencircular.global_position, stampede)
	for r in racers:
		if not r.alive:
			continue
		if r.body.global_position.y < -15 or (r.sensor.is_colliding() and not (r.pid and protection > 0)):
			kill(r)
		if not r.alive or r.body.freeze:
			continue
		r.cooldown -= delta
		if r.pid:
			if r == local:
				_drive(r,controls,horn,delta)
			elif not Room.players.has(r.pid):
				kill(r)
			else:
				_drive(r,Room.axes.get(r.pid, Vector2.ZERO),Room.calls.erase(r.pid),delta)
		else:
			r.call_delay -= delta
			if r.call_delay <= 0:
				if r.body.global_position.distance_squared_to(player.global_position) < 1024:
					r.bleat()
				r.call_delay = randf_range(2,15)
			if battle and r.cooldown <= 0:
				r.cooldown = randf_range(1.0,3.0)
				_bot_action(r)
	if Room.active:
		sync_time -= delta
		if sync_time <= 0:
			Room.snapshot(racers)
			sync_time += 0.05
	_resolve()

func _drive(r: Racer, controls: Vector2, horn: bool, delta: float):
	r.body.steering = lerpf(r.body.steering, controls.x * 0.4, 1.0 - exp(-5 * delta))
	r.body.engine_force = controls.y * 100.0 * multiplier
	if horn and r.cooldown <= 0:
		r.cooldown = 0.14
		r.bleat()
		if Room.active:
			Room.effect(r.body.get_meta("index"))
		if jump and r.body.get_node("front_left_wheel").is_in_contact():
			r.body.linear_velocity.y = 9
		if battle:
			_cast(r, r.body.global_basis.z)

func _bot_action(r: Racer):
	var dir := r.body.global_basis.z
	if randf() > 0.85:
		return
	for i in humans:
		var other := racers[i]
		if not other.alive:
			continue
		var offset := other.body.global_position - r.body.global_position
		var dot := dir.dot(offset.normalized())
		if dot > 0.25:
			if dot > 0.94 and offset.length_squared() < 3025 and randf() < 0.18:
				dir = offset.normalized()
			elif randf() < 0.45:
				dir = dir.rotated(Vector3.UP, randf_range(-0.18,0.18))
			_cast(r, dir)
			break

func _cast(r: Racer, direction: Vector3):
	direction.y = 0
	var origin := r.body.global_position + Vector3.DOWN * 0.165
	var end := origin + direction.normalized() * 250
	var skip: Array[RID] = [r.body.get_rid()]
	if Room.active and Room.coop and r.pid:
		for i in humans:
			if racers[i].alive:
				skip.append(racers[i].body.get_rid())
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(origin,end,1,skip))
	if hit:
		end = hit.position
		var index := int(hit.collider.get_meta("index",-1))
		if index >= 0 and not (racers[index].pid and protection > 0):
			kill(racers[index])
	var from: Vector3 = r.model.get_node("gun").global_position
	trace(r,from,end)
	if Room.active:
		Room.effect(r.body.get_meta("index"),from,end)

func trace(r: Racer, origin: Vector3, end: Vector3):
	if r.alive:
		r.body.get_node("Gunshot").play()
	tracers.append([origin,end,elapsed + 0.09])

func _roster():
	var rows := PackedStringArray()
	for i in humans:
		var r := racers[i]
		var label := r.title.replace("[","[lb]")
		rows.append("[color=green]%s[/color]" % label if r.alive else "[color=gray][s]%s[/s][/color]" % label)
	roster.get_node("%PlayerList").text = "[right]" + "\n".join(rows) + "[/right]"

func _follow(step: int):
	for i in humans:
		watching = posmod(watching + step, humans)
		if racers[watching].alive:
			spectator.set_process(false)
			spectator.set_process_unhandled_input(false)
			roster.get_node("%Spectate").text = "A  <   %s   >  D" % racers[watching].title
			return
	watching = -1
	roster.get_node("%Spectate").text = ""
	spectator.set_process(true)
	spectator.set_process_unhandled_input(true)

func _process(_delta):
	if watching >= 0:
		spectator.global_transform = racers[watching].body.global_transform * player.get_node("Camera3D").transform
	if tracers.is_empty():
		return
	lines.clear_surfaces()
	while tracers and tracers[0][2] <= elapsed:
		tracers.pop_front()
	if tracers:
		lines.surface_begin(Mesh.PRIMITIVE_LINES,ink)
		for streak in tracers:
			lines.surface_add_vertex(streak[0])
			lines.surface_add_vertex(streak[1])
		lines.surface_end()

func kill(r: Racer):
	if not r.alive or (r == local and god_mode):
		return
	if r == local:
		spectator.watch(player.get_node("Camera3D"))
		hud.get_node("RichTextLabel2").show()
	r.eliminate(r == local or burst_count < 4)
	burst_count += 1
	if r.pid:
		people -= 1
		if roster:
			_roster()
			if r == local or (watching >= 0 and racers[watching] == r):
				_follow(1)
	else:
		remaining -= 1
	if local.alive or Room.active:
		_hint(("" if r.pid else "Sheep No. ") + r.title + " eliminated.")
	elif r == local:
		_hint("SPACE retry    •    Hold RMB to look")
	_count()

func _resolve():
	if Room.active:
		if Room.coop and (people == 0 or remaining == 0):
			Room.finish(-1 if people == 0 else 0)
		elif not Room.coop and people <= 1:
			var winner := -1
			for i in humans:
				if racers[i].alive:
					winner = racers[i].pid
			Room.finish(winner)
	elif not local.alive:
		return
	elif remaining == 0:
		if battle:
			Profile.chicago = true
		else:
			var stage := Profile.MAPS.find(scene_file_path.get_file().get_basename())
			Profile.beaten = maxi(Profile.beaten,stage + 1)
		Profile.save()
		result(true,"SPACE to continue")

func result(won: bool, message: String):
	finished = true
	tracers.clear()
	lines.clear_surfaces()
	_hint(message)
	if won:
		hud.get_node("RichTextLabel2").hide()
		hud.get_node("RichTextLabel5").show()
		spectator.get_node("freecamlisten/Crowd").play()
		if local.alive:
			spectator.watch(player.get_node("Camera3D"))

func _unhandled_input(event):
	if watching >= 0:
		if event.is_action_pressed("left") or event.is_action_pressed("ui_left") or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
			_follow(-1)
		elif event.is_action_pressed("right") or event.is_action_pressed("ui_right") or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT):
			_follow(1)
