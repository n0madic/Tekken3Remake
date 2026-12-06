class_name NetRollback
extends RefCounted
## Netplay's flows over a NetSession, one tick at a time (remake-plan.md#netplay). In rollback the
## confirmed flow steps only the frames with both sides' words, exactly as lockstep does, and gives
## the checkpoints, the log's length and the session's end; the live flow, the one shown, runs up
## to the session's window further on predicted words, and after a misprediction takes the
## confirmed flow's state (GameFlow.copy_state_from) and steps again to where it was. Nothing is
## ever copied into the confirmed flow, so a flaw of the copy shows on the live flow only, until
## the next copy: the drift count says so (the live flow's checkpoint digest against the confirmed
## one's, for frames stepped since the last copy). In lockstep the two are one flow.
##
## A session is the whole game as on a console with two pads (`enter_session`): it starts at the
## main menu from the host's progress, the client is player 2, and it ends when the confirmed flow
## chooses the main menu's EXIT (DISCONNECT there). The live flow predicts through every screen:
## the copy covers the whole game's state.
##
## A tick (the game's physics tick):
## 1. this side's word to the session, when it records one; the INPUT goes out;
## 2. the misprediction the session found, if any (the live digests from there on are void);
## 3. the confirmed flow steps the frames that came, up to the live flow's frame: checkpoints, the
##    saves the game asks for (`save_requested`, `left_options`: the host writes them), and the
##    session's end when it chooses EXIT;
## 4. after a misprediction: the copy, and the live flow steps again to its frame; the frames from
##    the misprediction on are the corrected line (`corrected_events`, for CatchUpEvents);
## 5. a new live frame, unless the pace leaves this tick out, the window is full (a stall: "Waiting
##    for opponent…" shows when the words stop coming) or this tick's correction already took
##    NetBench.BUDGET_USEC.
##
## The window follows this session's own costs (the self-test's, HELLO's prediction, are a fight
## alone in a thread, before the game renders: a session's steps cost 2 to 8 times as much): every
## CALIBRATE_TICKS it is what NetBench.affordable allows for the mean step and copy of the latest
## fight frames' samples (a correction's frames average their costs out; the rare dear one is the
## overruns' business; a menu's frames cost less, and a window they allowed would go over budget
## at the next fight's start and lower the ceiling), but never below the session's cover (the
## delay START chose counts on predicting that many frames: fewer would wait for the other side's
## words again and again) nor above `ceiling`.
## The ceiling is the window START gave, lowered for good, below the cover too, when corrections go
## over budget OVERRUNS_TO_SHRINK times within OVERRUN_TICKS. Frames that load a fight or a model
## are no sample, and a correction over budget because of one does not count: they are rare and
## dearer than any window can pay for.
##
## The next session's prediction comes from this one's costs too (NetCosts): the mean step and
## copy of its fight frames, all of them, load frames aside (`costs`, counted in TimeHistograms);
## the statistics at the end are theirs too (the latest samples are the session's last fight's).
##
## No Node: the game presents what a tick reports; the tests drive it without a scene.

const OVERRUNS_TO_SHRINK := 3              ## overruns within OVERRUN_TICKS that lower the ceiling by one
const OVERRUN_TICKS := 60
const SAMPLES := 600                       ## step and copy times kept for the statistics
const CALIBRATE_TICKS := 120               ## ticks between the window's calibrations
const CALIBRATE_STEPS := 300               ## steps a calibration needs among the samples
const CALIBRATE_COPIES := 20               ## and copies (without corrections the window costs nothing)

var session: NetSession
var live: GameFlow                          ## the flow shown
var confirmed: GameFlow                     ## the live flow itself in lockstep
var stepped := 0                            ## the frames the confirmed flow has stepped

# What the last tick did.
var new_frame := false                      ## the live flow stepped a new frame (the game presents it)
var corrected := false                      ## frames the live flow showed mispredicted have their real events
var corrected_first := -1                   ## the first frame of the corrected line
var corrected_events: Array[Array] = []     ## per corrected frame from `corrected_first`: its events
var corrected_rounds := PackedInt32Array()  ## per corrected frame: the fight's rounds played after it
## The correction stepped the live flow again. Without, the copy reached its frame: its state is
## right but its frame's outputs (texts, fades, events) are the mispredicted frame's, not to be shown.
var restepped := false
## A frame the confirmed flow stepped asked for a save (GameFlow.save_requested: the auto save).
var save_requested := false
## A frame the confirmed flow stepped left OPTIONS (ProgressCard.saves_options decides the save).
var left_options := false

# Statistics.
var rollbacks := 0
var deepest := 0                            ## the most frames stepped again in one correction
var drifts := 0                             ## live checkpoint digests that differed from the confirmed ones
var overruns := 0                           ## corrections over budget (load frames' among them)
var load_overruns := 0                      ## corrections over budget that stepped a load frame
var loads_left_out := 0                     ## steps that loaded a fight or a model (no sample)
var ceiling := 0                            ## the most the calibrated window may be
var step_usec := PackedInt32Array()         ## the latest SAMPLES fight frames' steps, either flow's (the calibration's)
var copy_usec := PackedInt32Array()         ## the latest SAMPLES copies of a fight's state
var last_step_usec := 0                     ## the latest step of either flow, whatever its frame (`--stats`)
var fight_steps := TimeHistogram.new()      ## every step of a fight frame in the session
var fight_copies := TimeHistogram.new()     ## every copy of a fight's state in the session

var _live_digests: Dictionary[int, int] = {}   ## checkpoint frame → the live flow's digest after it
var _overrun_ticks := PackedInt32Array()
var _ticks := 0
var _tick_loaded := false                   ## this tick stepped a frame that loaded


## `confirmed_flow` is null in lockstep (the session's window is 0); else a second flow built from
## the same START as `live_flow`, with the same digest.
func _init(s: NetSession, live_flow: GameFlow, confirmed_flow: GameFlow = null) -> void:
	session = s
	live = live_flow
	confirmed = confirmed_flow if confirmed_flow != null else live_flow
	ceiling = s.window


func rollback() -> bool:
	return confirmed != live


## One tick with this side's word (used when the session records one) and whether the pace leaves
## the new frame out (NetSession.should_skip_tick, asked once per tick).
func tick(local_word: int, skip: bool) -> void:
	new_frame = false
	corrected = false
	corrected_first = -1
	corrected_events = []
	corrected_rounds = PackedInt32Array()
	restepped = false
	save_requested = false
	left_options = false
	_ticks += 1
	_tick_loaded = false
	var s := session
	if s.state != NetSession.State.RUNNING:
		return
	if rollback() and _ticks % CALIBRATE_TICKS == 0:
		_calibrate()
	s.add_local(local_word)
	s.exchange()
	var started := Time.get_ticks_usec()
	var mismatch := -1
	if rollback():
		mismatch = s.take_mismatch()
		if mismatch >= 0:
			for f: int in _live_digests.keys():
				if f > mismatch:
					_live_digests.erase(f)
		_confirm(mismatch)
		if s.state != NetSession.State.RUNNING:
			return
		if mismatch >= 0:
			_correct()
	if skip:
		return
	if corrected and Time.get_ticks_usec() - started > NetBench.BUDGET_USEC:
		overruns += 1
		if _tick_loaded:
			load_overruns += 1
		else:
			_overrun()
		return
	if not s.can_step(s.frame):
		s.stall()
		return
	var f := s.frame
	_step(live, s.live_pads(f) if rollback() else s.pads(f))
	s.set_frame(f + 1)
	new_frame = true
	if rollback():
		if (f + 1) % NetSession.CHECKPOINT_INTERVAL == 0:
			_live_digests[f + 1] = StateDigest.of(live)
	else:
		_confirmed_step()


## The statistics line of `--stats`.
func stats_line() -> String:
	return "net d%d p%d rtt %d rb %d/%d" % [session.delay, session.window, session.rtt_ms, rollbacks, deepest]


## The statistics for the log at the session's end; the costs are its fight frames'.
func summary() -> String:
	var steps := fight_steps
	var copies := fight_copies
	var s := session
	return "netplay: %s, %d frames, %d rollbacks (deepest %d), %d drifts, %d overruns (%d on loads), %d stalls (%d ticks), %d ticks left out; fights: %d steps avg %.2f ms p90 %.2f ms p99 %.2f ms, %d copies avg %.2f ms p99 %.2f ms" % [
		"rollback (window %d of %d)" % [s.window, ceiling] if rollback() else "lockstep", stepped, rollbacks,
		deepest, drifts, overruns, load_overruns, s.stalls, s.stalled_ticks, s.skipped_ticks, steps.count,
		steps.mean_ms(), steps.fraction_ms(0.9), steps.fraction_ms(0.99), copies.count, copies.mean_ms(),
		copies.fraction_ms(0.99)]


## This session's costs for the next HELLO: the mean step and copy of its fight frames, each when
## it has as many as a calibration needs (else 0, not measured).
func costs() -> NetCosts:
	var c := NetCosts.new()
	if fight_steps.count >= CALIBRATE_STEPS:
		c.step_ms = fight_steps.mean_ms()
	if fight_copies.count >= CALIBRATE_COPIES:
		c.copy_ms = fight_copies.mean_ms()
	return c


## The window the latest samples allow (NetBench.affordable for their mean step and copy), at
## least `least` (and 1) and at most `most`, which wins; −1 while there are too few samples.
static func calibrated(steps: PackedInt32Array, copies: PackedInt32Array, least: int, most: int) -> int:
	if steps.size() < CALIBRATE_STEPS or copies.size() < CALIBRATE_COPIES:
		return -1
	var p := NetBench.affordable(NetBench.mean_ms(steps), NetBench.mean_ms(copies))
	return mini(maxi(p, maxi(least, 1)), maxi(most, 1))


## A session's flow as both sides build it from START (app/game.gd, the tests, a log's replay): no
## movies and no Theater music (either side may lack them), EXIT in the main menu, reading
## DISCONNECT (it ends the session), the host's progress, at the main menu.
static func enter_session(flow: GameFlow, start: NetProtocol.Start) -> void:
	flow.movies_available = false
	flow.theater.music_available = false
	MainMenu.add_exit(flow.data, MainMenu.DISCONNECT_TEXT)
	flow.progress.load_save_data(start.progress)
	flow.menu.enter_with_progress()


## One session frame of `flow` on the session's pads (NetSession.pads: player 1's, player 2's,
## Escape): an Escape on an open pause menu leaves it, and a blocking movie the frame starts ends
## within it (GameFlow.finish_movie). A session's log replays its frames the same way.
static func step_frame(flow: GameFlow, pads: PackedInt32Array) -> void:
	if pads[2] != 0 and flow.pause_menu_open():
		flow.escape_pressed = true
	var words := PackedInt32Array([pads[0], pads[1]])
	flow.step(words)
	flow.finish_movie(words)
	assert(flow.movie_started < 0, "netplay: a session plays no movie")


## The flow steps one session frame, timed; the confirmed flow's frame may ask for a save.
func _step(flow: GameFlow, pads: PackedInt32Array) -> void:
	var loads := _loads(flow)
	var fighting := flow.state == GameFlow.State.FIGHT
	var in_options := flow.state == GameFlow.State.OPTIONS
	var t := Time.get_ticks_usec()
	step_frame(flow, pads)
	_count_step(Time.get_ticks_usec() - t, fighting, _loads(flow) != loads)
	if flow == confirmed:
		save_requested = save_requested or flow.save_requested
		left_options = left_options or (in_options and flow.state != GameFlow.State.OPTIONS)


## A step of `usec`: a frame that loaded a fight or a model is no sample; a fight's frame is one.
func _count_step(usec: int, fighting: bool, loaded: bool) -> void:
	if loaded:
		_tick_loaded = true
		loads_left_out += 1
		return
	last_step_usec = usec
	if fighting:
		_sample(step_usec, usec)
		fight_steps.add(usec)


## A copy of `usec`: a fight's state's is a sample.
func _count_copy(usec: int, fighting: bool) -> void:
	if fighting:
		_sample(copy_usec, usec)
		fight_copies.add(usec)


## The fights and models `flow` has loaded so far.
static func _loads(flow: GameFlow) -> int:
	var n := flow.sim.loads
	for m in flow.sim.model_loads:
		n += m
	return n


## Step 3: the confirmed flow steps the frames with both words, up to the live flow's frame; from
## `mismatch` on they are the corrected line's first frames (the live flow showed them mispredicted).
func _confirm(mismatch: int) -> void:
	var s := session
	var target := mini(s.confirmed(), s.frame)
	while stepped < target:
		var f := stepped
		_step(confirmed, s.pads(f))
		if mismatch >= 0 and f >= mismatch:
			_add_corrected(f, confirmed)
		_confirmed_step()
		if s.state != NetSession.State.RUNNING:
			return


## After a confirmed frame: the session's log, the checkpoint (compared with the live flow's) and
## the end when the main menu's EXIT was chosen.
func _confirmed_step() -> void:
	var s := session
	stepped += 1
	s.set_stepped(stepped)
	if stepped % NetSession.CHECKPOINT_INTERVAL == 0:
		var digest := StateDigest.of(confirmed)
		s.checkpoint(stepped, digest)
		if _live_digests.has(stepped):
			if _live_digests[stepped] != digest:
				drifts += 1
				Log.warning("netplay: the live flow drifted from the confirmed one by frame %d" % stepped)
			_live_digests.erase(stepped)
	if confirmed.quit_requested:
		s.end(NetSession.EndReason.NORMAL)


## Step 4: the live flow takes the confirmed state and steps again to its frame.
func _correct() -> void:
	var s := session
	var fighting := confirmed.state == GameFlow.State.FIGHT
	var t := Time.get_ticks_usec()
	live.copy_state_from(confirmed)
	_count_copy(Time.get_ticks_usec() - t, fighting)
	_live_digests.clear()
	rollbacks += 1
	var to := s.frame
	deepest = maxi(deepest, to - stepped)
	for f in range(stepped, to):
		_step(live, s.live_pads(f))
		restepped = true
		_add_corrected(f, live)
		if (f + 1) % NetSession.CHECKPOINT_INTERVAL == 0:
			_live_digests[f + 1] = StateDigest.of(live)


## Frame `f` of the corrected line, as `flow` just stepped it.
func _add_corrected(f: int, flow: GameFlow) -> void:
	corrected = true
	if corrected_first < 0:
		corrected_first = f
	corrected_events.append(flow.sim.events.items.duplicate())
	corrected_rounds.append(flow.fight.rounds_played if flow.fight != null else 0)


## A correction over the tick's budget without a load frame: the ceiling, and the window with it,
## come down by one when it repeats.
func _overrun() -> void:
	_overrun_ticks.append(_ticks)
	while not _overrun_ticks.is_empty() and _overrun_ticks[0] <= _ticks - OVERRUN_TICKS:
		_overrun_ticks.remove_at(0)
	if _overrun_ticks.size() >= OVERRUNS_TO_SHRINK and session.window > 1:
		ceiling = session.window - 1
		session.set_window(ceiling)
		_overrun_ticks.clear()
		Log.info("netplay: corrections take too long, the prediction window is now %d" % session.window)


## The window from this session's own costs, between the cover and the ceiling; none while it is
## 0 (the two flows of one START differed: no prediction at all).
func _calibrate() -> void:
	if session.window == 0:
		return
	var p := calibrated(step_usec, copy_usec, session.cover, ceiling)
	if p < 0 or p == session.window:
		return
	session.set_window(p)
	Log.info("netplay: a step takes %.2f ms, a copy %.2f ms here: the prediction window is now %d" % [
		NetBench.mean_ms(step_usec), NetBench.mean_ms(copy_usec), session.window])


static func _sample(samples: PackedInt32Array, usec: int) -> void:
	if samples.size() >= SAMPLES:
		samples.remove_at(0)
	samples.append(usec)
