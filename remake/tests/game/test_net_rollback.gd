extends TestSuite
## Rollback netplay over the whole game (NetRollback): two sides, each with its live and confirmed
## flows built from the host's START as app/game.gd builds them (at the main menu), play over a
## seeded bad network: the host chooses a mode, both play it with held random pads, and the host
## leaves it with Start + Select and chooses EXIT (SessionPlay, as the side's live flow shows the
## game). The confirmed flows stay in step (the session ends normally, on the same frame, the one
## EXIT was chosen on), their checkpoints are what the session logs give when replayed on one
## flow, the live flows ran ahead and were corrected without drift, and every sound and rumble of
## the confirmed line was presented (new frames and catch-ups, CatchUpEvents). VS MODE, Team Battle
## (its results between fights), Tekken Ball and Arcade (the client only watching) go so. A side that cannot predict steps the
## confirmed frames alone while the other corrects for both; a drift of a confirmed flow is a
## desync, a drift of a live flow only a count.

const SLOW := true
const EXIT_FRAME := 2400                ## the host starts leaving the mode (the soft reset), then EXIT
const TICK_LIMIT := 5400
const SHORT_FRAMES := 600               ## the shorter sessions' length
const CORRUPT_FRAME := 300
const DESYNC_TICKS := 1200
const CHANGE_ODDS := 6                  ## a side's pads change on one tick in this many (else held)
const ESCAPE_CHANCE := 0.02
## Events that are heard (sounds, rumble), for comparing what was presented with the confirmed line.
const HEARD_KINDS: Array[int] = [SimEvents.Kind.SOUND, SimEvents.Kind.SOUND_AFTER_VOICE, SimEvents.Kind.SYSTEM_SOUND,
	SimEvents.Kind.VIBRATE]


class Peer:
	extends RefCounted
	var session: NetSession
	var rollback: NetRollback
	var catch_up := CatchUpEvents.new()
	var heard: Dictionary[int, int] = {}   ## HEARD_KINDS key → times presented
	var rng := RandomNumberGenerator.new()
	var word := 0
	var constant := false                  ## always word 0 (every prediction comes true)
	var fought := false
	var fought_in := -1                    ## the mode of the confirmed flow's fights
	var corrupt_confirmed_at := -1         ## the confirmed frame after which its random generator drifts
	var corrupt_live_at := -1              ## the live frame after which its random generator drifts


var _link: LoopbackTransport.Link
var _now := 0
var _ticks := 0
var _mode := GameMode.VS                ## the mode the host chooses in the main menu


func test_vs_session_with_rollback() -> void:
	_session_with_rollback(GameMode.VS)


func test_team_battle_with_rollback() -> void:
	_session_with_rollback(GameMode.TEAM)


func test_tekken_ball_with_rollback() -> void:
	_session_with_rollback(GameMode.BALL)


## A one-player mode: the client is player 2 of the console and only watches (its random pads hold
## no Start, so it never comes in as a challenger).
func test_arcade_with_rollback() -> void:
	_session_with_rollback(GameMode.ARCADE)


## A whole session of `mode` from the main menu to EXIT, both sides predicting 8 frames.
func _session_with_rollback(mode: int) -> void:
	var sides := _sides(_bad_link(), 8, 8)
	if sides.is_empty():
		return
	_mode = mode
	_run(sides, func() -> bool: return _both_ended(sides), TICK_LIMIT)
	for side: Peer in sides:
		var r := side.rollback
		var who := "player %d" % (side.session.local_player + 1)
		expect_equal(side.session.end_reason, NetSession.EndReason.NORMAL, "%s's session ends normally (%s)" % [who,
			side.session.end_detail])
		expect(r != null and r.rollback(), "%s predicts" % who)
		if r == null:
			return
		expect(side.fought, "%s reached the fight" % who)
		expect_equal(side.fought_in, mode, "%s fought in the mode the host chose" % who)
		expect(r.confirmed.quit_requested, "%s's confirmed flow chose EXIT on its last frame" % who)
		expect(r.rollbacks > 0, "%s corrected the live flow: %d" % [who, r.rollbacks])
		expect(r.deepest <= side.session._window_limit, "%s stepped at most its prediction again: %d" % [who, r.deepest])
		expect(side.session.window >= 1 and side.session.window <= r.ceiling,
			"%s: the calibrated window %d within 1 and the ceiling %d" % [who, side.session.window, r.ceiling])
		expect(r.loads_left_out > 0, "%s left the fight's load frames out of the samples" % who)
		expect(r.costs().step_ms > 0.0 and r.fight_copies.count > 0,
			"%s measured its fight frames: %d steps, %d copies" % [who, r.fight_steps.count, r.fight_copies.count])
		expect_equal(r.drifts, 0, "%s: the live flow never drifted from the confirmed one" % who)
		_expect_replay(side)
		Log.info("test_net_rollback: " + r.summary())
	expect_equal(sides[0].rollback.stepped, sides[1].rollback.stepped, "both end on the same frame")
	expect(sides[0].rollback.stepped > EXIT_FRAME, "past frame %d (%d)" % [EXIT_FRAME, sides[0].rollback.stepped])


## Sides that predict different depths, and one that cannot predict: it steps the confirmed frames
## alone (one flow) while the other corrects for both.
func test_uneven_predictions() -> void:
	for pair: PackedInt32Array in [PackedInt32Array([8, 2]), PackedInt32Array([8, 0])]:
		var sides := _sides(_bad_link(), pair[0], pair[1])
		if sides.is_empty():
			return
		_run(sides, func() -> bool: return _past(sides, SHORT_FRAMES) or _both_ended(sides), TICK_LIMIT)
		expect_equal([sides[0].session._window_limit, sides[1].session._window_limit], [pair[0], pair[1]],
			"%s: each side's own prediction" % [pair])
		expect(sides[0].rollback.rollbacks > 0, "%s: the host corrected: %d" % [pair, sides[0].rollback.rollbacks])
		for i in 2:
			var side := sides[i]
			var predicting := pair[i] > 0
			expect_equal(side.session.state, NetSession.State.RUNNING, "%s: still running (%s)" % [pair, side.session.end_detail])
			expect(side.session.rollback, "%s: a rollback session" % [pair])
			expect_equal(side.rollback.rollback(), predicting, "%s: player %d has two flows: %s" % [pair, i + 1, predicting])
			expect_equal(side.rollback.drifts, 0, "%s: no drift" % [pair])
			if predicting:
				expect(side.session.window <= side.rollback.ceiling and side.rollback.ceiling <= side.session._window_limit,
					"%s: the window within the ceiling, the ceiling within the prediction" % [pair])
			else:
				expect_equal(side.rollback.rollbacks, 0, "%s: player %d never corrects" % [pair, i + 1])
			_expect_replay(side)


func test_drift_of_a_confirmed_flow_ends_with_desync() -> void:
	var sides := _sides(_bad_link(), 8, 8)
	if sides.is_empty():
		return
	sides[1].corrupt_confirmed_at = CORRUPT_FRAME
	_run(sides, func() -> bool: return _both_ended(sides), CORRUPT_FRAME + DESYNC_TICKS)
	for side: Peer in sides:
		expect_equal(side.session.end_reason, NetSession.EndReason.DESYNC, "player %d: desync" % (side.session.local_player + 1))
		expect(side.rollback.stepped <= CORRUPT_FRAME + 2 * NetSession.CHECKPOINT_INTERVAL,
			"found within two checkpoints (frame %d)" % side.rollback.stepped)


## Every prediction comes true (both sides hold no pad), so the live flow is never copied: a drift
## of it shows at the next checkpoint, and the session goes on.
func test_drift_of_a_live_flow_is_counted() -> void:
	var link := LoopbackTransport.Link.new(5)
	link.latency_ms = 30
	var sides := _sides(link, 8, 8)
	if sides.is_empty():
		return
	for side: Peer in sides:
		side.constant = true
	sides[0].corrupt_live_at = CORRUPT_FRAME + 1
	_run(sides, func() -> bool: return _past(sides, CORRUPT_FRAME + 2 * NetSession.CHECKPOINT_INTERVAL), TICK_LIMIT)
	expect_equal(sides[0].rollback.rollbacks, 0, "no misprediction")
	expect(sides[0].rollback.drifts > 0, "the drift is counted")
	for side: Peer in sides:
		expect_equal(side.session.state, NetSession.State.RUNNING, "and the session goes on (%s)" % side.session.end_detail)


## The host's and the client's sides over a new link; empty (the test skipped) without the game.
func _sides(link: LoopbackTransport.Link, host_prediction: int, client_prediction: int) -> Array[Peer]:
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
	config.rollback = true
	var ends := LoopbackTransport.pair(link)
	var sides: Array[Peer] = []
	for i in 2:
		var hello := NetProtocol.Hello.new()
		hello.source = "jp_rev1"
		hello.ja_digest.fill(1)            # the Japanese move lists (zeros: none)
		hello.prediction = host_prediction if i == 0 else client_prediction
		var side := Peer.new()
		side.session = NetSession.new(ends[i], i == 0, hello, config if i == 0 else null)
		side.session.begin(0)
		side.rng.seed = 2000 + i
		sides.append(side)
	return sides


## 50 ms ± 20 one way, a tenth of the input packets lost, some duplicated or held back.
static func _bad_link() -> LoopbackTransport.Link:
	var link := LoopbackTransport.Link.new(23)
	link.latency_ms = 50
	link.jitter_ms = 20
	link.loss = 0.1
	link.duplicate = 0.05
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


## One tick of a side, as app/game.gd's session tick goes (the presentation reduced to what is heard).
func _tick(side: Peer) -> void:
	var s := side.session
	s.poll(_now)
	if s.state == NetSession.State.STARTING and side.rollback == null:
		var live := _build(s.start_message)
		side.rollback = NetRollback.new(s, live, _build(s.start_message) if s.rollback and s.window > 0 else null)
		s.ready(StateDigest.of(live))
	if s.state != NetSession.State.RUNNING:
		return
	var r := side.rollback
	r.tick(_word(side), s.should_skip_tick())
	if r.corrected:
		for items: Array in side.catch_up.correct(r.corrected_first, r.corrected_events):
			_hear(side, items)
	if r.new_frame:
		_hear(side, side.catch_up.present(s.frame - 1, r.live.sim.events.items))
		if side.corrupt_live_at >= 0 and s.frame >= side.corrupt_live_at:
			r.live.fight.rng.state += 1
			side.corrupt_live_at = -1
	# One tick may confirm several frames (words come in bursts over a bad link, and a correction
	# over its budget, a matter of the machine's load, changes which ticks they come on).
	if side.corrupt_confirmed_at >= 0 and r.stepped >= side.corrupt_confirmed_at:
		r.confirmed.fight.rng.state += 1
		side.corrupt_confirmed_at = -1
	if r.confirmed.state == GameFlow.State.FIGHT:
		side.fought = true
		side.fought_in = r.confirmed.region.mode


static func _hear(side: Peer, items: Array) -> void:
	for e: SimEvents.Event in items:
		if e.kind in HEARD_KINDS:
			var k := CatchUpEvents.key(e)
			side.heard[k] = (side.heard.get(k, 0) as int) + 1


## The session's flow as the game builds it (app/game.gd _load and _start_session).
func _build(start: NetProtocol.Start) -> GameFlow:
	return SessionPlay.flow(_flow_content, _flow_data, start)


## In the mode random pads (no Start or Select) held a few ticks, now and then Escape; the menus and
## the way out as SessionPlay plays them, from what the live flow shows.
func _word(side: Peer) -> int:
	if side.constant:
		return 0
	if side.rng.randi() % CHANGE_ODDS == 0:
		side.word = side.rng.randi() & SessionPlay.RANDOM_MASK
	var played := side.word | (NetProtocol.ESCAPE_BIT if side.rng.randf() < ESCAPE_CHANCE else 0)
	return SessionPlay.word(side.rollback.live, side.session.is_host, side.session.frame, _mode, EXIT_FRAME, played)


## The session's log replayed on one flow: its checkpoints are the confirmed flow's, and every sound
## and rumble of the frames was presented.
func _expect_replay(side: Peer) -> void:
	var record := side.session.session_log()
	expect_equal(record.frames(), side.rollback.stepped, "the log holds the confirmed frames")
	var checkpoints: Dictionary[int, int] = {}
	for i in range(0, record.checkpoints.size(), 2):
		checkpoints[record.checkpoints[i]] = record.checkpoints[i + 1]
	var flow := _build(side.session.start_message)
	var line: Dictionary[int, int] = {}
	for f in record.frames():
		NetRollback.step_frame(flow, NetSession.pads_of(record.pads[f * 2], record.pads[f * 2 + 1]))
		for e: SimEvents.Event in flow.sim.events.items:
			if e.kind in HEARD_KINDS:
				var k := CatchUpEvents.key(e)
				line[k] = (line.get(k, 0) as int) + 1
		if checkpoints.has(f + 1) and StateDigest.of(flow) != checkpoints[f + 1]:
			failures.append("player %d's log replayed differs at frame %d" % [side.session.local_player + 1, f + 1])
			return
	var missing := 0
	for k: int in line:
		missing += maxi(line[k] - (side.heard.get(k, 0) as int), 0)
	expect_equal(missing, 0, "player %d heard every sound of the confirmed line" % (side.session.local_player + 1))


static func _past(sides: Array[Peer], frames: int) -> bool:
	return sides.all(func(side: Peer) -> bool: return side.rollback != null and side.rollback.stepped >= frames)


static func _both_ended(sides: Array[Peer]) -> bool:
	return sides.all(func(side: Peer) -> bool: return side.session.state == NetSession.State.ENDED)
