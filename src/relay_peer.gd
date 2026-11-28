class_name RelayPeer
extends MultiplayerPeerExtension
## Godot MultiplayerPeer that sends all game packets through a RelayLink.
## Same star topology as the WebRTC mode: the host is peer 1, everybody else talks to the host.

var link: RelayLink
var _server := false
var _id := 0
var _status := MultiplayerPeer.CONNECTION_CONNECTING
var _target := 0
var _mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE
var _channel := 0
var _refuse := false
var _inbox: Array = []
var _remote: Dictionary = {}     # pid -> true (host: bound clients)
var _announce_server := false


func setup_server(p_link: RelayLink) -> void:
	link = p_link
	_server = true
	_id = 1
	_status = MultiplayerPeer.CONNECTION_CONNECTED


func setup_client(p_link: RelayLink, my_pid: int) -> void:
	link = p_link
	_server = false
	_id = my_pid
	_status = MultiplayerPeer.CONNECTION_CONNECTING
	_announce_server = true


# host: a client was accepted by the join handshake
func add_remote(pid: int) -> void:
	if _remote.has(pid):
		return
	_remote[pid] = true
	peer_connected.emit(pid)


func remove_remote(pid: int) -> void:
	if _remote.erase(pid):
		peer_disconnected.emit(pid)


func _poll() -> void:
	if link == null:
		return
	if link.packets.size() > 0:
		_inbox.append_array(link.packets)
		link.packets.clear()
	if _announce_server:
		_announce_server = false
		_status = MultiplayerPeer.CONNECTION_CONNECTED
		peer_connected.emit(1)


func _get_available_packet_count() -> int:
	return _inbox.size()


func _get_packet_peer() -> int:
	return _inbox[0][0] if _inbox.size() > 0 else 0


func _get_packet_script() -> PackedByteArray:
	if _inbox.is_empty():
		return PackedByteArray()
	var p = _inbox.pop_front()
	return p[1]


func _get_packet_mode() -> MultiplayerPeer.TransferMode:
	return MultiplayerPeer.TRANSFER_MODE_RELIABLE


func _get_packet_channel() -> int:
	return 0


func _put_packet_script(p_buffer: PackedByteArray) -> Error:
	if link == null or not link.is_open:
		return ERR_UNCONFIGURED
	# unreliable data (positions) must not pile up behind a slow connection: drop it instead
	if _mode != MultiplayerPeer.TRANSFER_MODE_RELIABLE and link.buffered_amount() > 65536:
		return OK
	if not _server:
		link.send_packet(1, p_buffer)
	elif _target == 0:
		link.send_packet(0, p_buffer)
	elif _target > 0:
		link.send_packet(_target, p_buffer)
	else:
		for pid in _remote.keys():
			if pid != -_target:
				link.send_packet(pid, p_buffer)
	return OK


func _get_max_packet_size() -> int:
	return 60000


func _set_transfer_channel(p_channel: int) -> void:
	_channel = p_channel


func _get_transfer_channel() -> int:
	return _channel


func _set_transfer_mode(p_mode: MultiplayerPeer.TransferMode) -> void:
	_mode = p_mode


func _get_transfer_mode() -> MultiplayerPeer.TransferMode:
	return _mode


func _set_target_peer(p_peer: int) -> void:
	_target = p_peer


func _is_server() -> bool:
	return _server


func _is_server_relay_supported() -> bool:
	return true


func _get_unique_id() -> int:
	return _id


func _set_refuse_new_connections(p_enable: bool) -> void:
	_refuse = p_enable


func _is_refusing_new_connections() -> bool:
	return _refuse


func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
	return _status


func _disconnect_peer(p_peer: int, _force: bool) -> void:
	if _server and link != null:
		link.send_text(JSON.stringify({"cmd": "kick", "pid": p_peer}))
		remove_remote(p_peer)


func _close() -> void:
	_status = MultiplayerPeer.CONNECTION_DISCONNECTED
	_remote.clear()
	_inbox.clear()
