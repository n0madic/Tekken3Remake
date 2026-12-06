extends TestSuite
## GameFlow.copy_state_from, rollback netplay's state copy (StateCopy).
##
## Completeness: every field of a source state is changed to a new value (fighter references to
## another fighter, move rows to new rows), the state is copied into a flow at boot and again into
## one in a fight, and the two states then match field by field, objects shared within each state
## alike, sharing no object or packed array but the shared data. The sources are in a VS MODE fight,
## a Tekken Ball fight, a Tekken Force fight and the attract demonstration's performance; the screens
## of every mode are changed with them. The fields a copy leaves alone are listed in NOT_COPIED, each
## with its reason.
##
## Rollback: a flow A runs straight on the true pads; a confirmed flow S follows the true pads some
## frames behind; a live flow L runs 1–8 frames ahead of S on pads that are wrong from some frame on,
## and takes S's state once S is past L's first wrong frame, as netplay does after a misprediction.
## L equals A by the full dump after every frame it steps on the true pads: through the character
## select, the VS screen, a pause with Escape, the rounds, a KO and its replay, the replay ring
## wrapping, a round 2 started by `reset()`, the match's end and the exit. Each flow has a
## FightContent of its own; the content S's state was copied from and the shared flow data are
## unchanged at the end.

const SLOW := true
const DISC_DATA := true

## The fields a copy does not take, per class: configuration (the destination keeps its own) and
## outputs a step clears before it writes them.
const NOT_COPIED := {
	"GameFlow": [
		"content", "data", "rules", "modes", "movies_available", "performance_factory", "performance_frames",
		"card_loader",                                   # configuration
		"presents_mode", "picture", "fades", "movie_started", "performed", "texts", "save_requested",
		"quit_requested",                                # outputs of the frame
	],
	"RuleSet": ["*"],                                    # configuration
	"PoseSolver": ["*"],                                 # a system (its rules' arm bend)
	"FightSimulation": ["events"],                       # outputs of the frame
	"FighterAnimation": ["look_base"],                   # a constant matrix built once
	"CameraDirector": ["byte_cut", "shape", "swing_limits"],   # constants the arcade's camera replaces
	"CpuOpponent": ["step_buttons"],                     # a constant the arcade's CPU replaces
	"TheaterScreen": ["music_available"],                # configuration (the build's music)
	# The performance's demonstration and models (the flow's factory makes them), and the frame's events.
	"EnbuPerformance": ["demo", "motions", "fighter_tables", "pose_tables", "models", "events"],
	"CameraReel": ["bank", "streams", "tables"],         # the demonstration's reel
	"FighterSkeleton": ["solver", "tables", "offsets", "parents", "scale"],   # the model's
}
## Fields the mutator leaves alone: the copy's preconditions and the keys it makes objects by.
const KEPT := {
	"GameFlow": ["movie_blocking", "performance_demo"],
	"FightState": ["slots"],                             # the round's merged move index, shared by reference
	"ScriptedFighter": ["model_costume"],
}
const MODE_FLOW_FRAMES := 20000         ## frames at most to reach a mode's fight or the performance

const FIGHT_FRAMES := 120               ## frames of the fight before the source state is taken
const FRAME_LIMIT := 6000               ## the straight run's frames at most
const KO_ROUND_FRAME := 330             ## each round's KO: past the replay ring's 300 frames
const PAUSE_ROUND_FRAME := 100          ## round 1's pause
const ESCAPE_AFTER := 30                ## frames of the pause menu before Escape
const UNPAUSE_AFTER := 120              ## frames of the pause menu before Start, if Escape was not taken
const SELECT_PERIOD := 8                ## frames between the exit's Select presses
const SELECT_BROWSE := 60               ## frames of the character select with the directions alone
const DIRECTIONS := PadState.UP | PadState.DOWN | PadState.LEFT | PadState.RIGHT
const FIGHT_MASK := 0xFFFF & ~(PadState.START | PadState.SELECT)
const MISPREDICT_CHANCE := 0.15         ## per frame the live flow steps on predicted pads
const SHORT_PHASE_CHANCE := 0.5         ## the same in the short phases
const SHORT_PHASES: Array[String] = ["select", "vs screen", "pause", "after the match"]
const WRONG_START_CHANCE := 0.05        ## a wrong pad word with Start (a predicted pause)
## The phases the rollback test must copy in (`_phase`).
const PHASES: Array[String] = ["select", "vs screen", "loading", "round start", "round", "ring wrapped",
	"pause", "replay", "round end", "round 2", "after the match"]
const PAD_SEED := 31
const ROLLBACK_SEED := 32


## Changes every field of a state to a new value of its type.
class Mutator:
	extends RefCounted
	var rng := RandomNumberGenerator.new()
	var fighters: Array[FighterState] = []
	var keep := {}                      ## class name → fields left as they are
	var _seen := {}

	func object(o: Object) -> void:
		if o == null or o is WeakRef or o.get_script() == null or StateDump.is_shared(o) or _seen.has(o):
			return
		_seen[o] = true
		var kept: Variant = keep.get(StateDump.class_of(o))
		for name in StateDump.fields_of(o):
			if kept != null and name in (kept as Array):
				continue
			var v: Variant = o.get(name)
			match typeof(v):
				TYPE_OBJECT:
					var ob := v as Object
					# A reference to a fight's record points at another; a fighter of its own
					# (the attract demonstration's) is changed field by field.
					if ob is FighterState and fighters.has(ob):
						o.set(name, fighters[rng.randi_range(0, fighters.size() - 1)])
					elif ob is MoveRow:
						o.set(name, _row())
					else:
						object(ob)
				TYPE_ARRAY:
					_array(v as Array)
				TYPE_DICTIONARY:
					var d: Dictionary = v
					for k: Variant in d:
						d[k] = _element(d[k])
				TYPE_NIL, TYPE_CALLABLE, TYPE_SIGNAL:
					pass
				_:
					o.set(name, value(v))

	func _array(a: Array) -> void:
		if a.is_read_only():
			return
		for i in a.size():
			a[i] = _element(a[i])

	func _element(v: Variant) -> Variant:
		match typeof(v):
			TYPE_OBJECT:
				var ob := v as Object
				if ob is MoveRow:
					return _row()
				object(ob)
				return v
			TYPE_ARRAY:
				_array(v as Array)
				return v
			TYPE_NIL, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_DICTIONARY:
				return v
		return value(v)

	func _row() -> MoveRow:
		var row := MoveRow.new()
		row.index = rng.randi_range(0, 9999)
		return row

	func value(v: Variant) -> Variant:
		match typeof(v):
			TYPE_BOOL:
				return not (v as bool)
			TYPE_INT:
				return (v as int) + rng.randi_range(1, 0xFFFF)
			TYPE_FLOAT:
				return (v as float) + 0.5
			TYPE_STRING:
				return (v as String) + "~"
			TYPE_STRING_NAME:
				return StringName(str(v) + "~")
			TYPE_VECTOR2I:
				return (v as Vector2i) + Vector2i(1, rng.randi_range(1, 99))
			TYPE_VECTOR3I:
				return (v as Vector3i) + Vector3i(1, 1, rng.randi_range(1, 99))
			TYPE_COLOR:
				return Color(rng.randf(), rng.randf(), rng.randf(), rng.randf())
			TYPE_PACKED_BYTE_ARRAY:
				var out := PackedByteArray()
				out.resize(maxi((v as PackedByteArray).size(), 1))
				for i in out.size():
					out[i] = rng.randi() & 0xFF
				return out
			TYPE_PACKED_INT32_ARRAY:
				var out := PackedInt32Array()
				out.resize(maxi((v as PackedInt32Array).size(), 1))
				for i in out.size():
					out[i] = rng.randi_range(-0x8000, 0x7FFF)
				return out
			TYPE_PACKED_INT64_ARRAY:
				var out := PackedInt64Array()
				out.resize(maxi((v as PackedInt64Array).size(), 1))
				for i in out.size():
					out[i] = rng.randi()
				return out
			TYPE_PACKED_STRING_ARRAY:
				var out := (v as PackedStringArray).duplicate()
				out.append("~")
				return out
		push_error("Mutator: no new value for a %s" % type_string(typeof(v)))
		return v


## Rollback over a whole VS MODE match: L, copied from S after each misprediction, equals the
## straight run A after every frame it steps on the true pads.
func test_rollback_matches_straight_run() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var data := FlowData.load_from(AssetCatalog.ROOT.path_join("tables/flow.json"))
	var data_hash := StateDump.content_hash(data)
	var straight := _straight_run(data)
	var pads: Array[PackedInt32Array] = straight[0]
	var hashes: PackedInt64Array = straight[1]
	var a_content: FightContent = straight[2]
	var n := pads.size()
	var confirmed := _vs_flow(FightContent.load_from(AssetCatalog.ROOT), data)
	var live := _vs_flow(FightContent.load_from(AssetCatalog.ROOT), data)
	var rng := RandomNumberGenerator.new()
	rng.seed = ROLLBACK_SEED
	var s_at := 0                       # frames S has stepped
	var l_at := 0                       # frames L has stepped
	var wrong_from := -1                # L's first wrong frame since its last copy
	var copies := 0
	var copy_usec := 0
	var compared := 0
	var phases := {}                    # phase → copies made in it
	while s_at < n:
		var lead := rng.randi_range(1, StateCopy.MAX_PREDICTION)
		while l_at < mini(s_at + lead, n):
			var word := pads[l_at]
			var chance := SHORT_PHASE_CHANCE if _phase(live) in SHORT_PHASES else MISPREDICT_CHANCE
			if wrong_from < 0 and rng.randf() < chance:
				wrong_from = l_at
			if wrong_from >= 0:
				word = _wrong(word, rng)
			_frame(live, word)
			l_at += 1
			if wrong_from < 0:
				compared += 1
				if StateDump.hash_of(live) != hashes[l_at - 1]:
					_report(live, pads, l_at, data, "L after frame %d" % (l_at - 1))
					return
		var advance := 1 if rng.randf() < 0.3 else rng.randi_range(1, StateCopy.MAX_PREDICTION)
		while s_at < mini(s_at + advance, l_at):
			_frame(confirmed, pads[s_at])
			s_at += 1
			advance -= 1
		if wrong_from >= 0 and s_at > wrong_from:
			var t := Time.get_ticks_usec()
			live.copy_state_from(confirmed)
			copy_usec += Time.get_ticks_usec() - t
			copies += 1
			var phase := _phase(confirmed)
			phases[phase] = (phases.get(phase, 0) as int) + 1
			if StateDump.hash_of(confirmed) != hashes[s_at - 1]:
				_report(confirmed, pads, s_at, data, "S after a copy at frame %d" % (s_at - 1))
				return
			l_at = s_at
			wrong_from = -1
	expect(copies > 100, "the live flow was copied often (%d copies)" % copies)
	for phase: String in PHASES:
		expect(phases.has(phase), "a copy in phase '%s' (%s)" % [phase, phases])
	expect_equal(StateDump.content_hash(confirmed.content), StateDump.content_hash(a_content),
		"the copies leave the content alone")
	expect_equal(StateDump.content_hash(data), data_hash, "the flow data is untouched")
	Log.info("test_state_copy: %d frames, %d compared, %d copies, a GameFlow copy %d us on average; copies per phase %s" % [
		n, compared, copies, copy_usec / maxi(copies, 1), phases])


## What a flow is doing, for the rollback test's coverage.
static func _phase(flow: GameFlow) -> String:
	var fight := flow.fight
	if flow.state == GameFlow.State.QUICK_SELECT:
		return "after the match" if fight.fighters[0].round_wins > 0 else "select"
	if flow.state == GameFlow.State.VS:
		return "vs screen"
	if not flow.showing_fight():
		return "loading"
	if flow.pause_menu_open():
		return "pause"
	if fight.replay.mode == ReplayState.PLAYING:
		return "replay"
	match fight.round_state:
		RoundState.INTRO:
			return "round start"
		RoundState.FIGHT:
			if fight.fighters[0].round_wins > 0:
				return "round 2"
			return "ring wrapped" if fight.replay.recorded >= ReplayState.FRAMES else "round"
	return "round end"


## The straight run A: the true pads of each frame (the second word's high half: Escape), A's hash
## after each frame and A's content.
func _straight_run(data: FlowData) -> Array:
	var content := FightContent.load_from(AssetCatalog.ROOT)
	var flow := _vs_flow(content, data)
	var rng := RandomNumberGenerator.new()
	rng.seed = PAD_SEED
	var pads: Array[PackedInt32Array] = []
	var hashes := PackedInt64Array()
	var script := {"paused": false, "pause_frames": 0, "match_over": false, "select_frames": 0}
	var seen := {}
	for frame in FRAME_LIMIT:
		var word := _true_pads(flow, rng, script, frame)
		pads.append(word)
		_frame(flow, word)
		hashes.append(StateDump.hash_of(flow))
		seen[_phase(flow)] = true
		if flow.state == GameFlow.State.TRANSITION:
			break
	expect_equal(flow.state, GameFlow.State.TRANSITION, "the straight run left VS MODE")
	expect_equal(seen.keys().filter(func(p: String) -> bool: return not p in PHASES).size(), 0, "known phases")
	for phase: String in PHASES:
		expect(seen.has(phase), "the straight run went through '%s'" % phase)
	var waited := script["pause_frames"] as int
	expect(waited > ESCAPE_AFTER and waited < UNPAUSE_AFTER, "Escape closed the pause (%d frames)" % waited)
	return [pads, hashes, content]


## The true pads: the directions alone, then random pads through the select screens; random pads without Start and Select in
## the fight, round 1's pause and its Escape, Start + Select after the match.
func _true_pads(flow: GameFlow, rng: RandomNumberGenerator, script: Dictionary, frame: int) -> PackedInt32Array:
	if script["match_over"] as bool:
		return PackedInt32Array([PadState.START | (PadState.SELECT if (frame / SELECT_PERIOD) % 2 == 1 else 0), 0, 0])
	if flow.state == GameFlow.State.QUICK_SELECT and (script["select_frames"] as int) < SELECT_BROWSE:
		script["select_frames"] = (script["select_frames"] as int) + 1
		return PackedInt32Array([rng.randi() & DIRECTIONS, rng.randi() & DIRECTIONS, 0])
	if flow.state != GameFlow.State.FIGHT:
		return PackedInt32Array([rng.randi() & 0x0FFF | (0x6000 if rng.randf() < 0.5 else 0), rng.randi() & 0x0FFF, 0])
	if flow.fight.match_result != 0 and flow.fight.round_state == RoundState.END:
		script["match_over"] = true
	if flow.pause_menu_open():
		var waited := script["pause_frames"] as int
		script["pause_frames"] = waited + 1
		if waited == ESCAPE_AFTER:
			return PackedInt32Array([0, 0, 1])
		if waited == UNPAUSE_AFTER:
			return PackedInt32Array([PadState.START, 0, 0])
		return PackedInt32Array([0, 0, 0])
	if not (script["paused"] as bool) and flow.fight.round_state == RoundState.FIGHT \
			and flow.fight.round_frame >= PAUSE_ROUND_FRAME:
		script["paused"] = true
		return PackedInt32Array([PadState.START, 0, 0])
	return PackedInt32Array([rng.randi() & FIGHT_MASK, rng.randi() & FIGHT_MASK, 0])


## The live flow's predicted pads from its first wrong frame on: player 2's word is another.
static func _wrong(word: PackedInt32Array, rng: RandomNumberGenerator) -> PackedInt32Array:
	var other := word[1]
	while other == word[1]:
		other = rng.randi() & FIGHT_MASK
		if rng.randf() < WRONG_START_CHANCE:
			other |= PadState.START
	return PackedInt32Array([word[0], other, word[2]])


## One frame of a flow: the KO hook, Escape as app/game.gd passes it, the step.
static func _frame(flow: GameFlow, word: PackedInt32Array) -> void:
	_knock_out(flow)
	if word[2] != 0 and flow.pause_menu_open():
		flow.escape_pressed = true
	flow.step(PackedInt32Array([word[0], word[1]]))


## Before each frame of every flow, from the flow's own state: while a round runs both fighters keep
## their health until KO_ROUND_FRAME, then player 2 is knocked out as a blow would (combat.gd), with
## the replay of the KO.
static func _knock_out(flow: GameFlow) -> void:
	var fight := flow.fight
	if flow.state != GameFlow.State.FIGHT or fight.round_state != RoundState.FIGHT:
		return
	var winner := fight.fighters[0]
	var loser := fight.fighters[1]
	if fight.round_frame < KO_ROUND_FRAME:
		for f: FighterState in [winner, loser]:
			if f.health > 0:
				f.health = f.health_max
		return
	if loser.health == 0:
		return
	loser.health = 0
	loser.ko = 1
	if fight.ko_started == 0:
		fight.replay.start_ko(winner)
		fight.ko_started = 1


## The first difference between `flow` after `frames` frames and a straight run of the same frames.
func _report(flow: GameFlow, pads: Array[PackedInt32Array], frames: int, data: FlowData, what: String) -> void:
	var again := _vs_flow(FightContent.load_from(AssetCatalog.ROOT), data)
	for i in frames:
		_frame(again, pads[i])
	failures.append("%s differs from the straight run:\n%s" % [what,
		StateDump.difference(StateDump.lines_of(again), StateDump.lines_of(flow), 12)])


## A flow at VS MODE's start with every character open.
static func _vs_flow(content: FightContent, data: FlowData) -> GameFlow:
	var flow := GameFlow.new(content, data, RuleSet.original(), 3)
	flow.movies_available = false
	ProgressRules.open_all(flow.progress)
	flow.menu.start_from_boot(GameMode.VS, 1)
	return flow


func test_copy_is_complete() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	# Content of its own: the mutator changes what the state reaches, the content's rows aside.
	var content := FightContent.load_from(AssetCatalog.ROOT)
	var data := FlowData.load_from(AssetCatalog.ROOT.path_join("tables/flow.json"))
	var source := _fight_flow(content, data, 5, 11)
	_mutate(source, 21)
	var target := GameFlow.new(content, data, RuleSet.original(), 77)
	_expect_copy(source, target, "into a flow at boot")
	var again := _fight_flow(content, data, 9, 12)
	_mutate(source, 22)
	_expect_copy(source, again, "into a flow in a fight")
	_expect_copy(source, target, "into the same flow again")


## The modes' own state: a Tekken Ball fight and a Tekken Force fight copied into a flow at boot,
## into a VS MODE fight and into each other (the ball or the level made, kept, dropped).
func test_copy_of_the_modes_is_complete() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var content := FightContent.load_from(AssetCatalog.ROOT)
	var data := FlowData.load_from(AssetCatalog.ROOT.path_join("tables/flow.json"))
	var ball := _fight_flow(content, data, 6, 13, GameMode.BALL)
	var force := _fight_flow(content, data, 7, 14, GameMode.FORCE)
	if not expect(ball.fight.ball != null and force.fight.force != null, "a Tekken Ball and a Tekken Force fight"):
		return
	# Two popups over the ball: one placed this frame (the simulation's view), one earlier.
	for view: ViewMatrix in [ball.sim.view, ViewMatrix.new()]:
		var popup := TekkenBall.BallPopup.new()
		popup.view = view
		ball.fight.ball.popups.append(popup)
		ball.fight.ball._slots.append(ball.fight.ball.popups.size() - 1)
	_mutate(ball, 23)
	_mutate(force, 24)
	var target := GameFlow.new(content, data, RuleSet.original(), 78)
	_expect_copy(ball, target, "Tekken Ball into a flow at boot")
	_expect_copy(force, target, "Tekken Force into the Tekken Ball copy")
	var vs := _fight_flow(content, data, 8, 15)
	_expect_copy(ball, vs, "Tekken Ball into a VS MODE fight")
	_mutate(ball, 25)
	_expect_copy(ball, vs, "Tekken Ball into the same flow again")
	var plain := _fight_flow(content, data, 10, 16)
	_expect_copy(plain, vs, "VS MODE into the Tekken Ball copy")


## The attract demonstration's performance, copied into a flow at boot (which makes its own through
## its factory) and into the same flow again, and dropped by a copy of a flow in a fight.
func test_copy_of_the_performance_is_complete() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var content := FightContent.load_from(AssetCatalog.ROOT)
	var data := FlowData.load_from(AssetCatalog.ROOT.path_join("tables/flow.json"))
	var enbu := EnbuAssets.load_from(AssetCatalog.ROOT)
	var source := GameFlow.new(content, data, RuleSet.original(), 17)
	source.movies_available = false
	source.performance_factory = enbu.performance
	for frame in MODE_FLOW_FRAMES:
		if source.performance != null and source.performance.frame > 120:
			break
		source.step(PackedInt32Array([0, 0]))
	if not expect(source.performance != null and source.performance.frame > 120, "the performance plays"):
		return
	_mutate(source, 26)
	var target := GameFlow.new(content, data, RuleSet.original(), 79)
	target.performance_factory = enbu.performance
	_expect_copy(source, target, "the performance into a flow at boot")
	expect(target.performance.backdrop == target.fight.backdrop, "the performance turns the fight's panorama")
	_mutate(source, 27)
	_expect_copy(source, target, "the performance into the same flow again")
	_expect_copy(_fight_flow(content, data, 11, 18), target, "a fight into the performance's copy")


func _mutate(flow: GameFlow, seed: int) -> void:
	var mutator := Mutator.new()
	mutator.rng.seed = seed
	mutator.fighters = flow.fight.fighters
	mutator.keep = KEPT
	mutator.object(flow)


## Copies `source` into `target` and expects them equal.
func _expect_copy(source: GameFlow, target: GameFlow, what: String) -> void:
	var ring_before := _ring_lines(target)
	target.copy_state_from(source)
	var ignore := NOT_COPIED.duplicate()
	ignore["ReplayState"] = ["frames"]                 # the ring, checked slot by slot below
	for line in StateDump.differences(source, target, ignore):
		failures.append("%s: %s" % [what, line])
	for path in StateDump.shared_paths(source, target, NOT_COPIED):
		failures.append("%s: shared %s" % [what, path])
	_expect_ring(source, target, ring_before, what)
	_expect_configuration(target, what)


## The ring slots a copy takes equal the source's; the others are the destination's own.
func _expect_ring(source: GameFlow, target: GameFlow, before: Array[PackedStringArray], what: String) -> void:
	var src := source.fight.replay
	var copied := {}
	for k in range(-StateCopy.RING_WINDOW, StateCopy.RING_WINDOW + 1):
		copied[posmod(src.record + k, ReplayState.FRAMES)] = true
	for i in StateCopy.RING_WINDOW + 1:
		copied[i] = true
	var after := _ring_lines(target)
	var mine := _ring_lines(source)
	for side in 2:
		for i in ReplayState.FRAMES:
			var expected := mine[side * ReplayState.FRAMES + i] if copied.has(i) else before[side * ReplayState.FRAMES + i]
			if after[side * ReplayState.FRAMES + i] != expected:
				failures.append("%s: replay slot %d of side %d %s" % [what, i, side,
					"not copied" if copied.has(i) else "written outside the window"])
				return


static func _ring_lines(flow: GameFlow) -> Array[PackedStringArray]:
	var out: Array[PackedStringArray] = []
	for side in 2:
		for i in ReplayState.FRAMES:
			out.append(StateDump.lines_of(flow.fight.replay.frames[side][i] as ReplayState.Frame))
	return out


## The destination keeps its own configuration: its screens' flow, its systems' fight.
func _expect_configuration(target: GameFlow, what: String) -> void:
	for part: FlowPart in [target.menu, target.quick, target.select, target.practice, target.vs_screen, target.match_flow]:
		expect(part.g == target, "%s: %s keeps its flow" % [what, StateDump.class_of(part)])
	var sim := target.sim
	for system: Object in [sim.moves, sim.physics, sim.combat, sim.animation, sim.camera, sim.round_flow, sim.ai, sim.cpu]:
		expect((system.get("fight") as Object) == target.fight, "%s: %s keeps its fight" % [what, StateDump.class_of(system)])
	expect(target.fight.practice_pads.get_object() == target.practice, "%s: the practice hook is the flow's" % what)
	for f in target.fight.fighters:
		if f.body != null:
			expect(f.body.attachments.solver == sim.animation.solver, "%s: the bodies use the flow's pose solver" % what)
	if target.fight.ball != null:
		expect(target.fight.ball.fight == target.fight, "%s: the ball is the flow's fight's" % what)
	if target.fight.force != null:
		expect(target.fight.force.fight == target.fight, "%s: the level is the flow's fight's" % what)
	expect(target.match_flow.ogre.g == target and target.ending.roll.data == target.data, "%s: the screens keep their flow" % what)


## A flow of `mode` (VS MODE by default) FIGHT_FRAMES frames into its fight, on seeded random pads.
func _fight_flow(content: FightContent, data: FlowData, seed: int, pad_seed: int, mode := GameMode.VS) -> GameFlow:
	var flow := GameFlow.new(content, data, RuleSet.original(), seed)
	flow.movies_available = false
	ProgressRules.open_all(flow.progress)
	flow.menu.start_from_boot(mode, 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = pad_seed
	var frames := 0
	while not flow.showing_fight() and frames < MODE_FLOW_FRAMES:
		flow.step(PackedInt32Array([rng.randi() & 0x0FFF | (0x6000 if rng.randf() < 0.5 else 0), rng.randi() & 0x0FFF]))
		frames += 1
	for i in FIGHT_FRAMES:
		flow.step(PackedInt32Array([rng.randi() & 0xF0FF, rng.randi() & 0xF0FF]))
	return flow
