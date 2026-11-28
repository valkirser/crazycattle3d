extends Control
## Multiplayer menu: create a room or join one with a code.
## Layout lives in mp_menu.tscn - nodes are found by their unique name (%Name),
## so you can move / restyle them freely. Every node is optional.

var _busy := false
var _pw_popup: MPPassword = null


func _n(node_name: String) -> Node:
	return get_node_or_null("%" + node_name)


func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if Net.active:
		Net.leave()
	var name_edit := _n("NameEdit") as LineEdit
	if name_edit:
		name_edit.text = Global.playername
	var code := _n("JoinCode") as LineEdit
	if code:
		code.text_changed.connect(func(t: String):
			var up := t.to_upper()
			if up != t:
				var c := code.caret_column
				code.text = up
				code.caret_column = c)
		code.text_submitted.connect(func(_t): _join())
	_setup_connection_mode()
	_setup_diag_button()
	_connect("CreateRoom", _create)
	_connect("JoinRoom", _join)
	_connect("Back", func(): get_tree().change_scene_to_file("res://menu.tscn"))
	# connect ONCE here and disconnect in _exit_tree (no per-click one-shot lambdas that can go stale)
	Net.room_created.connect(_on_room_created)
	Net.room_failed.connect(_on_room_failed)
	Net.join_ok.connect(_on_join_ok)
	Net.join_failed.connect(_on_join_failed)
	Net.password_required.connect(_on_password_required)
	if Net.pending_message != "":
		MPMessage.open(self, "Disconnected", Net.pending_message)
		Net.pending_message = ""


func _connect(node_name: String, cb: Callable) -> void:
	var b := _n(node_name) as BaseButton
	if b:
		b.pressed.connect(cb)


func _player_name() -> String:
	var ne := _n("NameEdit") as LineEdit
	var nm := Net.clean_name(ne.text if ne else Global.playername)
	Global.playername = nm
	return nm


func _set_busy(on: bool, text: String = "") -> void:
	_busy = on
	for n in ["CreateRoom", "JoinRoom", "Back"]:
		var b := _n(n) as BaseButton
		if b:
			b.disabled = on and n != "Back"
	_status(text)


func _status(text: String) -> void:
	var l := _n("Status") as Label
	if l:
		l.text = text


func _create() -> void:
	if _busy:
		return
	_set_busy(true, "Creating room...")
	var cp := _n("CreatePassword") as LineEdit
	var cm := _n("ConnectionMode") as OptionButton
	var mode := "auto"
	if cm and cm.item_count > 0:
		mode = String(cm.get_item_metadata(cm.selected))
	Net.create_room(_player_name(), cp.text if cp else "", mode)


func _join() -> void:
	if _busy:
		return
	var code := _n("JoinCode") as LineEdit
	var c := code.text.strip_edges().to_upper() if code else ""
	if c.length() != 6:
		_status("Enter the 6-character room code.")
		return
	_set_busy(true, "Joining room %s..." % c)
	Net.join_room(c, _player_name())


# ---- locked rooms: ask for the password in a popup (mp_password.tscn)
func _on_password_required(bad: bool) -> void:
	if _pw_popup == null or not is_instance_valid(_pw_popup):
		_pw_popup = MPPassword.open(self, Net.room_code)
		_pw_popup.submitted.connect(func(pw: String):
			if pw == "":
				_pw_popup.show_error("Please enter the password.")
				return
			_status("Checking password...")
			Net.submit_password(pw))
		_pw_popup.cancelled.connect(func():
			Net.leave()
			_set_busy(false, "Join cancelled."))
	elif bad:
		pass
	if bad and is_instance_valid(_pw_popup):
		_pw_popup.show_error("Wrong password, try again.")


func _close_popup() -> void:
	if _pw_popup != null and is_instance_valid(_pw_popup):
		_pw_popup.queue_free()
	_pw_popup = null


func _on_room_created(_code: String) -> void:
	if is_inside_tree():
		get_tree().change_scene_to_file("res://mp_lobby.tscn")


func _on_room_failed(msg: String) -> void:
	if is_inside_tree():
		_set_busy(false, msg)


func _on_join_ok() -> void:
	_close_popup()
	if is_inside_tree():
		get_tree().change_scene_to_file("res://mp_lobby.tscn")


func _on_join_failed(msg: String) -> void:
	_close_popup()
	if is_inside_tree():
		_set_busy(false, msg)


func _exit_tree() -> void:
	_close_popup()
	for pair in [[Net.room_created, _on_room_created], [Net.room_failed, _on_room_failed],
			[Net.join_ok, _on_join_ok], [Net.join_failed, _on_join_failed],
			[Net.password_required, _on_password_required]]:
		if pair[0].is_connected(pair[1]):
			pair[0].disconnect(pair[1])


# ---- connection mode (optional node %ConnectionMode: OptionButton, auto-filled)
func _setup_connection_mode() -> void:
	var cm := _n("ConnectionMode") as OptionButton
	if cm == null or cm.item_count > 0:
		return
	cm.add_item("Auto (recommended)")
	cm.set_item_metadata(0, "auto")
	cm.add_item("Direct (WebRTC)")
	cm.set_item_metadata(1, "p2p")
	cm.add_item("Relay (school networks)")
	cm.set_item_metadata(2, "relay")
	cm.tooltip_text = "Auto: direct if possible, relay when the network blocks it.\nRelay: always through the relay server (needs RELAY_URL)."


# ---- network test (optional node %Diagnose: Button; created automatically when missing)
func _setup_diag_button() -> void:
	var b := _n("Diagnose") as BaseButton
	if b == null:
		var nb := Button.new()
		nb.name = "Diagnose"
		nb.text = "Network test"
		nb.focus_mode = Control.FOCUS_NONE
		nb.position = Vector2(8, 8)
		add_child(nb)
		b = nb
	b.pressed.connect(_run_diag)


func _run_diag() -> void:
	if _busy:
		return
	_set_busy(true, "Testing the network... (up to ~20 s)")
	var text: String = await Net.run_diagnostics()
	_set_busy(false, "")
	MPMessage.open(self, "Network test", text)
