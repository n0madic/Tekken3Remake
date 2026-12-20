extends TestSuite
## Tekken Ball's knock-down (MoveStep's Tekken Ball block, game bug #85): the ball landing on a side
## launches its fighter with a hit reaction no hit chose. A launch from a pose with the launch-angle
## flag adds the reaction record's push angle: the record the fighter's last hit chose, or for a
## fighter no hit has reached since the game started the record at address 0, which the null
## pointer reads (low RAM: zero). The remake had no record there and stopped on an index error
## (a rollback session's live flow met it on 2026-12-20; a plain flow meets it as well).

const DISC_DATA := true
const FLOW_FRAMES := 20000              ## frames at most from the mode's start to its fight
const PAD_SEED := 13
const KNOCKED := 1                      ## the fighter the ball lands on


## A Tekken Ball round as it starts, entered from boot: nobody has hit anybody yet.
func _ball_fight() -> GameFlow:
	var flow := imported_flow()
	if flow == null:
		return null
	flow.movies_available = false
	ProgressRules.open_all(flow.progress)
	flow.menu.start_from_boot(GameMode.BALL, 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = PAD_SEED
	var frames := 0
	while not flow.showing_fight() and frames < FLOW_FRAMES:
		flow.step(PackedInt32Array([rng.randi() & 0x0FFF | (0x6000 if rng.randf() < 0.5 else 0), rng.randi() & 0x0FFF]))
		frames += 1
	while flow.showing_fight() and flow.fight.round_state != RoundState.FIGHT and frames < FLOW_FRAMES:
		flow.step(PackedInt32Array([0, 0]))
		frames += 1
	if not expect(flow.fight.mode == GameMode.BALL and flow.fight.round_state == RoundState.FIGHT,
			"a Tekken Ball round runs"):
		return null
	return flow


## The ball lands on the knocked fighter's side while it holds a pose with the launch-angle flag
## (its own pose row, flagged); MoveStep and the move start of that frame. Returns its facing's
## turn from its aim (a launch's facing is the aim plus the reaction's push angle).
func _knock_down(flow: GameFlow) -> int:
	var sim := flow.sim
	var f := sim.fight.fighters[KNOCKED]
	var opp := sim.fight.opponent(f)
	var pose := MoveRow.new()
	for p in f.pose_move.get_property_list():
		if p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
			pose.set(p["name"] as String, f.pose_move.get(p["name"] as String))
	pose.flags |= MoveFlag.LAUNCH_ANGLE
	f.pose_move = pose
	sim.fight.ball._vput32(TekkenBall.POINT, f.index + 1)
	sim.moves.step(f)
	expect_equal(f.transition, Transition.HIT_AIR, "the ball's knock-down is a juggle")
	sim.moves.start_or_advance(f, opp)
	expect_equal(f.ballistic, 1, "the fighter flies")
	return Fx.s16(f.facing - f.aim_dir)


func test_a_fighter_never_hit_launches_by_the_record_at_address_0() -> void:
	var flow := _ball_fight()
	if flow == null:
		return
	var f := flow.sim.fight.fighters[KNOCKED]
	var zeros := PackedInt32Array()
	zeros.resize(FightTables.REACTION_WORDS)
	expect_equal(f.reaction, zeros, "no hit has set the reaction: the null pointer reads low RAM")
	expect_equal(_knock_down(flow), 0, "the launch adds the word at 0x1C, zero")


func test_a_fighter_hit_before_launches_by_its_last_record() -> void:
	var flow := _ball_fight()
	if flow == null:
		return
	var record := PackedInt32Array()
	for r: PackedInt32Array in flow.sim.t.reactions:
		if r[MoveSystem.Reaction.PUSH_ANGLE] != 0:
			record = r
			break
	if not expect(not record.is_empty(), "a reaction record with a push angle"):
		return
	var angle := record[MoveSystem.Reaction.PUSH_ANGLE]
	flow.sim.fight.fighters[KNOCKED].reaction = record
	expect_equal(_knock_down(flow), Fx.s16(angle), "the launch adds the last record's angle")
