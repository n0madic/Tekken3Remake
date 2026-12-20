extends TestSuite
## The setting Unlock all in the game (app/game.gd): turned on or off in the settings over the main
## menu, the progress in memory opens or takes the card's unlock state back as they close, and the
## main menu opens again through the transition screen with Tekken Ball and Theater as the progress
## says; a trace replay never opens its progress.

const MENU_STEPS := 600                 ## the transition screen's steps back to the main menu, at most


## A game on a fresh card (`--fresh`: neither read nor written) with Unlock all as `on`.
func _game(on: bool) -> Node:
	Settings.values["unlock_all"] = on
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	game.set("fresh", true)
	(Engine.get_main_loop() as SceneTree).root.add_child(game)
	return game


## The main menu's entries' modes once its list is shown again (empty: it did not open).
func _menu_modes(flow: GameFlow) -> Array[int]:
	for i in MENU_STEPS:
		if flow.state == GameFlow.State.MENU and flow.sub == 1:
			break
		flow.step(PackedInt32Array([0, 0]))
	var modes: Array[int] = []
	if flow.state == GameFlow.State.MENU and flow.sub == 1:
		for e in flow.menu.entries:
			modes.append(e.entry.mode)
	return modes


func test_turned_on_and_off_in_the_settings() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var saved: Variant = Settings.values.get("unlock_all")
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	var game := _game(false)
	var flow := game.get("flow") as GameFlow
	var card := game.get("card") as ProgressCard
	var locked := flow.progress.save_data()
	expect(not card.unlock_all and flow.progress.unlocked != ProgressRules.ALL_CHARACTERS, "a new game has locked characters")
	flow.menu.enter_with_progress()
	var modes := _menu_modes(flow)
	expect(not modes.is_empty(), "the main menu opens")
	expect(not MainMenu.MODE_BALL in modes and not MainMenu.MODE_THEATER in modes, "without Tekken Ball and Theater")

	Settings.values["unlock_all"] = true
	game.call("_on_settings_closed")
	expect(card.unlock_all, "on as the settings close")
	expect_equal(flow.progress.unlocked, ProgressRules.ALL_CHARACTERS, "every character open")
	expect_equal(flow.state, GameFlow.State.TRANSITION, "the main menu opens again through the transition screen")
	modes = _menu_modes(flow)
	expect(MainMenu.MODE_BALL in modes and MainMenu.MODE_THEATER in modes, "with Tekken Ball and Theater")

	Settings.values["unlock_all"] = false
	game.call("_on_settings_closed")
	expect(not card.unlock_all, "off as they close again")
	expect_equal(GameProgress.with_unlock_state(flow.progress.save_data(), locked), flow.progress.save_data(),
		"the card's unlock state back")
	modes = _menu_modes(flow)
	expect(not MainMenu.MODE_BALL in modes and not MainMenu.MODE_THEATER in modes, "Tekken Ball and Theater gone")

	game.call("_on_settings_closed")
	expect_equal(flow.state, GameFlow.State.MENU, "settings closed with nothing changed stay on the menu")
	game.free()
	tree.auto_accept_quit = accept_quit
	Settings.values["unlock_all"] = saved if saved != null else false


## The setting saved on, the game starts with everything open; a trace replay plays its own progress.
func test_on_at_the_start_not_in_a_replay() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var saved: Variant = Settings.values.get("unlock_all")
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	var game := _game(true)
	var flow := game.get("flow") as GameFlow
	expect((game.get("card") as ProgressCard).unlock_all, "the card opens everything")
	expect_equal(flow.progress.unlocked, ProgressRules.ALL_CHARACTERS, "every character open from the start")
	game.set("_replay", RefCounted.new())
	expect(not game.call("_unlock_wanted") as bool, "never in a trace replay")
	game.set("_replay", null)
	game.free()
	tree.auto_accept_quit = accept_quit
	Settings.values["unlock_all"] = saved if saved != null else false
