extends TestSuite
## The staff roll after an arcade ending (ending.ovl FUN_80112798): left alone it ends by itself
## and the game goes on to the ranking, with no button pressed.

const MAX_FRAMES := 20_000          ## the roll lasts about 9,700 frames


## Frames the roll runs with no button pressed until it reports it is over (−1: it never ends),
## and the phases it went through.
func _run(flow: GameFlow, phases: Array[int]) -> int:
	var roll := flow.ending.roll
	roll.reset()
	roll.start()
	for frame in MAX_FRAMES:
		if roll.step(flow):
			return frame + 1
		if phases.is_empty() or phases[-1] != roll.phase:
			phases.append(roll.phase)
	return -1


func test_ends_by_itself() -> void:
	var flow := imported_flow()
	if flow == null:
		return
	var phases: Array[int] = []
	var frames := _run(flow, phases)
	expect(frames > 0, "the roll never ends without a button")
	if frames > 0:
		# The nominal end of the list (620 + 80 + 80 frames, bug #27 not reproduced) is a few
		# hundred frames longer than the game's 9,573.
		expect(frames > 9500 and frames < 10_500, "the roll lasts %d frames" % frames)
	expect_equal(phases[-1], StaffRoll.Phase.LOGO, "the Namco logo comes last")


func test_skip_ends_it_at_once() -> void:
	var flow := imported_flow()
	if flow == null:
		return
	var roll := flow.ending.roll
	roll.reset()
	roll.start()
	roll.skip = 1
	expect(roll.step(flow), "a skipped roll is over")
