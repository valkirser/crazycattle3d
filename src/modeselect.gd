extends Node2D

func _on_return_pressed() -> void :
	$ModeSelect / Uirelease.play()
	get_tree().change_scene_to_file("res://menu.tscn")


func _on_standard_pressed() -> void:
	$ModeSelect / Uirelease.play()
	get_tree().change_scene_to_file("res://worldmap.tscn")

func _on_oblock_pressed() -> void:
	$ModeSelect / Uirelease.play()
	get_tree().change_scene_to_file("res://usamap.tscn")

# sounds
func _on_return_button_down() -> void:
	$ModeSelect / Uipress.play()

func _on_standard_button_down() -> void:
	$ModeSelect / Uipress.play()
	
func _on_oblock_button_down() -> void:
	$ModeSelect / Uipress.play()

func _on_standard_mouse_entered() -> void:
	$ModeSelect / Uihover.play()

func _on_oblock_mouse_entered() -> void:
	$ModeSelect / Uihover.play()

func _on_return_mouse_entered() -> void:
	$ModeSelect / Uihover.play()
