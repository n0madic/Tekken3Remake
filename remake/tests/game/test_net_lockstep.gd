extends TestSuite
## Netplay lockstep over the whole game: two GameFlows, each driven by its own NetSession over a
## seeded bad network (LoopbackTransport), build their flows from the host's START as app/game.gd
## does (at the main menu), the host chooses VS MODE, both play it with seeded random pads (the
## character select, the VS screen, the fight), and the host leaves it with the game's Start +
## Select and chooses EXIT (SessionPlay). Both flows have the same StateDigest after every frame and
## the session ends normally on the frame EXIT was chosen; a state that drifts on one side and a
## flow built with other rules end it with a desync.

const SLOW := true
const EXIT_FRAME := 2400                ## the host starts leaving VS MODE (the soft reset), then EXIT
const TICK_LIMIT := 4800
const CORRUPT_FRAME := 300
const DESYNC_TICKS := 1200
const ESCAPE_CHANCE := 0.02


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
		expect(side.flow.quit_requested, "player %d's flow chose EXIT on its last frame" % (side.session.local_player + 1))
	expect_equal(sides[0].digests.size(), sides[1].digests.size(), "both end on the same frame")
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
	NetRollback.step_frame(flow, pads)
	side.fought = side.fought or flow.state == GameFlow.State.FIGHT
	if s.frame == side.corrupt_at:
		flow.fight.rng.state += 1
	side.digests.append(StateDigest.of(flow))
	if s.frame % NetSession.CHECKPOINT_INTERVAL == 0:
		s.checkpoint(s.frame, StateDigest.of(flow))
	if flow.quit_requested:
		s.end(NetSession.EndReason.NORMAL)


## The session's flow as the game builds it (app/game.gd _load and _start_session).
func _build(start: NetProtocol.Start, rules_flip: int) -> GameFlow:
	return SessionPlay.flow(_flow_content, _flow_data, start, rules_flip)


## In VS MODE random pads (no Start or Select), now and then Escape; the menus and the way out as
## SessionPlay plays them.
func _word(side: Peer) -> int:
	var word := side.rng.randi() & SessionPlay.RANDOM_MASK
	if side.rng.randf() < ESCAPE_CHANCE:
		word |= NetProtocol.ESCAPE_BIT
	return SessionPlay.word(side.flow, side.session.is_host, side.session.frame, GameMode.VS, EXIT_FRAME, word)


static func _both_ended(sides: Array[Peer]) -> bool:
	return sides.all(func(side: Peer) -> bool: return side.session.state == NetSession.State.ENDED)
