extends TestSuite
## Netplay lockstep over the whole game: two GameFlows, each driven by its own NetSession over a
## seeded bad network (LoopbackTransport), build their flows from the host's START as app/game.gd
## does, play VS MODE with seeded random pads (the character select, the VS screen, the fight) and
## leave it with the game's Start + Select. Both flows have the same StateDigest after every frame
## and the session ends normally; a state that drifts on one side and a flow built with other
## rules end it with a desync.

const SLOW := true
const EXIT_FRAME := 2400                ## the host starts holding Start + Select (the soft reset)
const TICK_LIMIT := 4800
const CORRUPT_FRAME := 300
const DESYNC_TICKS := 1200
const RANDOM_MASK := 0xFFFF & ~(PadState.START | PadState.SELECT)   ## no pause, no soft reset by chance
const ESCAPE_CHANCE := 0.02
const SELECT_PERIOD := 8                ## frames between the exit's Select presses


class Peer:
	extends RefCounted
	var session: NetSession
	var flow: GameFlow
	var rng := RandomNumberGenerator.new()
	var digests := PackedInt64Array()   ## StateDigest after each frame
	var fought := false
	var rules_flip := 0                 ## XORed into START's rules as this side builds its flow
	var corrupt_at := -1                ## the frame after which this side's random generator drifts


var _link: LoopbackTransport.Link
var _now := 0
var _ticks := 0


func test_vs_session_stays_in_step() -> void:
	var sides := _sides(_bad_link())
	if sides.is_empty():
		return
	_run(sides, func() -> bool: return _both_ended(sides), TICK_LIMIT)
	for side: Peer in sides:
		expect_equal(side.session.end_reason, NetSession.EndReason.NORMAL, "player %d's session ends normally (%s)" % [
			side.session.local_player + 1, side.session.end_detail])
		expect(side.fought, "player %d reached the fight" % (side.session.local_player + 1))
	var count := mini(sides[0].digests.size(), sides[1].digests.size())
	expect(count > EXIT_FRAME, "both played past frame %d (%d)" % [EXIT_FRAME, count])
	for f in count:
		if sides[0].digests[f] != sides[1].digests[f]:
			failures.append("the flows differ after frame %d" % f)
			return
	Log.info("test_net_lockstep: %d frames in step, delay %d, %d packets sent, %d lost" % [count,
		sides[0].session.delay, _link.sent, _link.lost])


func test_drift_ends_with_desync() -> void:
	var sides := _sides(_bad_link())
	if sides.is_empty():
		return
	sides[1].corrupt_at = CORRUPT_FRAME
	_run(sides, func() -> bool: return _both_ended(sides), CORRUPT_FRAME + DESYNC_TICKS)
	for side: Peer in sides:
		expect_equal(side.session.end_reason, NetSession.EndReason.DESYNC, "player %d: desync" % (side.session.local_player + 1))
		expect(side.session.frame <= CORRUPT_FRAME + 2 * NetSession.CHECKPOINT_INTERVAL,
			"found within two checkpoints (frame %d)" % side.session.frame)


func test_other_rules_end_at_the_start() -> void:
	var sides := _sides(_bad_link())
	if sides.is_empty():
		return
	sides[1].rules_flip = 1
	_run(sides, func() -> bool: return _both_ended(sides), DESYNC_TICKS)
	for side: Peer in sides:
		expect_equal(side.session.end_reason, NetSession.EndReason.DESYNC, "player %d: desync" % (side.session.local_player + 1))
		expect_equal(side.session.frame, 0, "before the first frame")


## The host's and the client's sides over a new link; empty (the test skipped) without the game.
func _sides(link: LoopbackTransport.Link) -> Array[Peer]:
	var reference := imported_flow()
	if reference == null:
		return []
	_link = link
	_now = 0
	_ticks = 0
	ProgressRules.open_all(reference.progress)
	var config := NetProtocol.Start.new()
	config.seed = 0x2468ACE
	config.rules = RuleSet.with_gameplay_fixes().to_bits()
	config.progress = reference.progress.save_data()
	var hello := NetProtocol.Hello.new()
	hello.source = "jp_rev1"
	hello.ja_digest.fill(1)                # the Japanese move lists (zeros: none)
	var ends := LoopbackTransport.pair(link)
	var sides: Array[Peer] = []
	for i in 2:
		var side := Peer.new()
		side.session = NetSession.new(ends[i], i == 0, hello, config if i == 0 else null)
		side.session.begin(0)
		side.rng.seed = 1000 + i
		sides.append(side)
	return sides


## 30 ms ± 20 one way, a fifth of the input packets lost, some duplicated or held back.
static func _bad_link() -> LoopbackTransport.Link:
	var link := LoopbackTransport.Link.new(17)
	link.latency_ms = 30
	link.jitter_ms = 20
	link.loss = 0.2
	link.duplicate = 0.1
	link.reorder = 0.1
	return link


func _run(sides: Array[Peer], done: Callable, limit: int) -> void:
	for i in limit:
		if done.call():
			return
		_ticks += 1
		_now = _ticks * 1000 / 60
		_link.now_ms = _now
		for side: Peer in sides:
			_tick(side)


## One tick of a side, as app/game.gd's session tick goes.
func _tick(side: Peer) -> void:
	var s := side.session
	s.poll(_now)
	if s.state == NetSession.State.STARTING and side.flow == null:
		side.flow = _build(s.start_message, side.rules_flip)
		s.ready(StateDigest.of(side.flow))
	if s.state != NetSession.State.RUNNING or s.should_skip_tick():
		return
	var pads := s.advance(_word(side))
	if pads.is_empty():
		return
	var flow := side.flow
	if pads[2] != 0 and flow.pause_menu_open():
		flow.escape_pressed = true
	flow.step(PackedInt32Array([pads[0], pads[1]]))
	side.fought = side.fought or flow.state == GameFlow.State.FIGHT
	if s.frame == side.corrupt_at:
		flow.fight.rng.state += 1
	side.digests.append(StateDigest.of(flow))
	if s.frame % NetSession.CHECKPOINT_INTERVAL == 0:
		s.checkpoint(s.frame, StateDigest.of(flow))
	if flow.state == GameFlow.State.TRANSITION:
		s.end(NetSession.EndReason.NORMAL)


## The session's flow as the game builds it (app/game.gd _load and _start_session).
func _build(start: NetProtocol.Start, rules_flip: int) -> GameFlow:
	var flow := GameFlow.new(_flow_content, _flow_data, RuleSet.from_bits(start.rules ^ rules_flip), start.seed)
	flow.movies_available = false
	flow.progress.load_save_data(start.progress)
	flow.menu.start_from_boot(GameMode.VS, 1)
	return flow


## Random pads (no Start or Select), now and then Escape; from EXIT_FRAME the host holds Start and
## presses Select again and again.
func _word(side: Peer) -> int:
	var frame := side.session.frame
	if frame >= EXIT_FRAME:
		if not side.session.is_host:
			return 0
		return PadState.START | (PadState.SELECT if (frame / SELECT_PERIOD) % 2 == 1 else 0)
	var word := side.rng.randi() & RANDOM_MASK
	if side.rng.randf() < ESCAPE_CHANCE:
		word |= NetProtocol.ESCAPE_BIT
	return word


static func _both_ended(sides: Array[Peer]) -> bool:
	return sides.all(func(side: Peer) -> bool: return side.session.state == NetSession.State.ENDED)
