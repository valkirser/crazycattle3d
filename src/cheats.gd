extends Node
## Crazy Cattle 3D - cheat menu (autoload "Cheats")
## Press INSERT while inside a level to open / close it.

const MENU_SCENE := "res://cheat_menu.tscn"   # <- your layout scene
const LEVEL_ONLY := true        # menu only works when a level (player + sheep) is loaded
const JUMP_SPEED := 9.0         # jump strength (m/s)
const SUICIDE_FORCE := 300.0    # engine force for "Cattle Suicide" sheep
const BASE_SPEED := 100.0       # the game's own doamovespeed

# Tooltips are created here (node name in your scene -> tooltip text)
const TOOLTIPS := {
	"GodMode": "be immortal.",
	"Jump": "enable jumping using space.",
	"NoGravity": "turns off gravity.",
	"Speed": "cattle goes brrrr.",
	"SpeedSlider": "speed value.",
	"SpeedSpin": "exact speed value.",
	"Esp": "rainbow wow.",
	"FreezeSheep": "freeze all cattle.",
	"CattleSuicide": "all cattle commit suicide. ;c",
	"Boom": "boom!",
	"TimeSlider": "game speed.",
	"TimeReset": "reset game speed.",
}

# ---- state -------------------------------------------------------------
var god_on := false
var jump_on := false
var speed_on := false
var speed_mult := 3.0
var esp_on := false
var nograv_on := false
var freeze_on := false
var time_scale := 1.0
var suicide_on := false         # reset every round

var _scene: Node = null
var _player = null
var _wheels: Array = []
var _sheep: Array = []          # [{root, vb, num}]
var _god_prev := false
var _jump_cd := 0.0
var _rainbow_t := 0.0

# ---- ui (nodes come from MENU_SCENE; every one is optional) -------------
var _layer: CanvasLayer
var _menu: Node
var _esp: Control
var _dragging := false
var _suicide_text := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = 1000   # run AFTER the game's own scripts so our overrides win
	_layer = CanvasLayer.new()
	_layer.layer = 100
	add_child(_layer)
	_esp = Control.new()
	_esp.set_anchors_preset(Control.PRESET_FULL_RECT)
	_esp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_esp.draw.connect(_on_esp_draw)
	_layer.add_child(_esp)
	_bind_ui()


# =========================================================================
#  Level tracking
# =========================================================================
func _refresh_level() -> void:
	var sc := get_tree().current_scene
	if sc == _scene:
		return
	_scene = sc
	_player = null
	_wheels.clear()
	_sheep.clear()
	suicide_on = false
	_god_prev = false
	_update_suicide_button()
	if sc == null:
		return
	for c in sc.get_children():
		var vb = c.get_node_or_null("VehicleBody3D")
		if vb == null:
			continue
		if vb.get("iswinstate") != null:
			_player = vb
			for w in vb.get_children():
				if w is VehicleWheel3D:
					_wheels.append(w)
		elif c.get("isdead") != null and vb.has_node("detect_ahead"):
			var lbl = vb.get_node_or_null("sheep/Label3D")
			_sheep.append({"root": c, "vb": vb, "num": lbl.localnum if lbl else _sheep.size()})
	if _player == null:
		_sheep.clear()


# Cheats only exist when the "Cheats" option is ON (Settings, saved in the save file).
# They are never available inside a multiplayer session.
func cheats_allowed() -> bool:
	return Global.cheats_enabled and not Net.active


func in_level() -> bool:
	return _player != null and is_instance_valid(_player)


func _alive_sheep() -> Array:
	var out := []
	for s in _sheep:
		if is_instance_valid(s.root) and is_instance_valid(s.vb) and not s.root.isdead:
			out.append(s)
	return out


# =========================================================================
#  Input
# =========================================================================
func _input(event: InputEvent) -> void:
	if not cheats_allowed():
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_INSERT:
		if _menu and (in_level() or not LEVEL_ONLY):
			_menu.visible = not _menu.visible
			get_viewport().gui_release_focus()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and _menu and _menu.visible:
		var f := get_viewport().gui_get_focus_owner()
		if f and not f.get_global_rect().has_point(event.position):
			f.release_focus()


func _process(delta: float) -> void:
	if not cheats_allowed():
		if _menu and _menu.visible:
			_menu.visible = false
		if _esp:
			_esp.visible = false
		if Engine.time_scale != 1.0 and not Net.active:
			Engine.time_scale = 1.0
		return
	_refresh_level()
	if not in_level():
		if _menu and _menu.visible:
			_menu.visible = false
		if Engine.time_scale != 1.0:
			Engine.time_scale = 1.0
		_esp.visible = false
		return
	Engine.time_scale = time_scale
	_rainbow_t += delta
	_esp.visible = esp_on
	if esp_on:
		_esp.queue_redraw()
	if _menu and _menu.visible:
		var info := _ui("Info") as Label
		if info:
			var alive := _alive_sheep().size()
			var me: String = "dead" if _player.isdead else ("WON" if _player.iswinstate else "alive")
			info.text = "Sheep alive: %d     You: %s" % [alive, me]


# =========================================================================
#  Cheat logic (runs every physics frame, after the game's scripts)
# =========================================================================
func _physics_process(delta: float) -> void:
	if not cheats_allowed() or not in_level() or get_tree().paused:
		return
	_apply_player(delta)
	_apply_sheep()


func _grounded() -> bool:
	for w in _wheels:
		if is_instance_valid(w) and w.is_in_contact():
			return true
	return false


func _apply_player(delta: float) -> void:
	var p = _player
	if p.isdead:
		return
	var speed_factor: float = speed_mult if speed_on else 1.0

	# --- God mode: kill-detector off + locked upright
	var det = p.get_node_or_null("detect_dead")
	if det:
		det.enabled = not god_on
	p.axis_lock_angular_x = god_on
	p.axis_lock_angular_z = god_on
	if god_on and not _god_prev:
		_upright(p)
	_god_prev = god_on
	if god_on and p.global_position.y < -15.0:      # fell out of the world -> rescue
		_teleport(p, Vector3(0, 3, 0))

	# --- Speed
	if not p.iswinstate:
		p.doamovespeed = BASE_SPEED * speed_factor

	# --- Gravity (sheep are handled in _apply_sheep)
	p.gravity_scale = 0.0 if nograv_on else 1.0

	# --- Jump
	if jump_on:
		_jump_cd -= delta
		if Input.is_action_just_pressed("horn") and _grounded() and _jump_cd <= 0.0:
			p.apply_central_impulse(Vector3.UP * p.mass * JUMP_SPEED)
			_jump_cd = 0.3


func _upright(p) -> void:
	var b: Basis = p.global_transform.basis
	var fwd := Vector3(b.z.x, 0, b.z.z)
	if fwd.length() < 0.1:
		fwd = Vector3(b.y.x, 0, b.y.z)
	if fwd.length() < 0.1:
		fwd = Vector3.BACK
	fwd = fwd.normalized()
	var xf: Transform3D = p.global_transform
	var tilted: bool = b.y.dot(Vector3.UP) < 0.8
	xf.basis = Basis.looking_at(-fwd, Vector3.UP)
	if tilted:
		xf.origin.y += 0.6
	_set_xform(p, xf)
	p.angular_velocity = Vector3.ZERO


func _teleport(p, pos: Vector3) -> void:
	var xf: Transform3D = p.global_transform
	xf.origin = pos
	_set_xform(p, xf)
	p.linear_velocity = Vector3.ZERO
	p.angular_velocity = Vector3.ZERO


func _set_xform(p, xf: Transform3D) -> void:
	PhysicsServer3D.body_set_state(p.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
	p.global_transform = xf


func _apply_sheep() -> void:
	var g := 0.0 if nograv_on else 1.0
	for s in _sheep:
		var vb = s.vb
		if not is_instance_valid(vb) or not is_instance_valid(s.root):
			continue
		vb.gravity_scale = g
		if s.root.isdead:
			vb.engine_force = 0.0
			_set_frozen(vb, false)
		elif suicide_on:
			_set_frozen(vb, false)
			vb.steering = 0.0
			vb.engine_force = SUICIDE_FORCE
			vb.brake = 0.0
		elif freeze_on:
			_set_frozen(vb, true)
		else:
			_set_frozen(vb, false)


# Freezing the physics body itself (instead of braking) means the sheep can't
# tip over; they simply stay exactly where they are until released.
func _set_frozen(vb, on: bool) -> void:
	if vb.freeze == on:
		return
	if on:
		vb.linear_velocity = Vector3.ZERO
		vb.angular_velocity = Vector3.ZERO
		vb.engine_force = 0.0
		vb.steering = 0.0
		vb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	vb.freeze = on


# =========================================================================
#  Buttons
# =========================================================================
func _do_suicide() -> void:
	if not in_level() or suicide_on:
		return
	suicide_on = true
	_update_suicide_button()
	_say("Cattle suicide active for this round")


func _update_suicide_button() -> void:
	var b := _ui("CattleSuicide") as Button
	if b == null:
		return


func _do_boom() -> void:
	if not in_level() or _player.isdead or _player.iswinstate:
		_say("Boom unavailable right now")
		return
	var cam := get_viewport().get_camera_3d()
	var alive := _alive_sheep()
	alive.sort_custom(func(a, b):
		if cam == null:
			return false
		return a.vb.global_position.distance_to(cam.global_position) < b.vb.global_position.distance_to(cam.global_position))
	var n := 0
	for s in alive:
		var root = s.root
		var vb = s.vb
		root.isdead = true
		Global.global_sheep -= 1
		if n < 8:                                 # only the nearest 8 make noise
			var snd = vb.get_node_or_null("Explode")
			if snd:
				snd.play()
		var fx = vb.get_node_or_null("explosion")
		if fx:
			fx.play()
		var wool = vb.get_node_or_null("sheep")
		if wool:
			wool.queue_free()
		var col = vb.get_node_or_null("CollisionShape3D")
		if col:
			col.queue_free()
		var t = root.get_node_or_null("Timer")
		if t:
			t.one_shot = true
		n += 1
	Global.eliminated = "[pulse]BOOM! Every cattle has been eliminated."
	Global.global_sheep = 0
	if not _player.won:
		_player.won = true
		_player.win()
	_say("BOOM! %d cattle exploded" % n)


func _say(t: String) -> void:
	var l := _ui("Status") as Label
	if l:
		l.text = t


# =========================================================================
#  ESP + tracers
# =========================================================================
func _on_esp_draw() -> void:
	if not esp_on or not in_level():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var size := _esp.size
	var center := size * 0.5
	var origin := Vector2(center.x, size.y)
	var rect := Rect2(Vector2(14, 14), size - Vector2(28, 28))
	var font := ThemeDB.fallback_font
	for s in _alive_sheep():
		var vb = s.vb
		var col := Color.from_hsv(fposmod(_rainbow_t * 0.4 + float(s.num) * 0.045, 1.0), 0.85, 1.0)
		var xf: Transform3D = vb.global_transform
		var pos: Vector3 = xf * Vector3(0, -0.1, -0.1)
		var behind := cam.is_position_behind(pos)
		var sp := cam.unproject_position(pos)
		var box_ok := not behind
		var top := sp
		var rc := Rect2()
		if not behind:
			var mn := Vector2(INF, INF)
			var mx := Vector2(-INF, -INF)
			for i in 8:
				var corner := Vector3(0.65 if i & 1 else -0.65, 0.55 if i & 2 else -0.55, 1.05 if i & 4 else -1.05)
				var wp: Vector3 = xf * (corner + Vector3(0, -0.16, -0.11))
				if cam.is_position_behind(wp):
					box_ok = false
					break
				var q := cam.unproject_position(wp)
				mn = mn.min(q)
				mx = mx.max(q)
			if box_ok:
				rc = Rect2(mn, mx - mn)
				top = Vector2((mn.x + mx.x) * 0.5, mn.y)
		if behind:
			sp = center - (sp - center)
		if not rect.has_point(sp):
			sp = _clamp_to_rect(center, sp - center, rect)
			box_ok = false
		_esp.draw_line(origin, sp, col, 1.5, true)
		_esp.draw_circle(sp, 3.0, col)
		if box_ok:
			_esp.draw_rect(rc, col, false, 1.5)
		var label_pos: Vector2 = top + Vector2(0, -4) if box_ok else sp + Vector2(0, -8)
		var dist := cam.global_position.distance_to(pos)
		var txt := "#%d" % s.num
		_esp.draw_string_outline(font, label_pos + Vector2(-30, 0), txt, HORIZONTAL_ALIGNMENT_CENTER, 60, 16, 4, Color.BLACK)
		_esp.draw_string(font, label_pos + Vector2(-30, 0), txt, HORIZONTAL_ALIGNMENT_CENTER, 60, 16, col)
		var dt := "%dm" % int(dist)
		_esp.draw_string_outline(font, label_pos + Vector2(-30, 11), dt, HORIZONTAL_ALIGNMENT_CENTER, 60, 10, 3, Color.BLACK)
		_esp.draw_string(font, label_pos + Vector2(-30, 11), dt, HORIZONTAL_ALIGNMENT_CENTER, 60, 10, col)


func _clamp_to_rect(center: Vector2, dir: Vector2, rect: Rect2) -> Vector2:
	if dir.length() < 0.001:
		return center
	dir = dir.normalized()
	var hx := rect.size.x * 0.5
	var hy := rect.size.y * 0.5
	var t := INF
	if absf(dir.x) > 0.0001:
		t = minf(t, hx / absf(dir.x))
	if absf(dir.y) > 0.0001:
		t = minf(t, hy / absf(dir.y))
	return rect.get_center() + dir * t


# =========================================================================
#  UI binding - the layout lives in MENU_SCENE, nodes are found by unique name
# =========================================================================
func _ui(n: String) -> Node:
	if _menu == null:
		return null
	return _menu.get_node_or_null("%" + n)


func _bind_ui() -> void:
	if not ResourceLoader.exists(MENU_SCENE):
		push_warning("Cheats: %s not found" % MENU_SCENE)
		return
	_menu = (load(MENU_SCENE) as PackedScene).instantiate()
	_layer.add_child(_menu)
	_menu.visible = false

	# tooltips
	for n in TOOLTIPS:
		var c = _ui(n)
		if c is Control:
			c.tooltip_text = TOOLTIPS[n]

	# toggles (Buttons): focus off so Space never "clicks" them
	var toggles := {
		"GodMode": func(on): god_on = on,
		"Jump": func(on): jump_on = on,
		"NoGravity": func(on): nograv_on = on,
		"Speed": func(on): speed_on = on,
		"Esp": func(on): esp_on = on,
		"FreezeSheep": func(on): freeze_on = on,
	}
	for n in toggles:
		var b := _ui(n) as Button
		if b:
			b.toggle_mode = true
			b.focus_mode = Control.FOCUS_NONE
			b.toggled.connect(toggles[n])

	var bs := _ui("CattleSuicide") as Button
	if bs:
		bs.focus_mode = Control.FOCUS_NONE
		bs.pressed.connect(_do_suicide)
	var bb := _ui("Boom") as Button
	if bb:
		bb.focus_mode = Control.FOCUS_NONE
		bb.pressed.connect(_do_boom)
	_update_suicide_button()

	# speed slider + typed box (kept in sync)
	var ss := _ui("SpeedSlider") as HSlider
	var sp := _ui("SpeedSpin") as SpinBox
	if ss:
		ss.focus_mode = Control.FOCUS_NONE
		ss.value = speed_mult
		ss.value_changed.connect(func(v):
			speed_mult = v
			if sp:
				sp.set_value_no_signal(v))
	if sp:
		sp.value = speed_mult
		sp.value_changed.connect(func(v):
			speed_mult = v
			if ss:
				ss.set_value_no_signal(minf(v, ss.max_value)))
		sp.get_line_edit().text_submitted.connect(func(_t): sp.get_line_edit().release_focus())
	if ss:
		speed_mult = ss.value
		if sp:
			sp.set_value_no_signal(speed_mult)

	# slow-mo
	var ts := _ui("TimeSlider") as HSlider
	var tl := _ui("TimeLabel") as Label
	if ts:
		ts.focus_mode = Control.FOCUS_NONE
		time_scale = ts.value
		ts.value_changed.connect(func(v):
			time_scale = v
			if tl:
				tl.text = "%.2fx" % v)
		if tl:
			tl.text = "%.2fx" % ts.value
	var tr := _ui("TimeReset") as Button
	if tr:
		tr.focus_mode = Control.FOCUS_NONE
		tr.pressed.connect(func():
			if ts:
				ts.value = 1.0)

	# drag the window by its title bar
	var tb := _ui("TitleBar") as Control
	if tb:
		tb.mouse_filter = Control.MOUSE_FILTER_STOP
		tb.gui_input.connect(_on_title_input)


func _on_title_input(event: InputEvent) -> void:
	var panel := _ui("Panel") as Control
	if panel == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
	elif event is InputEventMouseMotion and _dragging:
		var vs := get_viewport().get_visible_rect().size
		panel.position = (panel.position + event.relative).clamp(Vector2.ZERO, vs - panel.size)


func _exit_tree() -> void:
	Engine.time_scale = 1.0
