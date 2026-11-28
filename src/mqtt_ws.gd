class_name MqttWS
extends Node
## Minimal MQTT 3.1.1 client over WebSocket (QoS 0 only).
## It is used ONLY to exchange WebRTC signaling messages (offer / answer / ICE)
## through free public MQTT brokers, so nobody has to host a server.
## Works on desktop and in the browser (Godot web export).

signal connected
signal disconnected(reason: String)
signal message(topic: String, payload: String)

const KEEPALIVE_SECONDS := 60

var client_id := ""
var is_ready := false

var _ws := WebSocketPeer.new()
var _state := 0            # 0 idle, 1 websocket connecting, 2 waiting CONNACK, 3 ready
var _buf := PackedByteArray()
var _ping_timer := 0.0
var _timeout := 0.0
var _connect_timeout := 8.0
var _packet_id := 1


func _ready() -> void:
	set_process(false)


func open(url: String, unsafe_tls: bool = false, connect_timeout: float = 8.0) -> void:
	close()
	client_id = "cc3d_%d" % (randi() % 1000000000)
	_ws = WebSocketPeer.new()
	_ws.supported_protocols = PackedStringArray(["mqtt"])
	_buf.clear()
	var err := OK
	if unsafe_tls and url.begins_with("wss://"):
		# only used as a fallback when normal TLS fails (school proxies that re-sign certificates)
		err = _ws.connect_to_url(url, TLSOptions.client_unsafe())
	else:
		err = _ws.connect_to_url(url)
	if err != OK:
		_fail("Could not open %s (error %d)" % [url, err])
		return
	_state = 1
	_timeout = connect_timeout
	_connect_timeout = connect_timeout
	set_process(true)


func close() -> void:
	if _state == 3 and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.put_packet(PackedByteArray([0xE0, 0x00]))
	if _state != 0:
		_ws.close()
	_state = 0
	is_ready = false
	set_process(false)


func subscribe(topic: String) -> void:
	var body := PackedByteArray()
	body.append(_packet_id >> 8)
	body.append(_packet_id & 0xFF)
	_packet_id = (_packet_id % 60000) + 1
	body.append_array(_str(topic))
	body.append(0)  # QoS 0
	_send_packet(0x82, body)


func publish(topic: String, text: String) -> void:
	if not is_ready:
		return
	var body := _str(topic)
	body.append_array(text.to_utf8_buffer())
	_send_packet(0x30, body)


func _process(delta: float) -> void:
	_ws.poll()
	var st := _ws.get_ready_state()
	if _state == 1:
		if st == WebSocketPeer.STATE_OPEN:
			_send_connect()
			_state = 2
			_timeout = _connect_timeout
		elif st == WebSocketPeer.STATE_CLOSED:
			_fail("Broker connection failed")
			return
	elif st == WebSocketPeer.STATE_CLOSED:
		_fail("Broker connection closed")
		return
	if _state == 1 or _state == 2:
		_timeout -= delta
		if _timeout <= 0.0:
			_fail("Broker timed out")
			return
	if st == WebSocketPeer.STATE_OPEN:
		while _ws.get_available_packet_count() > 0:
			_buf.append_array(_ws.get_packet())
		_parse()
		if _state == 3:
			_ping_timer += delta
			if _ping_timer >= KEEPALIVE_SECONDS * 0.4:
				_ping_timer = 0.0
				_ws.put_packet(PackedByteArray([0xC0, 0x00]))


func _fail(reason: String) -> void:
	var was := _state != 0
	close()
	if was:
		disconnected.emit(reason)


func _send_connect() -> void:
	var body := _str("MQTT")
	body.append(4)      # protocol level 3.1.1
	body.append(0x02)   # clean session
	body.append(KEEPALIVE_SECONDS >> 8)
	body.append(KEEPALIVE_SECONDS & 0xFF)
	body.append_array(_str(client_id))
	_send_packet(0x10, body)


func _send_packet(header: int, body: PackedByteArray) -> void:
	var pkt := PackedByteArray([header])
	var n := body.size()
	while true:
		var b := n % 128
		n = n / 128
		if n > 0:
			b |= 0x80
		pkt.append(b)
		if n == 0:
			break
	pkt.append_array(body)
	_ws.put_packet(pkt)


func _str(s: String) -> PackedByteArray:
	var u := s.to_utf8_buffer()
	var out := PackedByteArray()
	out.append(u.size() >> 8)
	out.append(u.size() & 0xFF)
	out.append_array(u)
	return out


func _parse() -> void:
	while _buf.size() >= 2:
		# decode "remaining length"
		var mult := 1
		var value := 0
		var idx := 1
		var complete := false
		while idx < _buf.size() and idx <= 4:
			var b := _buf[idx]
			value += (b & 127) * mult
			mult *= 128
			idx += 1
			if (b & 128) == 0:
				complete = true
				break
		if not complete:
			return
		var total := idx + value
		if _buf.size() < total:
			return
		var pkt := _buf.slice(0, total)
		_buf = _buf.slice(total)
		_handle(pkt, idx)


func _handle(pkt: PackedByteArray, hdr_len: int) -> void:
	var type := pkt[0] >> 4
	if type == 2:  # CONNACK
		if pkt.size() >= 4 and pkt[3] == 0:
			_state = 3
			is_ready = true
			connected.emit()
		else:
			_fail("Broker refused the connection")
	elif type == 3:  # PUBLISH
		var qos := (pkt[0] >> 1) & 3
		var tl := (pkt[hdr_len] << 8) | pkt[hdr_len + 1]
		var topic := pkt.slice(hdr_len + 2, hdr_len + 2 + tl).get_string_from_utf8()
		var p := hdr_len + 2 + tl
		if qos > 0:
			var pid_hi := pkt[p]
			var pid_lo := pkt[p + 1]
			p += 2
			if qos == 1:
				_ws.put_packet(PackedByteArray([0x40, 0x02, pid_hi, pid_lo]))
		message.emit(topic, pkt.slice(p).get_string_from_utf8())
