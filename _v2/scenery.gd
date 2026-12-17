extends RefCounted

static func plant(root: Node3D, points: PackedVector3Array, texture: Texture2D, quality: int):
	if points.is_empty() or quality == 3:
		return
	var surface := StandardMaterial3D.new()
	surface.albedo_texture = texture
	surface.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	surface.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	surface.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	surface.cull_mode = BaseMaterial3D.CULL_DISABLED
	var quad := QuadMesh.new()
	quad.size = texture.get_size() * 0.02
	quad.material = surface
	var tiles := {}
	for i in range(0,points.size(),2 if quality == 2 else 1):
		var p := points[i]
		var tile := Vector2i(floori(p.x / 24), floori(p.z / 24))
		if not tiles.has(tile):
			tiles[tile] = []
		tiles[tile].append(p)
	for positions in tiles.values():
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = quad
		batch.instance_count = positions.size()
		for i in positions.size():
			batch.set_instance_transform(i, Transform3D(Basis.IDENTITY, positions[i]))
		var patch := MultiMeshInstance3D.new()
		patch.multimesh = batch
		patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		patch.visibility_range_end = [90, 56, 36][quality]
		root.add_child(patch)

static func bubble() -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 1.6
	mesh.height = 3.2
	mesh.radial_segments = 12
	mesh.rings = 6
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.12,0.55,1.0,0.3)
	mesh.material = mat
	return mesh
