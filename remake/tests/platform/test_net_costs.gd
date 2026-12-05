extends TestSuite
## NetCosts: a session's costs replace those it measured; the file round trip (a missing or broken
## file reads as nothing measured, a write cut off leaves the previous one: SaveStore's temporary
## file); HELLO's prediction is the least of the self-test's and what the costs afford; NetPlay
## reads, keeps and writes them, and `--fresh` neither reads nor writes.

const DIR := "user://test_net_costs_%d"


func test_take() -> void:
	var c := _costs(2.0, 3.0)
	expect(not c.take(NetCosts.new()), "nothing measured: nothing changes")
	expect(c.take(_costs(1.5, 0.0)), "a lockstep session's step")
	expect_equal([c.step_ms, c.copy_ms], [1.5, 3.0], "the step replaced, the copy kept")
	expect(c.take(_costs(2.5, 1.0)), "a better copy and a worse step both replace")
	expect_equal([c.step_ms, c.copy_ms], [2.5, 1.0])
	expect(not c.take(_costs(2.5, 1.0)), "the same costs: no change")


func test_file() -> void:
	var dir := DIR % OS.get_process_id()
	var path := dir + "/costs.json"
	var missing := NetCosts.read(path)
	expect_equal([missing.step_ms, missing.copy_ms], [0.0, 0.0], "no file: nothing measured")
	expect(_costs(2.42, 2.94).write(path), "written, its folder made")
	expect(not FileAccess.file_exists(path + SaveStore.TEMPORARY_SUFFIX), "through a temporary file, renamed")
	var back := NetCosts.read(path)
	expect_equal([back.step_ms, back.copy_ms], [2.42, 2.94], "read back")
	# A write cut off before its rename: a complete temporary file is the newest, a partial one is not.
	_store(path + SaveStore.TEMPORARY_SUFFIX, "{\"step_ms\": 3.25, \"copy_ms\": 2.19}")
	var newest := NetCosts.read(path)
	expect_equal([newest.step_ms, newest.copy_ms], [3.25, 2.19], "the complete temporary file first")
	_store(path + SaveStore.TEMPORARY_SUFFIX, "{\"step_ms\": 3.")
	var kept := NetCosts.read(path)
	expect_equal([kept.step_ms, kept.copy_ms], [2.42, 2.94], "a partial one: the previous file")
	DirAccess.remove_absolute(path + SaveStore.TEMPORARY_SUFFIX)
	for text: String in ["not json", "[1, 2]", "{\"step_ms\": \"x\", \"copy_ms\": -3}"]:
		_store(path, text)
		var broken := NetCosts.read(path)
		expect_equal([broken.step_ms, broken.copy_ms], [0.0, 0.0], "'%s': nothing measured" % text)
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(dir)


func test_prediction() -> void:
	var bench := _bench(1000, 500)
	expect_equal(bench.prediction(), 5, "the self-test: (8 − 0.5) / 1 − 2")
	expect_equal(NetCosts.new().prediction(bench), 5, "no session yet: the self-test's")
	expect_equal(_costs(2.42, 2.94).prediction(bench), 0, "the Fold7's session costs: lockstep")
	expect_equal(_costs(1.5, 0.0).prediction(bench), 3, "a step alone: the self-test's copy, (8 − 0.5) / 1.5 − 2")
	expect_equal(_costs(0.5, 0.2).prediction(bench), 5, "cheaper sessions never raise the self-test's")
	expect_equal(_costs(1.5, 1.0).prediction(null), 0, "no self-test: no prediction")


func test_net_play() -> void:
	var dir := DIR % OS.get_process_id()
	var path := dir + "/costs.json"
	var net := NetPlay.new()
	net.costs_path = path
	net.bench = _bench(1000, 500)
	expect_equal(net.prediction(), 5, "no session yet: the self-test's")
	net.keep_costs(NetCosts.new())
	expect(not FileAccess.file_exists(path), "a session that measured nothing writes nothing")
	net.keep_costs(_costs(2.42, 2.94))
	expect_equal(net.prediction(), 0, "the next session predicts from this one's costs")
	var next := NetPlay.new()
	next.costs_path = path
	next.bench = net.bench
	expect_equal(next.prediction(), 0, "and so does the next run, from the file")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(dir)
	var fresh := NetPlay.new()
	fresh._parse_arguments(PackedStringArray(["--fresh"]))
	expect_equal(fresh.costs_path, "", "--fresh: no file")
	fresh.bench = net.bench
	fresh.keep_costs(_costs(2.42, 2.94))
	expect_equal(fresh.prediction(), 0, "the run's own sessions still count")
	for n: NetPlay in [net, next, fresh]:
		n.free()


static func _store(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


static func _costs(step: float, copy: float) -> NetCosts:
	var c := NetCosts.new()
	c.step_ms = step
	c.copy_ms = copy
	return c


## A self-test whose every step takes `step_usec` and every copy `copy_usec`.
static func _bench(step_usec: int, copy_usec: int) -> NetBench:
	var b := NetBench.new()
	for i in 100:
		b.step_usec.append(step_usec)
	for i in 10:
		b.copy_usec.append(copy_usec)
	return b
