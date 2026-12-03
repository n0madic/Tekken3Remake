extends TestSuite

const PracticeViewSpy := preload("res://tests/support/practice_view_spy.gd")


func test_key_display_is_not_drawn_when_off() -> void:
	var flow := imported_flow()
	if flow == null:
		return
	var practice := flow.practice
	flow.fight.practice_intro = 0
	practice.s.put8(PracticeMode.KEY_DISPLAY, 0)
	practice.s.put8(PracticeMode.GUIDE, 0)
	practice.s.put8(PracticeMode.ATTACK_DATA, 0)
	practice.s.put8(PracticeMode.PAUSED, 0)
	practice.s.put8(PracticeMode.SUB, 0)
	practice.s.put8(PracticeMode.REPLAY_SETTING, 0)
	var view := PracticeViewSpy.new()
	view.flow = flow
	view.practice = practice
	view._hud()
	expect_equal(practice.s.u8(PracticeMode.KEY_DISPLAY), 0, "S+0xA0 is OFF")
	expect_equal(view.key_display_calls, 0, "no key display is drawn while OFF")
	practice.s.put8(PracticeMode.KEY_DISPLAY, 1)
	view._hud()
	expect_equal(practice.s.u8(PracticeMode.KEY_DISPLAY), 1, "S+0xA0 is ON")
	expect_equal(view.key_display_calls, 1, "the key display is drawn while ON")
	view.free()


func test_frame_advantage_is_mirrored() -> void:
	expect_equal(FrameDataOverlay.mirrored_advantage(0, 2, 0), 2)
	expect_equal(FrameDataOverlay.mirrored_advantage(0, 2, 1), -2)
	expect_equal(FrameDataOverlay.mirrored_advantage(1, 13, 0), -13)
	expect_equal(FrameDataOverlay.mirrored_advantage(1, 13, 1), 13)


func test_key_display_follows_the_practice_setting() -> void:
	var flow := imported_flow()
	if flow == null:
		return
	flow.practice.s.put8(PracticeMode.KEY_DISPLAY, 0)
	expect(not PracticeView.key_display_enabled(flow.practice), "off hides the key display")
	flow.practice.s.put8(PracticeMode.KEY_DISPLAY, 1)
	expect(PracticeView.key_display_enabled(flow.practice), "on shows it")
