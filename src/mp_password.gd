class_name MPPassword
extends CanvasLayer
## Password popup ("mp_password.tscn") shown when joining a locked room.
## MPPassword.open(parent, "ROOM12", on_submit, on_cancel)  ->  returns the popup

signal submitted(password: String)
signal cancelled

static func open(from: Node, room_code: String) -> MPPassword:
	var p := (load("res://mp_password.tscn") as PackedScene).instantiate() as MPPassword
	from.get_tree().root.add_child(p)
	var t := p.get_node_or_null("%Text") as Label
	if t:
		t.text = "Room %s is locked.\nEnter the password to join." % room_code
	return p


func _ready() -> void:
	var ok := get_node_or_null("%Ok") as BaseButton
	if ok:
		ok.pressed.connect(_submit)
	var cancel := get_node_or_null("%Cancel") as BaseButton
	if cancel:
		cancel.pressed.connect(func():
			cancelled.emit()
			queue_free())
	var pw := get_node_or_null("%Password") as LineEdit
	if pw:
		pw.text_submitted.connect(func(_t): _submit())
		pw.grab_focus()


func _submit() -> void:
	var pw := get_node_or_null("%Password") as LineEdit
	submitted.emit(pw.text if pw else "")


# Called when the host says the password was wrong
func show_error(text: String) -> void:
	var e := get_node_or_null("%Error") as Label
	if e:
		e.text = text
	var pw := get_node_or_null("%Password") as LineEdit
	if pw:
		pw.text = ""
		pw.grab_focus()
