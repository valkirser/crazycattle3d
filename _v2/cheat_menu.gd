extends Control

@onready var arena = get_parent()

func _ready():
	hide()
	%GodMode.toggled.connect(func(on): arena.god_mode = on)
	%Jump.toggled.connect(func(on): arena.jump = on)
	%NoGravity.toggled.connect(func(on): arena.player.gravity_scale = 0 if on else 1)
	%SpeedSlider.value_changed.connect(_speed)
	%SpeedSpin.max_value = %SpeedSlider.max_value
	%SpeedSpin.value_changed.connect(_speed)
	%Speed.toggled.connect(func(_on): _speed(%SpeedSlider.value))
	%FreezeSheep.toggled.connect(_freeze)
	%Esp.toggled.connect(_highlight)
	%CattleSuicide.pressed.connect(func(): arena.stampede = true)
	%Boom.pressed.connect(_clear)
	%TimeSlider.value_changed.connect(_time)
	%TimeReset.pressed.connect(func(): %TimeSlider.value = 1.0)
	%Info.text = "INS to close   /   Space to jump when enabled"

func _input(event):
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_INSERT:
		visible = not visible
		get_viewport().set_input_as_handled()

func _time(value):
	Engine.time_scale = value
	%TimeLabel.text = "%.2fx" % value

func _speed(value):
	%SpeedSpin.set_value_no_signal(value)
	%SpeedSlider.set_value_no_signal(value)
	arena.multiplier = value if %Speed.button_pressed else 1.0

func _freeze(on):
	for r in arena.racers:
		if not r.pid and r.alive:
			r.body.freeze = on

func _highlight(on):
	for r in arena.racers:
		if not r.pid and r.alive:
			var tag = r.model.get_node("Label3D")
			tag.no_depth_test = on
			tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED if on else BaseMaterial3D.BILLBOARD_DISABLED
			tag.visibility_range_end = 0 if on else 42
			tag.modulate = Color.YELLOW if on else Color(0.18,1,1)

func _clear():
	for r in arena.racers:
		if not r.pid and r.alive:
			arena.kill(r)
	hide()

func _exit_tree():
	Engine.time_scale = 1
