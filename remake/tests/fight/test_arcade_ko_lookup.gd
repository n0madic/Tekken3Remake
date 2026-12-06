extends TestSuite
## Bug #84 (reproduced): the arcade's KO test (FUN_8018C340) of a fighter with no move pending looks up
## slot −1, the word before its bank type's slot table. The expectations are the arcade program's in
## the harness (both fighters knocked out by a clean hit, no hit to react to, a move row so no branch,
## slot −1, then FUN_8018C340): Paul's bank (type 0) reads a row at address 0 and collapses, its
## pending slot −1 becoming the running one; Jin's (type 9) reads the previous type's last slot,
## row 4849, a down move, and stays as it was. No play is known to reach this in the arcade.
## Needs a conversion from MAME's set alone; skipped otherwise.

const CHARS := [Character.PAUL, Character.JIN]
const FRAMES := 300                 ## into the first round, both fighters standing
const SHARED_LAST_ROW := 4849       ## every bank type's last slot


func test_slot_minus_one_reads_before_the_table() -> void:
	if not require(AssetCatalog.ROOT.path_join(ArcadeFlowData.FILE)):
		return
	if not Assets.arcade_only():
		skip("not a conversion from the arcade set")
		return
	var content := ArcadeFightContent.load_arcade(AssetCatalog.ROOT)
	var sim := ArcadeSimulation.new(content, null, RuleSet.original())
	var m := ArcadeSimulation.Match.new()
	m.chars = PackedInt32Array(CHARS)
	sim.match_choice = m
	sim.flow_step(ArcadeSimulation.SUB_LOAD)
	sim.flow_step(ArcadeSimulation.SUB_ROUND)
	for i in FRAMES:
		sim.begin_panels(PackedInt32Array([0, 0]))
		sim.flow_step(ArcadeSimulation.SUB_FIGHT)
	var fighters := sim.fight.fighters
	expect_equal([fighters[0].bank_type, fighters[1].bank_type], [0, 9], "Paul's and Jin's bank types")
	for t in range(1, (content.common as ArcadeBank).slots.size()):
		expect_equal(content.row_before_slots(t).index, SHARED_LAST_ROW, "type %d: type %d's last slot" % [t, t - 1])
	var before: Array[int] = []
	var poses: Array[MoveRow] = []
	for f: FighterState in [fighters[0], fighters[1]]:
		f.health = 0
		f.hit_clean = 1
		f.got_hit = 0
		f.move_slot = -1
		f.move_row = sim.fight.move_for_slot(f, 0)
		before.append(f.cur_slot)
		poses.append(f.pose_move)
	sim.moves.step_all()
	var paul := fighters[0]
	expect_equal(paul.pose_move, sim.fight.move_for_slot(paul, ArcadeMoveSystem.ARCADE_COLLAPSE_SLOT), "Paul collapses")
	expect_equal(Fx.s16(paul.cur_slot), -1, "Paul's running slot: the pending −1")
	var jin := fighters[1]
	expect_equal(jin.cur_slot, before[1], "Jin's running slot unchanged")
	expect_equal(jin.pose_move, poses[1], "Jin's move unchanged")
