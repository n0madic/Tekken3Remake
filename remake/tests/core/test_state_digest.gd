extends TestSuite
## The netplay state digest (StateDigest): two flows stepped with the same pads have the same digest
## every frame, and a change of the random generators, a fighter, the progress or the rules changes it.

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
	]
	for i in changes.size():
		changes[i].call(true)
		expect(StateDigest.of(flow) != base, "change %d moves the digest" % i)
		changes[i].call(false)
		expect_equal(StateDigest.of(flow), base, "change %d undone" % i)
