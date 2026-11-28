extends Node3D

signal bleated(pitch: float)

const SHOT_RANGE := 250.0
const AI_FIRE_CHANCE := 0.85
const AI_FRONT_DOT := 0.25
const AI_MISS_CHANCE := 0.45
const AI_SPREAD_RADIANS := 0.18
const AI_AIM_RANGE := 55.0
const AI_AIM_DOT := 0.94
const AI_AIM_CHANCE := 0.18

var isdead := false
var _rng := RandomNumberGenerator.new()


func newtime() -> float:
	return _rng.randf_range(2.0, 15.0)


func _ready() -> void:
	Global.global_sheep += 1
	_rng.randomize()
	$Timer.start(_rng.randf_range(1.0, 3.0))
	$ShootTimer.wait_time = _rng.randf_range(1.0, 3.0)
	$ShootTimer.start()
	Perf.register(self)


func _physics_process(_delta: float) -> void:
	if not isdead and $VehicleBody3D/detect_dead.is_colliding():
		die()


func die_from_shot() -> void:
	if not isdead:
		die()


func die() -> void:
	if isdead:
		return
	isdead = true
	Global.eliminated = "[pulse]Sheep No. " + str($VehicleBody3D/sheep/Label3D.localnum) + " has been eliminated."
	$VehicleBody3D/Explode.play()
	$VehicleBody3D/explosion.play()
	$VehicleBody3D/sheep.queue_free()
	$VehicleBody3D/CollisionShape3D.queue_free()
	$Timer.stop()
	$ShootTimer.stop()
	set_physics_process(false)
	$VehicleBody3D.set_physics_process(false)
	$VehicleBody3D.engine_force = 0.0
	Global.global_sheep -= 1


func _on_timer_timeout() -> void:
	if isdead:
		return
	var pitch := _rng.randf_range(0.7, 1.3)
	$VehicleBody3D/Bleat.pitch_scale = pitch
	$VehicleBody3D/Bleat.play()
	bleated.emit(pitch)
	$Timer.start(newtime())


func _on_shoot_timer_timeout() -> void:
	if not isdead:
		_shoot_at_player()
	if not isdead:
		$ShootTimer.wait_time = _rng.randf_range(1.0, 3.0)
		$ShootTimer.start()


func _shoot_at_player() -> void:
	var player = _find_player()   # untyped: in multiplayer this can also be a remote-player puppet
	if player == null or player.isdead or player.iswinstate:
		return

	var origin: Vector3 = $VehicleBody3D.global_position + Vector3.DOWN * 0.1649
	var direction: Vector3 = $VehicleBody3D.global_transform.basis.z
	direction.y = 0.0
	if direction.length_squared() < 0.001:
		return
	direction = direction.normalized()
	var to_player: Vector3 = player.global_position - $VehicleBody3D.global_position
	to_player.y = 0.0
	var distance_squared := to_player.length_squared()
	if distance_squared < 0.001 or distance_squared > SHOT_RANGE * SHOT_RANGE:
		return
	var facing_dot := direction.dot(to_player.normalized())
	if facing_dot < AI_FRONT_DOT:
		return
	if _rng.randf() > AI_FIRE_CHANCE:
		return
	var accuracy_roll := _rng.randf()
	var target: Vector3
	var can_aim := distance_squared <= AI_AIM_RANGE * AI_AIM_RANGE and facing_dot >= AI_AIM_DOT
	if can_aim and accuracy_roll < AI_AIM_CHANCE:
		# Occasionally aim at a nearby player who's already well within the sheep's view.
		var player_shape := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
		target = player_shape.global_position if player_shape else player.global_position
	else:
		var shot_direction := direction
		if accuracy_roll < AI_MISS_CHANCE:
			shot_direction = shot_direction.rotated(Vector3.UP, _rng.randf_range(-AI_SPREAD_RADIANS, AI_SPREAD_RADIANS))
		target = origin + shot_direction * SHOT_RANGE

	_play_gunshot()
	var muzzle: Vector3 = origin + Vector3.UP * 2.0
	var gun: Node3D = get_node_or_null("VehicleBody3D/sheep/gun") as Node3D
	if gun:
		muzzle = gun.global_position
	var bullet_target: Vector3 = muzzle + origin.direction_to(target) * SHOT_RANGE
	var hit: Dictionary = Shooting.raycast(self, origin, target, [$VehicleBody3D.get_rid()])
	var collider = hit.get("collider")
	if collider != null and _find_player_from_collider(collider) == player:
		bullet_target = player.global_position + Vector3.DOWN * 0.1649
		player.take_shot()
	elif hit.has("position") and hit["position"] is Vector3:
		bullet_target = hit["position"]
	Net.broadcast_shot(muzzle, bullet_target)
	Shooting.spawn_tracer(self, muzzle, bullet_target, Color(1.0, 0.82, 0.12, 1.0))


func _play_gunshot() -> void:
	var sound := $VehicleBody3D/Gunshot as AudioStreamPlayer3D
	if sound:
		sound.play()


func _find_player():
	if Net.active:
		return Net.nearest_target($VehicleBody3D.global_position)
	var scene := get_tree().current_scene
	if scene == null:
		return null
	for child in scene.get_children():
		var body = child.get_node_or_null("VehicleBody3D")
		if body != null and body.get("iswinstate") != null:
			return body
	return null


func _find_player_from_collider(collider):
	var node := collider as Node
	while node:
		if node.get("iswinstate") != null:
			return node
		node = node.get_parent()
	return null
