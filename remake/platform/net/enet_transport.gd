class_name EnetTransport
extends NetTransport
## NetTransport over ENet (UDP): channel 0 reliable for the handshake, channel 1 unsequenced for
## the input stream, flushed at once so a packet leaves in the tick it was made. One peer only: the
## host binds with room for a single connection and drops any other that slips in. ENet itself
## drops a peer that acknowledges nothing for PEER_TIMEOUT_MS, which also bounds a join attempt.

const CHANNELS := 2
const RELIABLE_CHANNEL := 0
const INPUT_CHANNEL := 1
const PEER_TIMEOUT_MS := 5000
## ENet's timeout factor over the round trip (its default, ENET_PEER_TIMEOUT_LIMIT).
const PEER_TIMEOUT_LIMIT := 32
## How long a closed connection keeps servicing so the last reliable packets (BYE) leave.
const LINGER_MS := 1000

var connection: ENetConnection
var peer: ENetPacketPeer
var _hosting := false
var _linger_until := -1                     ## Time.get_ticks_msec() bound of a closing connection


## Listens for one peer on `port` (all interfaces). Returns the error and sets `error_text` and
## FAILED when the port cannot be bound.
func host(port: int) -> Error:
	connection = ENetConnection.new()
	var err := connection.create_host_bound("*", port, 1, CHANNELS)
	if err != OK:
		connection = null
		return _fail("cannot listen on UDP port %d (%s)" % [port, error_string(err)], err)
	_hosting = true
	state = State.CONNECTING
	return OK


## Connects to `address` (a name or an IP; resolving a name blocks) at `port`; CONNECTED once the
## host answers, FAILED when the name does not resolve or the host does not answer within
## PEER_TIMEOUT_MS.
func join(address: String, port: int) -> Error:
	var ip := address if address.is_valid_ip_address() else IP.resolve_hostname(address)
	if ip.is_empty():
		return _fail("cannot resolve '%s'" % address, ERR_CANT_RESOLVE)
	connection = ENetConnection.new()
	var err := connection.create_host(1, CHANNELS)
	if err != OK:
		connection = null
		return _fail("cannot open a UDP socket (%s)" % error_string(err), err)
	peer = connection.connect_to_host(ip, port, CHANNELS)
	if peer == null:
		_destroy()
		return _fail("cannot connect to %s:%d" % [ip, port], ERR_CANT_CONNECT)
	peer.set_timeout(PEER_TIMEOUT_LIMIT, PEER_TIMEOUT_MS, PEER_TIMEOUT_MS)
	state = State.CONNECTING
	return OK


## The UDP port bound (the one asked for, or the system's pick for port 0); 0 without a socket.
func local_port() -> int:
	return connection.get_local_port() if connection != null else 0


func send_reliable(bytes: PackedByteArray) -> void:
	_send(RELIABLE_CHANNEL, bytes, ENetPacketPeer.FLAG_RELIABLE)


func send_unreliable(bytes: PackedByteArray) -> void:
	_send(INPUT_CHANNEL, bytes, ENetPacketPeer.FLAG_UNSEQUENCED)


func poll() -> Array[PackedByteArray]:
	var packets: Array[PackedByteArray] = []
	if connection == null:
		return packets
	if _linger_until >= 0:
		_linger()
		return packets
	while connection != null:
		var event := connection.service(0)
		var type := event[0] as int
		var from := event[1] as ENetPacketPeer
		if type == ENetConnection.EVENT_NONE:
			break
		if type == ENetConnection.EVENT_ERROR:
			_fail("network error", FAILED)
			_destroy()
		elif type == ENetConnection.EVENT_CONNECT:
			_connected(from)
		elif type == ENetConnection.EVENT_DISCONNECT:
			if from == peer:
				_disconnected()
		elif type == ENetConnection.EVENT_RECEIVE:
			var packet := from.get_packet()
			if from == peer and state == State.CONNECTED:
				packets.append(packet)
	return packets


func close() -> void:
	if connection == null:
		return
	if peer != null and state == State.CONNECTED:
		peer.peer_disconnect_later()
		connection.flush()
		_linger_until = Time.get_ticks_msec() + LINGER_MS
	else:
		_destroy()
	if state == State.CONNECTING or state == State.CONNECTED:
		state = State.CLOSED


func _send(channel: int, bytes: PackedByteArray, flags: int) -> void:
	if state != State.CONNECTED or peer == null:
		return
	var err := peer.send(channel, bytes, flags)
	if err != OK:
		Log.debug("netplay: send failed (%s)" % error_string(err))
	connection.flush()


func _connected(from: ENetPacketPeer) -> void:
	if state != State.CONNECTING or (peer != null and from != peer):
		from.peer_disconnect_now()          # a second peer: one connection only
		return
	peer = from
	peer.set_timeout(PEER_TIMEOUT_LIMIT, PEER_TIMEOUT_MS, PEER_TIMEOUT_MS)
	state = State.CONNECTED
	Log.info("netplay: connected to %s:%d" % [peer.get_remote_address(), peer.get_remote_port()])


func _disconnected() -> void:
	if state == State.CONNECTING:
		_fail("no answer from the host" if not _hosting else "the connection failed", ERR_TIMEOUT)
	elif state == State.CONNECTED:
		state = State.CLOSED
		error_text = "connection lost"
	peer = null
	_destroy()


## Services a closing connection until ENet confirms the disconnection or LINGER_MS passes.
func _linger() -> void:
	while connection != null:
		var event := connection.service(0)
		var type := event[0] as int
		if type == ENetConnection.EVENT_NONE:
			break
		if type == ENetConnection.EVENT_DISCONNECT or type == ENetConnection.EVENT_ERROR:
			_destroy()
	if connection != null and Time.get_ticks_msec() >= _linger_until:
		_destroy()


func _destroy() -> void:
	if connection != null:
		connection.destroy()
	connection = null
	peer = null
	_linger_until = -1


func _fail(text: String, err: Error) -> Error:
	state = State.FAILED
	error_text = text
	Log.info("netplay: " + text)
	return err
