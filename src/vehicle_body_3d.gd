extends VehicleBody3D

var isdead = false
var iswinstate = false

func bleat() -> void:
	var pitch := randf_range(0.7, 1.3)
	$Bleat.pitch_scale = pitch
	$Bleat.play()
	if not isdead and not iswinstate:
		Net.broadcast_player_bleat(pitch)


func freeCam():
	$Node / Camera3D3 / AudioListener3D.make_current()
	$Node / Camera3D3.make_current()



func unlockshit():
	if Net.active:
		return   # multiplayer matches never touch campaign progress
	if Global.currentlevel == "ireland":
		if Global.unlockedlevels == 1:
			Global.beatenlevels = 1
			Global.unlockedlevels = 2
	elif Global.currentlevel == "egypt":
		if Global.unlockedlevels == 2:
			Global.beatenlevels = 2
			Global.unlockedlevels = 3
	elif Global.currentlevel == "sweden":
		if Global.unlockedlevels == 3:
			Global.beatenlevels = 3
			Global.unlockedlevels = 4

func win():
	$Node / Camera3D3 / freecamlisten / Crowd.play()
	$detect_dead / RichTextLabel5.show()
	freeCam()
	if not Net.active:
		var usa_map := Global.usa_map_for_scene(get_tree().current_scene.scene_file_path)
		if usa_map.is_empty():
			unlockshit()
			saveprogress()
		else:
			Global.complete_usa_map(usa_map)
	iswinstate = true
	print("You win!")

func saveprogress():
	if Net.active:
		return
	var data = SaveData.new()
	data.cheats = Global.cheats_enabled
	data.saveunlockedlevels = Global.unlockedlevels
	data.beatenlevels = Global.beatenlevels
	data.savename = Global.playername
	data.mastervol = AudioServer.get_bus_volume_db(0)
	data.musicvol = AudioServer.get_bus_volume_db(1)
	if DisplayServer.window_get_mode() == (DisplayServer.WINDOW_MODE_FULLSCREEN):
		data.fullscreen = true
	else:
		data.fullscreen = false
	print("Saved")
	ResourceSaver.save(data, "user://savefile.tres")

func _input(event):
	if event.is_action_pressed("horn"):
		bleat()
		if not isdead and not iswinstate:
			shoot()
		if Net.active:
			pass   # multiplayer: no restart / no scene change from here (the match is managed by Net)
		elif isdead == true and iswinstate == false:
				Global.global_sheep = 0
				Global.sheepnum = 0
				Global.eliminated = ""
				get_tree().reload_current_scene()
		elif iswinstate == true:
			get_tree().change_scene_to_file("res://modeselect.tscn")
	# Multiplayer horn taps play the full short sample on every peer.
	if event.is_action_released("horn") and not Net.in_match:
		$Bleat.stop()
	if event.is_action_pressed("debug_win") and not Net.active:
		win()


func shoot() -> void:
	# Only the USA player scene has a gun. This keeps the other maps unchanged.
	if not has_node("sheep/gun"):
		return
	var gun: Node3D = get_node_or_null("sheep/gun") as Node3D
	if gun == null:
		return
	var sound := get_node_or_null("Gunshot") as AudioStreamPlayer3D
	if sound:
		sound.play()
	var direction: Vector3 = global_transform.basis.z
	direction.y = 0.0
	if direction.length_squared() < 0.001:
		return
	direction = direction.normalized()
	var origin: Vector3 = global_position + Vector3.DOWN * 0.1649
	var target: Vector3 = origin + direction * 250.0
	var bullet_target: Vector3 = gun.global_position + direction * 250.0
	var excluded: Array = [get_rid()]
	excluded.append_array(Net.shot_exclusions())   # multiplayer: teammates are not hit
	var hit: Dictionary = Shooting.raycast(self, origin, target, excluded)
	var sheep = _find_sheep_from_collider(hit.get("collider"))
	if sheep:
		var sheep_body: VehicleBody3D = sheep.get_node_or_null("VehicleBody3D") as VehicleBody3D
		if sheep_body:
			bullet_target = sheep_body.global_position + Vector3.DOWN * 0.1649
	Shooting.spawn_tracer(self, gun.global_position, bullet_target, Color(1.0, 0.82, 0.12, 1.0))
	Net.broadcast_shot(gun.global_position, bullet_target)
	if sheep and sheep.has_method("die_from_shot"):
		sheep.die_from_shot()


func _find_sheep_from_collider(collider):
	if collider == null:
		return null
	var node := collider as Node
	while node:
		if node.has_method("die_from_shot"):
			return node
		node = node.get_parent()
	return null


func take_shot() -> void:
	if spawn_protected or _post_spawn_grace_left > 0.0:
		return
	var cheats := get_node_or_null("/root/Cheats")
	if cheats != null and bool(cheats.get("god_on")):
		return
	if isdead or iswinstate:
		return
	doamovespeed = 0
	Global.eliminated = "[pulse]" + Global.playername + " has been eliminated."
	$detect_dead / RichTextLabel2.show()
	freeCam()
	$sheep.queue_free()
	$CollisionShape3D.queue_free()
	$Node / Camera3D3 / freecamlisten / Explode.play()
	$Node / Camera3D3 / freecamlisten / explosion.play()
	isdead = true


var doamovespeed = 100
var won = false
var spawn_protected := false
var _spawn_protection_left := 0.0
var _post_spawn_grace_left := 0.0
var _forcefield: MeshInstance3D
var _original_overlays: Dictionary = {}


func _ready() -> void:
	# the top-left HUD label shows the player's name instead of the game title
	var title := get_node_or_null("detect_dead/RichTextLabel") as RichTextLabel
	if title:
		title.text = Net.display_name().replace("[", "[lb]")
	# The USA player starts protected so the AI cannot kill the player on spawn.
	if has_node("sheep/gun"):
		spawn_protected = true
		_spawn_protection_left = 3.0
		_post_spawn_grace_left = 0.0
		_create_forcefield()
		_set_player_blue_tint(true)


# Called by the multiplayer match when the round actually starts.
func rearm_spawn_protection() -> void:
	if not has_node("sheep/gun"):
		return
	spawn_protected = true
	_spawn_protection_left = 3.0
	_post_spawn_grace_left = 0.0
	if not is_instance_valid(_forcefield):
		_create_forcefield()
		_set_player_blue_tint(true)


func _update_spawn_protection(delta: float) -> void:
	var detector := get_node_or_null("detect_dead") as ShapeCast3D
	if spawn_protected:
		if detector:
			detector.enabled = false
		_spawn_protection_left -= delta
		if _spawn_protection_left > 0.0:
			return
		spawn_protected = false
		_post_spawn_grace_left = 1.0
		if is_instance_valid(_forcefield):
			_forcefield.queue_free()
		_forcefield = null
		_set_player_blue_tint(false)
	if _post_spawn_grace_left > 0.0:
		if detector:
			detector.enabled = false
		_post_spawn_grace_left -= delta
		return
	if detector:
		detector.enabled = true


func _create_forcefield() -> void:
	_forcefield = MeshInstance3D.new()
	_forcefield.name = "SpawnForcefield"
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 1.6
	sphere.height = 3.2
	sphere.radial_segments = 32
	sphere.rings = 16
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(0.08, 0.38, 1.0, 0.18)
	material.emission_enabled = true
	material.emission = Color(0.04, 0.28, 1.0, 1.0)
	material.emission_energy_multiplier = 2.5
	_forcefield.mesh = sphere
	_forcefield.material_override = material
	_forcefield.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_forcefield.position = Vector3(0.0, 0.45, 0.0)
	add_child(_forcefield)


func _set_player_blue_tint(on: bool) -> void:
	var sheep: Node = get_node_or_null("sheep")
	if sheep == null:
		return
	if on:
		_original_overlays.clear()
		_set_blue_tint_recursive(sheep)
	else:
		for key in _original_overlays:
			var mesh: MeshInstance3D = key as MeshInstance3D
			if is_instance_valid(mesh):
				mesh.material_overlay = _original_overlays[key]
		_original_overlays.clear()


func _set_blue_tint_recursive(node: Node) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mesh: MeshInstance3D = child as MeshInstance3D
			_original_overlays[mesh] = mesh.material_overlay
			var material: StandardMaterial3D = StandardMaterial3D.new()
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.albedo_color = Color(0.28, 0.62, 1.0, 0.62)
			material.emission_enabled = true
			material.emission = Color(0.06, 0.32, 1.0, 1.0)
			material.emission_energy_multiplier = 1.5
			mesh.material_overlay = material
		_set_blue_tint_recursive(child)


func _physics_process(delta):
	_update_spawn_protection(delta)

	var dead = $detect_dead.is_colliding()
	steering = lerp(steering, Input.get_axis("right", "left") * 0.4, 5 * delta)
	engine_force = Input.get_axis("back", "forward") * doamovespeed
	if isdead == false:
		if dead == true and iswinstate == false:
			print("DEAD")
			take_shot()
	if dead == false and Global.global_sheep == 0 and not Net.active:
		if won == false:
			win()
			won = true
