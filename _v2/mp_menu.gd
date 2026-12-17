extends Control

func _ready():
	%NameEdit.text = Profile.nickname
	%Status.text = Room.message
	Room.message = ""
	Room.notice.connect(_status)
	Room.password_needed.connect(_prompt)
	%CreateRoom.pressed.connect(func(): Room.open(%NameEdit.text,%CreatePassword.text))
	%JoinRoom.pressed.connect(_join)
	%JoinCode.text_submitted.connect(func(_value): _join())
	%Back.pressed.connect(func(): Room.leave(); Profile.go("menu"))

func _join():
	var code: String = %JoinCode.text.to_upper().strip_edges()
	if code.length() != 6 or not code.is_valid_ascii_identifier() or not code.begins_with("R"):
		_status("Enter a six-character relay code beginning with R.")
		return
	Room.open(%NameEdit.text,"",code)

func _status(text):
	%Status.text = text

func _prompt():
	var prompt := preload("res://mp_password.tscn").instantiate()
	add_child(prompt)
	var edit := prompt.get_node("%Password") as LineEdit
	var confirm := func():
		Room.answer(edit.text)
		prompt.queue_free()
	prompt.get_node("%Ok").pressed.connect(confirm)
	edit.text_submitted.connect(func(_value): confirm.call())
	prompt.get_node("%Cancel").pressed.connect(func():
		Room.leave()
		prompt.queue_free()
		_status(""))
	edit.grab_focus()
