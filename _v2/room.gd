extends Node

signal changed
signal password_needed
signal notice(text: String)

const DEFAULT_SERVER = "wss://crazycattle-relay.valkirser.workers.dev"
const LIMITS = [54,100,100,100]
var socket: WebSocketPeer
var host := false
var me := 1
var active := false
var running := false
var code := ""
var nickname := ""
var password := ""
var locked := false
var players := {}
var order := []
var stage := 0
var coop := false
var bots := 20
var capacity := 8
var axes := {}
var calls := {}
var loaded := {}
var pending := {}
var challenge := ""
var arena
var delay := 0.0
var deadline := 0.0
var message := ""
var joined := false
var ending := false

func _ready():
	set_process(false)

func bot_count() -> int:
	return bots if coop else 0

func open(label: String, key: String, room_code := ""):
	if Profile.cheats:
		return
	leave()
	host = room_code.is_empty()
	me = 1 if host else randi_range(2, 2000000000)
	nickname = label.strip_edges().left(20)
	if not nickname:
		nickname = "Sheep"
	password = key
	code = room_code.to_upper()
	if host:
		code = "R" + Crypto.new().generate_random_bytes(3).hex_encode().left(5).to_upper()
	var server := DEFAULT_SERVER
	if FileAccess.file_exists("user://relay_url.txt"):
		server = FileAccess.get_file_as_string("user://relay_url.txt").strip_edges().trim_suffix("/")
	server = server.replace("https://","wss://").replace("http://","ws://")
	socket = WebSocketPeer.new()
	socket.inbound_buffer_size = 1048576
	socket.outbound_buffer_size = 524288
	var role := "host" if host else "client&cid=%d" % me
	if socket.connect_to_url(server + "/r/" + code + "?role=" + role) != OK:
		_fail("Unable to open room")
		return
	deadline = 14
	set_process(true)
	notice.emit("Connecting...")

func leave():
	if socket:
		socket.close()
	socket = null
	set_process(false)
	active = false
	joined = false
	host = false
	running = false
	ending = false
	arena = null
	me = 1
	password = ""
	challenge = ""
	order.clear()
	players.clear()
	pending.clear()
	loaded.clear()
	axes.clear()
	calls.clear()
	deadline = 0

func _fail(reason: String):
	var reset := active
	leave()
	if reset:
		message = reason
		Profile.go("mp_menu")
	else:
		notice.emit(reason)

func _process(delta):
	socket.poll()
	var state := socket.get_ready_state()
	if deadline > 0:
		deadline -= delta
		if deadline <= 0:
			_fail("Connection timed out")
			return
	if state == WebSocketPeer.STATE_CLOSED:
		_fail("Room closed or unavailable")
		return
	if state != WebSocketPeer.STATE_OPEN:
		return
	if not joined:
		joined = true
		if not host:
			_send({"t":"hello","v":2,"name":nickname})
	for i in mini(socket.get_available_packet_count(), 128):
		var data := socket.get_packet()
		if socket.was_string_packet():
			var packet = JSON.parse_string(data.get_string_from_utf8())
			if packet is Dictionary:
				_receive(packet)
		elif not host and running and is_instance_valid(arena):
			_read_state(data)
		if not socket:
			return

func _send(packet: Dictionary, target := 0):
	if not socket or socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	if target:
		packet = {"to":target, "msg":packet}
	socket.send_text(JSON.stringify(packet))

func _all(packet: Dictionary):
	for id in players:
		if id != 1:
			_send(packet,id)

func _receive(p: Dictionary):
	if p.get("t") in ["nohost","error"]:
		_fail(str(p.get("r","Room not found")))
		return
	if host:
		if p.get("t") == "host_ok":
			players[1] = nickname
			_enter()
		elif p.has("left"):
			var id := int(p.cid)
			pending.erase(id)
			if players.erase(id):
				loaded.erase(id)
				sync()
				_check_ready()
		elif p.get("msg") is Dictionary:
			_request(int(p.from),p.msg)
		return
	match p.get("t"):
		"reject": _fail(str(p.reason))
		"challenge":
			challenge = p.nonce
			deadline = 0
			password_needed.emit()
		"lobby":
			players.clear()
			for row in p.list:
				players[int(row[0])] = str(row[1])
			stage = clampi(int(p.stage),0,3)
			coop = bool(p.coop)
			bots = clampi(int(p.bots),1,LIMITS[stage])
			capacity = clampi(int(p.capacity),2,12)
			locked = bool(p.locked)
			if not active:
				_enter()
			changed.emit()
		"start":
			if active and order.is_empty():
				_begin()
		"go":
			if is_instance_valid(arena):
				_go()
		"fx":
			if running and is_instance_valid(arena):
				var i := int(p.i)
				if i >= 0 and i < arena.racers.size() and arena.racers[i].alive:
					if p.has("line"):
						var a: Array = p.line
						arena.trace(arena.racers[i],Vector3(a[0],a[1],a[2]),Vector3(a[3],a[4],a[5]))
					else:
						arena.racers[i].bleat()
		"end":
			if running:
				finish(int(p.winner))
		"return": _lobby()

func _request(id: int, p: Dictionary):
	if id < 2:
		return
	if players.has(id):
		if p.get("t") == "ready" and order.has(id):
			loaded[id] = true
			_check_ready()
		elif running and p.get("t") == "input" and p.get("x") is float and p.get("y") is float:
			axes[id] = Vector2(clampf(p.x,-1,1),clampf(p.y,-1,1))
			if p.get("call") == true:
				calls[id] = true
		return
	if not order.is_empty() or players.size() >= capacity:
		_send({"t":"reject","reason":"Room full or in a match"},id)
		return
	var label := ""
	if p.get("t") == "hello" and p.get("v") == 2:
		label = str(p.get("name","Sheep")).left(20)
		if password:
			var nonce := Crypto.new().generate_random_bytes(20).hex_encode()
			pending[id] = [label,nonce]
			_send({"t":"challenge","nonce":nonce},id)
			return
	elif p.get("t") == "answer" and pending.has(id):
		var pair: Array = pending[id]
		pending.erase(id)
		if (pair[1] + password).sha256_text() != p.get("proof"):
			_send({"t":"reject","reason":"Incorrect password"},id)
			return
		label = pair[0]
	else:
		return
	var original := label
	var suffix := 1
	while label in players.values():
		label = "%s (%d)" % [original, suffix]
		suffix += 1
	players[id] = label
	_send({"cmd":"bind","cid":id,"pid":id})
	sync()

func answer(value: String):
	deadline = 10
	_send({"t":"answer","proof":(challenge + value).sha256_text()})

func _enter():
	deadline = 0
	active = true
	Profile.go("mp_lobby")

func sync():
	if not host:
		return
	locked = not password.is_empty()
	bots = mini(bots, mini(LIMITS[stage], [54,136,249,100][stage] - players.size() + 1))
	var rows := []
	for id in players:
		rows.append([id,players[id]])
	_all({"t":"lobby","list":rows,"stage":stage,"coop":coop,"bots":bots,"capacity":capacity,"locked":locked})
	changed.emit()

func start():
	if host and order.is_empty() and (coop or players.size() >= 2):
		sync()
		_all({"t":"start"})
		_begin()

func _begin():
	order = players.keys()
	deadline = 40
	Profile.go(Profile.MAPS[stage])

func attach(level):
	arena = level
	if host:
		loaded[1] = true
		_check_ready()
	else:
		_send({"t":"ready"})

func _check_ready():
	if not order.is_empty() and not running and not ending and loaded.size() == players.size() and is_instance_valid(arena):
		_all({"t":"go"})
		_go()

func _go():
	deadline = 0
	running = true
	arena.countdown = 3.0

func send_controls(input: Vector2, horn: bool, delta: float):
	delay -= delta
	if delay <= 0 or horn:
		delay = 1.0/30.0
		_send({"t":"input","x":input.x,"y":input.y,"call":horn})

func effect(index: int, a := Vector3.ZERO, b := Vector3.ZERO):
	var p := {"t":"fx","i":index}
	if a != b:
		p.line = [a.x,a.y,a.z,b.x,b.y,b.z]
	_all(p)

# Each pose uses seven float32 values. A four-byte zero prefix broadcasts via the relay.
func snapshot(racers: Array, force := false):
	if players.size() < 2 or (not force and socket.get_current_outbound_buffered_amount() > 32768):
		return
	var stream := StreamPeerBuffer.new()
	stream.put_u32(0)
	for r in racers:
		stream.put_u8(int(r.alive))
		if r.alive:
			var pose: Transform3D = r.body.global_transform
			var q := pose.basis.get_rotation_quaternion()
			for v in [pose.origin.x,pose.origin.y,pose.origin.z,q.x,q.y,q.z,q.w]:
				stream.put_float(v)
	socket.send(stream.data_array)

func _read_state(bytes: PackedByteArray):
	var stream := StreamPeerBuffer.new()
	stream.data_array = bytes
	for r in arena.racers:
		if stream.get_available_bytes() < 1:
			return
		if stream.get_u8() == 0:
			arena.kill(r)
		else:
			if stream.get_available_bytes() < 28:
				return
			var pos := Vector3(stream.get_float(),stream.get_float(),stream.get_float())
			var q := Quaternion(stream.get_float(),stream.get_float(),stream.get_float(),stream.get_float())
			if pos.is_finite() and q.is_finite() and q.length_squared() > 0.1:
				r.target = Transform3D(Basis(q.normalized()),pos)

func finish(winner: int):
	running = false
	ending = true
	if host:
		snapshot(arena.racers,true)
		_all({"t":"end","winner":winner})
	var title := "Team wins!" if winner == 0 else ("Bots win!" if coop else "Draw")
	if winner > 0:
		title = str(players.get(winner,"Player")) + " wins!"
	arena.result(winner == 0 or winner == me, title)
	if host:
		var session := socket
		await get_tree().create_timer(4).timeout
		if session == socket and ending:
			_all({"t":"return"})
			_lobby()

func _lobby():
	arena = null
	ending = false
	loaded.clear()
	order.clear()
	axes.clear()
	calls.clear()
	Profile.go("mp_lobby")
