class_name NetCosts
extends RefCounted
## What a step and a state copy of netplay's flows cost on this device in a session: their means
## over its fight frames, where corrections are dearest (NetRollback.costs). The self-test
## (NetBench) times a fight alone in a thread before the game renders, and a session's main thread
## pays 2 to 8 times as much, so NetPlay keeps the latest session's costs in PATH and HELLO's
## prediction is the least of the self-test's and what these afford (`prediction`). Each is the
## latest session's that measured it, never a worst kept for good: a session after a bad one sets
## it back. A session in lockstep copies nothing and measures the step alone.

const PATH := "user://netplay/costs.json"

var step_ms := 0.0                         ## 0: not measured
var copy_ms := 0.0                         ## 0: not measured


## The costs kept in `path` (SaveStore.load_document: an interrupted write's complete temporary
## file first); none measured when there is no file or it is not theirs.
static func read(path: String) -> NetCosts:
	var c := NetCosts.new()
	var d := SaveStore.load_document(path)
	if d.is_empty():
		if FileAccess.file_exists(path):
			Log.warning("netplay: %s is not the session costs, ignored" % path)
		return c
	c.step_ms = _cost(d.get("step_ms"))
	c.copy_ms = _cost(d.get("copy_ms"))
	return c


## Keeps these costs in `path`, its folder made, as SaveStore keeps the saves (a write cut off
## leaves the previous file); whether they were written.
func write(path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return SaveStore.write_text(path, JSON.stringify({"step_ms": step_ms, "copy_ms": copy_ms}))


## A session's costs replace those it measured; whether any changed.
func take(measured: NetCosts) -> bool:
	var changed := false
	if measured.step_ms > 0.0 and measured.step_ms != step_ms:
		step_ms = measured.step_ms
		changed = true
	if measured.copy_ms > 0.0 and measured.copy_ms != copy_ms:
		copy_ms = measured.copy_ms
		changed = true
	return changed


## HELLO's prediction: the self-test's, or less when these costs afford less (NetBench.affordable;
## a copy never measured in a session is the self-test's). 0 without a self-test.
func prediction(bench: NetBench) -> int:
	if bench == null:
		return 0
	var p := bench.prediction()
	if step_ms > 0.0:
		var copy := copy_ms if copy_ms > 0.0 else NetBench.fraction_ms(bench.copy_usec, 0.99)
		p = mini(p, NetBench.affordable(step_ms, copy))
	return p


func describe() -> String:
	return "a step %.2f ms, a copy %.2f ms" % [step_ms, copy_ms]


static func _cost(value: Variant) -> float:
	return maxf(value as float, 0.0) if value is float or value is int else 0.0
