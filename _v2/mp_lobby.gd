extends Control

const NAMES = ["Ireland","Egypt","Sweden","Chicago"]

func _ready():
	%RoomCode.text = Room.code
	%CopyCode.pressed.connect(func(): DisplayServer.clipboard_set(Room.code))
	%Leave.pressed.connect(func(): Room.leave(); Profile.go("mp_menu"))
	%Start.pressed.connect(Room.start)
	%Start.visible = Room.host
	%Password.visible = Room.host
	%SetPassword.visible = Room.host
	%Password.text = Room.password
	%SetPassword.pressed.connect(func():
		Room.password = %Password.text
		Room.sync())
	for text in ["Standard","Battle Royale"]:
		%Mode.add_item(text)
	for text in ["Player vs Player","Players vs Bots"]:
		%Teams.add_item(text)
	for button in [%Teams,%Mode,%MapSel]:
		button.disabled = not Room.host
	%Mode.item_selected.connect(func(i): _map(3 if i else 0))
	%MapSel.item_selected.connect(func(i): _map(%MapSel.get_item_id(i)))
	%Teams.item_selected.connect(func(i): Room.coop = i == 1; Room.sync())
	%Bots.min_value = 1
	%Bots.value_changed.connect(func(value): Room.bots = int(value); Room.sync())
	%MaxPlayers.editable = Room.host
	%MaxPlayers.value_changed.connect(func(value): Room.capacity = int(value); Room.sync())
	Room.changed.connect(_refresh)
	_refresh()

func _map(index):
	Room.stage = index
	Room.sync()

func _refresh():
	%LockState.text = "Locked" if Room.locked else "Open"
	%Mode.select(int(Room.stage == 3))
	%Teams.select(int(Room.coop))
	%MapSel.clear()
	for i in 4:
		if (Room.stage == 3) == (i == 3):
			%MapSel.add_item(NAMES[i],i)
	%MapSel.select(%MapSel.get_item_index(Room.stage))
	%MaxPlayers.min_value = maxi(2,Room.players.size())
	%MaxPlayers.set_value_no_signal(Room.capacity)
	%Bots.editable = Room.host and Room.coop
	var limit: int = mini(Room.LIMITS[Room.stage], [54,136,249,100][Room.stage] - Room.players.size() + 1)
	Room.bots = mini(Room.bots,limit)
	%Bots.max_value = limit
	%Bots.set_value_no_signal(Room.bots)
	%BotsHint.text = "/ %d" % limit if Room.coop else "Off"
	%PlayerList.clear()
	for id in Room.players:
		var suffix := " (host)" if id == 1 else ""
		%PlayerList.add_item(str(Room.players[id]) + suffix)
	%Start.disabled = not Room.coop and Room.players.size() < 2
	%Status.text = "Waiting for another player..." if %Start.disabled else "Ready"
