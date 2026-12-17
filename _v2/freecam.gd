extends Camera3D

var velocity := Vector3.ZERO

func _ready():
	set_process(false)
	set_process_unhandled_input(false)

func watch(camera: Camera3D):
	global_transform = camera.global_transform
	rotation = Vector3(-0.2, rotation.y, 0)
	make_current()
	$AudioListener3D.make_current()
	set_process(true)
	set_process_unhandled_input(true)

func _unhandled_input(event):
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if event.pressed else Input.MOUSE_MODE_VISIBLE
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= event.relative.x * 0.004
		rotation.x = clampf(rotation.x - event.relative.y * 0.004, -1.54, 1.54)

func _process(delta):
	var dir := Input.get_vector("left","right","forward","back")
	var up := float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q))
	var speed := 42.0 if Input.is_key_pressed(KEY_SHIFT) else 15.0
	var motion := basis * Vector3(dir.x, up, dir.y).limit_length()
	velocity = velocity.lerp(motion * speed, 1.0 - exp(-10.0 * delta))
	position += velocity * delta
