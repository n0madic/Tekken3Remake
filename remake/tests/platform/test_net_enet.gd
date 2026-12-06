extends TestSuite
## EnetTransport over the loopback interface, alone and under two NetSessions. Real sockets and
## real time: each wait is bounded, and the suite is skipped where UDP cannot be bound.

const WAIT_MS := 3000
const RESOLVE_WAIT_MS := 10000             ## an unknown name's lookup (the system's resolver)
const SLEEP_MS := 1


## A host listening on a port the system picks, or null (and the test skipped).
func _host() -> EnetTransport:
	var host := EnetTransport.new()
	if host.host(0) != OK:
		skip("no UDP socket: " + host.error_text)
		return null
	return host


## Polls the transports until `done` holds or WAIT_MS passes; the packets each one received.
static func _pump(transports: Array[EnetTransport], done: Callable) -> Array[Array]:
	var received: Array[Array] = []
	for t in transports:
		received.append([])
	var until := Time.get_ticks_msec() + WAIT_MS
	while Time.get_ticks_msec() < until and not (done.call(received) as bool):
		for i in transports.size():
			received[i].append_array(transports[i].poll())
		OS.delay_msec(SLEEP_MS)
	return received


func test_transport_connects_carries_and_closes() -> void:
	var host := _host()
	if host == null:
		return
	var client := EnetTransport.new()
	expect_equal(client.join("127.0.0.1", host.local_port()), OK, "join")
	var pair: Array[EnetTransport] = [host, client]
	_pump(pair, func(_r: Array[Array]) -> bool:
		return host.state == NetTransport.State.CONNECTED and client.state == NetTransport.State.CONNECTED)
	if not expect(host.state == NetTransport.State.CONNECTED and client.state == NetTransport.State.CONNECTED, "connected"):
		return
	for i in 3:
		client.send_reliable(PackedByteArray([1, i]))
	client.send_unreliable(PackedByteArray([2]))
	host.send_reliable(PackedByteArray([3]))
	var got := _pump(pair, func(r: Array[Array]) -> bool:
		return r[0].size() >= 4 and r[1].size() >= 1)
	var reliable: Array = got[0].filter(func(p: PackedByteArray) -> bool: return p[0] == 1)
	expect_equal(reliable, [PackedByteArray([1, 0]), PackedByteArray([1, 1]), PackedByteArray([1, 2])], "reliable packets in order")
	expect(got[0].has(PackedByteArray([2])), "the unreliable packet (no loss on loopback)")
	expect_equal(got[1], [PackedByteArray([3])], "the other way")
	for t: EnetTransport in pair:
		var datagrams := t.datagrams_within(WAIT_MS * 3)
		expect(datagrams.x > 0 and datagrams.y > 0, "the socket's datagrams counted: %s" % datagrams)
	client.close()
	expect_equal(client.state, NetTransport.State.CLOSED, "closed at once")
	_pump(pair, func(_r: Array[Array]) -> bool: return host.state == NetTransport.State.CLOSED)
	expect_equal(host.state, NetTransport.State.CLOSED, "the host sees the disconnection")
	host.close()


func test_join_failures() -> void:
	var nobody := EnetTransport.new()
	expect_equal(nobody.join("", 31313), ERR_CANT_RESOLVE, "no address")
	expect_equal(nobody.state, NetTransport.State.FAILED)
	expect(not nobody.error_text.is_empty(), "a reason")


## A name is looked up in the background: `join` returns at once, CONNECTING, and the connection
## follows the lookup; a name that does not resolve fails the same way, from `poll`.
func test_join_by_name() -> void:
	var host := _host()
	if host == null:
		return
	var client := EnetTransport.new()
	expect_equal(client.join("localhost", host.local_port()), OK, "join returns at once")
	expect_equal(client.state, NetTransport.State.CONNECTING, "while the name resolves")
	var pair: Array[EnetTransport] = [host, client]
	_pump(pair, func(_r: Array[Array]) -> bool:
		return host.state == NetTransport.State.CONNECTED and client.state == NetTransport.State.CONNECTED)
	expect_equal(client.state, NetTransport.State.CONNECTED, "connected by name")
	client.close()
	host.close()
	var nowhere := EnetTransport.new()
	expect_equal(nowhere.join("nowhere.invalid", 31313), OK, "a lookup started")
	var until := Time.get_ticks_msec() + RESOLVE_WAIT_MS
	while nowhere.state == NetTransport.State.CONNECTING and Time.get_ticks_msec() < until:
		nowhere.poll()
		OS.delay_msec(SLEEP_MS)
	if nowhere.state == NetTransport.State.CONNECTING:
		nowhere.close()
		skip("the system's resolver did not answer within %d ms" % RESOLVE_WAIT_MS)
		return
	expect_equal(nowhere.state, NetTransport.State.FAILED, "an unknown name fails")
	expect(nowhere.error_text.contains("nowhere.invalid"), "naming it: %s" % nowhere.error_text)


func test_two_sessions_over_enet() -> void:
	var host_end := _host()
	if host_end == null:
		return
	var client_end := EnetTransport.new()
	client_end.join("127.0.0.1", host_end.local_port())
	var hello := NetProtocol.Hello.new()
	hello.source = "jp_rev1"
	hello.ja_digest.fill(1)
	var config := NetProtocol.Start.new()
	config.seed = 99
	var sessions: Array[NetSession] = [NetSession.new(host_end, true, hello, config), NetSession.new(client_end, false, hello)]
	sessions[0].forced_delay = 2
	var delivered: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
	var until := Time.get_ticks_msec() + WAIT_MS
	for s in sessions:
		s.begin(Time.get_ticks_msec())
	while Time.get_ticks_msec() < until and (delivered[0].size() < 360 or delivered[1].size() < 360):
		for i in 2:
			var s := sessions[i]
			s.poll(Time.get_ticks_msec())
			if s.state == NetSession.State.STARTING:
				s.ready(7)
			if s.state == NetSession.State.RUNNING:
				delivered[i].append_array(s.advance((delivered[i].size() * 37 + i) & 0xFFFF))
		OS.delay_msec(SLEEP_MS)
	expect(delivered[0].size() >= 360 and delivered[1].size() >= 360, "120 frames each")
	var count := mini(delivered[0].size(), delivered[1].size())
	expect_equal(delivered[0].slice(0, count), delivered[1].slice(0, count), "the same pads on both sides")
	sessions[1].end(NetSession.EndReason.QUIT)
	until = Time.get_ticks_msec() + WAIT_MS
	while Time.get_ticks_msec() < until and sessions[0].state != NetSession.State.ENDED:
		for s in sessions:
			s.poll(Time.get_ticks_msec())
		OS.delay_msec(SLEEP_MS)
	expect_equal(sessions[0].end_reason, NetSession.EndReason.QUIT, "the BYE arrived")
	expect(sessions[0].ended_by_peer, "ended by the client")
	sessions[0].end(NetSession.EndReason.QUIT)
