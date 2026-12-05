extends TestSuite
## `--net-lag`'s LagTransport: what one side sends arrives the delay later, in order; its
## unreliable packets are lost at the rate asked, the reliable ones never; closing sends what is
## held at once; the option's text, and NetPlay's `--net-lag` and `--net-rollback`.

var _now := 0


func test_delay_keeps_order() -> void:
	var ends := _pair()
	var lagged := LagTransport.new(ends[0], 50, 0.0)
	lagged.clock = func() -> int: return _now
	expect_equal(lagged.state, NetTransport.State.CONNECTED, "mirrors the inner transport's state")
	lagged.send_reliable(PackedByteArray([1]))
	lagged.send_unreliable(PackedByteArray([2]))
	_now = 20
	lagged.send_reliable(PackedByteArray([3]))
	_now = 49
	lagged.poll()
	expect(ends[1].poll().is_empty(), "nothing before the delay")
	_now = 50
	lagged.poll()
	expect_equal(_bytes(ends[1].poll()), [1, 2], "the first two at 50 ms")
	_now = 70
	lagged.poll()
	expect_equal(_bytes(ends[1].poll()), [3], "the third at 70 ms")


func test_loss_spares_reliable_packets() -> void:
	var ends := _pair()
	var lagged := LagTransport.new(ends[0], 0, 1.0)
	lagged.clock = func() -> int: return _now
	for i in 10:
		lagged.send_unreliable(PackedByteArray([i]))
	lagged.send_reliable(PackedByteArray([99]))
	lagged.poll()
	expect_equal(_bytes(ends[1].poll()), [99], "only the reliable packet")
	var some := LagTransport.new(_pair()[0], 0, 0.5)
	some.rng.seed = 7
	var kept := 0
	for i in 1000:
		some.send_unreliable(PackedByteArray([0]))
	kept = some._held.size()
	expect(kept > 400 and kept < 600, "about half kept (%d)" % kept)


func test_close_sends_what_is_held() -> void:
	var ends := _pair()
	var lagged := LagTransport.new(ends[0], 1000, 0.0)
	lagged.clock = func() -> int: return _now
	lagged.send_reliable(PackedByteArray([5]))
	lagged.close()
	expect_equal(_bytes(ends[1].poll()), [5], "the held packet left on close")
	expect_equal(lagged.state, NetTransport.State.CLOSED)


func test_parse() -> void:
	expect_equal(LagTransport.parse("80"), [80, 0.0])
	expect_equal(LagTransport.parse("60,0.05"), [60, 0.05])
	expect_equal(LagTransport.parse("60,5"), [60, 0.05], "a percentage")
	for bad: String in ["", "x", "-1", "10,", "10,abc", "10,200", "1,2,3"]:
		expect(LagTransport.parse(bad).is_empty(), "'%s' is not an option" % bad)


func test_options() -> void:
	var net := NetPlay.new()
	net._parse_arguments(PackedStringArray(["--net-lag=80,5", "--net-rollback=off"]))
	expect_equal(net.lag_ms, 80)
	expect(is_equal_approx(net.lag_loss, 0.05), "5 % lost")
	expect(not Settings.flag("net_rollback"), "Rollback off for the session")
	expect(net._lagged(_pair()[0]) is LagTransport, "the transport behind the lag")
	Settings.session.erase("net_rollback")
	var plain := NetPlay.new()
	var t := _pair()[0]
	expect(plain._lagged(t) == t, "no lag asked: the transport itself")
	net.free()
	plain.free()


func _pair() -> Array[LoopbackTransport]:
	var ends := LoopbackTransport.pair(LoopbackTransport.Link.new())
	for t in ends:
		t.poll()
	return ends


static func _bytes(packets: Array[PackedByteArray]) -> Array[int]:
	var out: Array[int] = []
	for p in packets:
		out.append(p[0])
	return out
