extends Node3D

@export var level_id: String
@export var sheep_scene: PackedScene


func _ready() -> void:
	Global.currentlevel = level_id
	if Net.in_match:
		return

	var to_level := global_transform.affine_inverse()
	for marker in get_sheep_spawns():
		var sheep := sheep_scene.instantiate() as Node3D
		sheep.name = marker.name
		sheep.transform = to_level * marker.global_transform
		add_child(sheep)


func get_sheep_spawns() -> Array[Node]:
	return $SheepSpawns.find_children("*", "Marker3D", false, false)
