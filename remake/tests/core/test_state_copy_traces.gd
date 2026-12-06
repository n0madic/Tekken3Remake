extends TestSuite
## Rollback through the whole game as the flow traces play it (tools/research/flow_trace.py), as
## test_state_copy.gd does through VS MODE: a straight run A plays the trace's pads; a confirmed flow
## S follows them some frames behind; a live flow L runs 1–8 frames ahead of S on pads that are
## wrong from some frame on (either player's, any buttons) and takes S's state once S is past L's
## first wrong frame, as netplay does after a misprediction. L must equal A by the full dump on
## every COMPARE_EVERY-th frame it steps on the true pads. Each scenario plays windows of its trace:
## A steps alone to a window's start, S and L start from a whole copy of it there (the replay's
## ring too), and the rollback runs through the window. The windows hold the title, the attract
## fight's end and the demonstration, the options, every mode's select, a Tekken Ball point and
## its match's end, Tekken Force's levels, the team and survival results, the Ogre scene with
## True Ogre's fight and the ending's start, and the rankings; a scenario's log names the game
## states copies were made in, and every state A stayed in for MIN_STATE_FRAMES has some.

const SLOW := true
const DISC_DATA := true
const COMPARE_EVERY := 3                ## A's dump is kept for every 3rd frame
const MISPREDICT_CHANCE := 0.12         ## per frame the live flow steps on predicted pads
const MIN_STATE_FRAMES := 60            ## a game state A stays in this long gets copies
const ROLLBACK_SEED := 41


func test_attract() -> void:
	_rollback("attract", [Vector2i(0, 800), Vector2i(1950, 2700)])


func test_options() -> void:
	_rollback("options", [Vector2i(0, 1000)])


func test_practice() -> void:
	_rollback("practice", [Vector2i(0, 400), Vector2i(4700, 6000)])


func test_ranking_exit() -> void:
	_rollback("ranking_exit", [Vector2i(2000, 2150)])


func test_team_battle() -> void:
	_rollback("team_battle", [Vector2i(0, 300), Vector2i(4700, 5300), Vector2i(6700, 7000)])


func test_survival() -> void:
	_rollback("survival", [Vector2i(3600, 4200)])


func test_ball_versus() -> void:
	_rollback("ball_versus", [Vector2i(0, 900), Vector2i(8000, 8400)])


func test_force() -> void:
	_rollback("force", [Vector2i(0, 1200), Vector2i(6700, 7000)])


func test_ogre() -> void:
	_rollback("ogre", [Vector2i(15600, 17687)])


func _rollback(scenario: String, windows: Array[Vector2i]) -> void:
	if not require(FlowTrace.path(scenario), "run tools/research/flow_trace.py first"):
		return
	var played := TraceFlow.new(FlowTrace.load_scenario(scenario))
	var outdated := played.outdated()
	if not expect(outdated.is_empty(), "%s: %s" % [scenario, outdated]):
		return
	var straight := _flow(played)
	if straight == null:
		return
	var started := Time.get_ticks_msec()
	var at := 0
	var totals := {"frames": 0, "compared": 0, "copies": 0, "copy_usec": 0}
	var copied_in := {}                 # game state → copies made in it
	var state_frames := {}              # game state → frames A spent in it within the windows
	for window in windows:
		var to := mini(window.y, played.trace.frames)
		while at < window.x:
			played.frame(straight, played.pads(at))
			at += 1
		var confirmed := _clone(played, straight)
		var live := _clone(played, straight)
		var pads: Array[PackedInt32Array] = []
		var hashes := {}                # window frame → A's hash after it
		for f in to - at:
			pads.append(played.pads(at + f))
			played.frame(straight, pads[f])
			state_frames[straight.state] = (state_frames.get(straight.state, 0) as int) + 1
			if f % COMPARE_EVERY == 0:
				hashes[f] = StateDump.hash_of(straight)
		if not _window(scenario, played, confirmed, live, pads, hashes, at, totals, copied_in):
			return
		at = to
	for state: int in state_frames:
		if (state_frames[state] as int) >= MIN_STATE_FRAMES:
			expect(copied_in.has(state), "%s: a copy in game state %d (copies per state %s)" % [scenario, state, copied_in])
	Log.info("test_state_copy_traces: %s: %d frames in %d windows, %d compared, %d copies, a copy %d us on average, %d ms; copies per game state %s" % [
		scenario, totals["frames"], windows.size(), totals["compared"], totals["copies"],
		(totals["copy_usec"] as int) / maxi(totals["copies"] as int, 1), Time.get_ticks_msec() - started, copied_in])


## The rollback through one window of `pads` from trace frame `first`; false after a difference.
func _window(scenario: String, played: TraceFlow, confirmed: GameFlow, live: GameFlow, pads: Array[PackedInt32Array],
		hashes: Dictionary, first: int, totals: Dictionary, copied_in: Dictionary) -> bool:
	var rng := RandomNumberGenerator.new()
	rng.seed = ROLLBACK_SEED + first
	var n := pads.size()
	var s_at := 0                       # frames S has stepped in the window
	var l_at := 0                       # frames L has stepped
	var wrong_from := -1                # L's first wrong frame since its last copy
	while s_at < n:
		var lead := rng.randi_range(1, StateCopy.MAX_PREDICTION)
		while l_at < mini(s_at + lead, n):
			var word := pads[l_at]
			if wrong_from < 0 and rng.randf() < MISPREDICT_CHANCE:
				wrong_from = l_at
			if wrong_from >= 0:
				word = _wrong(word, rng)
			played.frame(live, word)
			l_at += 1
			if wrong_from < 0 and hashes.has(l_at - 1):
				totals["compared"] = (totals["compared"] as int) + 1
				if StateDump.hash_of(live) != hashes[l_at - 1]:
					failures.append("%s: L after trace frame %d (state %d sub %d) differs from the straight run" % [
						scenario, first + l_at - 1, live.state, live.sub])
					return false
		var advance := 1 if rng.randf() < 0.3 else rng.randi_range(1, StateCopy.MAX_PREDICTION)
		while s_at < mini(s_at + advance, l_at):
			played.frame(confirmed, pads[s_at])
			s_at += 1
			advance -= 1
		if wrong_from >= 0 and s_at > wrong_from:
			var t := Time.get_ticks_usec()
			live.copy_state_from(confirmed)
			totals["copy_usec"] = (totals["copy_usec"] as int) + Time.get_ticks_usec() - t
			totals["copies"] = (totals["copies"] as int) + 1
			copied_in[confirmed.state] = (copied_in.get(confirmed.state, 0) as int) + 1
			if hashes.has(s_at - 1) and StateDump.hash_of(confirmed) != hashes[s_at - 1]:
				failures.append("%s: S after a copy at trace frame %d differs from the straight run" % [scenario, first + s_at - 1])
				return false
			l_at = s_at
			wrong_from = -1
	totals["frames"] = (totals["frames"] as int) + n
	return true


## A flow with `src`'s whole state: its copy, and the replay's ring in full (a state copy takes
## only the slots a misprediction can have written).
func _clone(played: TraceFlow, src: GameFlow) -> GameFlow:
	var flow := _flow(played)
	flow.copy_state_from(src)
	for p in 2:
		for i in ReplayState.FRAMES:
			(flow.fight.replay.frames[p][i] as ReplayState.Frame).copy_state_from(src.fight.replay.frames[p][i] as ReplayState.Frame)
	return flow


func _flow(played: TraceFlow) -> GameFlow:
	var flow := imported_flow(played.seed())
	if flow != null:
		played.prepare(flow)
	return flow


## The live flow's predicted pads from its first wrong frame on: one player's word is another.
static func _wrong(word: PackedInt32Array, rng: RandomNumberGenerator) -> PackedInt32Array:
	var out := word.duplicate()
	var p := rng.randi_range(0, 1)
	while out[p] == word[p]:
		out[p] = rng.randi() & 0xFFFF
	return out
