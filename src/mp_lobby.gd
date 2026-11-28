extends Control
## Room lobby. The host edits the settings, everybody else sees them live.
## Layout lives in mp_lobby.tscn - nodes are found by unique name (%Name); all optional.

var _syncing := false


func _n(node_name: String) -> Node:
	return get_node_or_null("%" + node_name)


func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if not Net.active:
		get_tree().change_scene_to_file("res://mp_menu.tscn")
		return
	var rc := _n("RoomCode") as Label
	if rc:
		rc.text = Net.room_code

	var mode := _n("Mode") as OptionButton
	if mode:
		for k in Net.MODES:
			mode.add_item(Net.MODES[k])
			mode.set_item_metadata(mode.item_count - 1, k)
		mode.item_selected.connect(func(i): _edit("mode", mode.get_item_metadata(i)))
	var map_sel := _n("MapSel") as OptionButton
	if map_sel:
		map_sel.item_selected.connect(func(i): _edit("map", map_sel.get_item_metadata(i)))
	var teams := _n("Teams") as OptionButton
	if teams:
		for k in Net.TEAMS:
			teams.add_item(Net.TEAMS[k])
			teams.set_item_metadata(teams.item_count - 1, k)
		teams.item_selected.connect(func(i): _edit("teams", teams.get_item_metadata(i)))
	var bots := _n("Bots") as SpinBox
	if bots:
		bots.value_changed.connect(func(v): _edit("bots", int(v)))
	var maxp := _n("MaxPlayers") as SpinBox
	if maxp:
		maxp.min_value = 2
		maxp.max_value = Net.MAX_PLAYERS
		maxp.value_changed.connect(func(v): _edit("max", int(v)))

	var pw := _n("Password") as LineEdit
	var setpw := _n("SetPassword") as BaseButton
	if pw:
		pw.text = Net.host_password()
		pw.text_submitted.connect(func(_t): _set_password())
	if setpw:
		setpw.pressed.connect(_set_password)
	var copy := _n("CopyCode") as BaseButton
	if copy:
		copy.pressed.connect(func():
			DisplayServer.clipboard_set(Net.room_code)
			_status("Room code copied!"))
	var start := _n("Start") as BaseButton
	if start:
		start.pressed.connect(_start)
		start.visible = Net.is_host
	var leave := _n("Leave") as BaseButton
	if leave:
		leave.pressed.connect(func():
			Net.leave()
			get_tree().change_scene_to_file("res://mp_menu.tscn"))

	Net.lobby_changed.connect(_refresh)
	_refresh()


func _edit(key: String, value) -> void:
	if _syncing:
		return
	Net.host_set(key, value)


func _set_password() -> void:
	var pw := _n("Password") as LineEdit
	if pw == null or not Net.is_host:
		return
	Net.host_set_password(pw.text)
	_status("Room locked with this password." if pw.text.strip_edges() != "" else "Room is open (no password).")


func _status(text: String) -> void:
	var l := _n("Status") as Label
	if l:
		l.text = text


func _start() -> void:
	var err := Net.host_start()
	if err != "":
		_status(err)


func _refresh() -> void:
	if not Net.active or Net.settings.is_empty():
		return
	MapLoader.warm(Net.map_scene_path(String(Net.settings.map)), self)
	_syncing = true
	var s := Net.settings
	var host := Net.is_host

	var mode := _n("Mode") as OptionButton
	if mode:
		for i in mode.item_count:
			if mode.get_item_metadata(i) == s.mode:
				mode.select(i)
		mode.disabled = not host
	var map_sel := _n("MapSel") as OptionButton
	if map_sel:
		map_sel.clear()
		for k in Net.map_list(s.mode):
			map_sel.add_item(Net.MAPS[k].name)
			map_sel.set_item_metadata(map_sel.item_count - 1, k)
			if k == s.map:
				map_sel.select(map_sel.item_count - 1)
		map_sel.disabled = not host
	var teams := _n("Teams") as OptionButton
	if teams:
		for i in teams.item_count:
			if teams.get_item_metadata(i) == s.teams:
				teams.select(i)
		teams.disabled = not host
	var bots := _n("Bots") as SpinBox
	if bots:
		bots.min_value = 0
		bots.max_value = Net.bot_cap(s.map)
		bots.value = s.bots
		bots.editable = host and s.teams == "pvb"
	var hint := _n("BotsHint") as Label
	if hint:
		hint.text = "max %d" % Net.bot_cap(s.map) if s.teams == "pvb" else "(no bots in PvP)"
	var maxp := _n("MaxPlayers") as SpinBox
	if maxp:
		maxp.min_value = maxi(2, Net.players.size())
		maxp.value = s.max
		maxp.editable = host

	var list := _n("PlayerList") as ItemList
	if list:
		list.clear()
		var ids := Net.players.keys()
		ids.sort()
		for id in ids:
			var t: String = Net.players[id].name
			if id == 1:
				t += "  (host)"
			if id == multiplayer.get_unique_id():
				t += "  (you)"
			list.add_item(t)
	var pt := _n("PlayersTitle") as Label
	if pt:
		pt.text = "Players %d/%d" % [Net.players.size(), s.max]
	var start := _n("Start") as BaseButton
	if start:
		start.visible = host
	# password controls: host only; everybody sees whether the room is locked
	for n in ["Password", "SetPassword", "PasswordLabel", "PasswordRow"]:
		var c := _n(n) as CanvasItem
		if c:
			c.visible = host
	var tr := _n("Transport") as Label
	if tr:
		tr.text = "Relay" if Net.transport == "relay" else "Direct"
	var ls := _n("LockState") as Label
	if ls:
		ls.text = "LOCKED" if s.get("locked", false) else "OPEN"
	if not host:
		_status("Waiting for the host to start the match...")
	_syncing = false


func _exit_tree() -> void:
	if Net.lobby_changed.is_connected(_refresh):
		Net.lobby_changed.disconnect(_refresh)
