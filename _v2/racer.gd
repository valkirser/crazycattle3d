extends RefCounted

var body: VehicleBody3D
var sensor: ShapeCast3D
var model: Node3D
var pid: int
var title: String
var alive := true
var call_delay := randf_range(2, 15)
var cooldown := randf_range(1, 3)
var target := Transform3D.IDENTITY
var shield: MeshInstance3D
var cell: Vector2i
var fx: Node3D


func _init(vehicle: VehicleBody3D, peer: int, label: String, local: bool):
	body = vehicle
	model = body.get_node("sheep")
	sensor = body.get_node("detect_dead")
	pid = peer
	title = label
	target = body.global_transform
	fx = body.get_node("Node/Camera3D3/freecamlisten") if local else body
	fx.get_node("explosion").hide()
	if not local:
		var tag := model.get_node("Label3D") as Label3D
		tag.text = title
		tag.get_node("Label3D2").text = title
	else:
		cooldown = 0

func protect(mesh: SphereMesh):
	shield = MeshInstance3D.new()
	shield.mesh = mesh
	shield.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(shield)

func bleat():
	var sound := body.get_node("Bleat") as AudioStreamPlayer3D
	sound.pitch_scale = randf_range(0.75,1.25)
	sound.play()

func eliminate(audible: bool):
	alive = false
	body.freeze = true
	body.collision_layer = 0
	body.collision_mask = 0
	sensor.enabled = false
	model.hide()
	if is_instance_valid(shield):
		shield.hide()
	if audible:
		fx.get_node("Explode").play()
	var burst := fx.get_node("explosion") as AnimatedSprite3D
	burst.global_position = body.global_position
	burst.show()
	burst.play()
	burst.animation_finished.connect(burst.hide, CONNECT_ONE_SHOT)
	if fx == body:
		body.get_tree().create_timer(2.0, false).timeout.connect(body.get_parent().queue_free)
