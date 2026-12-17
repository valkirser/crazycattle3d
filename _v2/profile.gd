extends Node
# Keep GDScript initialization on the main thread while map resources load in the background.
var arena_script: Script

const MAPS = ["environment2", "egypt", "sweden", "chicago"]
const FILE = "user://herd.cfg"
var nickname := "Nardo Polo"
var beaten := 0
var chicago := false
var cheats := false
var quality := 1
var fullscreen := false
var fps := Label.new()
var loading := ""
var redirect := ""
var overlay := Label.new()

func _ready():
	arena_script = load("res://arena.gd")
	process_mode = PROCESS_MODE_ALWAYS
	Input.set_custom_mouse_cursor(load("res://cursor.png"), Input.CURSOR_ARROW,Vector2(16,0))
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	layer.add_child(fps)
	layer.add_child(overlay)
	fps.position = Vector2(554, 4)
	overlay.position = Vector2(246, 432)
	for label in [overlay, fps]:
		label.add_theme_font_override("font", load("res://ariblk.ttf"))
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 5)
	var config := ConfigFile.new()
	if config.load(FILE) != OK:
		_migrate(config)
	nickname = config.get_value("game", "savename", nickname)
	beaten = clampi(config.get_value("game", "beatenlevels", 0), 0, 3)
	chicago = config.get_value("game", "chicago", false)
	cheats = config.get_value("game", "cheats", false)
	quality = clampi(config.get_value("game", "quality", 1), 0, 3)
	fps.visible = config.get_value("game", "fps", false)
	for bus in 2:
		AudioServer.set_bus_volume_db(bus, config.get_value("game", ["mastervol","musicvol"][bus], 0.0))
	set_window(config.get_value("game", "fullscreen", false))
	var clock := Timer.new()
	add_child(clock)
	clock.timeout.connect(func(): fps.text = "%d FPS" % Engine.get_frames_per_second())
	clock.start(0.5)
	set_process(false)

func _exit_tree():
	Input.set_custom_mouse_cursor(null)

func _migrate(config: ConfigFile):
	# Read plain values from older resource saves without loading any scripts.
	if FileAccess.file_exists("user://savefile.tres"):
		for line in FileAccess.get_file_as_string("user://savefile.tres").split("\n"):
			var pair := line.split(" = ", true, 1)
			if pair.size() == 2 and pair[0] in ["savename","beatenlevels","mastervol","musicvol","fullscreen","cheats"]:
				config.set_value("game", pair[0], str_to_var(pair[1]))
	var graphics := ConfigFile.new()
	if graphics.load("user://perf.cfg") == OK:
		var preset = graphics.get_value("graphics","quality","normal")
		var tier := ["high","normal","low","potato"].find(preset)
		config.set_value("game","quality",tier if tier >= 0 else 1)
		config.set_value("game","fps",graphics.get_value("graphics","show_fps",false))
	var usa := ConfigFile.new()
	if usa.load("user://usa_progress.cfg") == OK:
		config.set_value("game", "chicago", "chicago" in usa.get_value("progress", "completed_maps", []))

func save():
	var data := ConfigFile.new()
	var values := {"savename": nickname, "beatenlevels": beaten, "chicago": chicago,
		"quality": quality, "fps": fps.visible, "fullscreen": fullscreen, "cheats": cheats,
		"mastervol": AudioServer.get_bus_volume_db(0), "musicvol": AudioServer.get_bus_volume_db(1)}
	for key in values:
		data.set_value("game", key, values[key])
	if data.save(FILE) != OK:
		push_error("Cannot save progress")

func set_window(on: bool):
	fullscreen = on
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED)

func go(page: String):
	if loading:
		if page == "mp_menu" or page == "menu":
			redirect = page
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().paused = false
	var path := "res://%s.tscn" % page
	if page in MAPS and ResourceLoader.load_threaded_request(path) == OK:
		loading = path
		overlay.text = "Loading..."
		set_process(true)
	else:
		get_tree().change_scene_to_file(path)

func _process(_delta):
	var progress := []
	var state := ResourceLoader.load_threaded_get_status(loading, progress)
	if state == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		overlay.text = "Loading   %d%%" % (progress[0] * 100)
		return
	set_process(false)
	var path := loading
	loading = ""
	overlay.text = ""
	if state == ResourceLoader.THREAD_LOAD_LOADED:
		var next := ResourceLoader.load_threaded_get(path) as PackedScene
		if redirect:
			var page := redirect
			redirect = ""
			go(page)
		else:
			get_tree().change_scene_to_packed(next)
	else:
		overlay.text = "Map failed to load"
