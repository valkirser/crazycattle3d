extends Node

const USA_PROGRESS_PATH := "user://usa_progress.cfg"
# Add USA maps here. Keep each ID stable because saves store IDs.
const USA_MAPS := {
	"chicago": {
		"scene": "res://chicago.tscn",
		"button": ^"Usamap/chi",
		"checkmark": ^"Usamap/Yes",
		"requires": [],
	},
}

var global_dead = false
var global_sheep = 0

signal sheepDie

var sheepnum = 0

var eliminated = ""

var playername = "Player"

var currentlevel = ""

var unlockedlevels = 0

var beatenlevels = 0
var _completed_usa_maps := PackedStringArray()


# Cheats toggle (Settings). Persisted in the save file. While true, multiplayer is disabled.
var cheats_enabled = false


func _ready() -> void:
	var config := ConfigFile.new()
	var error := config.load(USA_PROGRESS_PATH)
	if error == OK:
		var completed = config.get_value("progress", "completed_maps", PackedStringArray())
		if completed is PackedStringArray:
			_completed_usa_maps = completed
	elif error != ERR_FILE_NOT_FOUND:
		push_warning("Could not load USA map progress: %s" % error_string(error))


func usa_map_for_scene(scene_path: String) -> String:
	for id in USA_MAPS:
		if USA_MAPS[id].scene == scene_path:
			return id
	return ""


func usa_map_completed(id: String) -> bool:
	return _completed_usa_maps.has(id)


func usa_map_unlocked(id: String) -> bool:
	if usa_map_completed(id):
		return true
	for required_id in USA_MAPS[id].requires:
		if not usa_map_completed(required_id):
			return false
	return true


func complete_usa_map(id: String) -> void:
	if not USA_MAPS.has(id) or usa_map_completed(id):
		return
	var completed := _completed_usa_maps.duplicate()
	completed.append(id)
	_save_usa_progress(completed)


func reset_usa_progress() -> void:
	_save_usa_progress(PackedStringArray())


func _save_usa_progress(completed: PackedStringArray) -> void:
	var config := ConfigFile.new()
	config.set_value("progress", "completed_maps", completed)
	var error := config.save(USA_PROGRESS_PATH)
	if error == OK:
		_completed_usa_maps = completed
	else:
		push_error("Could not save USA map progress: %s" % error_string(error))
