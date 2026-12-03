extends TestSuite


func _attack_move(length: int, first: int, last: int) -> MoveRow:
	var move := MoveRow.new()
	move.length = length
	move.active_first = first
	move.active_last = last
	move.attack_record = 0
	return move


func test_keeps_the_last_attack_and_advantage_until_the_next_contact() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	me.pose_move = _attack_move(30, 11, 12)
	me.pose_frame = 5
	tracker.update(me, opponent)
	expect_equal(tracker.data.startup_text(), "11 (ACTIVE 11 - 12)")
	expect_equal(tracker.data.advantage, 0, "no contact yet")
	me.pose_frame = 10
	opponent.pose_move = _attack_move(59, 0, 0)
	opponent.pose_move.attack_record = -1
	opponent.in_reaction = 1
	tracker.update(me, opponent)
	expect_equal(tracker.data.advantage, 39, "the contact freezes the live advantage")
	me.pose_frame = 30
	opponent.in_reaction = 0
	opponent.pose_move = null
	tracker.update(me, opponent)
	expect_equal(tracker.data.advantage, 39, "the advantage does not fall to zero")
	expect_equal(tracker.data.startup_text(), "11 (ACTIVE 11 - 12)", "the startup does not fall to zero")
	me.pose_move = _attack_move(40, 15, 16)
	me.pose_frame = 0
	tracker.update(me, opponent)
	expect_equal(tracker.data.startup_text(), "15 (ACTIVE 15 - 16)", "a new attack refreshes the startup")
	expect_equal(tracker.data.advantage, 39, "but the advantage waits for a new contact")
	opponent.pose_move = _attack_move(60, 0, 0)
	opponent.pose_move.attack_record = -1
	opponent.in_reaction = 1
	me.pose_frame = 10
	tracker.update(me, opponent)
	expect_equal(tracker.data.advantage, 30, "a new contact refreshes the advantage")


func test_whiff_punish_is_not_a_block_punish() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	var victim_tracker := PracticeFrameDataTracker.new()
	opponent.pose_move = _attack_move(30, 5, 8)
	opponent.pose_frame = 20
	opponent.whiffed = 1
	tracker.update(me, opponent)
	victim_tracker.update(opponent, me)
	me.pose_move = _attack_move(30, 5, 8)
	me.pose_frame = 10
	me.contact_this_move = 1
	opponent.was_hit_this_move = 1
	opponent.in_reaction = 1
	tracker.update(me, opponent)
	victim_tracker.update(opponent, me)
	expect(tracker.data.punish, "a whiff punish is a punish")
	expect(tracker.data.whiff_punish, "and it is marked as a whiff punish, not a block punish")
	expect(not victim_tracker.data.punish, "the victim's own panel gets no punish")


func test_block_punish_is_flagged_for_the_punisher() -> void:
	var victim := FighterState.new()
	var punisher := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	victim.pose_move = _attack_move(30, 5, 8)
	victim.pose_frame = 6
	victim.contact_this_move = 1
	punisher.guarded = 1
	tracker.update(punisher, victim)
	victim.pose_frame = 20
	victim.contact_this_move = 1
	punisher.guarded = 0
	punisher.was_hit_this_move = 1
	tracker.update(punisher, victim)
	punisher.pose_move = _attack_move(30, 5, 8)
	punisher.pose_frame = 10
	punisher.contact_this_move = 1
	victim.was_hit_this_move = 1
	victim.in_reaction = 1
	tracker.update(punisher, victim)
	expect(tracker.data.punish, "a hit during the recovery of a blocked move is a punish")


func test_punisher_hit_during_the_window_is_not_a_punish() -> void:
	var victim := FighterState.new()
	var punisher := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	victim.pose_move = _attack_move(40, 5, 8)
	victim.pose_frame = 6
	victim.contact_this_move = 1
	punisher.guarded = 1
	tracker.update(punisher, victim)
	victim.pose_frame = 7
	punisher.guarded = 0
	punisher.in_reaction = 1
	tracker.update(punisher, victim)
	victim.pose_frame = 20
	victim.contact_this_move = 1
	tracker.update(punisher, victim)
	punisher.in_reaction = 0
	punisher.pose_move = _attack_move(30, 5, 8)
	punisher.pose_frame = 10
	punisher.contact_this_move = 1
	victim.was_hit_this_move = 1
	tracker.update(punisher, victim)
	expect(not tracker.data.punish, "a hit taken while the blocked move recovers voids the punish")


func test_counter_and_normal_hits_are_not_punishes() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	opponent.pose_move = _attack_move(30, 5, 8)
	opponent.pose_frame = 3
	tracker.update(me, opponent)
	me.pose_move = _attack_move(30, 5, 8)
	me.pose_frame = 10
	me.contact_this_move = 1
	opponent.was_hit_this_move = 1
	tracker.update(me, opponent)
	expect(not tracker.data.punish, "a hit during startup is a counter, not a punish")
	var normal_me := FighterState.new()
	var normal_opponent := FighterState.new()
	var normal_tracker := PracticeFrameDataTracker.new()
	normal_tracker.update(normal_me, normal_opponent)
	normal_me.contact_this_move = 1
	normal_opponent.was_hit_this_move = 1
	normal_tracker.update(normal_me, normal_opponent)
	expect(not normal_tracker.data.punish, "a hit on a neutral opponent is not a punish")


func test_clean_start_and_guard_all_do_not_punish() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	tracker.update(me, opponent)
	expect(not tracker.data.punish, "a clean practice start has no punish")
	var attacker := FighterState.new()
	var blocker := FighterState.new()
	var guard_tracker := PracticeFrameDataTracker.new()
	blocker.guarded = 1
	guard_tracker.update(attacker, blocker)
	attacker.pose_move = _attack_move(30, 5, 8)
	attacker.pose_frame = 10
	attacker.contact_this_move = 1
	blocker.was_hit_this_move = 1
	guard_tracker.update(attacker, blocker)
	expect(not guard_tracker.data.punish, "hitting a guard is not a block punish")


func test_trade_is_not_a_punish() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	opponent.pose_move = _attack_move(30, 5, 8)
	opponent.pose_frame = 20
	me.was_hit_this_move = 1
	tracker.update(me, opponent)
	me.pose_move = _attack_move(30, 5, 8)
	me.pose_frame = 10
	me.contact_this_move = 1
	opponent.was_hit_this_move = 1
	opponent.hit_clean = 1
	opponent.in_reaction = 1
	tracker.update(me, opponent)
	expect(not tracker.data.punish, "hitting back after being hit is not a punish")


func test_whiff_punish_is_flagged_during_recovery() -> void:
	var victim := FighterState.new()
	var punisher := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	victim.pose_move = _attack_move(40, 5, 8)
	victim.pose_frame = 8
	victim.whiffed = 1
	tracker.update(punisher, victim)
	victim.whiffed = 0
	victim.pose_frame = 9
	punisher.pose_move = _attack_move(30, 5, 8)
	punisher.pose_frame = 10
	punisher.contact_this_move = 1
	victim.was_hit_this_move = 1
	tracker.update(punisher, victim)
	expect(tracker.data.punish, "a hit during a whiffed move's recovery is a punish")
	expect(tracker.data.whiff_punish, "and it is a whiff punish")


func test_hit_on_the_whiffed_moves_last_active_frame_is_not_a_whiff_punish() -> void:
	var victim := FighterState.new()
	var punisher := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	victim.pose_move = _attack_move(40, 5, 8)
	victim.pose_frame = 8
	victim.whiffed = 1
	punisher.pose_move = _attack_move(30, 5, 8)
	punisher.pose_frame = 10
	punisher.contact_this_move = 1
	victim.was_hit_this_move = 1
	tracker.update(punisher, victim)
	expect(not tracker.data.punish, "the last active frame is not recovery")


func test_counter_hit_is_flagged() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	me.pose_move = _attack_move(30, 5, 8)
	me.pose_frame = 10
	me.contact_this_move = 1
	opponent.was_hit_this_move = 1
	opponent.counter_hit = 1
	tracker.update(me, opponent)
	expect(tracker.data.counter, "a counter hit is flagged for the attacker")
	expect(not tracker.data.punish, "a counter hit is not a punish")


func test_airborne_contact_freezes_the_advantage() -> void:
	var me := FighterState.new()
	var opponent := FighterState.new()
	var tracker := PracticeFrameDataTracker.new()
	me.pose_move = _attack_move(30, 11, 12)
	me.pose_frame = 10
	opponent.pose_move = _attack_move(50, 0, 0)
	opponent.pose_move.attack_record = -1
	opponent.in_air = 1
	tracker.update(me, opponent)
	expect_equal(tracker.data.advantage, 30)
	opponent.in_air = 0
	tracker.update(me, opponent)
	expect_equal(tracker.data.advantage, 30)
