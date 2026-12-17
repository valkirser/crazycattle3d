extends Node

const ROUTES = {
	"menu": {"ng":"modeselect", "opt":"options", "mp":"mp_menu"},
	"modeselect": {"return":"menu", "standard":"worldmap", "battleroyale":"usamap"},
	"worldmap": {"return":"modeselect", "return2":"trophyroom", "ire":"environment2", "egy":"egypt", "swe":"sweden"},
	"usamap": {"return":"modeselect", "return2":"trophyroom", "chi":"chicago"},
	"trophyroom": {"return":"worldmap", "return2":"credits"},
	"credits": {"return":"trophyroom"}
}
@onready var page := scene_file_path.get_file().get_basename()

func _ready():
	for button in find_children("*", "Button", true, false):
		button.mouse_entered.connect(_sound.bind("Uihover", button))
		button.button_down.connect(_sound.bind("Uipress", button))
		button.button_up.connect(_sound.bind("Uirelease", button))
		if ROUTES.get(page, {}).has(str(button.name)):
			button.pressed.connect(_navigate.bind(ROUTES[page][str(button.name)]))
	match page:
		"menu":
			$Node/quit.pressed.connect(_quit)
			$Node/RichTextLabel.text = "v2"
			if OS.has_feature("web"):
				$Node/quit.text = "Launcher"
		"worldmap":
			for i in 3:
				$Worldmap.get_node(["ire","egy","swe"][i]).disabled = i > Profile.beaten
				$Worldmap.get_node(["Yes","Yes2","Yes3"][i]).visible = i < Profile.beaten
		"usamap":
			$Usamap/Yes.visible = Profile.chicago
			$Usamap/chi.disabled = false
		"trophyroom":
			$Panel/AnimationPlayer.play("fadein")
			for i in 3:
				get_node(["one","two","three"][i]).visible = i < Profile.beaten
			$return2.visible = Profile.beaten == 3
		"options": _settings()
		"pause":
			$Panel.hide()
			$Panel/resume.pressed.connect(_toggle)
			$Panel/restart.visible = not Room.active
			$Panel/restart.pressed.connect(func(): _toggle(); get_tree().reload_current_scene())
			$Panel/quit.pressed.connect(func(): Room.leave(); Profile.go("menu"))

func _navigate(destination):
	if destination == "mp_menu" and Profile.cheats:
		var dialog := AcceptDialog.new()
		dialog.dialog_text = "Disable cheats in Settings to play online."
		add_child(dialog)
		dialog.confirmed.connect(dialog.queue_free)
		dialog.popup_centered()
	else:
		Profile.go(destination)

func _sound(key, button):
	var sound := find_child(key, true, false)
	if sound and sound.is_inside_tree() and not button.disabled:
		sound.play()

func _quit():
	for button in $Node.find_children("*","Button"):
		button.disabled = true
	$Node/Baa.play()
	await $Node/Baa.finished
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.parent.postMessage('cattle:exit', location.origin)")
	else:
		get_tree().quit()

func _unhandled_input(event):
	if page == "pause" and event.is_action_pressed("pause") and not Profile.loading:
		_toggle()

func _toggle():
	$Panel.visible = not $Panel.visible
	get_tree().paused = $Panel.visible and not Room.active
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _settings():
	$Node/Name.text = Profile.nickname
	for bus in 2:
		var slider = [$Node/Master, $Node/Music][bus]
		slider.value = AudioServer.get_bus_volume_db(bus)
		slider.value_changed.connect(func(value): AudioServer.set_bus_volume_db(bus, value))
	$Node/Master.drag_ended.connect(func(_changed): $Node/Baa.play())
	$Node/Fullscreen.button_pressed = Profile.fullscreen
	$Node/Fullscreen.toggled.connect(Profile.set_window)
	$Node/Cheats.button_pressed = Profile.cheats
	$Node/FPS.button_pressed = Profile.fps.visible
	$Node/FPS.toggled.connect(Profile.fps.set_visible)
	$Node/Teams.select(Profile.quality)
	$Node/Save.pressed.connect(_save)
	$Node/Save2.pressed.connect(_ask_reset)

func _save():
	Profile.nickname = $Node/Name.text.strip_edges().left(24)
	if Profile.nickname.is_empty():
		Profile.nickname = "Nardo Polo"
	Profile.quality = $Node/Teams.selected
	Profile.cheats = $Node/Cheats.button_pressed
	Profile.save()
	Profile.go("menu")

func _ask_reset():
	var confirm := ConfirmationDialog.new()
	add_child(confirm)
	confirm.dialog_text = "Erase all trophies and map progress?"
	confirm.confirmed.connect(_reset)
	confirm.visibility_changed.connect(func():
		if not confirm.visible: confirm.queue_free())
	confirm.popup_centered()

func _reset():
	Profile.beaten = 0
	Profile.chicago = false
	Profile.save()
	$Node/Baa.play()
