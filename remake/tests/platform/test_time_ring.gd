extends TestSuite
## TimeRing: counts summed over the entries later than a time; the oldest dropped once it is full.


func test_counts_after_a_time() -> void:
	var ring := TimeRing.new(8)
	expect_equal(ring.count_after(-1), 0, "empty")
	ring.add(10)
	ring.add(20, 3)
	ring.add(30, 0)
	ring.add(40, 2)
	expect_equal(ring.count_after(0), 6, "all of them")
	expect_equal(ring.count_after(10), 5, "later than 10, not at it")
	expect_equal(ring.count_after(40), 0, "none later than the last")


func test_the_oldest_dropped() -> void:
	var ring := TimeRing.new(4)
	for t in range(1, 7):
		ring.add(t * 10)
	expect_equal(ring.count_after(0), 4, "four kept")
	expect_equal(ring.count_after(30), 3, "40, 50 and 60")
