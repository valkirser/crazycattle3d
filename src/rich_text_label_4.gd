extends RichTextLabel


func _physics_process(_delta: float) -> void:
	if text != Global.eliminated:
		text = Global.eliminated
