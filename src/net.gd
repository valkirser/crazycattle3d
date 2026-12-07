extends Node
## Multiplayer core (autoload "Net").
##
## * No server of your own is needed:
##     - signaling (offer / answer / ICE) goes through FREE public MQTT brokers over WebSocket
##     - gameplay data goes peer-to-peer over WebRTC (works on desktop AND in the browser)
##     - NAT traversal uses free public STUN servers
## * The room code's first letter tells joiners which broker the host is on.
## * Topology: star. The host is peer 1, every other player connects to the host.

signal room_created(code: String)
signal room_failed(msg: String)
signal join_ok
signal join_failed(msg: String)
signal password_required(bad: bool)
signal lobby_changed
signal left(msg: String)

const PROTO := "v1"
# Bump this whenever the network protocol / RPC set changes. Web and Windows builds can only
# play together when they share the same number (a stale cached web page gets a clear message).
const NET_VERSION := 5
# ---- RELAY (for school / work networks that block the public MQTT brokers and UDP) ----
# Deploy relay/worker.js to Cloudflare Workers (free, see README_MULTIPLAYER.md) and put its address here, e.g.
#   const RELAY_URL := "wss://crazycattle-relay.yourname.workers.dev"
# Players can also override it without rebuilding by writing the address into user://relay_url.txt
const RELAY_URL := "https://crazycattle-relay.valkirser.workers.dev/"
const RELAY_KEY := "R"                              # room codes that start with R use the relay
const RELAY_FILE := "user://relay_url.txt"
const BROKER_KEYS := "ABCD"                       # first letter of the room code -> broker index
const CODE_ALPHABET := "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
const MAX_PLAYERS := 12
const MAX_BOTS_CAP := 100

# Free public MQTT brokers (WebSocket + TLS). The first one that works is used.
const BROKERS := [
	{"url": "wss://broker.emqx.io:8084/mqtt"},
	{"url": "wss://broker.hivemq.com:8884/mqtt"},
	{"url": "wss://test.mosquitto.org:8081"},
	{"url": "wss://mqtt.eclipseprojects.io:443/mqtt"},
]

# Free public STUN servers. Add your own TURN entry here if some players cannot connect:
# {"urls": ["turn:example.com:3478"], "username": "user", "credential": "pass"}
const STUN_URLS := [
	"stun:stun.l.google.com:19302",
	"stun:stun1.l.google.com:19302",
	"stun:stun.cloudflare.com:3478",
]
const TURN_SERVERS: Array = []

# Maps available in the lobby. "mode" decides which dropdown they appear in.
# max_bots = how many AI sheep spawn points the level has.
const MAPS := {
	"ireland": {"name": "Ireland", "scene": "res://environment2.tscn", "mode": "standard", "max_bots": 54},
	"egypt":   {"name": "Egypt",   "scene": "res://egypt.tscn",        "mode": "standard", "max_bots": 140},
	"sweden":  {"name": "Sweden",  "scene": "res://sweden.tscn",       "mode": "standard", "max_bots": 250},
	"chicago": {"name": "Chicago", "scene": "res://chicago.tscn",      "mode": "br",       "max_bots": 100},
}
const MODES := {"standard": "Standard", "br": "Battle Royale"}
const TEAMS := {"pvp": "Player vs Player", "pvb": "Players vs Bots"}

var brokers: Array = BROKERS.duplicate()

# ---- session state -----------------------------------------------------
var active := false          # true while we are in a room (lobby or match)
var is_host := false
var in_match := false
var room_code := ""
var my_name := "Player"
var settings: Dictionary = {}
var players: Dictionary = {}   # peer id -> {"name": String}
var pending_message := ""      # shown by the multiplayer menu on arrival
var match_node: Node = null
var _password := ""            # host only, never sent to clients
var _pending_password := ""
var _challenges := {}          # host: cid -> nonce
var _pw_nonce := ""            # client
var go_pending := -1.0

var transport := "p2p"         # "p2p" (WebRTC) or "relay"
var _mqtt: MqttWS = null
var _link: RelayLink = null
var _relay_peer: RelayPeer = null
var _create_mode := "auto"
var _link_unsafe := false
var _link_open_tries := 0
var _mqtt_unsafe_tried := false
var _rtc: WebRTCMultiplayerPeer = null
var _topic_host := ""
var _topic_me := ""
var _cid := 0
var _broker_idx := 0
var _phase := ""               # "host_connect", "host_ready", "join_connect", "join_wait", "join_rtc", "joined"
var _gen := 0                  # invalidates old timers
var _reserved := {}            # host: cid -> {"pid", "name", "pc", "time"}
var _pc_client: WebRTCPeerConnection = null
var _next_pid := 2
var _match_seed := 0
var _match_ids: Array = []
var _loaded := {}


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(func(): _join_fail("Could not connect to the host"))
	multiplayer.server_disconnected.connect(func(): leave("The host left the room.", true))
	_mqtt = MqttWS.new()
	add_child(_mqtt)
	_mqtt.connected.connect(_on_mqtt_connected)
	_mqtt.disconnected.connect(_on_mqtt_disconnected)
	_mqtt.message.connect(_on_mqtt_message)
	set_process(true)


# =========================================================================
#  Helpers
# =========================================================================
func webrtc_available() -> bool:
	var pc := WebRTCPeerConnection.new()
	var err := pc.initialize({"iceServers": []})
	pc.close()
	return err == OK


func ice_config() -> Dictionary:
	var servers: Array = [{"urls": STUN_URLS}]
	servers.append_array(TURN_SERVERS)
	return {"iceServers": servers}


func relay_url() -> String:
	var u := RELAY_URL
	if FileAccess.file_exists(RELAY_FILE):
		var f := FileAccess.open(RELAY_FILE, FileAccess.READ)
		if f:
			var t := f.get_as_text().strip_edges()
			if t != "":
				u = t
	u = u.strip_edges().rstrip("/")
	if u.begins_with("https://"):
		u = "wss://" + u.substr(8)
	elif u.begins_with("http://"):
		u = "ws://" + u.substr(7)
	return u


func _new_relay_code() -> String:
	var c := RELAY_KEY
	for i in 5:
		c += CODE_ALPHABET[randi() % CODE_ALPHABET.length()]
	return c


func map_list(mode: String) -> Array:
	var out := []
	for k in MAPS:
		if MAPS[k].mode == mode:
			out.append(k)
	return out


func bot_cap(map_key: String) -> int:
	return mini(int(MAPS.get(map_key, {}).get("max_bots", 0)), MAX_BOTS_CAP)


func default_settings() -> Dictionary:
	return {"mode": "standard", "map": "ireland", "teams": "pvb", "bots": 10, "max": 4, "locked": false}


# The name other players see (host-assigned, unique inside the room).
func display_name() -> String:
	if active:
		var p = players.get(multiplayer.get_unique_id())
		if p != null:
			return String(p.name)
		return my_name
	return Global.playername


func clean_name(n: String) -> String:
	n = n.strip_edges().left(16)
	if n == "":
		n = "Player%d" % (randi() % 900 + 100)
	return n


func _new_code(broker_index: int) -> String:
	var c := BROKER_KEYS[broker_index]
	for i in 5:
		c += CODE_ALPHABET[randi() % CODE_ALPHABET.length()]
	return c


func _topic_for_host(code: String) -> String:
	return "cc3d/%s/%s/h" % [PROTO, code]


func _topic_for_client(code: String, cid: int) -> String:
	return "cc3d/%s/%s/c%d" % [PROTO, code, cid]


func _send_signal(to_host: bool, cid: int, d: Dictionary) -> void:
	d["cid"] = cid
	if transport == "relay":
		if _link == null:
			return
		if to_host:
			_link.send_text(JSON.stringify(d))
		else:
			_link.send_text(JSON.stringify({"to": cid, "msg": d}))
		return
	var topic := _topic_for_host(room_code) if to_host else _topic_for_client(room_code, cid)
	_mqtt.publish(topic, JSON.stringify(d))


func _make_pc(cid: int, to_host: bool) -> WebRTCPeerConnection:
	var pc := WebRTCPeerConnection.new()
	pc.initialize(ice_config())
	pc.session_description_created.connect(func(type: String, sdp: String):
		pc.set_local_description(type, sdp)
		_send_signal(to_host, cid, {"t": type, "sdp": sdp}))
	pc.ice_candidate_created.connect(func(media: String, index: int, cname: String):
		_send_signal(to_host, cid, {"t": "ice", "m": media, "i": index, "n": cname}))
	return pc


func _timer(sec: float, cb: Callable) -> void:
	var g := _gen
	get_tree().create_timer(sec).timeout.connect(func():
		if g == _gen:
			cb.call())


# =========================================================================
#  HOST: create a room
# =========================================================================
func create_room(player_name: String, password: String = "", mode: String = "auto") -> void:
	leave()
	_pending_password = password.strip_edges()
	my_name = clean_name(player_name)
	is_host = true
	_gen += 1
	_create_mode = mode
	var relay_ok := relay_url() != ""
	if mode == "relay":
		if not relay_ok:
			_host_fail("The relay server is not set up in this build.\nSet RELAY_URL in net.gd (see README_MULTIPLAYER.md).")
			return
		_host_start_relay()
		return
	if not webrtc_available():
		if mode == "auto" and relay_ok:
			_host_start_relay()
			return
		_host_fail("WebRTC is not available in this build.\nIn the browser it works out of the box; on desktop install the 'WebRTC Native' add-on (see README_MULTIPLAYER.md).")
		return
	if mode == "auto" and relay_ok:
		_create_auto()
	else:
		_start_p2p_host()


func _host_fail(msg: String) -> void:
	_phase = ""
	is_host = false
	room_failed.emit(msg)


# Auto mode: direct (WebRTC) rooms need UDP/STUN. If that is blocked (school Wi-Fi) use the relay.
func _create_auto() -> void:
	var g := _gen
	_phase = "host_probe"
	var udp_ok: bool = await probe_udp()
	if g != _gen:
		return
	if udp_ok:
		_start_p2p_host()
	else:
		_host_start_relay()


func _start_p2p_host() -> void:
	transport = "p2p"
	_phase = "host_probe"
	var g := _gen
	var res: Dictionary = await _probe_brokers()
	if g != _gen:
		return
	if res.idx < 0:
		if _create_mode == "auto" and relay_url() != "":
			_host_start_relay()
			return
		var hint := ""
		if relay_url() == "":
			hint = "\nOn a school or work network the public servers are usually blocked - see 'Network test' and README_MULTIPLAYER.md (relay)."
		_host_fail("Could not reach any signaling server.\nCheck your internet connection and try again." + hint)
		return
	_broker_idx = res.idx
	_phase = "host_connect"
	_mqtt.open(brokers[_broker_idx].url, res.unsafe)


# Tries all public brokers at the same time (a blocked network fails in seconds, not minutes).
# Pass 1 uses normal TLS, pass 2 (desktop only) accepts re-signed certificates of school proxies.
func _probe_brokers() -> Dictionary:
	var passes := [false] if OS.has_feature("web") else [false, true]
	for unsafe in passes:
		var r: Array = await _probe_all(unsafe, 5.0, true)
		for i in r.size():
			if r[i] >= 0:
				return {"idx": i, "unsafe": unsafe}
	return {"idx": -1, "unsafe": false}


# returns for every broker the connect time in ms (or -1). stop_on_first: stop at the first success
func _probe_all(unsafe: bool, timeout: float, stop_on_first: bool) -> Array:
	var res := []
	var nodes := []
	var t0 := Time.get_ticks_msec()
	for i in brokers.size():
		res.append(-1)
		var node := MqttWS.new()
		add_child(node)
		nodes.append(node)
		var idx := i
		node.connected.connect(func(): res[idx] = Time.get_ticks_msec() - t0)
		node.open(brokers[i].url, unsafe, timeout)
	var elapsed := 0.0
	while elapsed < timeout:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
		var done := true
		var any := false
		for i in nodes.size():
			if res[i] >= 0:
				any = true
			elif nodes[i].is_processing():
				done = false
		if (stop_on_first and any) or done:
			break
	for n in nodes:
		n.close()
		n.queue_free()
	return res


# true when a public (STUN "srflx") address can be discovered = UDP to the internet works
func probe_udp(timeout: float = 3.5) -> bool:
	if not webrtc_available():
		return false
	var pc := WebRTCPeerConnection.new()
	pc.initialize({"iceServers": [{"urls": STUN_URLS}]})
	var state := {"srflx": false}
	pc.ice_candidate_created.connect(func(_media: String, _index: int, cname: String):
		if " typ srflx" in cname:
			state.srflx = true)
	pc.session_description_created.connect(func(type: String, sdp: String):
		pc.set_local_description(type, sdp))
	pc.create_data_channel("probe")
	pc.create_offer()
	var t := 0.0
	while t < timeout and not state.srflx:
		await get_tree().process_frame
		t += get_process_delta_time()
		pc.poll()
	pc.close()
	return state.srflx


# Network test shown by the "Network test" button: tells which parts a firewall blocks.
func run_diagnostics() -> String:
	var lines: Array = []
	lines.append("Platform: " + ("web browser" if OS.has_feature("web") else OS.get_name()))
	lines.append("WebRTC: " + ("available" if webrtc_available() else "NOT available (desktop needs the WebRTC add-on)"))
	lines.append("")
	lines.append("Public signaling servers (direct play):")
	var res: Array = await _probe_all(false, 6.0, false)
	var brokers_ok := false
	for i in brokers.size():
		var host: String = String(brokers[i].url).split("://")[-1].split("/")[0]
		if res[i] >= 0:
			lines.append("  OK       %s (%d ms)" % [host, res[i]])
			brokers_ok = true
		else:
			lines.append("  BLOCKED  " + host)
	var tls_inspection := false
	if not brokers_ok and not OS.has_feature("web"):
		var res2: Array = await _probe_all(true, 6.0, false)
		for r in res2:
			if r >= 0:
				tls_inspection = true
		if tls_inspection:
			lines.append("  -> reachable only with certificate checks off: your network re-signs HTTPS")
			lines.append("     (school proxy). The game retries this way automatically.")
			brokers_ok = true
	lines.append("")
	var ru := relay_url()
	var relay_ok := false
	if ru == "":
		lines.append("Relay server: not configured (RELAY_URL in net.gd)")
	else:
		var rr: String = await _probe_relay(ru)
		relay_ok = rr.begins_with("OK")
		lines.append("Relay server: " + rr)
	var udp: bool = await probe_udp()
	lines.append("UDP to the internet (STUN): " + ("OK" if udp else "BLOCKED"))
	lines.append("")
	if relay_ok:
		lines.append("=> Use 'Relay' (or 'Auto') when creating rooms. This network can play.")
	elif brokers_ok and udp:
		lines.append("=> Direct play should work.")
	elif brokers_ok and not udp:
		lines.append("=> Rooms can be created but direct connections between different networks will fail (UDP blocked). A relay server is needed (README_MULTIPLAYER.md).")
	else:
		lines.append("=> Nothing needed for multiplayer is reachable. Deploy the relay (README_MULTIPLAYER.md) or use another network / phone hotspot.")
	return "\n".join(lines)


func _probe_relay(url: String) -> String:
	for unsafe in ([false] if OS.has_feature("web") else [false, true]):
		var link := RelayLink.new()
		add_child(link)
		var st := {"ok": false, "closed": false}
		var t0 := Time.get_ticks_msec()
		link.text_message.connect(func(t: String):
			if "nohost" in t:
				st.ok = true)
		link.closed.connect(func(c: int, _r: String):
			if c == 4004:
				st.ok = true      # "no host" close = the relay answered
			st.closed = true)
		link.open(url + "/r/ZZZZZZ?role=client&cid=1", unsafe)
		var elapsed := 0.0
		while elapsed < 6.0 and not st.ok and not st.closed:
			await get_tree().process_frame
			elapsed += get_process_delta_time()
		var ms := Time.get_ticks_msec() - t0
		link.close()
		link.queue_free()
		if st.ok:
			return "OK (%d ms)%s" % [ms, " - only with certificate checks off" if unsafe else ""]
	return "UNREACHABLE (%s)" % url


func _host_start_relay() -> void:
	transport = "relay"
	_phase = "host_connect"
	room_code = _new_relay_code()
	_link_open_tries = 0
	_link_unsafe = false
	_relay_open(true)


func _relay_open(as_host: bool) -> void:
	if _link != null:
		_link.queue_free()
	_link = RelayLink.new()
	add_child(_link)
	_link.is_host = as_host
	_link.opened.connect(_on_link_opened)
	_link.closed.connect(_on_link_closed)
	_link.text_message.connect(_on_link_text)
	var url := relay_url() + "/r/" + room_code + "?role=" + ("host" if as_host else "client&cid=%d" % _cid)
	_link_open_tries += 1
	_link.open(url, _link_unsafe)


func _on_link_opened() -> void:
	if not is_host:
		# joiner: start the same join handshake that normally goes through the MQTT broker
		_send_signal(true, _cid, {"t": "hello", "name": my_name, "v": NET_VERSION})
		var g := _gen
		get_tree().create_timer(10.0).timeout.connect(func():
			if g == _gen and _phase == "join_wait":
				_join_fail("The host did not answer."))


func _on_link_text(text: String) -> void:
	var d = JSON.parse_string(text)
	if typeof(d) != TYPE_DICTIONARY:
		return
	if is_host:
		if d.get("t", "") == "host_ok" and _phase == "host_connect":
			settings = default_settings()
			_password = _pending_password
			settings.locked = _password != ""
			_challenges.clear()
			players = {1: {"name": my_name}}
			_next_pid = 2
			_reserved.clear()
			_relay_peer = RelayPeer.new()
			_relay_peer.setup_server(_link)
			multiplayer.multiplayer_peer = _relay_peer
			active = true
			_phase = "host_ready"
			room_created.emit(room_code)
		elif d.get("t", "") == "error" and _phase == "host_connect":
			_host_start_relay()      # room code collision: try another code
		elif d.has("from") and d.has("msg") and typeof(d.msg) == TYPE_DICTIONARY:
			var m: Dictionary = d.msg
			m["cid"] = int(d.from)
			_host_signal(m)
		elif d.has("left"):
			var pid := int(d.left)
			var cid := int(d.get("cid", 0))
			_reserved.erase(cid)
			if pid > 0 and _relay_peer != null:
				_relay_peer.remove_remote(pid)
	else:
		if d.get("t", "") == "nohost":
			_join_fail("Room not found.\nCheck the code (the host must keep the room open).")
		else:
			_client_signal(d)


func _on_link_closed(code: int, reason: String) -> void:
	var opening := (_phase == "host_connect" or _phase == "join_connect" or _phase == "join_wait" or _phase == "join_pw") and _link_open_tries <= 2 and code < 0
	if opening and not OS.has_feature("web") and not _link_unsafe:
		_link_unsafe = true            # maybe a TLS-inspecting school proxy: retry once without certificate checks
		_relay_open(is_host)
		return
	if is_host:
		if _phase == "host_connect":
			_host_fail("Could not reach the relay server.\nCheck RELAY_URL / your connection.")
		elif active:
			leave("Lost the connection to the relay server.", true)
	else:
		if _phase == "joined" or _phase == "joined_rtc":
			leave("The host left the room." if code == 4000 else "Lost the connection to the relay server.", true)
		elif _phase != "":
			if code == 4004:
				_join_fail("Room not found.\nCheck the code (the host must keep the room open).")
			elif code == 4005:
				_join_fail("The room is full.")
			else:
				_join_fail("Could not reach the relay server.\nCheck your connection.")


func _on_mqtt_connected() -> void:
	if _phase == "host_connect":
		room_code = _new_code(_broker_idx)
		_topic_host = _topic_for_host(room_code)
		_mqtt.subscribe(_topic_host)
		_rtc = WebRTCMultiplayerPeer.new()
		_rtc.create_server()
		multiplayer.multiplayer_peer = _rtc
		settings = default_settings()
		_password = _pending_password
		settings.locked = _password != ""
		_challenges.clear()
		players = {1: {"name": my_name}}
		_next_pid = 2
		_reserved.clear()
		active = true
		_phase = "host_ready"
		room_created.emit(room_code)
	elif _phase == "host_ready":
		_mqtt.subscribe(_topic_host)   # reconnected to the broker
	elif _phase == "join_connect":
		_phase = "join_wait"
		_topic_me = _topic_for_client(room_code, _cid)
		_mqtt.subscribe(_topic_me)
		# tiny delay so the SUBACK is processed before the broker answers
		get_tree().create_timer(0.4).timeout.connect(func():
			if _phase == "join_wait":
				_send_signal(true, _cid, {"t": "hello", "name": my_name, "v": NET_VERSION}))
		var g := _gen
		get_tree().create_timer(10.0).timeout.connect(func():
			if g == _gen and _phase == "join_wait":
				_join_fail("Room not found.\nCheck the code (the host must keep the room open)."))


func _on_mqtt_disconnected(reason: String) -> void:
	if _phase == "host_connect":
		_host_fail("Could not reach the signaling server.\n" + reason)
	elif _phase == "host_ready":
		# keep the room reachable: reconnect to the same broker
		var g := _gen
		get_tree().create_timer(2.0).timeout.connect(func():
			if g == _gen and _phase == "host_ready" and not _mqtt.is_ready:
				_mqtt.open(brokers[_broker_idx].url))
	elif _phase == "join_connect" and not _mqtt_unsafe_tried and not OS.has_feature("web"):
		_mqtt_unsafe_tried = true          # maybe a TLS-inspecting school proxy: retry without certificate checks
		_mqtt.open(brokers[_broker_idx].url, true)
	elif _phase == "join_connect" or _phase == "join_wait":
		var hint := "\nOn a school/work network ask the host to create the room in Relay mode." if relay_url() != "" else "\nSchool/work networks often block it (see 'Network test')."
		_join_fail("Could not reach the signaling server.\n" + reason + hint)


func _on_mqtt_message(topic: String, payload: String) -> void:
	var d = JSON.parse_string(payload)
	if typeof(d) != TYPE_DICTIONARY:
		return
	if is_host and topic == _topic_host:
		_host_signal(d)
	elif not is_host and topic == _topic_me:
		_client_signal(d)


func _host_signal(d: Dictionary) -> void:
	var cid := int(d.get("cid", 0))
	var t := String(d.get("t", ""))
	if cid == 0:
		return
	if t == "hello":
		if _reserved.has(cid):
			return
		if int(d.get("v", 0)) != NET_VERSION:
			_send_signal(false, cid, {"t": "deny", "r": "Game version mismatch.\nThe host runs a different build (network version %d, yours %d).\nWeb: reload the page (Ctrl+F5). Windows: download the latest build." % [NET_VERSION, int(d.get("v", 0))]})
			return
		if in_match:
			_send_signal(false, cid, {"t": "deny", "r": "A match is already running in this room."})
			return
		if players.size() + _reserved.size() >= int(settings.max):
			_send_signal(false, cid, {"t": "deny", "r": "The room is full."})
			return
		if _password != "":
			var auth := String(d.get("auth", ""))
			var nonce: String = _challenges.get(cid, "")
			if nonce == "" or auth != _auth_hash(nonce, _password):
				nonce = "%08x%08x" % [randi(), randi()]
				_challenges[cid] = nonce
				_send_signal(false, cid, {"t": "pw", "nonce": nonce, "bad": auth != ""})
				return
			_challenges.erase(cid)
		var pid := _next_pid
		_next_pid += 1
		_reserved[cid] = {"pid": pid, "name": clean_name(String(d.get("name", ""))), "pc": null, "time": Time.get_ticks_msec()}
		_send_signal(false, cid, {"t": "ok", "pid": pid})
		if transport == "relay" and _link != null and _relay_peer != null:
			_link.send_text(JSON.stringify({"cmd": "bind", "cid": cid, "pid": pid}))
			_relay_peer.add_remote(pid)
	elif t == "offer":
		if not _reserved.has(cid) or _reserved[cid].pc != null:
			return
		var pc := _make_pc(cid, false)
		_reserved[cid].pc = pc
		_rtc.add_peer(pc, _reserved[cid].pid)
		pc.set_remote_description("offer", String(d.get("sdp", "")))
	elif t == "ice":
		if _reserved.has(cid) and _reserved[cid].pc != null:
			_reserved[cid].pc.add_ice_candidate(String(d.get("m", "")), int(d.get("i", 0)), String(d.get("n", "")))


func _process(_delta: float) -> void:
	if is_host and not _reserved.is_empty():
		var now := Time.get_ticks_msec()
		for cid in _reserved.keys():
			var r = _reserved[cid]
			if now - r.time > 40000 and not players.has(r.pid):
				if r.pc != null and _rtc != null:
					_rtc.remove_peer(r.pid)
				elif transport == "relay" and _relay_peer != null:
					_relay_peer.disconnect_peer(r.pid)
				_reserved.erase(cid)


# =========================================================================
#  CLIENT: join a room
# =========================================================================
func join_room(code: String, player_name: String) -> void:
	leave()
	code = code.strip_edges().to_upper()
	if code.length() != 6:
		join_failed.emit("A room code has 6 characters.")
		return
	if code[0] == RELAY_KEY:
		_join_relay(code, player_name)
		return
	var bi := BROKER_KEYS.find(code[0])
	if bi < 0 or bi >= brokers.size():
		join_failed.emit("That room code is not valid.")
		return
	transport = "p2p"
	if not webrtc_available():
		join_failed.emit("WebRTC is not available in this build.\nIn the browser it works out of the box; on desktop install the 'WebRTC Native' add-on (see README_MULTIPLAYER.md).")
		return
	my_name = clean_name(player_name)
	room_code = code
	is_host = false
	_gen += 1
	_cid = randi_range(100000, 999999999)
	_broker_idx = bi
	_mqtt_unsafe_tried = false
	_phase = "join_connect"
	_mqtt.open(brokers[bi].url)


func _join_relay(code: String, player_name: String) -> void:
	if relay_url() == "":
		join_failed.emit("This room uses the relay server, which is not set up in this build.\n(RELAY_URL in net.gd)")
		return
	transport = "relay"
	my_name = clean_name(player_name)
	room_code = code
	is_host = false
	_gen += 1
	_cid = randi_range(100000, 999999999)
	_phase = "join_wait"
	_link_open_tries = 0
	_link_unsafe = false
	_relay_open(false)


func _client_signal(d: Dictionary) -> void:
	var t := String(d.get("t", ""))
	if t == "deny":
		_join_fail(String(d.get("r", "The host refused the connection.")))
	elif t == "pw" and (_phase == "join_wait" or _phase == "join_pw"):
		_pw_nonce = String(d.get("nonce", ""))
		_phase = "join_pw"
		password_required.emit(bool(d.get("bad", false)))
	elif t == "ok" and _phase == "join_wait" and transport == "relay":
		_phase = "join_rtc"
		_relay_peer = RelayPeer.new()
		_relay_peer.setup_client(_link, int(d.get("pid", 2)))
		multiplayer.multiplayer_peer = _relay_peer
		var g2 := _gen
		get_tree().create_timer(15.0).timeout.connect(func():
			if g2 == _gen and _phase == "join_rtc":
				_join_fail("Could not finish joining the room."))
	elif t == "ok" and _phase == "join_wait":
		_phase = "join_rtc"
		var pid := int(d.get("pid", 2))
		_rtc = WebRTCMultiplayerPeer.new()
		_rtc.create_client(pid)
		multiplayer.multiplayer_peer = _rtc
		_pc_client = _make_pc(_cid, true)
		_rtc.add_peer(_pc_client, 1)
		_pc_client.create_offer()
		var g := _gen
		get_tree().create_timer(20.0).timeout.connect(func():
			if g == _gen and _phase == "join_rtc":
				_join_fail("Could not establish a direct connection with the host.\n(Firewall / school network? Ask the host to create the room in Relay mode.)"))
	elif t == "answer" and _pc_client != null:
		_pc_client.set_remote_description("answer", String(d.get("sdp", "")))
	elif t == "ice" and _pc_client != null:
		_pc_client.add_ice_candidate(String(d.get("m", "")), int(d.get("i", 0)), String(d.get("n", "")))


func _auth_hash(nonce: String, pw: String) -> String:
	return (nonce + ":" + pw).sha256_text()


# Called by the password popup. The password itself is never sent: only a hash
# of (host nonce + password), so it can't be read from the public broker.
func submit_password(pw: String) -> void:
	if _phase != "join_pw":
		return
	_phase = "join_wait"
	_send_signal(true, _cid, {"t": "hello", "name": my_name, "auth": _auth_hash(_pw_nonce, pw), "v": NET_VERSION})
	var g := _gen
	get_tree().create_timer(10.0).timeout.connect(func():
		if g == _gen and _phase == "join_wait":
			_join_fail("The host did not answer."))


func _on_connected_to_server() -> void:
	_phase = "joined_rtc"
	_c_hello.rpc_id(1, my_name)


func _join_fail(msg: String) -> void:
	if _phase == "" or _phase == "joined":
		return
	var was_joining := not is_host
	leave()
	if was_joining:
		join_failed.emit(msg)


# =========================================================================
#  Leaving / resetting
# =========================================================================
func leave(msg: String = "", go_to_menu: bool = false) -> void:
	_gen += 1
	var had_session := active or _phase != ""
	if _mqtt:
		_mqtt.close()
	if _rtc:
		_rtc.close()
	_rtc = null
	if _link != null:
		_link.close()
		_link.queue_free()
		_link = null
	_relay_peer = null
	transport = "p2p"
	_pc_client = null
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_reserved.clear()
	_challenges.clear()
	_password = ""
	_pw_nonce = ""
	players = {}
	settings = {}
	active = false
	is_host = false
	in_match = false
	match_node = null
	go_pending = -1.0
	room_code = ""
	_phase = ""
	_loaded.clear()
	Global.global_sheep = 0
	Global.sheepnum = 0
	Global.eliminated = ""
	get_tree().paused = false
	MapLoader.hide_loading()
	if msg != "":
		pending_message = msg
	if had_session:
		left.emit(msg)
	if go_to_menu:
		get_tree().change_scene_to_file("res://mp_menu.tscn")


# =========================================================================
#  Roster / lobby (host is the source of truth)
# =========================================================================
func _on_peer_connected(id: int) -> void:
	pass   # the peer registers itself with _c_hello


func _on_peer_disconnected(id: int) -> void:
	if not is_host:
		return
	for cid in _reserved.keys():
		if _reserved[cid].pid == id:
			_reserved.erase(cid)
	if players.has(id):
		players.erase(id)
		if in_match and match_node:
			_player_left.rpc(id)
			match_node.on_player_left(id)
		else:
			_broadcast_lobby()


@rpc("any_peer", "call_remote", "reliable")
func _c_hello(player_name: String) -> void:
	if not is_host:
		return
	var id := multiplayer.get_remote_sender_id()
	var ok := false
	for cid in _reserved:
		if _reserved[cid].pid == id:
			ok = true
	if not ok or in_match:
		multiplayer.multiplayer_peer.disconnect_peer(id)
		return
	var n := clean_name(player_name)
	var taken := {}
	for p in players.values():
		taken[String(p.name).to_lower()] = true
	if taken.has(n.to_lower()):
		var base := n
		var k := 1
		while taken.has(("%s (%d)" % [base, k]).to_lower()):
			k += 1
		n = "%s (%d)" % [base, k]
	players[id] = {"name": n}
	_broadcast_lobby()


func _broadcast_lobby() -> void:
	_lobby_sync.rpc(settings, players)
	lobby_changed.emit()


@rpc("authority", "call_remote", "reliable")
func _lobby_sync(s: Dictionary, p: Dictionary) -> void:
	settings = s
	players = p
	if _phase == "joined_rtc":
		_phase = "joined"
		active = true
		if _mqtt:
			_mqtt.close()
		join_ok.emit()
	lobby_changed.emit()


func host_set_password(pw: String) -> void:
	if not is_host or in_match:
		return
	_password = pw.strip_edges()
	settings.locked = _password != ""
	_broadcast_lobby()


func host_password() -> String:
	return _password


func host_set(key: String, value) -> void:
	if not is_host or in_match:
		return
	match key:
		"mode":
			settings.mode = String(value)
			var maps := map_list(settings.mode)
			if not maps.has(settings.map):
				settings.map = maps[0]
			settings.bots = mini(int(settings.bots), bot_cap(settings.map))
		"map":
			settings.map = String(value)
			settings.bots = mini(int(settings.bots), bot_cap(settings.map))
		"teams":
			settings.teams = String(value)
		"bots":
			settings.bots = clampi(int(value), 0, bot_cap(settings.map))
		"max":
			settings.max = clampi(int(value), maxi(2, players.size()), MAX_PLAYERS)
	_broadcast_lobby()


# =========================================================================
#  Starting a match
# =========================================================================
func host_start() -> String:
	if not is_host or in_match:
		return "Not possible right now."
	if settings.teams == "pvp" and players.size() < 2:
		return "Player vs Player needs at least 2 players."
	if settings.teams == "pvb" and int(settings.bots) < 1:
		return "Add at least 1 bot for Players vs Bots."
	in_match = true
	var ids := players.keys()
	ids.sort()
	var sd := randi()
	_begin_match.rpc(settings, sd, ids)
	_begin_match(settings, sd, ids)
	return ""


@rpc("authority", "call_remote", "reliable")
func _begin_match(s: Dictionary, sd: int, ids: Array) -> void:
	settings = s
	_match_seed = sd
	_match_ids = ids
	in_match = true
	_loaded.clear()
	go_pending = -1.0
	Global.global_sheep = 0
	Global.sheepnum = 0
	Global.eliminated = ""
	Global.currentlevel = String(settings.map)
	MapLoader.show_loading("Loading map...", 0.0)
	_load_and_start()


# ---------------------------------------------------------------- map loading
func map_scene_path(map_key: String) -> String:
	return String(MAPS[map_key].scene)


func _load_and_start() -> void:
	var source := get_tree().current_scene
	var path := map_scene_path(String(settings.map))
	var packed := await MapLoader.load_map(path, source)
	if not in_match or not is_instance_valid(source) or source != get_tree().current_scene:
		return
	if packed == null or get_tree().change_scene_to_packed(packed) != OK:
		leave("Could not load the selected map.", true)
		return
	await get_tree().scene_changed
	_attach_match()


func _attach_match() -> void:
	var scene := get_tree().current_scene
	if scene == null or not in_match:
		return
	match_node = load("res://mp_match.gd").new()
	match_node.name = "MPMatch"
	scene.add_child(match_node)
	match_node.setup(settings, _match_seed, _match_ids)


# called by the match once the level is ready on this peer
func report_loaded() -> void:
	MapLoader.show_loading("Waiting for the other players...")
	if is_host:
		_on_loaded(1)
	else:
		_loaded_rpc.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _loaded_rpc() -> void:
	if is_host:
		_on_loaded(multiplayer.get_remote_sender_id())


func _on_loaded(pid: int) -> void:
	_loaded[pid] = true
	if _loaded.size() >= _match_ids.size() and go_pending < 0.0:
		_send_go()
	elif _loaded.size() == 1:
		# do not wait forever for slow loaders
		get_tree().create_timer(25.0).timeout.connect(func():
			if in_match and is_host and go_pending < 0.0:
				_send_go())


func _send_go() -> void:
	_go.rpc(3.0)
	_go(3.0)


@rpc("authority", "call_remote", "reliable")
func _go(seconds: float) -> void:
	MapLoader.hide_loading()
	go_pending = seconds
	if match_node:
		match_node.go(seconds)


# =========================================================================
#  Match relays (thin RPC layer, logic lives in mp_match.gd)
# =========================================================================
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _ps(pos: Vector3, quat: Quaternion, vel: Vector3) -> void:
	if match_node:
		match_node.on_player_state(multiplayer.get_remote_sender_id(), pos, quat, vel)


@rpc("authority", "call_remote", "unreliable")
func _bots(data: PackedByteArray) -> void:
	if match_node:
		match_node.on_bots(data)


@rpc("authority", "call_remote", "reliable")
func _spawn_bots(transforms: Array) -> void:
	if match_node:
		match_node.spawn_bot_puppets(transforms)


@rpc("authority", "call_remote", "reliable")
func _bot_dead(id: int) -> void:
	if match_node:
		match_node.on_bot_dead(id)


@rpc("any_peer", "call_remote", "reliable")
func _player_died() -> void:
	if match_node:
		match_node.on_player_died(multiplayer.get_remote_sender_id())


@rpc("authority", "call_remote", "reliable")
func _player_left(pid: int) -> void:
	if match_node:
		match_node.on_player_left(pid)


@rpc("authority", "call_remote", "reliable")
func _end_match(text: String, winners: Array) -> void:
	if match_node:
		match_node.end_match(text, winners)


@rpc("authority", "call_remote", "reliable")
func _to_lobby() -> void:
	return_to_lobby()


@rpc("any_peer", "call_remote", "unreliable")
func _shot(origin: Vector3, target: Vector3) -> void:
	if match_node:
		match_node.on_remote_shot(origin, target)


@rpc("any_peer", "call_remote", "reliable")
func _player_bleat(pitch: float) -> void:
	if in_match and match_node:
		match_node.on_player_bleat(multiplayer.get_remote_sender_id(), pitch)


@rpc("authority", "call_remote", "unreliable")
func _bot_bleat(bot_id: int, pitch: float) -> void:
	if in_match and match_node:
		match_node.on_bot_bleat(bot_id, pitch)


@rpc("any_peer", "call_remote", "reliable")
func _kill_bot(id: int) -> void:
	if is_host and match_node:
		match_node.host_kill_bot(id)


@rpc("any_peer", "call_remote", "reliable")
func _hit_player(shooter: int) -> void:
	if match_node:
		match_node.local_hit()


# ---- API used by game scripts ------------------------------------------
func broadcast_shot(origin: Vector3, target: Vector3) -> void:
	if active and in_match and match_node:
		_shot.rpc(origin, target)


func broadcast_player_bleat(pitch: float) -> void:
	if active and in_match and match_node:
		_player_bleat.rpc(pitch)


func broadcast_bot_bleat(pitch: float, bot_id: int) -> void:
	if active and is_host and in_match and match_node:
		_bot_bleat.rpc(bot_id, pitch)


func shot_exclusions() -> Array:
	if active and in_match and match_node:
		return match_node.shot_exclusions()
	return []


func nearest_target(pos: Vector3):
	if match_node:
		return match_node.nearest_target(pos)
	return null


func request_bot_kill(id: int) -> void:
	if is_host:
		if match_node:
			match_node.host_kill_bot(id)
	else:
		_kill_bot.rpc_id(1, id)


func request_player_hit(pid: int) -> void:
	_hit_player.rpc_id(pid, multiplayer.get_unique_id())


func host_finish(text: String, winners: Array) -> void:
	_end_match.rpc(text, winners)
	if match_node:
		match_node.end_match(text, winners)
	get_tree().create_timer(9.0).timeout.connect(func():
		if is_host and in_match:
			_to_lobby.rpc()
			return_to_lobby())


func return_to_lobby() -> void:
	if not active:
		return
	in_match = false
	match_node = null
	go_pending = -1.0
	_loaded.clear()
	Global.global_sheep = 0
	Global.sheepnum = 0
	Global.eliminated = ""
	get_tree().paused = false
	MapLoader.hide_loading()
	get_tree().change_scene_to_file("res://mp_lobby.tscn")
