class_name Shooting
extends RefCounted

const TracerBatch := preload("res://tracer_batch.gd")


static func raycast(world: Node3D, origin: Vector3, target: Vector3, exclude: Array = []) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(origin, target)
	query.exclude = exclude
	return world.get_world_3d().direct_space_state.intersect_ray(query)


static func spawn_tracer(world: Node, origin: Vector3, target: Vector3, color: Color) -> void:
	var scene: Node = world.get_tree().current_scene
	if scene == null:
		scene = world.get_tree().root
	var batches: Dictionary = scene.get_meta(&"_tracer_batches", {})
	var batch := batches.get(color) as TracerBatch
	if not is_instance_valid(batch):
		batch = TracerBatch.new()
		batch.setup(color)
		scene.add_child(batch)
		batches[color] = batch
		scene.set_meta(&"_tracer_batches", batches)
	batch.add_tracer(origin, target)
