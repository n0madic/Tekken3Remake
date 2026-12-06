extends TestSuite
## Netplay sessions: two NetSessions over a seeded in-memory link (LoopbackTransport), from the
## handshake through lockstep or rollback to their end.

const LOG_PATH := "user://test_net_session_log.bin"
const ESCAPE_CHANCE := 0.02
const ROAM_MS := 10000                     ## a Wi-Fi roam's outage, longer than the 5 s that ended sessions


## One side: its session and what the test fed it and got from it.
class TestSide:
	extends RefCounted
	var session: NetSession
	var rng := RandomNumberGenerator.new()
	var delivered := PackedInt32Array()    ## per frame: player 1 pad, player 2 pad, Escape mask
	var recorded: Dictionary[int, int] = {}    ## frame → the local word it was given
	var active := true                     ## false: the process is frozen (no poll, no advance)
	var slow_every := 0                    ## > 0: leaves out every n-th tick (a slow machine)
	var skips := 0
	var stalls := 0
	var digest := 0                        ## a stand-in StateDigest over the delivered pads
	var corrupt_at := -1                   ## frame whose digest this side gets wrong
	var ready_digest := 1
	var by_steps := false                  ## drives the session by advance's steps, not `advance`
	var records_wrong := 0                 ## ticks where `records_local` disagreed with `recorded`
	# Rollback: `delivered` is the confirmed stream, `live` the live flow's.
	var live: Dictionary[int, PackedInt32Array] = {}   ## frame → the pads the live flow last stepped it with
	var live_limit := -1                   ## >= 0: no live frame from this one on
	var rollbacks := 0
	var deepest := 0                       ## the most live frames stepped again at once
	var ahead := 0                         ## the most live frames past `confirmed()`

	func frames() -> int:
		return delivered.size() / 3


## Two sides over one link, and the clock.
class TestNet:
	extends RefCounted
	var link: LoopbackTransport.Link
	var ends: Array[LoopbackTransport] = []
	var host: TestSide
	var client: TestSide
	var now := 0
	var ticks := 0

	func sides() -> Array[TestSide]:
		return [host, client]

	## One 60 Hz tick (16 or 17 ms; `step_ms` when given) of both sides.
	func tick(step_ms := 0) -> void:
		ticks += 1
		now += step_ms if step_ms > 0 else ticks * 1000 / 60 - (ticks - 1) * 1000 / 60
		link.now_ms = now
		for side: TestSide in sides():
			_tick(side)

	func _tick(side: TestSide) -> void:
		if not side.active:
			return
		var s := side.session
		s.poll(now)
		if s.state == NetSession.State.STARTING:
			s.ready(side.ready_digest)
		if s.state != NetSession.State.RUNNING:
			return
		if side.slow_every > 0 and ticks % side.slow_every == 0:
			return
		var skip := s.should_skip_tick()
		if skip:
			side.skips += 1
			if not s.rollback:
				return
		var word := side.rng.randi() & NetProtocol.PAD_MASK
		if side.rng.randf() < ESCAPE_CHANCE:
			word |= NetProtocol.ESCAPE_BIT
		var records := not side.recorded.has(s.frame + s.delay)
		if records:
			side.recorded[s.frame + s.delay] = word
		if s.records_local() != records:
			side.records_wrong += 1
		if s.rollback:
			_tick_rollback(side, s, word, skip)
			return
		var pads := _by_steps(s, word) if side.by_steps else s.advance(word)
		if pads.is_empty():
			side.stalls += 1
			return
		_deliver(side, s, pads)

	## The next confirmed frame's pads, and its checkpoint.
	static func _deliver(side: TestSide, s: NetSession, pads: PackedInt32Array) -> void:
		side.delivered.append_array(pads)
		side.digest = hash([side.digest, pads])
		var f := side.frames()
		if f % NetSession.CHECKPOINT_INTERVAL == 0:
			s.checkpoint(f, side.digest ^ (1 if f == side.corrupt_at else 0))

	## A rollback side's tick, as NetRollback does it: the confirmed stream steps the frames with
	## both words up to the live flow's; a misprediction makes the live flow the confirmed one (the
	## copy) and steps it again up to where it was; then one new live frame if the window allows
	## (not on a tick the pace leaves out).
	static func _tick_rollback(side: TestSide, s: NetSession, word: int, skip: bool) -> void:
		s.add_local(word)
		s.exchange()
		var mismatch := s.take_mismatch()
		while side.frames() < mini(s.confirmed(), s.frame):
			_deliver(side, s, s.pads(side.frames()))
		s.set_stepped(side.frames())
		if mismatch >= 0:
			side.rollbacks += 1
			side.deepest = maxi(side.deepest, s.frame - side.frames())
			for f: int in side.live.keys():
				if f < side.frames():
					side.live.erase(f)
			for f in range(side.frames(), s.frame):
				side.live[f] = s.live_pads(f)
		if skip or (side.live_limit >= 0 and s.frame >= side.live_limit):
			return
		if not s.can_step(s.frame):
			s.stall()
			side.stalls += 1
			return
		side.live[s.frame] = s.live_pads(s.frame)
		s.set_frame(s.frame + 1)
		side.ahead = maxi(side.ahead, s.frame - s.confirmed())

	## `advance` taken apart: the steps a rollback session calls one by one.
	static func _by_steps(s: NetSession, word: int) -> PackedInt32Array:
		s.add_local(word)
		s.exchange()
		if not s.can_step(s.frame):
			s.stall()
			return PackedInt32Array()
		var pads := s.pads(s.frame)
		s.set_frame(s.frame + 1)
		return pads

	func run(count: int, step_ms := 0) -> void:
		for i in count:
			tick(step_ms)

	## Ticks until `done` holds (at most `limit` ticks); whether it did.
	func run_until(done: Callable, limit := 2000, step_ms := 0) -> bool:
		for i in limit:
			if done.call():
				return true
			tick(step_ms)
		return done.call() as bool

	func both(s: NetSession.State) -> bool:
		return host.session.state == s and client.session.state == s


static func _digest(fill: int) -> PackedByteArray:
	var d := PackedByteArray()
	d.resize(NetProtocol.DIGEST_SIZE)
	d.fill(fill)
	return d


static func _hello(ja := 2, en := 3, source := "jp_rev1", sim := 1, prediction := 0, code := 5) -> NetProtocol.Hello:
	var m := NetProtocol.Hello.new()
	m.source = source
	m.sim_digest = _digest(sim)
	m.ja_digest = _digest(ja)
	m.en_digest = _digest(en)
	m.code_digest = _digest(code)
	m.prediction = prediction
	return m


static func _config(english := false, rollback := false) -> NetProtocol.Start:
	var m := NetProtocol.Start.new()
	m.seed = 0x12345678
	m.english = english
	m.rollback = rollback
	m.rules = 0x5A5
	for i in m.progress.size():
		m.progress[i] = (i * 31) & 0xFF
	return m


## A bad network: 30 ms ± 20, a fifth of the input packets lost, some duplicated or held back.
static func _bad_link(seed := 11) -> LoopbackTransport.Link:
	var link := LoopbackTransport.Link.new(seed)
	link.latency_ms = 30
	link.jitter_ms = 20
	link.loss = 0.2
	link.duplicate = 0.1
	link.reorder = 0.1
	return link


## 50 ms one way, steady: a round trip that asks for a few frames of delay.
static func _slow_link() -> LoopbackTransport.Link:
	var link := LoopbackTransport.Link.new()
	link.latency_ms = 50
	return link


## 40 ms one way, steady at the handshake; from 2 s on the packets sent in the first 35 ms of every
## second are held to its end (Wi-Fi's power save).
static func _burst_link() -> LoopbackTransport.Link:
	var link := LoopbackTransport.Link.new()
	link.latency_ms = 40
	link.burst_every_ms = 1000
	link.burst_ms = 35
	link.burst_from_ms = 2000
	return link


static func _net(link: LoopbackTransport.Link, host_hello := _hello(), client_hello := _hello(),
		config := _config(), forced_delay := 0) -> TestNet:
	var net := TestNet.new()
	net.link = link
	net.ends = LoopbackTransport.pair(link)
	net.host = TestSide.new()
	net.host.session = NetSession.new(net.ends[0], true, host_hello, config)
	net.host.session.forced_delay = forced_delay
	net.host.rng.seed = 101
	net.client = TestSide.new()
	net.client.session = NetSession.new(net.ends[1], false, client_hello)
	net.client.rng.seed = 202
	for side: TestSide in net.sides():
		side.session.begin(0)
	return net


## A running session over `link` (both READY with the same digest).
func _running(link: LoopbackTransport.Link, forced_delay := 0) -> TestNet:
	var net := _net(link, _hello(), _hello(), _config(), forced_delay)
	expect(net.run_until(net.both.bind(NetSession.State.RUNNING)), "both sides run")
	return net


## A running session that asks for rollback, with these predictions in the sides' HELLO.
func _rollback(link: LoopbackTransport.Link, host_prediction: int, client_prediction: int,
		forced_delay := 0) -> TestNet:
	var net := _net(link, _hello(2, 3, "jp_rev1", 1, host_prediction), _hello(2, 3, "jp_rev1", 1, client_prediction),
		_config(false, true), forced_delay)
	expect(net.run_until(net.both.bind(NetSession.State.RUNNING)), "both sides run")
	return net


## Stops both live flows at one frame and runs until the confirmed streams reach it; whether they did.
func _settle(net: TestNet) -> bool:
	var limit := maxi(net.host.session.frame, net.client.session.frame)
	for side: TestSide in net.sides():
		side.live_limit = limit
	return net.run_until(func() -> bool: return net.host.frames() == limit and net.client.frames() == limit, 600)


## Every live frame the confirmed stream has reached was stepped last with the real pads: no
## misprediction went unnoticed.
func _expect_live_corrected(side: TestSide) -> void:
	for f: int in side.live.keys():
		if f < side.frames() and side.live[f] != side.delivered.slice(f * 3, f * 3 + 3):
			failures.append("player %d's live frame %d kept %s, the real pads are %s" % [side.session.local_player + 1,
				f, side.live[f], side.delivered.slice(f * 3, f * 3 + 3)])
			return


## An INPUT from the other side as a test writes it: `words` from frame `first`.
static func _input(first: int, words: PackedInt32Array, next_frame: int) -> PackedByteArray:
	var m := NetProtocol.InputFrames.new()
	m.first = first
	m.words = words
	m.next_frame = next_frame
	return NetProtocol.encode(m)


## Both sides delivered the same pads; the first `delay` frames are zeros; every later frame
## carries the words the sides were given `delay` frames earlier.
func _expect_lockstep(net: TestNet) -> void:
	var count := mini(net.host.frames(), net.client.frames())
	expect_equal(net.host.delivered.slice(0, count * 3), net.client.delivered.slice(0, count * 3), "identical pads on both sides")
	var delay := net.host.session.delay
	expect_equal(net.client.session.delay, delay, "one delay")
	for side: TestSide in net.sides():
		var local := side.session.local_player
		for f in side.frames():
			var pad := side.delivered[f * 3 + local]
			var escape := (side.delivered[f * 3 + 2] >> local) & 1
			if f < delay:
				expect_equal(side.delivered.slice(f * 3, f * 3 + 3), PackedInt32Array([0, 0, 0]), "frame %d is empty" % f)
				continue
			var word := side.recorded[f]
			if pad != word & NetProtocol.PAD_MASK or escape != int(word & NetProtocol.ESCAPE_BIT != 0):
				failures.append("player %d's frame %d: %x, given %x" % [local + 1, f, pad | escape << 16, word])
				return


func test_compatible_handshake_agrees_on_the_start() -> void:
	var net := _net(_bad_link(), _hello(), _hello(), _config(true))
	expect(net.run_until(net.both.bind(NetSession.State.RUNNING)), "both sides run")
	var a := net.host.session.start_message
	var b := net.client.session.start_message
	if a == null or b == null:
		failures.append("no START")
		return
	expect_equal(NetProtocol.encode(b), NetProtocol.encode(a), "the client got the host's START")
	expect_equal(b.seed, 0x12345678)
	expect_equal(b.rules, 0x5A5)
	expect_equal(b.progress, _config().progress)
	expect_equal(b.english, true, "the host's preferred language")
	expect_equal(net.host.session.local_player, 0)
	expect_equal(net.client.session.local_player, 1)
	expect(net.client.session.peer_hello != null and net.host.session.peer_hello != null, "both HELLOs kept")


func test_text_language_choice() -> void:
	# [host ja, host en, client ja, client en, host prefers English, chosen English (-1 = refused)]
	var cases: Array[Array] = [
		[2, 3, 2, 3, true, 1],
		[2, 3, 2, 3, false, 0],
		[2, 3, 2, 0, true, 0],          # the client has no English: the common Japanese
		[2, 0, 2, 3, true, 0],          # the host prefers what it lacks
		[2, 3, 0, 3, false, 1],
		[2, 3, 9, 3, false, 1],         # other Japanese move lists are not in common
		[2, 0, 0, 3, false, -1],
		[2, 0, 9, 0, true, -1],
	]
	for c: Array in cases:
		var net := _net(LoopbackTransport.Link.new(), _hello(c[0] as int, c[1] as int),
				_hello(c[2] as int, c[3] as int), _config(c[4] as bool))
		var expected := c[5] as int
		if expected < 0:
			net.run_until(net.both.bind(NetSession.State.ENDED), 200)
			for side: TestSide in net.sides():
				expect_equal(side.session.end_reason, NetSession.EndReason.INCOMPATIBLE, "%s: refused" % str(c))
			continue
		expect(net.run_until(net.both.bind(NetSession.State.RUNNING), 200), "%s: both run" % str(c))
		for side: TestSide in net.sides():
			var start := side.session.start_message
			expect(start != null and start.english == (expected == 1), "%s: English %d" % [str(c), expected])


func test_refused_on_source_code_data_and_version() -> void:
	var source := _net(LoopbackTransport.Link.new(), _hello(), _hello(2, 3, "usa"))
	source.run_until(source.both.bind(NetSession.State.ENDED), 200)
	var data := _net(LoopbackTransport.Link.new(), _hello(), _hello(2, 3, "jp_rev1", 7))
	data.run_until(data.both.bind(NetSession.State.ENDED), 200)
	var code := _net(LoopbackTransport.Link.new(), _hello(), _hello(2, 3, "jp_rev1", 1, 0, 9))
	code.run_until(code.both.bind(NetSession.State.ENDED), 200)
	for net: TestNet in [source, data, code]:
		for side: TestSide in net.sides():
			expect_equal(side.session.end_reason, NetSession.EndReason.INCOMPATIBLE, "refused")
	expect(source.host.session.end_detail.contains("usa"), "the detail names the other source")
	expect(data.client.session.end_detail.contains("data"), "the detail names the data")
	expect(code.host.session.end_detail.contains("build"), "the detail names the build: %s" % code.host.session.end_detail)
	# A peer of another protocol version.
	var link := LoopbackTransport.Link.new()
	var ends := LoopbackTransport.pair(link)
	var session := NetSession.new(ends[0], true, _hello(), _config())
	session.begin(0)
	session.poll(0)
	ends[1].poll()
	var hello := NetProtocol.encode(_hello())
	hello.encode_u16(4, NetProtocol.VERSION + 1)
	ends[1].send_reliable(hello)
	session.poll(0)
	expect_equal(session.end_reason, NetSession.EndReason.INCOMPATIBLE, "another version refused")
	expect(session.end_detail.contains("version"), "the detail names the version")


func test_delay_from_round_trip() -> void:
	expect_equal(NetSession.auto_delay(0, 0), 2, "a frame of jitter at least, plus one")
	expect_equal(NetSession.auto_delay(80, 0), 5, "40 ms one way and a frame of jitter: 4 frames, plus one")
	expect_equal(NetSession.auto_delay(80, 10), 5, "less jitter than a frame counts as a frame")
	expect_equal(NetSession.auto_delay(80, 30), 6)
	expect_equal(NetSession.auto_delay(1000, 0), NetProtocol.MAX_DELAY, "at most 8")
	# [one-way latency ms, jitter ms, expected delay (0 = the formula over the measurement)]
	for c: Array in [[40, 0, 5], [5, 0, 3], [200, 0, 8], [20, 30, 0]]:
		var link := LoopbackTransport.Link.new(5)
		link.latency_ms = c[0] as int
		link.jitter_ms = c[1] as int
		var net := _net(link)
		expect(net.run_until(net.both.bind(NetSession.State.RUNNING), 3000, 1), "%s: both run" % str(c))
		var host := net.host.session
		var expected := c[2] as int
		if expected == 0:
			expected = NetSession.auto_delay(host.rtt_ms, host.jitter_ms)
			expect(host.jitter_ms > 0, "%s: jitter measured" % str(c))
		expect_equal(host.delay, expected, "%s: delay (round trip %d ± %d)" % [str(c), host.rtt_ms, host.jitter_ms])
		expect_equal(net.client.session.delay, host.delay, "%s: the client's delay" % str(c))
	var forced := _running(LoopbackTransport.Link.new(), 3)
	expect_equal(forced.host.session.delay, 3, "a forced delay")
	expect_equal(forced.client.session.delay, 3, "a forced delay reaches the client")


## The measured delay leaves two frames or more over half the round trip, and a frame over its
## jitter, wherever it is below its ceiling. Before the jitter's floor a handshake whose pings all
## fell on one tick (83 ms ± 2 over Wi-Fi) left a frame and a half, and Wi-Fi's bursts took it.
func test_delay_margin() -> void:
	var thin: Array[String] = []
	for rtt: int in range(0, 241):
		for jitter: int in range(0, 41):
			var d := NetSession.auto_delay(rtt, jitter)
			var margin := d * NetSession.FRAME_MS - rtt * 0.5
			if d < NetProtocol.MAX_DELAY and (margin < 2.0 * NetSession.FRAME_MS - 0.001
					or margin < jitter + NetSession.FRAME_MS - 0.001):
				thin.append("%d ms ± %d: delay %d" % [rtt, jitter, d])
	expect(thin.is_empty(), "thin margins: %s" % ", ".join(thin.slice(0, 5)))
	expect_equal(NetSession.auto_delay(83, 2), 5, "the Wi-Fi handshake that stalled often (4 without the floor)")
	expect_equal(NetSession.auto_delay(100, 0), 5, "a round trip of six ticks exactly (4 without the floor)")
	expect_equal(NetSession.auto_delay(101, 0), 6, "a millisecond more: the next frame, a margin of three")


## A steady link whose packets Wi-Fi holds now and then (35 ms every second, from after the
## handshake, whose pings see a steady round trip): at the measured delay the session hardly stalls
## on them; a frame less, the margin the handshake's spread left before the floor, stalls on most.
func test_bursts_the_handshake_misses() -> void:
	var measured := _running(_burst_link())
	var host := measured.host.session
	expect(host.jitter_ms < NetSession.JITTER_FLOOR_MS, "the handshake saw a steady link (± %d)" % host.jitter_ms)
	expect(host.margin_ms() >= 2.0 * NetSession.FRAME_MS - 0.001, "a margin of two frames (%.1f ms)" % host.margin_ms())
	measured.run(1200)
	var thin := _running(_burst_link(), host.delay - 1)
	thin.run(1200)
	expect(measured.link.bursts > 0 and thin.link.bursts > 0, "packets were held")
	var at_measured := measured.host.stalls + measured.client.stalls
	var at_less := thin.host.stalls + thin.client.stalls
	# 18 bursts: 2 stalled ticks at the measured delay, 40 at a frame less.
	expect(at_measured <= 4, "delay %d: %d stalled ticks" % [host.delay, at_measured])
	expect(at_less > 20, "delay %d: %d stalled ticks" % [host.delay - 1, at_less])
	_expect_lockstep(measured)
	_expect_lockstep(thin)


## The round trips of the running session are counted for its closing statistics, next to the
## handshake's and the margin (with rollback's reduction).
func test_link_statistics() -> void:
	var net := _running(_slow_link())
	net.run(300)
	for side: TestSide in net.sides():
		var s := side.session
		expect(s.running_rtts.count > 200, "round trips in the session: %d" % s.running_rtts.count)
		expect(absf(s.running_rtts.fraction_ms(0.5) - s.start_rtt_ms) <= NetSession.FRAME_MS,
			"the session's median %.0f ms against the handshake's %d" % [s.running_rtts.fraction_ms(0.5), s.start_rtt_ms])
		expect(s.link_summary().begins_with("netplay: link: round trip %d ms ± %d at the start, in session p50 " % [
			s.start_rtt_ms, s.jitter_ms]), s.link_summary())
	var host := net.host.session
	expect(is_equal_approx(host.margin_ms(), host.delay * NetSession.FRAME_MS - host.start_rtt_ms * 0.5),
		"lockstep's margin: the delay's (%.1f ms)" % host.margin_ms())
	var uneven := _rollback(_slow_link(), 4, 0)
	var s := uneven.host.session
	expect_equal(s.delay, NetSession.auto_delay(s.rtt_ms, s.jitter_ms) - 2, "two frames less")
	expect(is_equal_approx(s.margin_ms(), (s.delay + 2) * NetSession.FRAME_MS - s.start_rtt_ms * 0.5),
		"rollback's margin: the measured delay's (%.1f ms)" % s.margin_ms())


func test_lockstep_over_a_bad_network() -> void:
	var link := _bad_link()
	var net := _running(link)
	net.run(1200)
	for side: TestSide in net.sides():
		expect_equal(side.session.state, NetSession.State.RUNNING, "still running")
		expect(side.frames() > 1000, "frames delivered: %d" % side.frames())
	expect(link.lost > 0 and link.duplicated > 0 and link.held_back > 0, "the network was bad")
	_expect_lockstep(net)


func test_lockstep_with_every_delay() -> void:
	for delay in range(1, NetProtocol.MAX_DELAY + 1):
		var net := _running(_bad_link(delay), delay)
		net.run(240)
		# 30 ± 20 ms one way asks for a delay of 5: below it the sides stall often but keep going.
		var least := 230 if delay >= 6 else 80
		expect(net.host.frames() > least, "delay %d: %d frames delivered" % [delay, net.host.frames()])
		_expect_lockstep(net)


func test_stall_while_the_peer_is_silent() -> void:
	var net := _running(LoopbackTransport.Link.new(), 4)
	net.run(120)
	net.client.active = false
	net.run(60)
	var host := net.host.session
	expect(host.stalled_ms() > NetSession.WAIT_MESSAGE_MS, "stalled for %d ms" % host.stalled_ms())
	expect(host.waiting(), "waiting for the opponent")
	var stalled_at := net.host.frames()
	net.run(30)
	expect_equal(net.host.frames(), stalled_at, "no frame without the peer's input")
	expect_equal(host.state, NetSession.State.RUNNING, "a stall is not an end")
	net.client.active = true
	net.run(120)
	expect(not host.waiting(), "running again")
	expect(net.host.frames() > stalled_at + 60, "frames delivered after the stall")
	_expect_lockstep(net)


## `advance` is its steps: a side driven by add_local, exchange, can_step, pads and set_frame plays
## the same lockstep over a bad network, and stalls and resumes the same way.
func test_lockstep_by_steps() -> void:
	var net := _running(_bad_link(23))
	net.client.by_steps = true
	net.run(300)
	net.host.active = false
	net.run(60)
	var client := net.client.session
	expect(client.waiting(), "the client waits for the silent host")
	expect(not client.can_step(client.frame) and client.confirmed() == client.frame, "at the last frame both words are here for")
	net.host.active = true
	net.run(300)
	expect(not client.waiting(), "running again")
	expect(net.client.frames() > 400, "frames after the stall: %d" % net.client.frames())
	for side: TestSide in net.sides():
		expect_equal(side.records_wrong, 0, "records_local says which tick records")
	_expect_lockstep(net)


func test_lost_when_the_peer_stops() -> void:
	var net := _running(LoopbackTransport.Link.new())
	net.run(60)
	net.client.active = false
	net.run(NetSession.LOST_MS * 60 / 1000 - 10)
	expect_equal(net.host.session.state, NetSession.State.RUNNING, "still waiting before LOST_MS")
	net.run(20)
	expect_equal(net.host.session.end_reason, NetSession.EndReason.LOST, "lost after LOST_MS")
	net.client.active = true
	net.run(10)
	expect_equal(net.client.session.state, NetSession.State.ENDED, "the frozen side learns it on waking")


## Before the session runs a silent side is given up sooner (SETUP_LOST_MS, not LOST_MS): a host
## whose peer vanished in the handshake hosts again as soon as before, and a side whose peer
## vanished while the start is under way waits no longer for its READY.
func test_lost_before_the_session_runs() -> void:
	var link := LoopbackTransport.Link.new()
	var ends := LoopbackTransport.pair(link)
	var session := NetSession.new(ends[0], true, _hello(), _config())
	session.begin(0)
	session.poll(0)
	expect_equal(session.state, NetSession.State.HANDSHAKE, "connected, the other side's HELLO missing")
	var now := 0
	while now < NetSession.SETUP_LOST_MS - 100:
		now += 17
		link.now_ms = now
		session.poll(now)
	expect_equal(session.state, NetSession.State.HANDSHAKE, "still waiting just before SETUP_LOST_MS")
	link.now_ms = NetSession.SETUP_LOST_MS + 1
	session.poll(NetSession.SETUP_LOST_MS + 1)
	expect_equal(session.end_reason, NetSession.EndReason.LOST, "the handshake is lost after SETUP_LOST_MS")
	expect_equal(session.end_detail, "no packets for %d s" % (NetSession.SETUP_LOST_MS / 1000), "and says so")

	var slow := LoopbackTransport.Link.new()
	slow.latency_ms = 50                   # the client goes before START reaches it: no READY
	var net := _net(slow)
	expect(net.run_until(func() -> bool: return net.host.session.state == NetSession.State.STARTING), "the host starts")
	net.client.active = false
	net.run(NetSession.SETUP_LOST_MS * 60 / 1000 - 10)
	expect_equal(net.host.session.state, NetSession.State.STARTING, "waiting for the READY before SETUP_LOST_MS")
	net.run(20)
	expect_equal(net.host.session.end_reason, NetSession.EndReason.LOST, "the start is lost after SETUP_LOST_MS")


## A phone roaming between a Wi-Fi mesh's access points was cut off both ways for more than 5 s
## (2026-12-06): such an outage stalls both sides, then the session runs on.
func test_a_roam_outage() -> void:
	var link := LoopbackTransport.Link.new()
	link.latency_ms = 20
	var net := _running(link)
	net.run(120)
	link.silent = true
	net.run(ROAM_MS * 60 / 1000)
	var stalled_at := net.client.frames()
	for side: TestSide in net.sides():
		expect_equal(side.session.state, NetSession.State.RUNNING, "still running after %d s without packets" % (ROAM_MS / 1000))
		expect(side.session.waiting(), "waiting for the other side")
	link.silent = false
	net.run(300)
	for side: TestSide in net.sides():
		expect_equal(side.session.state, NetSession.State.RUNNING, "running again")
		expect(not side.session.waiting(), "no longer waiting")
	expect(net.client.frames() > stalled_at + 200, "frames after the outage: %d" % (net.client.frames() - stalled_at))
	_expect_lockstep(net)


## A one-way outage, as two Wi-Fi sessions met: the host's packets stop reaching the client while the
## client's still reach the host. The client loses the session after LOST_MS, the host learns it
## from the client's BYE, and each side's closing statistics tell which way the packets stopped.
func test_packets_at_a_one_way_loss() -> void:
	var link := LoopbackTransport.Link.new()
	link.latency_ms = 20
	var net := _running(link)
	net.run(120)
	link.silent_to = 1
	expect(net.run_until(net.both.bind(NetSession.State.ENDED), NetSession.LOST_MS * 60 / 1000 + 60), "both ended")
	var client := net.client.session
	var host := net.host.session
	expect_equal(client.end_reason, NetSession.EndReason.LOST, "the client lost the session")
	expect(not client.ended_by_peer and host.ended_by_peer, "the host learnt it from the client")
	var span := NetSession.LOST_MS
	expect_equal(client.received_within(span), 0, "the client heard nothing over LOST_MS")
	expect(client.sent_within(span) > 250, "while it kept sending: %d inputs" % client.sent_within(span))
	expect(host.received_within(span) > 250, "the host kept hearing the client: %d packets" % host.received_within(span))
	expect(host.sent_within(span) > 250, "and kept sending: %d inputs" % host.sent_within(span))
	expect(client.traffic_summary().contains("in the last %d s 0 received and " % (span / 1000)), client.traffic_summary())
	expect(host.traffic_summary().contains("the last from the other side 0 ms ago"), host.traffic_summary())


func test_lost_when_the_connection_closes() -> void:
	var link := LoopbackTransport.Link.new()
	var net := _running(link)
	net.run(30)
	net.ends[1].close()
	net.run(5)
	expect_equal(net.host.session.end_reason, NetSession.EndReason.LOST, "a closed connection is lost")


func test_bye_ends_both_sides() -> void:
	var net := _running(_bad_link())
	net.run(90)
	net.host.session.end(NetSession.EndReason.QUIT)
	expect(net.run_until(net.both.bind(NetSession.State.ENDED), 60), "both ended")
	expect_equal(net.client.session.end_reason, NetSession.EndReason.QUIT, "the client learns the host quit")
	expect(net.client.session.ended_by_peer and not net.host.session.ended_by_peer, "who ended it")
	var normal := _running(_bad_link())
	normal.run(90)
	for side: TestSide in normal.sides():
		side.session.end(NetSession.EndReason.NORMAL)
	normal.run(30)
	for side: TestSide in normal.sides():
		expect_equal(side.session.end_reason, NetSession.EndReason.NORMAL, "a normal end on both sides")
		expect(not side.session.ended_by_peer, "each side ended by itself")


func test_desync_on_start_digest() -> void:
	var net := _net(_bad_link())
	net.client.ready_digest = 2
	expect(net.run_until(net.both.bind(NetSession.State.ENDED), 300), "both ended")
	for side: TestSide in net.sides():
		expect_equal(side.session.end_reason, NetSession.EndReason.DESYNC, "different start states")
		expect_equal(side.frames(), 0, "no frame ran")


func test_desync_on_checkpoint() -> void:
	var net := _running(_bad_link())
	net.client.corrupt_at = 120
	net.run(400)
	var details := PackedStringArray()
	for side: TestSide in net.sides():
		expect_equal(side.session.end_reason, NetSession.EndReason.DESYNC, "checkpoint mismatch")
		details.append(side.session.end_detail)
	expect(details.has("frame 120"), "the frame of the mismatch: %s" % str(details))
	var clean := _running(_bad_link())
	clean.run(400)
	expect(clean.both(NetSession.State.RUNNING), "equal checkpoints keep running")


func test_tick_skip_when_one_side_runs_ahead() -> void:
	var even := _running(LoopbackTransport.Link.new(), 4)
	even.link.latency_ms = 30
	even.run(300)                         # time to even out how the two sides started
	var settled := even.host.skips + even.client.skips
	even.run(600)
	expect_equal(even.host.skips + even.client.skips, settled, "no skip once both keep pace")
	var net := _running(LoopbackTransport.Link.new(), 4)
	net.client.slow_every = 4
	net.run(600)
	expect(net.host.skips > 0, "the side ahead skips ticks")
	expect_equal(net.client.skips, 0, "the side behind never skips")
	_expect_lockstep(net)


func test_malformed_packets() -> void:
	var link := LoopbackTransport.Link.new()
	var ends := LoopbackTransport.pair(link)
	var session := NetSession.new(ends[0], true, _hello(), _config())
	session.begin(0)
	session.poll(0)
	ends[1].poll()
	var garbage := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8])
	for i in NetSession.MALFORMED_LIMIT:
		ends[1].send_unreliable(garbage)
	ends[1].send_unreliable(NetProtocol.encode(NetProtocol.InputFrames.new()))   # a valid ping
	for i in NetSession.MALFORMED_LIMIT:
		ends[1].send_unreliable(garbage)
	session.poll(1)
	expect_equal(session.state, NetSession.State.HANDSHAKE, "a valid packet resets the count")
	ends[1].send_unreliable(garbage)
	session.poll(2)
	expect_equal(session.end_reason, NetSession.EndReason.PROTOCOL, "31 malformed packets in a row")
	expect_equal(session.dropped_packets, 2 * NetSession.MALFORMED_LIMIT + 1, "every one counted")
	expect(session.traffic_summary().contains("%d dropped (the first: undecodable packet)" % session.dropped_packets),
		session.traffic_summary())


## A held-back or duplicated INPUT carries an older ping: the echo keeps the latest one, or the
## other side would measure the round trip long by the time the packet was held back.
func test_older_ping_is_not_echoed() -> void:
	var link := LoopbackTransport.Link.new()
	var ends := LoopbackTransport.pair(link)
	var session := NetSession.new(ends[0], true, _hello(), _config())
	session.begin(0)
	session.poll(0)
	ends[1].poll()
	for ping: int in [500, 300]:
		var m := NetProtocol.InputFrames.new()
		m.ping_ms = ping
		ends[1].send_unreliable(NetProtocol.encode(m))
	session.poll(0)
	expect_equal(session._peer_ping, 500, "the later ping kept")


## A HELLO that does not fit the protocol (here a source name too long) ends the session at once
## instead of leaving both sides waiting for it.
func test_unencodable_hello_fails() -> void:
	var net := _net(LoopbackTransport.Link.new(), _hello(2, 3, "a source name over sixteen characters"))
	expect(net.run_until(net.both.bind(NetSession.State.ENDED), 200), "both sides end")
	for side: TestSide in net.sides():
		expect_equal(side.session.end_reason, NetSession.EndReason.FAILED, "player %d: failed" % (side.session.local_player + 1))
	expect(net.host.session.end_detail.contains("data"), "the reason: %s" % net.host.session.end_detail)


func test_connection_failures() -> void:
	var link := LoopbackTransport.Link.new()
	link.refuse = "connection refused"
	var net := _net(link)
	net.run(5)
	expect_equal(net.client.session.end_reason, NetSession.EndReason.FAILED)
	expect_equal(net.client.session.end_detail, "connection refused", "the transport's reason")
	var silent := LoopbackTransport.Link.new()
	silent.connect_ms = 1 << 40
	var waiting := _net(silent)
	waiting.run(NetSession.CONNECT_TIMEOUT_MS * 60 / 1000 + 10)
	expect_equal(waiting.client.session.end_reason, NetSession.EndReason.FAILED, "no answer from the host")
	expect_equal(waiting.host.session.state, NetSession.State.CONNECTING, "the host waits for a peer")


func test_session_log() -> void:
	var net := _running(_bad_link(), 2)
	net.run(200)
	net.host.session.end(NetSession.EndReason.QUIT)
	var host := net.host.session
	expect_equal(host.save_log(LOG_PATH), OK, "log written")
	var back := NetLog.from_bytes(FileAccess.get_file_as_bytes(LOG_PATH))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(LOG_PATH))
	if not expect(back != null, "log read back"):
		return
	expect_equal(back.to_bytes(), host.session_log().to_bytes(), "the same log")
	expect_equal(back.frames(), net.host.frames(), "a pair per frame")
	expect_equal(back.seed, 0x12345678)
	expect_equal(back.code_digest, _digest(5), "the build's code digest")
	expect_equal(back.delay, 2)
	expect_equal(back.progress, _config().progress)
	expect_equal(back.end_reason, NetSession.EndReason.QUIT)
	expect_equal(back.checkpoints.size(), 2 * (net.host.frames() / NetSession.CHECKPOINT_INTERVAL), "every checkpoint")
	for f in back.frames():
		var pads := net.host.delivered.slice(f * 3, f * 3 + 3)
		var p0 := back.pads[f * 2]
		var p1 := back.pads[f * 2 + 1]
		if p0 & NetProtocol.PAD_MASK != pads[0] or p1 & NetProtocol.PAD_MASK != pads[1] \
				or (p0 >> 16) | (p1 >> 16) << 1 != pads[2]:
			failures.append("frame %d of the log differs" % f)
			break
	var bytes := back.to_bytes()
	expect(NetLog.from_bytes(bytes.slice(0, bytes.size() - 1)) == null, "a truncated log is refused")


## Rollback over a bad network: the live flows run ahead within their windows, mispredictions are
## all caught and stepped again, and the confirmed streams are the same lockstep.
func test_rollback_over_a_bad_network() -> void:
	var link := _bad_link(31)
	var net := _rollback(link, 8, 8)
	net.run(1200)
	expect(_settle(net), "the confirmed streams catch up with the live flows")
	for side: TestSide in net.sides():
		var s := side.session
		expect_equal(s.state, NetSession.State.RUNNING, "still running")
		expect(s.rollback and s.window == 8, "rollback with a window of 8")
		expect(side.frames() > 1000, "frames: %d" % side.frames())
		expect(side.rollbacks > 0, "mispredictions happened: %d" % side.rollbacks)
		expect(side.ahead > 0 and side.ahead <= s.window, "the live flow ran ahead, at most the window: %d" % side.ahead)
		expect(side.deepest <= s.window, "at most the window stepped again: %d" % side.deepest)
		expect_equal(s.session_log().frames(), side.frames(), "the log holds the confirmed frames")
		_expect_live_corrected(side)
	expect(link.lost > 0 and link.held_back > 0, "the network was bad")
	_expect_lockstep(net)


## The delay rollback chooses, each side's share of it, and the sessions that stay lockstep.
func test_rollback_start() -> void:
	var net := _rollback(_slow_link(), 8, 2)
	var host := net.host.session
	var client := net.client.session
	expect(host.rollback and client.rollback, "both predict")
	expect_equal([host.window, client.window], [8, 2], "each side's own window")
	var measured := NetSession.auto_delay(host.rtt_ms, host.jitter_ms)
	expect(measured > 3, "a round trip that asks for delay: %d" % measured)
	expect_equal(host.delay, measured - 3, "the delay less the mean of the predictions (8 counted as 4)")
	expect_equal(client.delay, host.delay, "one delay")
	expect_equal([host.lead, client.lead], [1.0, -1.0], "the side that predicts more runs ahead")
	expect_equal([host.cover, client.cover], [4, 2], "each side's share of the frames the delay counts on")
	var deep := _rollback(_slow_link(), 8, 8)
	expect_equal(deep.host.session.delay, maxi(NetSession.auto_delay(deep.host.session.rtt_ms, deep.host.session.jitter_ms)
		- NetSession.ROLLBACK_COVER, 1), "at most ROLLBACK_COVER less")
	expect_equal(deep.client.session.cover, NetSession.ROLLBACK_COVER, "a cover of at most ROLLBACK_COVER")
	expect_equal([deep.host.session.lead, deep.client.session.lead], [0.0, 0.0], "even sides keep pace")
	var one := _rollback(_slow_link(), 8, 0)
	expect(one.host.session.rollback and one.client.session.rollback, "one side predicting is enough")
	expect_equal([one.host.session.window, one.client.session.window], [8, 0], "the other side's window is 0")
	expect_equal([one.host.session.cover, one.client.session.cover], [4, 0], "the predicting side covers it all")
	expect_equal(one.host.session.delay, NetSession.auto_delay(one.host.session.rtt_ms, one.host.session.jitter_ms) - 2,
		"half its window less")
	var slow := _rollback(_slow_link(), 1, 0)
	expect(not slow.host.session.rollback and not slow.client.session.rollback, "a delay no prediction lowers: lockstep")
	expect_equal([slow.host.session.window, slow.host.session.cover, slow.host.session.lead], [0, 0, 0.0],
		"no window, no cover, no lead")
	expect_equal(slow.host.session.delay, NetSession.auto_delay(slow.host.session.rtt_ms, slow.host.session.jitter_ms),
		"the whole measured delay")
	var off := _net(_slow_link(), _hello(2, 3, "jp_rev1", 1, 8), _hello(2, 3, "jp_rev1", 1, 8), _config(false, false))
	expect(off.run_until(off.both.bind(NetSession.State.RUNNING)), "both sides run")
	expect(not off.host.session.rollback and not off.client.session.rollback, "the host's choice: lockstep")
	for pair: TestNet in [net, one, slow, off]:
		pair.run(300)
		expect(pair.host.frames() > 200, "frames: %d" % pair.host.frames())
		_expect_lockstep(pair)


## The delay's lowering, the lead and the cover for pairs of predictions.
func test_uneven_shares() -> void:
	# [mine, theirs, the delay's lowering, this side's lead, its cover]
	for c: Array in [[4, 0, 2, 2.0, 4], [0, 4, 2, -2.0, 0], [4, 1, 2, 1.5, 4], [1, 4, 2, -1.5, 1], [3, 0, 1, 1.5, 3],
			[0, 3, 1, -1.5, 0], [2, 2, 2, 0.0, 2], [8, 8, 4, 0.0, 4], [8, 0, 2, 2.0, 4], [8, 2, 3, 1.0, 4],
			[2, 8, 3, -1.0, 2], [1, 0, 0, 0.5, 1], [0, 0, 0, 0.0, 0]]:
		var mine := c[0] as int
		var theirs := c[1] as int
		expect_equal([NetSession.delay_reduction(mine, theirs), NetSession.lead_of(mine, theirs),
			NetSession.cover_of(mine, theirs)], [c[2], c[3], c[4]], "predictions %d and %d" % [mine, theirs])
		expect(NetSession.cover_of(mine, theirs) <= mini(mine, NetSession.ROLLBACK_COVER), "%d and %d: a cover within the window" % [mine, theirs])


## A tick is left out when the frame advantage averages more than a frame beyond this side's lead:
## the side ahead past lead + 1, the side behind (a negative lead) once less than |lead| − 1 behind.
func test_pace_keeps_the_lead() -> void:
	# [lead, average frame advantage, whether the tick is left out]
	for c: Array in [[0.0, 0.9, false], [0.0, 1.5, true], [2.0, 2.9, false], [2.0, 3.1, true], [-2.0, -1.1, false],
			[-2.0, -0.9, true]]:
		var s := NetSession.new(LoopbackTransport.pair(LoopbackTransport.Link.new())[0], true, _hello())
		s.state = NetSession.State.RUNNING
		s.lead = c[0] as float
		s._advantage_sum = (c[1] as float) * NetSession.SYNC_WINDOW
		s._advantage_count = NetSession.SYNC_WINDOW
		expect_equal(s.should_skip_tick(), c[2] as bool, "lead %.1f, advantage %.1f" % [c[0], c[1]])
		expect_equal(s.skipped_ticks, 1 if c[2] else 0, "lead %.1f: counted" % c[0])


## A side that predicts nothing against one that predicts 4 (a slow phone against a fast machine):
## the delay is 2 less than lockstep's, the predicting side runs about 2 frames ahead and corrects
## for both, the other steps the confirmed frames alone, and neither waits for words once the pace
## has settled.
func test_uneven_prediction() -> void:
	var net := _rollback(_slow_link(), 4, 0)
	var host := net.host.session
	var client := net.client.session
	expect_equal([host.lead, client.lead], [2.0, -2.0], "the host runs ahead")
	net.run(600)                          # the follower falls behind by its stalls at the start
	var stalls := PackedInt32Array([net.host.stalls, net.client.stalls])
	var skips := PackedInt32Array([net.host.skips, net.client.skips])
	var ahead := 0
	for i in 600:
		net.tick()
		ahead += host.frame - client.frame
	expect(ahead / 600.0 >= 1.0 and ahead / 600.0 <= 3.0, "about 2 frames ahead: %.2f" % (ahead / 600.0))
	expect_equal(PackedInt32Array([net.host.stalls, net.client.stalls]), stalls, "no wait once settled")
	expect_equal(PackedInt32Array([net.host.skips, net.client.skips]), skips, "no tick left out once settled")
	expect(net.host.rollbacks > 0, "the host corrects: %d" % net.host.rollbacks)
	expect_equal([net.client.rollbacks, net.client.ahead], [0, 0], "the client never predicts")
	expect(_settle(net), "the confirmed streams catch up")
	_expect_live_corrected(net.host)
	_expect_lockstep(net)


## A manual delay keeps the lead (the client cannot tell a manual delay from a measured one): with
## a delay that covers the round trip the side that predicts nothing would not wait in lockstep,
## yet it still runs about 2 frames behind, so it shows the other side's presses that much later
## than lockstep would, and the side ahead predicts the frames of its lead and corrects them.
func test_uneven_prediction_with_a_manual_delay() -> void:
	var probe := _rollback(_slow_link(), 4, 0)
	# The steady link's round trip covered, without the margin for jitter the measured delay adds.
	var covering := ceili(probe.host.session.rtt_ms * 0.5 / NetSession.FRAME_MS) + 1
	var net := _rollback(_slow_link(), 4, 0, covering)
	var host := net.host.session
	var client := net.client.session
	expect_equal([host.delay, host.lead, client.lead], [covering, 2.0, -2.0], "the manual delay, and the lead all the same")
	net.run(600)
	var stalls := net.client.stalls
	var ahead := 0
	for i in 600:
		net.tick()
		ahead += host.frame - client.frame
	expect(ahead / 600.0 >= 1.0, "the client runs behind: %.2f" % (ahead / 600.0))
	expect_equal(net.client.stalls, stalls, "and never waits")
	expect(net.host.rollbacks > 0, "the host corrects: %d" % net.host.rollbacks)
	_expect_lockstep(net)


## The live flow against the other side's words, which the test writes itself: the window's end,
## the prediction (the last real word, without Escape), the earliest misprediction whatever order
## the words come in, a new prediction from the words that came, the log at the confirmed frames,
## and a pace the other side's window allows.
func test_prediction_and_mispredictions() -> void:
	var net := _rollback(LoopbackTransport.Link.new(), 8, 8, 2)
	net.run(60)
	net.client.active = false
	net.run(60)
	var host := net.host.session
	var side := net.host
	var c := host.confirmed()
	expect_equal(host.frame, c + host.window, "the live flow waits at the window's end")
	expect(host.waiting(), "and waits for the other side")
	expect(not host.records_local(), "no new word while it waits")
	expect_equal(side.frames(), c, "the confirmed stream at the last frame with both words")
	expect_equal(host.session_log().frames(), c, "the log ends at the confirmed frames")
	var last := net.client.recorded[c - 1] & NetProtocol.PAD_MASK
	for f in range(c, host.frame):
		expect_equal(side.live[f][1], last, "frame %d: the last real word predicted" % f)
	var other := (last ^ 0x40) & NetProtocol.PAD_MASK
	var send := func(first: int, words: PackedInt32Array) -> void:
		net.ends[1].send_unreliable(_input(first, words, c))
		net.tick()
	# The prediction for c comes true; c + 2 and then c + 1 differ: the earliest is c + 1.
	net.ends[1].send_unreliable(_input(c, PackedInt32Array([last]), c))
	net.ends[1].send_unreliable(_input(c + 2, PackedInt32Array([other]), c))
	net.ends[1].send_unreliable(_input(c + 1, PackedInt32Array([other | NetProtocol.ESCAPE_BIT]), c))
	net.now += 17
	net.link.now_ms = net.now
	host.poll(net.now)
	expect_equal(host.confirmed(), c + 3, "three frames more with both words")
	expect_equal(host.take_mismatch(), c + 1, "the earliest misprediction")
	expect_equal(host.take_mismatch(), -1, "taken once")
	# Stepped again from c + 3, the frames predict the newest real word: c + 2's.
	for f in range(c + 3, host.frame):
		expect_equal(host.live_pads(f)[1], other, "frame %d: predicted again from the words that came" % f)
	expect_equal(host.live_pads(c + 1), PackedInt32Array([side.live[c + 1][0], other, 2]), "a real word with its Escape")
	# Escape is a one-tick press: never predicted.
	send.call(c + 3, PackedInt32Array([other | NetProtocol.ESCAPE_BIT]))
	expect_equal(host.live_pads(c + 5)[2], 0, "no Escape predicted")
	expect_equal(host.live_pads(c + 5)[1], other, "the pad is")
	# The other side may be up to its window past this side's words, not further.
	var words := host._local_words.size()
	net.ends[1].send_unreliable(_input(c + 4, PackedInt32Array(), words + 8))
	net.ends[1].send_unreliable(_input(c + 4, PackedInt32Array(), words + 9))
	host.poll(net.now)
	expect_equal(host._malformed_run, 1, "a pace within the window is taken, one beyond it is not")


## Leaving out a tick for the pace drops only a new live frame: the words still go out and the
## confirmed stream still steps.
func test_rollback_pace() -> void:
	var net := _rollback(LoopbackTransport.Link.new(), 8, 8, 2)
	net.client.slow_every = 4
	net.run(900)
	expect(net.host.skips > 0, "the side ahead leaves out ticks")
	expect_equal(net.client.skips, 0, "the side behind never does")
	expect(_settle(net), "the confirmed streams catch up")
	for side: TestSide in net.sides():
		expect(side.frames() > 600, "frames: %d" % side.frames())
		_expect_live_corrected(side)
	_expect_lockstep(net)
