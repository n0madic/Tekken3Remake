extends TestSuite
## Netplay's self-test (NetBench): a fight of the steps asked for, or of the time allowed, with the
## scripted KO taking it into the next round, its state copied now and then; its statistics and the
## prediction they afford.


func test_fight_reaches_the_next_round() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var b := NetBench.measure(NetBench.FRAMES, 0)
	expect_equal(b.step_usec.size(), NetBench.FRAMES, "every step timed")
	expect(b.rounds >= 2, "the KO and a second round in the sample (%d rounds)" % b.rounds)
	expect(b.load_usec > 0 and b.average_ms() > 0.0, b.summary())
	expect_equal(b.copy_usec.size(), NetBench.FRAMES / NetBench.COPY_EVERY, "the copies timed")
	var timed := NetBench.measure(0, 50)
	expect(timed.step_usec.size() > 0, "a time budget alone")


func test_statistics() -> void:
	var b := NetBench.new()
	expect_equal(b.average_ms(), 0.0, "no steps")
	expect_equal(b.percentile_ms(0.99), 0.0)
	for t in 100:
		b.step_usec.append((t + 1) * 1000)
	expect(is_equal_approx(b.average_ms(), 50.5), "the mean")
	expect(is_equal_approx(b.percentile_ms(0.99), 99.0), "the 99th percentile")
	expect(is_equal_approx(b.percentile_ms(1.0), 100.0), "the maximum")
	expect(is_equal_approx(b.percentile_ms(0.5), 50.0), "the median")


func test_prediction() -> void:
	var b := NetBench.new()
	expect_equal(b.prediction(), 0, "nothing measured")
	b.step_usec = PackedInt32Array([1000])
	b.copy_usec = PackedInt32Array([1000])
	expect_equal(b.prediction(), 5, "(8 − 1) / 1 − 2")
	b.step_usec = PackedInt32Array([500])
	b.copy_usec = PackedInt32Array([500])
	expect_equal(b.prediction(), NetProtocol.MAX_PREDICTION, "at most MAX_PREDICTION")
	b.step_usec = PackedInt32Array([3000])
	expect_equal(b.prediction(), 0, "a slow machine: lockstep")
	expect_equal(NetBench.affordable(1.0, 1.0), 5, "(8 − 1) / 1 − 2")
	expect_equal(NetBench.affordable(0.0, 1.0), 0, "no step measured")
	expect_equal(NetBench.affordable(2.0, 7.9), 0, "the copy alone fills the budget")
