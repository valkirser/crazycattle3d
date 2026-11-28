extends Node2D

func _ready() -> void:
	var suggested_scene := ""
	var suggested_completed := true
	for id in Global.USA_MAPS:
		var map: Dictionary = Global.USA_MAPS[id]
		var button := get_node_or_null(map.button) as BaseButton
		var checkmark := get_node_or_null(map.checkmark) as CanvasItem
		if button == null or checkmark == null:
			push_warning("USA map %s needs a button and checkmark." % id)
			continue
		var completed := Global.usa_map_completed(id)
		button.disabled = not Global.usa_map_unlocked(id)
		checkmark.visible = completed
		button.pressed.connect(_open_map.bind(id, map.scene))
		button.button_down.connect(_play_press)
		button.mouse_entered.connect(_on_map_hover.bind(button, map.scene))
		if not button.disabled and (suggested_scene.is_empty() or (suggested_completed and not completed)):
			suggested_scene = map.scene
			suggested_completed = completed
	if not suggested_scene.is_empty():
		MapLoader.warm(suggested_scene, self)


func _open_map(id: String, scene_path: String) -> void:
	if Global.usa_map_unlocked(id):
		$Usamap/Uirelease.play()
		MapLoader.open(scene_path)


func _play_press() -> void:
	$Usamap/Uipress.play()


func _on_map_hover(button: BaseButton, scene_path: String) -> void:
	if not button.disabled:
		$Usamap/Uihover.play()
		MapLoader.warm(scene_path, self)


func _on_return_pressed() -> void:
	$Usamap / Uirelease.play()
	get_tree().change_scene_to_file("res://modeselect.tscn")


func _on_return_button_down() -> void:
	$Usamap / Uipress.play()


func _on_return_mouse_entered() -> void:
	$Usamap / Uihover.play()
