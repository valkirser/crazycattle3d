extends Node
## Performance + graphics quality (autoload "Perf").
##
## Quality presets (Settings -> Graphics dropdown):
##   high   - detailed sunlight and shadows, SDFGI where enabled by the level, screen-space
##            reflections, SSAO + SSIL, light atmospheric haze, glow, AgX tonemapping, 8x MSAA + TAA,
##            1.5x supersampling, 16x anisotropic filtering, full mesh detail.
##   normal - the default level graphics, with distant sheep details culled.
##   low    - slightly worse: no SDFGI / SSIL, cheaper AO, 0.9x resolution (FSR), reduced detail ranges.
##   potato - everything cranked down: no effects, 0.5x resolution (FSR), blurry textures, short draw
##            distances for scenery / numbers / sounds, cheapest AI updates.
## Also here: the sheep AI shape-cast budget, dead-sheep removal and the FPS counter.

const QUALITIES := ["high", "normal", "low", "potato"]
const DEFAULT_QUALITY := "normal"
const CONFIG_PATH := "user://perf.cfg"

# ---- tweak these -------------------------------------------------------------------------
const HIGH_RENDER_SCALE := 1.5       # supersampling factor in "high" (lower it if High is too heavy)
const HIGH_SUN_ENERGY := 1.7
const HIGH_AMBIENT_ENERGY := 1.3
const HIGH_SUN_ROTATION := Vector3(-48.0, 32.0, 0.0)   # degrees

# Per-preset non-visual settings (AI budget, ranges). 0 range = unlimited / unchanged.
const PRESETS := {
	"high":   {"budget": 400, "dead_delay": 6.0, "label_range": 150.0, "scenery_range": 0.0,   "audio_range": 0.0},
	"normal": {"budget": 300, "dead_delay": 5.0, "label_range": 70.0,  "scenery_range": 0.0,   "audio_range": 0.0},
	"low":    {"budget": 240, "dead_delay": 4.0, "label_range": 50.0,  "scenery_range": 160.0, "audio_range": 150.0},
	"potato": {"budget": 150, "dead_delay": 1.5, "label_range": 25.0,  "scenery_range": 55.0,  "audio_range": 50.0},
}

const USA_GUN_RANGE := {"high": 0.0, "normal": 96.0, "low": 64.0, "potato": 32.0}

# Check rollover first, followed by the steering sensors in decision order.
const USA_SENSOR_ORDER := [
	^"detect_dead", ^"detect_ahead", ^"detect_cleft", ^"detect_cright", ^"detect_left", ^"detect_right",
]

const ENV_PROPS := [
	"sdfgi_enabled", "sdfgi_use_occlusion", "sdfgi_cascades", "sdfgi_min_cell_size", "sdfgi_bounce_feedback",
	"sdfgi_energy", "sdfgi_read_sky_light",
	"ssr_enabled", "ssr_max_steps", "ssr_fade_in", "ssr_fade_out", "ssr_depth_tolerance",
	"ssao_enabled", "ssao_radius", "ssao_intensity", "ssao_power", "ssao_detail", "ssao_horizon",
	"ssao_sharpness", "ssao_light_affect",
	"ssil_enabled", "ssil_radius", "ssil_intensity", "ssil_sharpness",
	"glow_enabled", "glow_intensity", "glow_strength", "glow_bloom", "glow_hdr_threshold", "glow_blend_mode",
	"fog_enabled", "fog_mode", "fog_density", "fog_depth_begin", "fog_depth_end", "fog_sky_affect",
	"volumetric_fog_enabled", "volumetric_fog_density", "volumetric_fog_gi_inject",
	"volumetric_fog_emission", "volumetric_fog_sky_affect",
	"volumetric_fog_anisotropy", "volumetric_fog_length", "volumetric_fog_temporal_reprojection_enabled",
	"tonemap_mode", "adjustment_enabled", "adjustment_contrast", "adjustment_saturation",
	"ambient_light_energy",
]

var quality := DEFAULT_QUALITY
var show_fps := false

var _cfg: Dictionary = PRESETS[DEFAULT_QUALITY]
var _sheep: Array = []            # entries: {root, casts: Array}
var _dying: Array = []            # entries: {root, t}
var _cast_total := 0
var _cursor := 0
var _scene_id := 0
var _orig_env: Dictionary = {}    # Environment instance id -> {prop: value}
var _orig_vp: Dictionary = {}
var _orig_rs: Dictionary = {}
var _fplus := false
var _fps_label: Label
var _fps_t := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = 1
	var method := RenderingServer.get_current_rendering_method()
	_fplus = method == "forward_plus" or method == "mobile"
	_capture_originals()
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		var q := String(cfg.get_value("graphics", "quality", DEFAULT_QUALITY))
		quality = q if q in QUALITIES else DEFAULT_QUALITY
		show_fps = bool(cfg.get_value("graphics", "show_fps", false))
	var layer := CanvasLayer.new()
	layer.layer = 110
	add_child(layer)
	_fps_label = Label.new()
	_fps_label.position = Vector2(560, 4)
	_fps_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_fps_label.add_theme_constant_override("outline_size", 6)
	_fps_label.visible = show_fps
	layer.add_child(_fps_label)
	_apply_global()


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("graphics", "quality", quality)
	cfg.set_value("graphics", "show_fps", show_fps)
	cfg.save(CONFIG_PATH)


# ------------------------------------------------------------------ public API (options menu)
func set_quality(q: String) -> void:
	q = q.to_lower()
	if not q in QUALITIES:
		return
	quality = q
	_save()
	_apply_global()
	_apply_level()
	_retune_sheep()


func set_show_fps(on: bool) -> void:
	show_fps = on
	_fps_label.visible = on
	_save()


# ------------------------------------------------------------------ sheep AI budget
func register(root: Node) -> void:
	var vb = root.get_node_or_null("VehicleBody3D")
	if vb == null:
		return
	var casts: Array[ShapeCast3D] = []
	for path in USA_SENSOR_ORDER:
		var sensor := vb.get_node(path) as ShapeCast3D
		sensor.enabled = false
		casts.append(sensor)
	_tune_sheep(vb)
	_sheep.append({"root": root, "casts": casts})
	_cast_total += casts.size()
	root.tree_exiting.connect(func(): _forget(root))


func _tune_sheep(vb: Node) -> void:
	var lp = vb.get_node_or_null("sheep")
	if lp:
		for label in lp.find_children("*", "Label3D", true, false):
			label.visibility_range_end = _cfg.label_range
		var gun: Node = lp.get_node_or_null("gun")
		if gun != null:
			for mesh in gun.find_children("*", "MeshInstance3D", true, false):
				mesh.visibility_range_end = USA_GUN_RANGE[quality]
	for c in vb.get_children():
		if c is AudioStreamPlayer3D:
			_limit_audio_one(c)


func _retune_sheep() -> void:
	for e in _sheep:
		if is_instance_valid(e.root):
			var vb = e.root.get_node_or_null("VehicleBody3D")
			if vb:
				_tune_sheep(vb)


func _limit_audio_one(c: AudioStreamPlayer3D) -> void:
	if not c.has_meta("perf_dist"):
		c.set_meta("perf_dist", c.max_distance)
	var o: float = c.get_meta("perf_dist")
	var r: float = _cfg.audio_range
	c.max_distance = o if r <= 0.0 else (minf(o, r) if o > 0.0 else r)


func _forget(root: Node) -> void:
	for i in range(_sheep.size() - 1, -1, -1):
		if _sheep[i].root == root:
			_cast_total -= _sheep[i].casts.size()
			_sheep.remove_at(i)
			break
	for i in range(_dying.size() - 1, -1, -1):
		if _dying[i].root == root:
			_dying.remove_at(i)


func _physics_process(delta: float) -> void:
	for i in range(_dying.size() - 1, -1, -1):
		var d = _dying[i]
		d.t -= delta
		if d.t <= 0.0:
			_dying.remove_at(i)
			if is_instance_valid(d.root):
				d.root.queue_free()
	var n := _sheep.size()
	if n == 0:
		return
	var interval := maxi(1, ceili(float(_cast_total) / float(_cfg.budget)))
	var per := ceili(float(n) / interval)
	var i := 0
	while i < per and not _sheep.is_empty():
		_cursor = _cursor % _sheep.size()
		var e = _sheep[_cursor]
		var root = e.root
		if not is_instance_valid(root):
			_cast_total -= e.casts.size()
			_sheep.remove_at(_cursor)
		elif root.isdead:
			_cast_total -= e.casts.size()
			_sheep.remove_at(_cursor)
			_dying.append({"root": root, "t": _cfg.dead_delay})
		else:
			for index in e.casts.size():
				var sensor: ShapeCast3D = e.casts[index]
				sensor.force_shapecast_update()
				# A steering hit makes any lower-priority result irrelevant.
				if index > 0 and sensor.is_colliding():
					break
			_cursor += 1
		i += 1


func _process(delta: float) -> void:
	var sc := get_tree().current_scene
	var id := sc.get_instance_id() if sc else 0
	if id != _scene_id:
		_scene_id = id
		_apply_level()
	if show_fps:
		_fps_t -= delta
		if _fps_t <= 0.0:
			_fps_t = 0.25
			var fps := Engine.get_frames_per_second()
			_fps_label.text = "FPS: %d" % fps
			_fps_label.add_theme_color_override("font_color",
				Color(0.5, 1.0, 0.5) if fps >= 55 else (Color(1.0, 0.9, 0.3) if fps >= 30 else Color(1.0, 0.45, 0.4)))


# ------------------------------------------------------------------ originals
func _capture_originals() -> void:
	var vp := get_tree().root
	for p in ["msaa_3d", "use_taa", "screen_space_aa", "scaling_3d_mode", "scaling_3d_scale",
			"anisotropic_filtering_level", "mesh_lod_threshold", "texture_mipmap_bias", "use_debanding",
			"positional_shadow_atlas_size"]:
		_orig_vp[p] = vp.get(p)
	var ps := ProjectSettings
	_orig_rs = {
		"dir_size": int(ps.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096)),
		"dir_16": bool(ps.get_setting("rendering/lights_and_shadows/directional_shadow/16_bits", true)),
		"dir_filter": int(ps.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", 2)),
		"pos_filter": int(ps.get_setting("rendering/lights_and_shadows/positional_shadow/soft_shadow_filter_quality", 2)),
		"ssao": [int(ps.get_setting("rendering/environment/ssao/quality", 2)), bool(ps.get_setting("rendering/environment/ssao/half_size", true)),
			float(ps.get_setting("rendering/environment/ssao/adaptive_target", 0.5)), int(ps.get_setting("rendering/environment/ssao/blur_passes", 2)),
			float(ps.get_setting("rendering/environment/ssao/fadeout_from", 50.0)), float(ps.get_setting("rendering/environment/ssao/fadeout_to", 300.0))],
		"ssil": [int(ps.get_setting("rendering/environment/ssil/quality", 2)), bool(ps.get_setting("rendering/environment/ssil/half_size", true)),
			float(ps.get_setting("rendering/environment/ssil/adaptive_target", 0.5)), int(ps.get_setting("rendering/environment/ssil/blur_passes", 4)),
			float(ps.get_setting("rendering/environment/ssil/fadeout_from", 50.0)), float(ps.get_setting("rendering/environment/ssil/fadeout_to", 300.0))],
		"ssr": int(ps.get_setting("rendering/environment/screen_space_reflection/roughness_quality", 1)),
		"sdfgi_rays": int(ps.get_setting("rendering/global_illumination/sdfgi/probe_ray_count", 1)),
		"sdfgi_conv": int(ps.get_setting("rendering/global_illumination/sdfgi/frames_to_converge", 2)),
		"sdfgi_light": int(ps.get_setting("rendering/global_illumination/sdfgi/frames_to_update_lights", 2)),
		"gi_half": bool(ps.get_setting("rendering/global_illumination/gi/use_half_resolution", false)),
		"vfog_size": int(ps.get_setting("rendering/environment/volumetric_fog/volume_size", 64)),
		"vfog_depth": int(ps.get_setting("rendering/environment/volumetric_fog/volume_depth", 64)),
		"vfog_filter": bool(ps.get_setting("rendering/environment/volumetric_fog/use_filter", true)),
	}


# ------------------------------------------------------------------ global render settings
func _apply_global() -> void:
	_cfg = PRESETS[quality]
	var vp := get_tree().root
	var o := _orig_vp
	match quality:
		"high":
			_set_vp(vp, Viewport.MSAA_8X, _fplus, Viewport.SCREEN_SPACE_AA_DISABLED, Viewport.SCALING_3D_MODE_BILINEAR,
				HIGH_RENDER_SCALE, Viewport.ANISOTROPY_16X, 0.0, -0.3, true, 8192)
		"low":
			_set_vp(vp, Viewport.MSAA_DISABLED, false, Viewport.SCREEN_SPACE_AA_DISABLED,
				Viewport.SCALING_3D_MODE_FSR if _fplus else Viewport.SCALING_3D_MODE_BILINEAR,
				0.9, Viewport.ANISOTROPY_2X, 2.0, 0.0, o.use_debanding, 2048)
		"potato":
			_set_vp(vp, Viewport.MSAA_DISABLED, false, Viewport.SCREEN_SPACE_AA_DISABLED,
				Viewport.SCALING_3D_MODE_FSR if _fplus else Viewport.SCALING_3D_MODE_BILINEAR,
				0.5, Viewport.ANISOTROPY_DISABLED, 24.0, 1.5, false, 1024)
		_:
			_set_vp(vp, o.msaa_3d, o.use_taa, o.screen_space_aa, o.scaling_3d_mode, o.scaling_3d_scale,
				o.anisotropic_filtering_level, o.mesh_lod_threshold, o.texture_mipmap_bias, o.use_debanding,
				o.positional_shadow_atlas_size)
	if not _fplus:
		return
	var rs := _orig_rs
	match quality:
		"high":
			RenderingServer.directional_shadow_atlas_set_size(8192, true)
			RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_ULTRA)
			RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_ULTRA)
			RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_ULTRA, false, 0.3, 3, 80.0, 400.0)
			RenderingServer.environment_set_ssil_quality(RenderingServer.ENV_SSIL_QUALITY_ULTRA, false, 0.3, 4, 80.0, 400.0)
			RenderingServer.environment_set_ssr_roughness_quality(RenderingServer.ENV_SSR_ROUGHNESS_QUALITY_HIGH)
			RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_128)
			RenderingServer.environment_set_sdfgi_frames_to_converge(RenderingServer.ENV_SDFGI_CONVERGE_IN_30_FRAMES)
			RenderingServer.environment_set_sdfgi_frames_to_update_light(RenderingServer.ENV_SDFGI_UPDATE_LIGHT_IN_1_FRAME)
			RenderingServer.gi_set_use_half_resolution(false)
			RenderingServer.environment_set_volumetric_fog_volume_size(96, 128)
			RenderingServer.environment_set_volumetric_fog_filter_active(true)
		"low":
			RenderingServer.directional_shadow_atlas_set_size(2048, true)
			RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW)
			RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW)
			RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_LOW, true, 0.5, 1, 50.0, 300.0)
			RenderingServer.environment_set_ssr_roughness_quality(RenderingServer.ENV_SSR_ROUGHNESS_QUALITY_LOW)
			RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_4)
			RenderingServer.gi_set_use_half_resolution(true)
		"potato":
			RenderingServer.directional_shadow_atlas_set_size(1024, true)
			RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
			RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
			RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_VERY_LOW, true, 0.9, 0, 30.0, 120.0)
			RenderingServer.environment_set_ssr_roughness_quality(RenderingServer.ENV_SSR_ROUGHNESS_QUALITY_DISABLED)
			RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_4)
			RenderingServer.gi_set_use_half_resolution(true)
			RenderingServer.environment_set_volumetric_fog_volume_size(32, 32)
		_:
			RenderingServer.directional_shadow_atlas_set_size(rs.dir_size, rs.dir_16)
			RenderingServer.directional_soft_shadow_filter_set_quality(rs.dir_filter)
			RenderingServer.positional_soft_shadow_filter_set_quality(rs.pos_filter)
			var a: Array = rs.ssao
			RenderingServer.environment_set_ssao_quality(a[0], a[1], a[2], a[3], a[4], a[5])
			var b: Array = rs.ssil
			RenderingServer.environment_set_ssil_quality(b[0], b[1], b[2], b[3], b[4], b[5])
			RenderingServer.environment_set_ssr_roughness_quality(rs.ssr)
			RenderingServer.environment_set_sdfgi_ray_count(rs.sdfgi_rays)
			RenderingServer.environment_set_sdfgi_frames_to_converge(rs.sdfgi_conv)
			RenderingServer.environment_set_sdfgi_frames_to_update_light(rs.sdfgi_light)
			RenderingServer.gi_set_use_half_resolution(rs.gi_half)
			RenderingServer.environment_set_volumetric_fog_volume_size(rs.vfog_size, rs.vfog_depth)
			RenderingServer.environment_set_volumetric_fog_filter_active(rs.vfog_filter)


func _set_vp(vp: Viewport, msaa: int, taa: bool, ssaa: int, smode: int, scale: float, aniso: int,
		lod: float, mip: float, deband: bool, pos_atlas: int) -> void:
	vp.msaa_3d = msaa
	vp.use_taa = taa
	vp.screen_space_aa = ssaa
	vp.scaling_3d_mode = smode
	vp.scaling_3d_scale = scale
	vp.anisotropic_filtering_level = aniso
	vp.mesh_lod_threshold = lod
	vp.texture_mipmap_bias = mip
	vp.use_debanding = deband
	vp.positional_shadow_atlas_size = pos_atlas


# ------------------------------------------------------------------ per-level settings
func _apply_level() -> void:
	var sc := get_tree().current_scene
	if sc == null:
		return
	var has_env := false
	for we in sc.find_children("*", "WorldEnvironment", true, false):
		var env: Environment = we.environment
		if env == null:
			continue
		has_env = true
		var id := env.get_instance_id()
		if not _orig_env.has(id):
			var d := {}
			for p in ENV_PROPS:
				d[p] = env.get(p)
			_orig_env[id] = d
		_apply_env(env, _orig_env[id], bool(we.get_meta(&"high_sdfgi_enabled", true)))
	_apply_sun(sc, has_env and quality == "high")
	_limit_scenery(sc)
	for a in sc.find_children("*", "AudioStreamPlayer3D", true, false):
		if not _inside_sheep(a):
			_limit_audio_one(a)


func _inside_sheep(n: Node) -> bool:
	var p := n.get_parent()
	while p != null:
		if p is VehicleBody3D:
			return true
		p = p.get_parent()
	return false


func _limit_scenery(sc: Node) -> void:
	var r: float = _cfg.scenery_range
	for s in sc.find_children("*", "Sprite3D", true, false):
		if _inside_sheep(s):
			continue
		if not s.has_meta("perf_vr"):
			s.set_meta("perf_vr", s.visibility_range_end)
		s.visibility_range_end = s.get_meta("perf_vr") if r <= 0.0 else r


func _apply_env(env: Environment, o: Dictionary, high_sdfgi_enabled: bool) -> void:
	# start from the original, then override per preset
	for p in ENV_PROPS:
		env.set(p, o[p])
	match quality:
		"high":
			env.sdfgi_enabled = high_sdfgi_enabled
			if high_sdfgi_enabled:
				env.sdfgi_use_occlusion = true
				env.sdfgi_cascades = 6
				env.sdfgi_min_cell_size = 0.2
				env.sdfgi_bounce_feedback = 0.6
				env.sdfgi_energy = 1.0
				env.sdfgi_read_sky_light = true
			env.ssr_enabled = true
			env.ssr_max_steps = 256
			env.ssr_fade_in = 0.15
			env.ssr_fade_out = 2.0
			env.ssr_depth_tolerance = 0.2
			env.ssao_enabled = true
			env.ssao_radius = 1.5
			env.ssao_intensity = 1.75
			env.ssao_power = 1.4
			env.ssao_detail = 0.5
			env.ssao_horizon = 0.06
			env.ssao_sharpness = 0.94
			env.ssao_light_affect = 0.35
			env.ssil_enabled = true
			env.ssil_radius = 4.0
			env.ssil_intensity = 1.0
			env.ssil_sharpness = 0.95
			env.glow_enabled = true
			env.glow_intensity = 0.35
			env.glow_strength = 0.85
			env.glow_bloom = 0.015
			env.glow_hdr_threshold = 1.25
			env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
			if env.fog_enabled:
				env.fog_mode = Environment.FOG_MODE_DEPTH
				env.fog_density = 0.14
				env.fog_depth_begin = 40.0
				env.fog_depth_end = 180.0
				env.fog_sky_affect = 0.0
			env.volumetric_fog_enabled = true
			env.volumetric_fog_density = 0.0012
			env.volumetric_fog_gi_inject = 0.16
			env.volumetric_fog_emission = Color.BLACK
			env.volumetric_fog_sky_affect = 0.0
			env.volumetric_fog_anisotropy = 0.35
			env.volumetric_fog_length = 78.0
			env.volumetric_fog_temporal_reprojection_enabled = true
			env.tonemap_mode = Environment.TONE_MAPPER_AGX
			env.adjustment_enabled = true
			env.adjustment_contrast = 1.08
			env.adjustment_saturation = 1.06
			env.ambient_light_energy = HIGH_AMBIENT_ENERGY
		"low":
			env.sdfgi_enabled = false
			env.ssil_enabled = false
			env.ssr_enabled = false
			env.volumetric_fog_enabled = false
		"potato":
			env.sdfgi_enabled = false
			env.ssr_enabled = false
			env.ssao_enabled = false
			env.ssil_enabled = false
			env.glow_enabled = false
			env.fog_enabled = false
			env.volumetric_fog_enabled = false
			env.adjustment_enabled = false
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR


# High adds sunlight to levels that don't provide their own directional light.
func _apply_sun(sc: Node, enable: bool) -> void:
	var sun := sc.get_node_or_null("PerfSun") as DirectionalLight3D
	if not enable:
		if sun:
			sun.queue_free()
		return
	if sun != null:
		return
	if not sc.find_children("*", "DirectionalLight3D", true, false).is_empty():
		return                                  # the level has its own sun
	sun = DirectionalLight3D.new()
	sun.name = "PerfSun"
	sun.rotation_degrees = HIGH_SUN_ROTATION
	sun.light_color = Color(1.0, 0.97, 0.90)
	sun.light_energy = HIGH_SUN_ENERGY
	sun.light_angular_distance = 0.5
	sun.light_volumetric_fog_energy = 0.35
	sun.shadow_enabled = true
	sun.shadow_blur = 0.85
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 260.0
	sun.directional_shadow_split_1 = 0.07
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.46
	sun.directional_shadow_blend_splits = true
	sc.add_child(sun)
