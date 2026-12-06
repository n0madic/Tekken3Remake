extends TestSuite
## TimeHistogram: the exact mean, percentiles to a bucket's lower bound, the last bucket taking
## everything longer, nothing counted reads 0.


func test_mean_and_percentiles() -> void:
	var h := TimeHistogram.new()
	expect_equal([h.count, h.mean_ms(), h.fraction_ms(0.99)], [0, 0.0, 0.0], "nothing counted")
	for usec: int in [1000, 2000, 3000, 4000, 5005]:
		h.add(usec)
	expect_equal(h.count, 5)
	expect(is_equal_approx(h.mean_ms(), 3.001), "the mean is exact (%f)" % h.mean_ms())
	expect(is_equal_approx(h.fraction_ms(0.5), 3.0), "the median (%f)" % h.fraction_ms(0.5))
	expect(is_equal_approx(h.fraction_ms(0.8), 4.0), "the 80th percentile (%f)" % h.fraction_ms(0.8))
	expect(is_equal_approx(h.fraction_ms(1.0), 5.0), "the longest, to its bucket (%f)" % h.fraction_ms(1.0))
	expect(is_equal_approx(h.fraction_ms(0.0), 1.0), "the shortest (%f)" % h.fraction_ms(0.0))


func test_longer_than_the_buckets() -> void:
	var h := TimeHistogram.new()
	h.add(TimeHistogram.BUCKETS * TimeHistogram.BUCKET_USEC * 3)
	expect(is_equal_approx(h.fraction_ms(1.0), (TimeHistogram.BUCKETS - 1) * TimeHistogram.BUCKET_USEC / 1000.0),
		"the last bucket")
	expect(is_equal_approx(h.mean_ms(), TimeHistogram.BUCKETS * TimeHistogram.BUCKET_USEC * 3 / 1000.0),
		"the mean still exact")


func test_wider_buckets() -> void:
	var h := TimeHistogram.new(1000, 100)  # 1 ms buckets up to 100 ms: round trips
	for ms: int in [80, 83, 83, 99, 250]:
		h.add(ms * 1000 + 600)
	expect(is_equal_approx(h.fraction_ms(0.5), 83.0), "the median, to its millisecond (%f)" % h.fraction_ms(0.5))
	expect(is_equal_approx(h.fraction_ms(0.8), 99.0), "the 80th percentile (%f)" % h.fraction_ms(0.8))
	expect(is_equal_approx(h.fraction_ms(1.0), 99.0), "the longest, in the last bucket (%f)" % h.fraction_ms(1.0))
	expect(is_equal_approx(h.mean_ms(), 119.6), "the mean exact (%f)" % h.mean_ms())
