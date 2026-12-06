class_name EnetTransport
extends NetTransport
## NetTransport over ENet (UDP): channel 0 reliable for the handshake, channel 1 unsequenced for
## the input stream, flushed at once so a packet leaves in the tick it was made. One peer only: the
## host binds with room for a single connection and drops any other that slips in. ENet itself
## gives up a join attempt the host does not answer within JOIN_TIMEOUT_MS, and drops a connected
## peer that acknowledges nothing for PEER_TIMEOUT_MS.

const CHANNELS := 2
const RELIABLE_CHANNEL := 0
const INPUT_CHANNEL := 1
const JOIN_TIMEOUT_MS := 5000
const PEER_TIMEOUT_MS := NetSession.LOST_MS    ## a session's outage is the session's to end
## ENet's timeout factor over the round trip (its default, ENET_PEER_TIMEOUT_LIMIT).
const PEER_TIMEOUT_LIMIT := 32
## How long a closed connection keeps servicing so the last reliable packets (BYE) leave.
const LINGER_MS := 1000
## The polls whose datagram counts are kept for `datagrams_within` (34 s of 60 a second).
const DATAGRAM_SLOTS := 2048

var connection: ENetConnection
var peer: ENetPacketPeer
var _hosting := false
var _linger_until := -1                     ## Time.get_ticks_msec() bound of a closing connection
var _resolving := IP.RESOLVER_INVALID_ID    ## the resolver queue item of the name `join` looks up
var _join_name := ""
var _join_port := 0
## Per poll, the datagrams the ENet host sent and received since the last one (its statistics).
var _datagrams_sent := TimeRing.new(DATAGRAM_SLOTS)
var _datagrams_received := TimeRing.new(DATAGRAM_SLOTS)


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


## Connects to `address` (a name or an IP) at `port`; CONNECTED once the host answers, FAILED when
## the name does not resolve or the host does not answer within JOIN_TIMEOUT_MS. A name is looked
## up in the background (IP's resolver queue): the connection starts from `poll` once it resolves.
func join(address: String, port: int) -> Error:
	if address.is_empty():
		return _fail("cannot resolve ''", ERR_CANT_RESOLVE)
	state = State.CONNECTING
	if address.is_valid_ip_address():
		return _connect(address, port)
	_resolving = IP.resolve_hostname_queue_item(address)
	if _resolving == IP.RESOLVER_INVALID_ID:
		return _fail("cannot resolve '%s'" % address, ERR_CANT_RESOLVE)
	_join_name = address
	_join_port = port
	return OK


func _connect(ip: String, port: int) -> Error:
	connection = ENetConnection.new()
	var err := connection.create_host(1, CHANNELS)
	if err != OK:
		connection = null
		return _fail("cannot open a UDP socket (%s)" % error_string(err), err)
	peer = connection.connect_to_host(ip, port, CHANNELS)
	if peer == null:
		_destroy()
		return _fail("cannot connect to %s:%d" % [ip, port], ERR_CANT_CONNECT)
	peer.set_timeout(PEER_TIMEOUT_LIMIT, JOIN_TIMEOUT_MS, JOIN_TIMEOUT_MS)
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
	if _resolving != IP.RESOLVER_INVALID_ID:
		_poll_resolve()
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
	if connection != null:
		var now := Time.get_ticks_msec()
		_datagrams_sent.add(now, int(connection.pop_statistic(ENetConnection.HOST_TOTAL_SENT_PACKETS)))
		_datagrams_received.add(now, int(connection.pop_statistic(ENetConnection.HOST_TOTAL_RECEIVED_PACKETS)))
	return packets


func datagrams_within(span_ms: int) -> Vector2i:
	var since := Time.get_ticks_msec() - span_ms
	return Vector2i(_datagrams_sent.count_after(since), _datagrams_received.count_after(since))


func close() -> void:
	_stop_resolving()
	if connection != null:
		if peer != null and state == State.CONNECTED:
			peer.peer_disconnect_later()
			connection.flush()
			_linger_until = Time.get_ticks_msec() + LINGER_MS
		else:
			_destroy()
	if state == State.CONNECTING or state == State.CONNECTED:
		state = State.CLOSED


## The name lookup of `join`: the connection starts once it is done, FAILED when it fails.
func _poll_resolve() -> void:
	var status := IP.get_resolve_item_status(_resolving)
	if status == IP.RESOLVER_STATUS_WAITING:
		return
	var ip := IP.get_resolve_item_address(_resolving) if status == IP.RESOLVER_STATUS_DONE else ""
	_stop_resolving()
	if ip.is_empty():
		_fail("cannot resolve '%s'" % _join_name, ERR_CANT_RESOLVE)
	else:
		_connect(ip, _join_port)


func _stop_resolving() -> void:
	if _resolving != IP.RESOLVER_INVALID_ID:
		IP.erase_resolve_item(_resolving)
		_resolving = IP.RESOLVER_INVALID_ID


func _send(channel: int, bytes: PackedByteArray, flags: int) -> void:
	if state != State.CONNECTED or peer == null:
		return
	var err := peer.send(channel, bytes, flags)
	if err != OK:
		send_errors += 1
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
