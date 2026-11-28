extends Node2D

const CAMPAIGN_MAPS := ["res://environment2.tscn", "res://egypt.tscn", "res://sweden.tscn"]


func updateUnlocks():
	if Global.unlockedlevels >= 1:
		$Worldmap / ire.disabled = false
		if Global.unlockedlevels >= 2:
			$Worldmap / egy.disabled = false
			if Global.unlockedlevels >= 3:
				$Worldmap / swe.disabled = false

func updateUIticks():
	if Global.beatenlevels >= 1:
		$Worldmap / Yes.show()
		if Global.beatenlevels >= 2:
			$Worldmap / Yes2.show()
			if Global.beatenlevels >= 3:
					$Worldmap / Yes3.show()

func _on_swe_pressed() -> void :
	$Worldmap / Uirelease.play()
	MapLoader.open(CAMPAIGN_MAPS[2])

func _on_ire_pressed() -> void :
	$Worldmap / Uirelease.play()
	MapLoader.open(CAMPAIGN_MAPS[0])


func _on_egy_pressed() -> void :
	$Worldmap / Uirelease.play()
	MapLoader.open(CAMPAIGN_MAPS[1])

func _on_return_pressed() -> void :
	$Worldmap / Uirelease.play()
	get_tree().change_scene_to_file("res://modeselect.tscn")

func _ready():
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	updateUnlocks()
	updateUIticks()
	if Global.unlockedlevels > 0:
		var next_map := clampi(Global.beatenlevels, 0, mini(Global.unlockedlevels, CAMPAIGN_MAPS.size()) - 1)
		MapLoader.warm(CAMPAIGN_MAPS[next_map], self)

func _on_return_2_pressed() -> void :
	$Worldmap / Uirelease.play()
	get_tree().change_scene_to_file("res://trophyroom.tscn")


func _on_swe_button_down() -> void :
	$Worldmap / Uipress.play()


func _on_ire_button_down() -> void :
	$Worldmap / Uipress.play()


func _on_egy_button_down() -> void :
	$Worldmap / Uipress.play()


func _on_return_button_down() -> void :
	$Worldmap / Uipress.play()


func _on_return_2_button_down() -> void :
	$Worldmap / Uipress.play()



func _on_swe_mouse_entered() -> void :
	if $Worldmap / swe.disabled == false:
		$Worldmap / Uihover.play()
		MapLoader.warm(CAMPAIGN_MAPS[2], self)


func _on_ire_mouse_entered() -> void :
	if $Worldmap / ire.disabled == false:
		$Worldmap / Uihover.play()
		MapLoader.warm(CAMPAIGN_MAPS[0], self)


func _on_egy_mouse_entered() -> void :
	if $Worldmap / egy.disabled == false:
		$Worldmap / Uihover.play()
		MapLoader.warm(CAMPAIGN_MAPS[1], self)


func _on_return_mouse_entered() -> void :
	$Worldmap / Uihover.play()

func _on_return_2_mouse_entered() -> void :
	$Worldmap / Uihover.play()
