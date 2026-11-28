extends MultiMeshInstance3D

const INITIAL_CAPACITY := 64


class Tracer:
	var start: Vector3
	var end: Vector3
	var basis: Basis
	var duration: float
	var elapsed := 0.0


var _tracers: Array[Tracer] = []
var _bounds := AABB()


func setup(color: Color) -> void:
	top_level = true
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 4.0
	var box := BoxMesh.new()
	box.size = Vector3(0.24, 0.24, 1.2)
	box.material = material
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = box
	multimesh.instance_count = INITIAL_CAPACITY
	multimesh.visible_instance_count = 0


func add_tracer(origin: Vector3, target: Vector3) -> void:
	var offset := target - origin
	if offset.is_zero_approx():
		return
	var direction := offset.normalized()
	var up := Vector3.FORWARD if absf(direction.y) > 0.999 else Vector3.UP
	var tracer := Tracer.new()
	tracer.start = origin
	tracer.end = target
	tracer.basis = Basis.looking_at(direction, up)
	tracer.duration = clampf(offset.length() / 700.0, 0.12, 0.4)
	_tracers.append(tracer)
	if _tracers.size() > multimesh.instance_count:
		multimesh.instance_count *= 2
		for i in _tracers.size():
			_update_instance(i)
	else:
		_update_instance(_tracers.size() - 1)
	var travel_bounds := AABB(origin, Vector3.ZERO).expand(target).grow(1.2)
	if not _bounds.encloses(travel_bounds):
		_bounds = travel_bounds if not _bounds.has_volume() else _bounds.merge(travel_bounds)
		multimesh.custom_aabb = _bounds
	multimesh.visible_instance_count = _tracers.size()
	set_process(true)


func _process(delta: float) -> void:
	var previous_count := _tracers.size()
	var i := 0
	while i < _tracers.size():
		var tracer := _tracers[i]
		tracer.elapsed += delta
		if tracer.elapsed >= tracer.duration:
			_tracers[i] = _tracers[-1]
			_tracers.pop_back()
			continue
		_update_instance(i)
		i += 1
	if _tracers.size() != previous_count:
		multimesh.visible_instance_count = _tracers.size()
		if _tracers.is_empty():
			set_process(false)


func _update_instance(index: int) -> void:
	var tracer := _tracers[index]
	var position := tracer.start.lerp(tracer.end, tracer.elapsed / tracer.duration)
	multimesh.set_instance_transform(index, Transform3D(tracer.basis, position))
