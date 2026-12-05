class_name NetBench
extends RefCounted
## Netplay's self-test (remake-plan.md#netplay): an offline VS fight on the fight simulation, with
## its own FightContent and seeded random pads (BotPads), every step timed. Player 2 is left one
## point of health at KO_FRAME, so the sample holds the dearest frames too when it runs long
## enough: the KO, its slow motion and replay, the next round's start. Rollback re-simulates
## frames within one tick; these numbers say how many this machine can afford.
##
## It runs in a Thread the first time a session is hosted or joined (the result is kept for the
## run and logged, so a phone's logcat shows it), and by itself with `--bench-net[=frames]`.

const SEED := 20261205
const FRAMES := 3600                       ## `--bench-net` without a number
const SELF_TEST_MS := 1000                 ## the self-test's stepping time at host or join
const KO_FRAME := 300                      ## the fight's frame player 2 is left one point of health
const ROUND_TIME := 0                      ## the ROUND TIME option: 20 s, so a second round comes soon

var load_usec := 0                         ## the content's and the first fight's loading
var step_usec := PackedInt32Array()        ## every step's time
var rounds := 0                            ## the rounds played to their end in the sample


## A fight of `frames` steps, or as many as `budget_ms` allow (0: no limit; one of the two is given).
static func measure(frames: int, budget_ms: int) -> NetBench:
	var b := NetBench.new()
	if frames <= 0 and budget_ms <= 0:
		frames = FRAMES
	var started := Time.get_ticks_usec()
	var content := FightContent.load_from(AssetCatalog.ROOT)
	var setup := FightSetup.new()
	setup.seed = SEED
	setup.round_time = ROUND_TIME
	var sim := FightSimulation.new(content, setup, RuleSet.original())
	b.load_usec = Time.get_ticks_usec() - started
	var pads := BotPads.new(SEED)
	var until := Time.get_ticks_msec() + budget_ms
	var frame := 0
	while (frames <= 0 or b.step_usec.size() < frames) and (budget_ms <= 0 or Time.get_ticks_msec() < until):
		if sim.finished or sim.exit_requested:
			b.rounds += sim.fight.rounds_played
			sim = FightSimulation.new(content, setup, RuleSet.original())
			frame = 0
		if frame == KO_FRAME:
			var victim := sim.fight.fighters[1]
			victim.health = mini(victim.health, 1)
		var t := Time.get_ticks_usec()
		sim.step(pads.next())
		b.step_usec.append(Time.get_ticks_usec() - t)
		frame += 1
	b.rounds += sim.fight.rounds_played
	return b


## The mean step in milliseconds.
func average_ms() -> float:
	if step_usec.is_empty():
		return 0.0
	var total := 0
	for t in step_usec:
		total += t
	return total / 1000.0 / step_usec.size()


## The step that `fraction` of the steps do not exceed, in milliseconds (0.99: the 99th percentile).
func percentile_ms(fraction: float) -> float:
	if step_usec.is_empty():
		return 0.0
	var sorted := step_usec.duplicate()
	sorted.sort()
	return sorted[clampi(ceili(fraction * sorted.size()) - 1, 0, sorted.size() - 1)] / 1000.0


func summary() -> String:
	return "netbench: %d steps (%d rounds), loading %.0f ms, step avg %.2f ms, p99 %.2f ms, max %.2f ms" % [
		step_usec.size(), rounds, load_usec / 1000.0, average_ms(), percentile_ms(0.99), percentile_ms(1.0)]
