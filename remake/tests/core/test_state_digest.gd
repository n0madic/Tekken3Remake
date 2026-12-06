extends TestSuite
## The netplay state digest (StateDigest): two flows stepped with the same pads have the same digest
## every frame, and a change of the random generators, a fighter, the progress, the rules, a mode's
## block or a screen's state changes it.

const FRAMES := 900
const PAD_SEED := 3


func test_same_steps_same_digest() -> void:
	var a := imported_flow(7)
	if a == null:
		return
	var b := imported_flow(7)
	for f: GameFlow in [a, b]:
		f.menu.start_from_boot(GameMode.VS, 1)
	expect_equal(StateDigest.of(a), StateDigest.of(b), "the start")
	var rng := RandomNumberGenerator.new()
	rng.seed = PAD_SEED
	for frame in FRAMES:
		var pads := PackedInt32Array([rng.randi() & 0xFFFF, rng.randi() & 0xFFFF])
		a.step(pads)
		b.step(pads)
		if not expect_equal(StateDigest.of(a), StateDigest.of(b), "frame %d" % frame):
			return


func test_digest_sees_changes() -> void:
	var flow := imported_flow(7)
	if flow == null:
		return
	flow.menu.start_from_boot(GameMode.VS, 1)
	var base := StateDigest.of(flow)
	expect_equal(StateDigest.of(flow), base, "the same state, the same digest")
	var changes: Array[Callable] = [
		func(on: bool) -> void: flow.fight.rng.state += 1 if on else -1,
		func(on: bool) -> void: flow.fight.fighters[0].pos_x += 1 if on else -1,
		func(on: bool) -> void: flow.progress.put8(GameProgress.AUTO_SAVE, flow.progress.u8(GameProgress.AUTO_SAVE) ^ 1),
		func(on: bool) -> void: flow.fight.rules.fix_unlock_pace = on,
		func(on: bool) -> void: flow.options.cursors[2] += 1 if on else -1,
		func(on: bool) -> void: flow.theater.cursor += 1 if on else -1,
		func(on: bool) -> void: flow.ranking.name.put8(0, flow.ranking.name.u8(0) ^ 1),
		func(on: bool) -> void: flow.results.state.put8(4, flow.results.state.u8(4) ^ 1),
		func(on: bool) -> void: flow.ending.roll.clock += 1 if on else -1,
		func(on: bool) -> void: flow.match_flow.ogre.frame += 1 if on else -1,
	]
	for i in changes.size():
		changes[i].call(true)
		expect(StateDigest.of(flow) != base, "change %d moves the digest" % i)
		changes[i].call(false)
		expect_equal(StateDigest.of(flow), base, "change %d undone" % i)


## Tekken Ball's and Tekken Force's blocks are in the digest.
func test_digest_sees_the_modes() -> void:
	for mode: int in [GameMode.BALL, GameMode.FORCE]:
		var flow := imported_flow(7)
		if flow == null:
			return
		ProgressRules.open_all(flow.progress)
		flow.menu.start_from_boot(mode, 1)
		var rng := RandomNumberGenerator.new()
		rng.seed = PAD_SEED
		var frames := 0
		while not flow.showing_fight() and frames < 20000:
			flow.step(PackedInt32Array([rng.randi() & 0x0FFF | (0x6000 if rng.randf() < 0.5 else 0), 0]))
			frames += 1
		var block: ByteBlock = null
		if mode == GameMode.BALL and flow.fight.ball != null:
			block = flow.fight.ball.b
		elif mode == GameMode.FORCE and flow.fight.force != null:
			block = flow.fight.force.v
		if not expect(block != null, "mode %d reached its fight" % mode):
			continue
		var base := StateDigest.of(flow)
		block.put8(8, block.u8(8) ^ 1)
		expect(StateDigest.of(flow) != base, "mode %d: its block moves the digest" % mode)
		block.put8(8, block.u8(8) ^ 1)
		expect_equal(StateDigest.of(flow), base, "mode %d: undone" % mode)
