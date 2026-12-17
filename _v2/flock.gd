extends RefCounted

# Rebuild a sparse grid once per steering cycle. Only one cohort thinks each tick.
const TILE := 22.0
const Racer = preload("res://racer.gd")
var cells := {}
var phase := 0

func update(racers: Array, humans: int, stride: int, center: Vector3, stampede: bool):
	if phase == 0:
		cells.clear()
		for r: Racer in racers:
			if not r.alive:
				continue
			var p := r.body.global_position
			r.cell = Vector2i(floori(p.x / TILE), floori(p.z / TILE))
			if not cells.has(r.cell):
				cells[r.cell] = []
			cells[r.cell].append(r)
	for i in range(humans + phase, racers.size(), stride):
		var r: Racer = racers[i]
		if r.alive and not r.body.freeze:
			_steer(r, center, stampede)
	phase = (phase + 1) % stride

func _steer(r: Racer, center: Vector3, stampede: bool):
	var body := r.body
	var forward := body.global_basis.z
	var best := TILE * TILE
	var aim := Vector3.ZERO
	var home := center - body.global_position
	home.y = 0
	if stampede:
		aim = -home.normalized()
	elif home.length_squared() > 22500:
		aim = home.normalized()
	else:
		for x in range(-1, 2):
			for z in range(-1, 2):
				for other: Racer in cells.get(r.cell + Vector2i(x,z), []):
					if other == r or not other.alive:
						continue
					var offset := other.body.global_position - body.global_position
					var distance := offset.length_squared()
					if distance < best and forward.dot(offset) > 0:
						best = distance
						aim = offset.normalized()
	var turn := body.global_basis.x.dot(aim)
	body.steering = clampf(turn * 0.75, -0.46, 0.46)
	body.engine_force = 300 if stampede else (195 if best < 400 and absf(turn) < 0.28 else 100)
