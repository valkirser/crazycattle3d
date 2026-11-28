class_name RelayLink
extends Node
## One WebSocket connection to the relay server (relay/worker.js or relay/server.js).
## Text frames  = JSON control messages (join handshake)
## Binary frames = game packets (read by RelayPeer through `packets`)

signal opened
signal closed(code: int, reason: String)
signal text_message(text: String)

var is_host := false
var packets: Array = []          # [from_pid, PackedByteArray]
var is_open := false

var _ws := WebSocketPeer.new()
var _state := 0                  # 0 idle, 1 connecting, 2 open
var _timeout := 0.0
var _ping := 0.0


func _ready() -> void:
	set_process(false)


func open(url: String, unsafe_tls: bool = false) -> void:
	close()
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 20
	_ws.max_queued_packets = 4096
	var err := OK
	if unsafe_tls and url.begins_with("wss://"):
		err = _ws.connect_to_url(url, TLSOptions.client_unsafe())
	else:
		err = _ws.connect_to_url(url)
	if err != OK:
		closed.emit(-1, "cannot open")
		return
	packets.clear()
	_state = 1
	_timeout = 8.0
	set_process(true)


func close() -> void:
	if _state != 0:
		_ws.close()
	_state = 0
	is_open = false
	set_process(false)


func send_text(s: String) -> void:
	if is_open:
		_ws.send_text(s)


# host: target = pid (0 = everybody); client: target is ignored
func send_packet(target: int, payload: PackedByteArray) -> void:
	if not is_open:
		return
	if is_host:
		var out := PackedByteArray()
		out.append((target >> 24) & 255)
		out.append((target >> 16) & 255)
		out.append((target >> 8) & 255)
		out.append(target & 255)
		out.append_array(payload)
		_ws.send(out, WebSocketPeer.WRITE_MODE_BINARY)
	else:
		_ws.send(payload, WebSocketPeer.WRITE_MODE_BINARY)


func buffered_amount() -> int:
	return _ws.get_current_outbound_buffered_amount()


func _process(delta: float) -> void:
	_ws.poll()
	var st := _ws.get_ready_state()
	if _state == 1:
		if st == WebSocketPeer.STATE_OPEN:
			_state = 2
			is_open = true
			opened.emit()
		elif st == WebSocketPeer.STATE_CLOSED:
			_finish()
			return
		else:
			_timeout -= delta
			if _timeout <= 0.0:
				_ws.close()
				_state = 0
				set_process(false)
				closed.emit(-2, "timeout")
				return
	if _state == 2:
		if st == WebSocketPeer.STATE_OPEN:
			while _ws.get_available_packet_count() > 0:
				var p := _ws.get_packet()
				if _ws.was_string_packet():
					text_message.emit(p.get_string_from_utf8())
				elif is_host:
					if p.size() > 4:
						var pid := (p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]
						packets.append([pid, p.slice(4)])
				else:
					packets.append([1, p])
			_ping += delta
			if _ping > 20.0:        # keep idle connections (lobby) alive
				_ping = 0.0
				_ws.send_text("{\"ping\":1}")
		elif st == WebSocketPeer.STATE_CLOSED:
			_finish()


# read everything that arrived before (or together with) the close - e.g. the server's last message
func _drain() -> void:
	while _ws.get_available_packet_count() > 0:
		var p := _ws.get_packet()
		if _ws.was_string_packet():
			text_message.emit(p.get_string_from_utf8())
		elif is_host:
			if p.size() > 4:
				packets.append([(p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3], p.slice(4)])
		else:
			packets.append([1, p])


func _finish() -> void:
	_drain()
	var code := _ws.get_close_code()
	var reason := _ws.get_close_reason()
	_state = 0
	is_open = false
	set_process(false)
	closed.emit(code, reason)
