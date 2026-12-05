extends TestSuite
## The main menu (MainMenu): TEKKEN BALL and TEKKEN FORCE start their modes; the remake's EXIT entry
## after the last of the game's asks the app to end; the remake's direct start (a netplay session's
## VS MODE) sets up what choosing the mode on the menu does.

const SELECT_FRAMES := 600


func test_ball_and_force_start() -> void:
	for mode: int in [MainMenu.MODE_BALL, MainMenu.MODE_FORCE]:
		var flow := imported_flow()
		if flow == null:
			return
		flow.state = GameFlow.State.MENU
		flow.sub = 0
		flow.progress.ball_new = 1
		var idle := PackedInt32Array([0, 0])
		flow.step(idle)
		var shown := -1
		for i in flow.menu.entries.size():
			if flow.menu.entries[i].entry.mode == mode:
				shown = i
		expect(shown >= 0, "mode %d is listed" % mode)
		flow.progress.menu_cursor = shown
		flow.step(PackedInt32Array([PadState.START, 0]))
		flow.step(idle)
		expect_equal(flow.state, GameFlow.State.PREPARE, "mode %d starts" % mode)
		expect_equal(flow.region.mode, mode, "mode %d" % mode)
		if mode == MainMenu.MODE_BALL:
			expect_equal(flow.progress.ball_new, 2, "choosing Tekken Ball counts towards its NEW mark")


func test_exit_entry_is_added_once_after_the_last() -> void:
	var data := FlowData.new()
	MainMenu.add_exit(data)
	expect(data.menu_entries.is_empty(), "no list, no EXIT")
	var last := FlowData.MenuEntry.new()
	last.mode = MainMenu.MODE_OPTIONS
	last.index = 9
	data.menu_entries.append(last)
	MainMenu.add_exit(data)
	MainMenu.add_exit(data)
	expect_equal(data.menu_entries.size(), 2, "one EXIT, however often it is added")
	var exit := data.menu_entries[1]
	expect_equal(exit.text, "EXIT", "its words")
	expect_equal(exit.mode, MainMenu.MODE_EXIT, "its mode")
	expect_equal(exit.index, 9, "the last entry's colour when there is no TIME ATTACK")
	expect_equal(exit.two_players, 0, "for one pad too")


func test_exit_uses_time_attacks_colour() -> void:
	var data := FlowData.new()
	var time := FlowData.MenuEntry.new()
	time.mode = GameMode.TIME_ATTACK
	time.index = 3
	var options := FlowData.MenuEntry.new()
	options.mode = MainMenu.MODE_OPTIONS
	options.index = 9
	data.menu_entries.append(time)
	data.menu_entries.append(options)
	MainMenu.add_exit(data)
	var exit := data.menu_entries[-1]
	expect_equal(exit.mode, MainMenu.MODE_EXIT, "EXIT is added after the game's list")
	expect_equal(exit.index, 3, "EXIT takes TIME ATTACK's colour, not the last entry's")


func test_exit_quits_only_when_chosen() -> void:
	var untouched := imported_flow()
	if untouched == null:
		return
	# The suite's flows share one FlowData: EXIT goes into a copy of its own.
	var data := FlowData.load_from(AssetCatalog.ROOT.path_join("tables/flow.json"))
	expect(data.menu_entries.all(func(e: FlowData.MenuEntry) -> bool: return e.mode != MainMenu.MODE_EXIT),
		"the converted list has no EXIT")
	MainMenu.add_exit(data)
	var flow := GameFlow.new(_flow_content, data, RuleSet.original(), 1)
	flow.state = GameFlow.State.MENU
	flow.sub = 0
	var idle := PackedInt32Array([0, 0])
	flow.step(idle)
	var shown := flow.menu.entries.size() - 1
	expect_equal(flow.menu.entries[shown].entry.mode, MainMenu.MODE_EXIT, "EXIT ends the list")
	flow.progress.menu_cursor = 0
	var up := PackedInt32Array([PadState.UP, 0])
	flow.step(up)
	flow.step(idle)
	expect_equal(flow.progress.menu_cursor, shown, "up from the first entry wraps to EXIT")
	expect(not flow.quit_requested, "the cursor on EXIT quits nothing")
	flow.step(PackedInt32Array([PadState.START, 0]))
	expect(not flow.quit_requested, "choosing is the step before the entry acts")
	flow.step(idle)
	expect(flow.quit_requested, "EXIT asks the app to end")
	expect_equal(flow.state, GameFlow.State.MENU, "and the flow stays on the menu")
	untouched.state = GameFlow.State.MENU
	untouched.sub = 0
	untouched.step(idle)
	expect(untouched.menu.entries.all(func(e: MainMenu.Entry) -> bool: return e.entry.mode != MainMenu.MODE_EXIT),
		"a flow nobody added EXIT to has the game's list")


## `start_from_boot` against the menu's choice of VS MODE by player 1: the same state, mode region,
## save block, players and key tables at the mode's start, and again on the character select.
func test_start_from_boot_matches_the_menu() -> void:
	var chosen := imported_flow()
	if chosen == null:
		return
	var direct := imported_flow()
	for f: GameFlow in [chosen, direct]:
		# A key layout of its own: the key tables must come from the progress, not the data.
		f.progress.set_button_action(0, 0, f.progress.button_action(0, 1))
		f.progress.set_button_action(1, 2, f.progress.button_action(1, 3))
	chosen.region.loaded_mode_overlay = 0xFF          # as the boot leaves it
	chosen.state = GameFlow.State.MENU
	chosen.sub = 0
	var idle := PackedInt32Array([0, 0])
	chosen.step(idle)
	var vs := -1
	for i in chosen.menu.entries.size():
		if chosen.menu.entries[i].entry.mode == GameMode.VS:
			vs = i
	if not expect(vs >= 0, "VS MODE is listed"):
		return
	chosen.progress.menu_cursor = vs
	chosen.step(PackedInt32Array([PadState.START, 0]))
	chosen.step(idle)
	direct.menu.start_from_boot(GameMode.VS, 1)
	_expect_same_start(chosen, direct, "the mode's start")
	for f: GameFlow in [chosen, direct]:
		for frame in SELECT_FRAMES:
			if f.state == GameFlow.State.QUICK_SELECT:
				break
			f.step(idle)
	expect_equal(direct.state, GameFlow.State.QUICK_SELECT, "the direct start reaches the character select")
	_expect_same_start(chosen, direct, "the character select")


func _expect_same_start(chosen: GameFlow, direct: GameFlow, when: String) -> void:
	expect_equal(direct.state, chosen.state, "%s: state" % when)
	expect_equal(direct.sub, chosen.sub, "%s: sub-state" % when)
	expect_equal(_region(direct), _region(chosen), "%s: mode region" % when)
	expect_equal(direct.progress.save_data(), chosen.progress.save_data(), "%s: save block" % when)
	expect_equal(direct.key_tables, chosen.key_tables, "%s: key tables" % when)
	expect_equal(direct.fight.human_mask, chosen.fight.human_mask, "%s: humans" % when)
	var a := chosen.globals
	var b := direct.globals
	for pair: Array in [[b.player_active, a.player_active, "active"], [b.controller, a.controller, "controllers"],
			[b.player_char, a.player_char, "characters"]]:
		expect_equal(pair[0], pair[1], "%s: %s" % [when, pair[2]])


## The mode region without the main-loop frame counter: the menu's way runs the menu's frames first.
func _region(flow: GameFlow) -> PackedByteArray:
	var block := ModeRegion.new()
	block.copy_from(flow.region)
	block.frame_counter = 0
	return block.bytes
