extends TestSuite
## The autoload Net's own logic (NetPlay): the address a player types, the local addresses shown
## to the other player, the message for each way a session or an attempt ends, and a host that
## waits for the next player when one leaves before the start.

const WAIT_MS := 5000                      ## a stage of the ENet test (the host listens again after CLOSING_MS)
const SLEEP_MS := 1


## Whether a host goes on waiting after a session ended: only a player who connected and left
## before START, by any end but this side's own quit or failure.
func test_rehosts() -> void:
	var Reason := NetSession.EndReason
	var cases := [
		# [host, connected, started, end reason, ended by the peer, rehosts, why]
		[true, true, false, Reason.INCOMPATIBLE, false, true, "refused at HELLO"],
		[true, true, false, Reason.INCOMPATIBLE, true, true, "refused by the joiner"],
		[true, true, false, Reason.LOST, false, true, "a silent joiner"],
		[true, true, false, Reason.PROTOCOL, false, true, "malformed packets"],
		[true, true, false, Reason.QUIT, true, true, "the joiner cancelled"],
		[true, true, false, Reason.QUIT, false, false, "this side's cancel"],
		[true, true, false, Reason.FAILED, false, false, "this side's own failure: it would fail again"],
		[true, true, false, Reason.FAILED, true, true, "the joiner's failure"],
		[true, false, false, Reason.FAILED, false, false, "no player connected"],
		[true, true, true, Reason.LOST, false, false, "after START: back to the offline game"],
		[false, true, false, Reason.INCOMPATIBLE, false, false, "a joiner"],
	]
	var link := LoopbackTransport.Link.new()
	for c: Array in cases:
		var s := NetSession.new(LoopbackTransport.pair(link)[0], c[0] as bool, NetProtocol.Hello.new())
		s.connected = c[1] as bool
		if c[2] as bool:
			s.start_message = NetProtocol.Start.new()
		s.end_reason = c[3] as NetSession.EndReason
		s.ended_by_peer = c[4] as bool
		expect_equal(NetPlay.rehosts(s), c[5], c[6] as String)


## Over ENet: a joiner refused at HELLO leaves the host waiting, which listens on the same port
## again and takes the next player; this side's cancel stops it.
func test_host_waits_again_after_a_refused_player() -> void:
	var probe := EnetTransport.new()
	if probe.host(0) != OK:
		skip("no UDP socket: " + probe.error_text)
		return
	var port := probe.local_port()
	probe.close()
	var hello := NetProtocol.Hello.new()
	hello.source = "jp_rev1"
	hello.ja_digest.fill(1)
	var net := NetPlay.new()
	net.use_upnp = false
	net.costs_path = ""
	net._hello = hello
	net.host(port)
	if net.session == null:
		skip("cannot listen on UDP port %d: %s" % [port, net.connect_error])
		net.free()
		return
	var other := NetProtocol.Hello.new()
	other.source = "usa"
	other.ja_digest.fill(1)
	var refused := EnetTransport.new()
	refused.join("127.0.0.1", port)
	var joiner := NetSession.new(refused, false, other)
	joiner.begin(Time.get_ticks_msec())
	_pump(net, [joiner], func() -> bool: return net.end_reason != NetSession.EndReason.NONE)
	expect_equal(net.end_reason, NetSession.EndReason.INCOMPATIBLE, "the joiner was refused")
	expect(net.hosting(), "still hosting while the port is let go")
	expect_equal(net.phase(), NetPlay.Phase.HOSTING)
	_pump(net, [joiner], func() -> bool: return net.session != null)
	if not expect(net.session != null, "listening again"):
		net.free()
		return
	expect_equal(net.session.state, NetSession.State.CONNECTING, "waiting for the next player")
	# The next player connects; it says nothing, so the host stays at the handshake.
	var next := EnetTransport.new()
	next.join("127.0.0.1", port)
	_pump(net, [], func() -> bool:
		next.poll()
		return net.phase() == NetPlay.Phase.HANDSHAKE)
	expect_equal(net.phase(), NetPlay.Phase.HANDSHAKE, "the next player connected on the same port")
	net.cancel()
	expect_equal(net.phase(), NetPlay.Phase.IDLE, "this side's cancel stops hosting")
	expect(not net.hosting(), "and it does not wait again")
	next.close()
	net.free()


## A build that does not know its code (exported without the digest plugin) hosts and joins nothing.
func test_no_code_digest_no_session() -> void:
	var net := NetPlay.new()
	net.use_upnp = false
	net.costs_path = ""
	var called := [false]
	net._queued = func() -> void: called[0] = true
	net._digest_thread = Thread.new()
	net._digest_thread.start(func() -> Dictionary: return {"code": PackedByteArray()})
	while net._digest_thread.is_alive():
		OS.delay_msec(SLEEP_MS)
	net._poll_digest()
	expect(not (called[0] as bool), "neither the host nor the join goes on")
	expect(net._hello == null, "no HELLO")
	expect(net.connect_error.contains("own code"), "the reason: %s" % net.connect_error)
	expect_equal(net.phase(), NetPlay.Phase.IDLE)
	net.free()


## Ticks Net and the sessions until `done` holds or WAIT_MS passes.
static func _pump(net: NetPlay, sessions: Array[NetSession], done: Callable) -> void:
	var until := Time.get_ticks_msec() + WAIT_MS
	while Time.get_ticks_msec() < until and not (done.call() as bool):
		net._physics_process(0.0)
		for s in sessions:
			s.poll(Time.get_ticks_msec())
		OS.delay_msec(SLEEP_MS)


func test_parse_address() -> void:
	var cases := [
		["example.org", ["example.org", 31313]],
		[" example.org:4000 ", ["example.org", 4000]],
		["192.168.1.5:31400", ["192.168.1.5", 31400]],
		["192.168.1.5:0", ["192.168.1.5", -1]],
		["192.168.1.5:70000", ["192.168.1.5", -1]],
		["host:port", ["host:port", -1]],
		["::1", ["::1", 31313]],
		["", ["", 31313]],
	]
	for c: Array in cases:
		expect_equal(NetPlay.parse_address(c[0] as String, NetPlay.DEFAULT_PORT), c[1], "'%s'" % c[0])


func test_lan_addresses() -> void:
	for a: String in Net.lan_addresses():
		expect(a.is_valid_ip_address() and a.count(".") == 3, "%s is IPv4" % a)
		expect(not a.begins_with("127.") and not a.begins_with("169.254."), "%s is no loopback or link-local address" % a)


func test_end_messages() -> void:
	var saved := [Net.end_reason, Net.end_detail, Net.ended_by_peer, Net.connect_error]
	Net.connect_error = ""
	Net.end_detail = "the game data differ"
	var expected := {
		NetSession.EndReason.NONE: "",
		NetSession.EndReason.NORMAL: tr("NET_END_NORMAL"),
		NetSession.EndReason.LOST: tr("NET_END_LOST"),
		NetSession.EndReason.PROTOCOL: tr("NET_END_PROTOCOL"),
		NetSession.EndReason.INCOMPATIBLE: tr("NET_END_INCOMPATIBLE") % "the game data differ",
		NetSession.EndReason.FAILED: tr("NET_END_FAILED") % "the game data differ",
	}
	for reason: int in expected:
		Net.end_reason = reason as NetSession.EndReason
		expect_equal(Net.end_message(), expected[reason], "reason %d" % reason)
	Net.end_reason = NetSession.EndReason.QUIT
	Net.ended_by_peer = false
	expect_equal(Net.end_message(), "", "this side's own quit says nothing")
	Net.ended_by_peer = true
	expect_equal(Net.end_message(), tr("NET_END_QUIT"), "the other side left")
	Net.end_reason = NetSession.EndReason.INCOMPATIBLE
	expect_equal(Net.end_message(), tr("NET_END_INCOMPATIBLE_PEER"), "refused by the other side")
	Net.end_reason = NetSession.EndReason.DESYNC
	expect(Net.end_message().contains(ProjectSettings.globalize_path(Net.log_path)), "a desync names its log")
	Net.connect_error = "cannot listen on UDP port 1"
	expect_equal(Net.end_message(), tr("NET_END_FAILED") % "cannot listen on UDP port 1", "a failure before the session")
	Net.end_reason = saved[0] as NetSession.EndReason
	Net.end_detail = saved[1] as String
	Net.ended_by_peer = saved[2] as bool
	Net.connect_error = saved[3] as String
