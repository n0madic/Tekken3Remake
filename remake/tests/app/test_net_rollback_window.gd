extends TestSuite
## NetRollback's window from the session's own costs: the calibration (NetBench.affordable for the
## mean step and copy) between the session's cover and the ceiling, the ceiling lowered by repeated
## overruns (below the cover too), and no calibration while the window is 0; the samples are fight
## frames', load frames aside, and the session's costs and statistics are every fight frame's.


func test_calibrated() -> void:
	expect_equal(NetRollback.calibrated(_samples(100, 1000), _samples(100, 1000), 0, 8), -1, "too few steps")
	expect_equal(NetRollback.calibrated(_samples(600, 1000), _samples(10, 1000), 0, 8), -1, "too few copies")
	expect_equal(NetRollback.calibrated(_samples(600, 1000), _samples(30, 1000), 0, 8), 5, "(8 − 1) / 1 − 2")
	expect_equal(NetRollback.calibrated(_samples(600, 1000), _samples(30, 1000), 0, 3), 3, "at most the ceiling")
	expect_equal(NetRollback.calibrated(_samples(600, 3000), _samples(30, 2000), 0, 8), 1, "at least 1")
	expect_equal(NetRollback.calibrated(_samples(600, 3000), _samples(30, 2000), 2, 8), 2, "at least the cover")
	expect_equal(NetRollback.calibrated(_samples(600, 3000), _samples(30, 2000), 4, 3), 3, "the ceiling over the cover")
	# The mean: a tenth of steps at 10 ms makes 1.9 ms of 1 ms ones, (8 − 1) / 1.9 − 2 = 1.
	var steps := _samples(540, 1000)
	steps.append_array(_samples(60, 10000))
	expect_equal(NetRollback.calibrated(steps, _samples(30, 1000), 0, 8), 1, "the mean step")


func test_overruns_lower_the_ceiling() -> void:
	var r := _rollback(4)
	expect_equal(r.ceiling, 4, "START's window")
	for i in NetRollback.OVERRUNS_TO_SHRINK:
		r._ticks = 10 + i
		r._overrun()
	expect_equal([r.ceiling, r.session.window], [3, 3], "repeated overruns: one less")
	r._ticks = 200
	r._overrun()
	r._ticks = 200 + NetRollback.OVERRUN_TICKS
	r._overrun()
	r._overrun()
	expect_equal(r.ceiling, 3, "overruns further apart than OVERRUN_TICKS do not add up")
	r.step_usec = _samples(600, 500)
	r.copy_usec = _samples(30, 500)
	r._calibrate()
	expect_equal(r.session.window, 3, "a calibration stays within the ceiling")
	r.step_usec = _samples(600, 3000)
	r._calibrate()
	expect_equal(r.session.window, 2, "and follows dearer steps down to the cover")
	r.step_usec = _samples(600, 1000)
	r._calibrate()
	expect_equal(r.session.window, 3, "and back up")
	for i in NetRollback.OVERRUNS_TO_SHRINK * 2:
		r._ticks = 1000 + i
		r._overrun()
	expect_equal([r.ceiling, r.session.window], [1, 1], "overruns go below the cover")


func test_no_calibration_without_prediction() -> void:
	var r := _rollback(4)
	r.session.set_window(0)
	r.step_usec = _samples(600, 500)
	r.copy_usec = _samples(30, 500)
	r._calibrate()
	expect_equal(r.session.window, 0, "the window 0 stays")


func test_samples_are_fight_frames() -> void:
	var r := _rollback(4)
	r._count_step(500, false, false)
	r._count_copy(400, false)
	expect_equal([r.step_usec.size(), r.copy_usec.size(), r.fight_steps.count, r.fight_copies.count], [0, 0, 0, 0],
		"a menu's frames are no sample")
	expect_equal(r.last_step_usec, 500, "but the latest step for --stats")
	r._count_step(700, true, false)
	r._count_copy(600, true)
	expect_equal([r.step_usec, r.copy_usec], [PackedInt32Array([700]), PackedInt32Array([600])], "a fight's are")
	expect_equal([r.fight_steps.count, r.fight_copies.count], [1, 1], "and the session's costs count them")
	r._count_step(9000, true, true)
	expect_equal([r.step_usec.size(), r.fight_steps.count, r.loads_left_out, r.last_step_usec], [1, 1, 1, 700],
		"a load frame is left out")


func test_fight_frame_means() -> void:
	var r := _rollback(4)
	for i in NetRollback.CALIBRATE_STEPS - 1:
		r.fight_steps.add(2000)
	for i in NetRollback.CALIBRATE_COPIES - 1:
		r.fight_copies.add(3000)
	var few := r.costs()
	expect_equal([few.step_ms, few.copy_ms], [0.0, 0.0], "too few samples: not measured")
	r.fight_steps.add(2600)
	r.fight_copies.add(3000)
	var c := r.costs()
	expect(is_equal_approx(c.step_ms, 2.002), "the steps' mean (%f)" % c.step_ms)
	expect(is_equal_approx(c.copy_ms, 3.0), "the copies' mean (%f)" % c.copy_ms)
	expect(r.summary().ends_with("fights: 300 steps avg 2.00 ms p90 2.00 ms p99 2.00 ms, 20 copies avg 3.00 ms p99 3.00 ms"),
		"the summary's costs are the fight frames' (%s)" % r.summary())


## A NetRollback over a session whose START gave `window` with a cover of 2 (no flows: only the
## window is used).
func _rollback(window: int) -> NetRollback:
	var ends := LoopbackTransport.pair(LoopbackTransport.Link.new())
	var s := NetSession.new(ends[0], true, NetProtocol.Hello.new(), NetProtocol.Start.new())
	s._window_limit = window
	s.window = window
	s.cover = 2
	return NetRollback.new(s, null)


static func _samples(count: int, usec: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(count)
	out.fill(usec)
	return out
