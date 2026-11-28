class_name MPMessage
extends CanvasLayer
## Small reusable popup ("mp_message.tscn"). Use:  MPMessage.open(self, "Title", "Text")

static func open(from: Node, title: String, text: String) -> void:
	var scene := load("res://mp_message.tscn") as PackedScene
	var m := scene.instantiate()
	from.get_tree().root.add_child(m)
	m.show_text(title, text)


func show_text(title: String, text: String) -> void:
	var t := get_node_or_null("%Title") as Label
	if t:
		t.text = title
	var x := get_node_or_null("%Text") as Label
	if x:
		x.text = text
	var ok := get_node_or_null("%Ok") as Button
	if ok:
		ok.pressed.connect(queue_free)
		ok.grab_focus()
