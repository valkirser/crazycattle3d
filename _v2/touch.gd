extends CanvasLayer

# TouchScreenButton supports simultaneous steering and acceleration.
func _ready():
	layer = 25
	process_mode = Node.PROCESS_MODE_ALWAYS
	_button("left", 40, 442)
	_button("right", 112, 442)
	_button("horn", 442, 442)
	_button("back", 523, 442)
	_button("forward", 598, 442)
	_button("pause", 601, 38)

func _button(action_name: String, x: int, y: int):
	var key := TouchScreenButton.new()
	key.position = Vector2(x, y)
	var hit := CircleShape2D.new()
	hit.radius = 34
	key.shape = hit
	key.action = action_name
	key.passby_press = action_name in ["left","right","forward","back"]
	add_child(key)
	var label := Label.new()
	label.position = Vector2(-30, -30)
	label.size = Vector2(60, 60)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if action_name == "horn":
		label.text = "BAA"
	else:
		var symbol := Polygon2D.new()
		symbol.position = Vector2(30,30)
		if action_name == "pause":
			symbol.polygon = PackedVector2Array([Vector2(-9,-11),Vector2(-3,-11),Vector2(-3,11),Vector2(-9,11)])
			var second := symbol.duplicate() as Polygon2D
			second.position.x += 12
			label.add_child(second)
		else:
			symbol.rotation_degrees = {"left":180,"right":0,"back":90,"forward":-90}[action_name]
			symbol.polygon = PackedVector2Array([Vector2(-13,-3),Vector2(3,-3),Vector2(-2,-9),Vector2(2,-13),Vector2(15,0),Vector2(2,13),Vector2(-2,9),Vector2(3,3),Vector2(-13,3)])
		label.add_child(symbol)
	label.add_theme_font_size_override("font_size", 17 if action_name == "horn" else 26)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02,0.07,0.15,0.7)
	style.set_corner_radius_all(30)
	style.set_border_width_all(2)
	style.border_color = Color(1,1,1,0.75)
	label.add_theme_stylebox_override("normal", style)
	key.add_child(label)
	key.pressed.connect(func(): style.bg_color = Color(0.1,0.3,0.95))
	key.released.connect(func(): style.bg_color = Color(0.02,0.07,0.15,0.7))
