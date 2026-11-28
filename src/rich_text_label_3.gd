extends RichTextLabel

var _last_count := -1


func _physics_process(_delta: float) -> void:
	if Global.global_sheep != _last_count:
		_last_count = Global.global_sheep
		text = "[pulse freq=1.0 color=#ffffff40 ease=-2.0]%d remain." % _last_count
