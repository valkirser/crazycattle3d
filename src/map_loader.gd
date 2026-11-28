extends Node

const LOADING_SCENE := preload("res://mp_loading.tscn")

var _warm_owner: Node
var _warm_path := ""
var _warm_scene: PackedScene
# Keep the active single-player map cached for SceneTree.reload_current_scene().
var _live_scene: PackedScene
var _requests: Dictionary[String, bool] = {}
var _loading_path := ""
var _opening := false
var _loading_ui: Node


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().scene_changed.connect(_on_scene_changed)


func _on_scene_changed() -> void:
	if _live_scene != null and get_tree().current_scene.scene_file_path != _live_scene.resource_path:
		_live_scene = null


func warm(path: String, owner: Node) -> void:
	if _loading_path != "" or (_warm_path == path and _warm_owner == owner):
		return
	_warm_owner = owner
	_warm_path = path
	_warm_scene = null
	if _requests.is_empty() and not _request(path):
		_warm_path = ""


func _process(_delta: float) -> void:
	if _warm_path != "" and (not is_instance_valid(_warm_owner) or not _warm_owner.is_inside_tree()):
		_warm_path = ""
		_warm_scene = null
	if _requests.is_empty():
		return
	for path in _requests.keys():
		if path == _loading_path or ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		var packed := _take_completed(path)
		if path == _warm_path:
			_warm_scene = packed
			if packed == null:
				_warm_path = ""
	if _requests.is_empty() and _warm_path != "" and _warm_scene == null:
		if not _request(_warm_path):
			_warm_path = ""


func _request(path: String) -> bool:
	if _requests.has(path):
		return true
	if ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
		return false
	_requests[path] = true
	return true


func _take_completed(path: String) -> PackedScene:
	_requests.erase(path)
	return ResourceLoader.load_threaded_get(path) as PackedScene


func load_map(path: String, source: Node) -> PackedScene:
	if _loading_path != "" or not is_instance_valid(source) or not source.is_inside_tree():
		return null
	if path == _warm_path and _warm_scene != null:
		return _warm_scene
	if not _request(path):
		return ResourceLoader.load(path, "PackedScene") as PackedScene
	_loading_path = path
	var progress := []
	while is_instance_valid(source) and source.is_inside_tree():
		if ResourceLoader.load_threaded_get_status(path, progress) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_loading_path = ""
			var packed := _take_completed(path)
			if packed == null:
				packed = ResourceLoader.load(path, "PackedScene") as PackedScene
			if path == _warm_path:
				_warm_scene = packed
				if packed == null:
					_warm_path = ""
			return packed
		show_loading("Loading map...", float(progress[0]) if not progress.is_empty() else 0.0)
		await get_tree().process_frame
	_loading_path = ""
	return null


func open(path: String) -> void:
	if _opening:
		return
	_opening = true
	var source := get_tree().current_scene
	var packed := await load_map(path, source)
	if is_instance_valid(source) and source == get_tree().current_scene:
		if packed != null and get_tree().change_scene_to_packed(packed) == OK:
			await get_tree().scene_changed
			_live_scene = packed
		else:
			show_loading("Could not load the map.")
			await get_tree().create_timer(1.5).timeout
	hide_loading()
	_opening = false


func show_loading(message: String, progress: float = -1.0) -> void:
	if _loading_ui == null:
		_loading_ui = LOADING_SCENE.instantiate()
		get_tree().root.add_child(_loading_ui)
	var label := _loading_ui.get_node("%Text") as Label
	var bar := _loading_ui.get_node("%Bar") as ProgressBar
	label.text = message if progress < 0.0 else "%s %d%%" % [message, int(progress * 100.0)]
	bar.visible = progress >= 0.0
	bar.value = progress * 100.0


func hide_loading() -> void:
	if _loading_ui != null:
		_loading_ui.queue_free()
		_loading_ui = null
