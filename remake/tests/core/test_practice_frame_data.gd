extends TestSuite


func _attack_move(length: int, first: int, last: int) -> MoveRow:
	var move := MoveRow.new()
	move.length = length
	move.active_first = first
	move.active_last = last
	move.attack_record = 0
	return move


func test_startup_and_active_window() -> void:
	var me := FighterState.new()
	var other := FighterState.new()
	me.pose_move = _attack_move(30, 11, 12)
	me.pose_frame = 5
	var data := PracticeFrameData.read(me, other)
	expect(data.has_attack, "the current attack is shown")
	expect_equal(data.startup, 11)
	expect_equal(data.active_first, 11)
	expect_equal(data.active_last, 12)
	expect_equal(data.startup_text(), "11 (ACTIVE 11 - 12)")


func test_frame_advantage() -> void:
	var me := FighterState.new()
	var other := FighterState.new()
	me.pose_move = _attack_move(30, 11, 12)
	me.pose_frame = 10
	other.pose_move = _attack_move(59, 0, 0)
	other.pose_move.attack_record = -1
	other.in_reaction = 1
	other.pose_frame = 0
	var data := PracticeFrameData.read(me, other)
	expect_equal(data.advantage, 39)
	expect_equal(data.advantage_text(), "+39")
	var other_data := PracticeFrameData.read(other, me)
	expect(not other_data.has_attack, "a reaction is not an attack")
	expect_equal(data.status, "STANDING")
	expect_equal(other_data.status, "STANDING")
	expect_equal(data.lines(), PackedStringArray(["STARTUP 11 (ACTIVE 11 - 12)", "ADV +39", "STATUS STANDING", "DIST 0.00"]))


func test_airborne_and_crouching() -> void:
	var me := FighterState.new()
	var other := FighterState.new()
	other.in_air = 1
	expect_equal(PracticeFrameData.read(other, me).status, "AIRBORNE")
	other.in_air = 0
	other.crouch_move = 1
	expect_equal(PracticeFrameData.read(other, me).status, "CROUCHING")
	other.crouch_move = 0
	expect_equal(PracticeFrameData.read(other, me).status, "STANDING")


func test_block_stun_counts_in_frame_advantage() -> void:
	var attacker := FighterState.new()
	var defender := FighterState.new()
	attacker.pose_move = _attack_move(50, 10, 12)
	attacker.pose_frame = 14
	defender.guarded_prev = 1
	defender.pose_move = _attack_move(19, 0, 0)
	defender.pose_move.attack_record = -1
	defender.pose_frame = 0
	var data := PracticeFrameData.read(attacker, defender)
	expect_equal(data.advantage, -17, "the defender's guard reaction is part of the advantage")


func test_formula_uses_end_windows_and_hitstop() -> void:
	var bank := MotionBank.new()
	bank.branches.append(PackedInt32Array([0xC000, 0, 0, 0, 0, 0, 45, 60, 0xFF]))
	bank.branches.append(PackedInt32Array([0xC000, 0, 0, 0, 0, 0, 20, 30, 0xFF]))
	var attacker := MoveRow.new()
	attacker.bank = bank
	attacker.branches = 0
	var victim := MoveRow.new()
	victim.bank = bank
	victim.branches = 1
	expect(PracticeFrameData.formula_known(attacker, victim), "the end windows are known")
	expect_equal(PracticeFrameData.formula_advantage(attacker, victim, 8), -17, "20 - 45 + 8")
	attacker.hit_freeze = 2
	expect_equal(PracticeFrameData.formula_advantage(attacker, victim, 8), -15, "hitstop is added")


func test_distance_in_metres() -> void:
	var me := FighterState.new()
	var other := FighterState.new()
	me.pos_x = 0
	me.pos_z = 0
	other.pos_x = 1840
	other.pos_z = 0
	var data := PracticeFrameData.read(me, other)
	expect(absf(data.distance - 1.84) < 0.001, "1840 game units are 1.84 m")
	expect_equal(data.distance_text(), "1.84")


func test_zero_active_move_is_not_a_shown_attack() -> void:
	var me := FighterState.new()
	var other := FighterState.new()
	me.pose_move = _attack_move(30, 0, 0)
	me.pose_frame = 5
	var data := PracticeFrameData.read(me, other)
	expect(not data.has_attack, "a move without an active window has no startup to show")
	expect_equal(data.startup_text(), "---")


func test_idle_fighter_has_no_attack_and_no_advantage() -> void:
	var me := FighterState.new()
	var other := FighterState.new()
	var data := PracticeFrameData.read(me, other)
	expect(not data.has_attack)
	expect_equal(data.startup, 0)
	expect_equal(data.advantage, 0)
	expect_equal(data.distance, 0.0)
