extends TestSuite
## The remake's settings (GameSettings): a saved file is sanitized, unknown keys dropped and bad
## values replaced by defaults; a Japanese interface stays only where it can be drawn, the
## Japanese game texts only when the game was converted from a Japanese disc.


func test_sanitized() -> void:
	var out := GameSettings.sanitized({"volume_music": 14.6, "graphics": "ultra", "unknown": 1, "language": "ja",
		"touch_size": 115.0, "texture_pack": "hd"})
	expect_equal(out["volume_music"], GameSettings.VOLUME_STEPS, "a volume clamped")
	expect_equal(out["graphics"], "auto", "an unknown choice back to its default")
	expect(not out.has("unknown"), "unknown keys dropped")
	expect_equal(out["touch_size"], 115, "a size read back from JSON's float")
	expect(out["touch_size"] is int, "as an integer")
	expect_equal(out["texture_pack"], "hd", "a texture pack's name kept")
	expect_equal(GameSettings.sanitized({"touch_size": 120})["touch_size"], 100, "a size not offered: the default")
	expect_equal(out["language"], "ja" if GameSettings.japanese_interface() else "auto",
		"Japanese only where the interface can show it")
	expect_equal(out.size(), GameSettings.SCHEMA.size() + 1, "every key present, and the key bindings")
	expect_equal(out[GameSettings.KEY_BINDINGS], GameSettings.default_bindings(), "no bindings saved: the defaults")


func test_key_bindings_sanitized() -> void:
	var defaults := GameSettings.default_bindings()
	expect_equal((defaults["keyboard_1"] as Dictionary)["up"], "W", "the left layout's Up")
	expect_equal((defaults["keyboard_2"] as Dictionary)["r2"], "Semicolon", "the right layout's R2")
	var saved := defaults.duplicate(true)
	(saved["keyboard_1"] as Dictionary)["up"] = "H"
	(saved["keyboard_1"] as Dictionary)["down"] = "Escape"
	(saved["keyboard_1"] as Dictionary)["left"] = "Nonsense"
	(saved["keyboard_2"] as Dictionary)["up"] = "H"
	var out := GameSettings.sanitized_bindings(saved)
	expect_equal((out["keyboard_1"] as Dictionary)["up"], "H", "a free key kept")
	expect_equal((out["keyboard_1"] as Dictionary)["down"], "S", "Escape is reserved: the default")
	expect_equal((out["keyboard_1"] as Dictionary)["left"], "A", "an unknown key: the default")
	expect_equal((out["keyboard_2"] as Dictionary)["up"], "Up", "a key taken already: the default")
	(saved["keyboard_2"] as Dictionary)["up"] = "W"
	(saved["keyboard_1"] as Dictionary)["up"] = "W"
	(saved["keyboard_1"] as Dictionary)["down"] = "Up"
	out = GameSettings.sanitized_bindings(saved)
	expect_equal((out["keyboard_1"] as Dictionary)["down"], "Up", "a free key kept, another layout's default too")
	expect_equal((out["keyboard_2"] as Dictionary)["up"], "S", "its default taken: the default key left over")
	expect_equal((out["keyboard_1"] as Dictionary)["up"], "W", "the other bindings stay")
	# A key reserved since it was bound (F3), its button's default taken by another button.
	saved = defaults.duplicate(true)
	(saved["keyboard_1"] as Dictionary)["select"] = "F3"
	(saved["keyboard_1"] as Dictionary)["start"] = "Q"
	(saved["keyboard_1"] as Dictionary)["cross"] = "H"
	out = GameSettings.sanitized_bindings(saved)
	expect_equal((out["keyboard_1"] as Dictionary)["start"], "Q", "Start keeps Q")
	expect_equal((out["keyboard_1"] as Dictionary)["select"], "Space", "Select takes the key Start left")
	expect_equal((out["keyboard_1"] as Dictionary)["cross"], "H", "custom bindings are not reset")
	expect_equal(GameSettings.sanitized_bindings("junk"), defaults, "not a dictionary")


func test_bind_key_swaps() -> void:
	var saved: Variant = Settings.values[GameSettings.KEY_BINDINGS]
	var layouts := Pads.layouts.duplicate()
	Settings.reset_key_bindings()
	Settings.bind_key(0, PadState.UP, KEY_S)
	expect_equal(Settings.bound_key(0, PadState.UP), KEY_S, "bound")
	expect_equal(Settings.bound_key(0, PadState.DOWN), KEY_W, "Down had S: it takes Up's old W")
	Settings.bind_key(0, PadState.CROSS, KEY_J)
	expect_equal(Settings.bound_key(0, PadState.CROSS), KEY_J, "a key of the other layout")
	expect_equal(Settings.bound_key(1, PadState.CROSS), KEY_F, "swapped across the layouts")
	expect_equal(Pads.layouts[0].get(KEY_J), PadState.CROSS, "the router follows")
	Settings.bind_key(0, PadState.CROSS, KEY_ESCAPE)
	expect_equal(Settings.bound_key(0, PadState.CROSS), KEY_J, "Escape is not taken")
	Settings.reset_key_bindings()
	expect_equal(Settings.values[GameSettings.KEY_BINDINGS], GameSettings.default_bindings(), "back to the defaults")
	Settings.set_value(GameSettings.KEY_BINDINGS, saved)
	Pads.layouts = layouts
	Settings._dirty = false


func test_a_failed_save_is_retried() -> void:
	var path := store_path()
	var saved_path := Settings.store.settings_path
	var saved: int = Settings.number("volume_music")
	Settings.store.settings_path = "user://no_such_folder/settings.json"
	Settings.set_value("volume_music", (saved + 1) % GameSettings.VOLUME_STEPS)
	Settings.save()
	expect(Settings._dirty, "a failed write leaves the settings unsaved")
	Settings.store.settings_path = path
	Settings.save()
	expect(not Settings._dirty, "saved once the folder is writable")
	expect(FileAccess.file_exists(path), "the retry wrote the file")
	DirAccess.remove_absolute(path)
	Settings.store.settings_path = saved_path
	Settings.set_value("volume_music", saved)
	Settings._dirty = false


func store_path() -> String:
	return "user://test_settings_retry.json"


func test_game_texts_follow_the_source() -> void:
	var saved: Dictionary = Assets.manifest
	Assets.manifest = saved.duplicate()
	var saved_texts: Variant = Settings.values.get("game_texts")
	Settings.values["game_texts"] = "japanese"
	Assets.manifest["source"] = "usa"
	expect(not Assets.japanese_texts(), "the USA disc has no Japanese texts")
	expect_equal(Settings.choices("game_texts"), ["english"], "English only")
	expect_equal(Settings.text("game_texts"), "english", "read as English")
	Settings.cycle("game_texts", 1)
	expect_equal(Settings.values["game_texts"], "japanese", "the saved choice stays")
	Assets.manifest["source"] = "jp_orig"
	expect(Assets.japanese_texts(), "the original Japanese release has them")
	expect_equal(Settings.choices("game_texts"), ["english", "japanese"], "both")
	expect_equal(Settings.text("game_texts"), "japanese", "the saved choice again")
	Assets.manifest["source"] = AssetCatalog.ARCADE_SOURCE
	expect(Assets.arcade_only(), "converted from MAME's set alone")
	expect(not Assets.japanese_texts(), "the arcade's set has no Japanese texts")
	expect_equal(Settings.choices("stage_backdrops"), ["arcade"], "the arcade's scenes are the only backdrops")
	expect_equal(Settings.choices("gameplay_fixes"), [false], "the fixes are the PlayStation's")
	expect_equal(Settings.choices("memory_card"), [1], "the arcade has no memory cards")
	expect_equal(Settings.choices("attract_sound"), [true, false], "the cabinet's operator switch")
	for key: String in GameSettings.OPERATOR_KEYS:
		expect(Settings.choices(key).size() > 1, "%s: the test menu's choices" % key)
	Assets.manifest["gaps"] = ["flow"]
	expect_equal(Array(Assets.gaps()), ["flow"], "what the conversion could not produce")
	Assets.manifest.erase("gaps")
	Assets.manifest.erase("source")
	expect_equal(Assets.source(), "jp_rev1", "a folder converted before sources were recorded")
	expect(not Assets.arcade_only(), "a disc's conversion")
	expect_equal(Settings.choices("attract_sound"), [true], "the PlayStation's attract always plays")
	for key: String in GameSettings.OPERATOR_KEYS:
		expect_equal(Settings.choices(key).size(), 1, "%s: no cabinet, no choice" % key)
	Assets.manifest = saved
	Settings.values["game_texts"] = saved_texts


## Unlock all: off by default, offered by a disc's build and not by the arcade's (no memory card, its
## unlocks its own); `--unlock` is its session choice, which any choice in the settings ends.
func test_unlock_all_choices() -> void:
	var saved_manifest: Dictionary = Assets.manifest
	var saved: Variant = Settings.values.get("unlock_all")
	expect_equal(GameSettings.sanitized({})["unlock_all"], false, "off by default")
	Assets.manifest = saved_manifest.duplicate()
	Assets.manifest["source"] = "jp_rev1"
	expect_equal(Settings.choices("unlock_all"), [false, true], "a disc's build offers it")
	Assets.manifest["source"] = AssetCatalog.ARCADE_SOURCE
	Settings.values["unlock_all"] = true
	expect_equal(Settings.choices("unlock_all"), [false], "the arcade's does not")
	expect(not Settings.flag("unlock_all"), "a saved choice reads as off there")
	Assets.manifest = saved_manifest
	Settings.values["unlock_all"] = false
	Settings.session["unlock_all"] = true
	expect(Settings.flag("unlock_all"), "--unlock turns it on for the session")
	expect_equal(Settings.values["unlock_all"], false, "the saved setting unchanged")
	Settings.set_value("unlock_all", false)
	expect(not Settings.session.has("unlock_all"), "turning it off in the settings ends the session's")
	expect(not Settings.flag("unlock_all"), "off")
	Settings.session.erase("unlock_all")
	if saved == null:
		Settings.values.erase("unlock_all")
	else:
		Settings.values["unlock_all"] = saved
	Settings._dirty = false


## Unlock all is saved with the settings and read back at the next start; `--unlock` is not saved.
func test_unlock_all_is_saved() -> void:
	var path := "user://test_settings_unlock_%d.json" % OS.get_process_id()
	var saved_path := Settings.store.settings_path
	var saved: Variant = Settings.values.get("unlock_all")
	Settings.store.settings_path = path
	Settings.values["unlock_all"] = false
	Settings.session["unlock_all"] = true
	Settings._dirty = true
	Settings.save()
	expect_equal(GameSettings.sanitized(SaveStore.load_document(path))["unlock_all"], false, "--unlock is not saved")
	Settings.session.erase("unlock_all")
	Settings.set_value("unlock_all", true)
	Settings.save()
	expect_equal(GameSettings.sanitized(SaveStore.load_document(path))["unlock_all"], true,
		"the setting is, for the next start")
	DirAccess.remove_absolute(path)
	Settings.store.settings_path = saved_path
	if saved == null:
		Settings.values.erase("unlock_all")
	else:
		Settings.values["unlock_all"] = saved
	Settings._dirty = false


## A choice saved by another build reads as this build's first: the arcade's build, sharing the
## settings file with a disc's, plays without the Gameplay fixes and with its own backdrops.
func test_arcade_reads_its_own_choices() -> void:
	var saved: Dictionary = Assets.manifest
	var saved_fixes: Variant = Settings.values.get("gameplay_fixes")
	var saved_backdrops: Variant = Settings.values.get("stage_backdrops")
	Assets.manifest = saved.duplicate()
	Assets.manifest["source"] = AssetCatalog.ARCADE_SOURCE
	Settings.values["gameplay_fixes"] = true
	Settings.values["stage_backdrops"] = "playstation"
	expect(not Settings.flag("gameplay_fixes"), "the fixes read as off")
	expect_equal(Settings.text("stage_backdrops"), "arcade", "the arcade's backdrops")
	expect_equal(Settings.values["gameplay_fixes"], true, "the saved choice stays for the disc's build")
	Assets.manifest = saved
	Settings.values["gameplay_fixes"] = saved_fixes
	Settings.values["stage_backdrops"] = saved_backdrops


## A texture pack or filter chosen drops the pictures taken from the old one before anything hears
## of the change: the views that reload on the signal get the new pack's.
func test_texture_settings_clear_the_cache_first() -> void:
	var saved: Variant = Settings.values.get("texture_filter")
	var before := TexturePacks.generation
	var seen: Array[int] = [-1]
	var listener := func(key: String) -> void:
		if key == "texture_filter":
			seen[0] = TexturePacks.generation
	Settings.changed.connect(listener)
	Settings.set_value("texture_filter", "crisp" if Settings.text("texture_filter") != "crisp" else "smooth")
	Settings.changed.disconnect(listener)
	expect(seen[0] > before, "the cache was dropped when the signal came")
	if saved == null:
		Settings.values.erase("texture_filter")
	else:
		Settings.values["texture_filter"] = saved
	TexturePacks.clear()
	Settings._dirty = false


func test_session_preset() -> void:
	var offered: Array = GameSettings.RENDERER_PRESETS.get(GameSettings.renderer(), ["desktop_low"])
	var saved: Variant = Settings.values.get("graphics")
	var chosen := str(offered[offered.size() - 1])
	Settings.session["graphics"] = chosen
	expect_equal(Settings.preset(), chosen, "--graphics= wins over the setting")
	expect_equal(Settings.text("graphics"), chosen, "and the settings screen shows it")
	Settings.set_value("graphics", "auto" if chosen != "auto" else "web")
	expect(not Settings.session.has("graphics"), "choosing a preset in the settings ends the session's")
	if saved == null:
		Settings.values.erase("graphics")
	else:
		Settings.values["graphics"] = saved
	Settings._dirty = false


func test_session_shading_ends_with_any_choice() -> void:
	var saved: Variant = Settings.values.get("shading")
	Settings.values["shading"] = "smooth"
	Settings.session["shading"] = "original"
	expect_equal(Settings.text("shading"), "original", "--shading= wins over the setting")
	Settings.set_value("shading", "original")
	expect(Settings.session.has("shading"), "choosing the session's own value changes nothing")
	Settings.set_value("shading", "smooth")
	expect(not Settings.session.has("shading"), "choosing the saved value still ends the session's")
	expect_equal(Settings.text("shading"), "smooth", "the setting again")
	if saved == null:
		Settings.values.erase("shading")
	else:
		Settings.values["shading"] = saved
	Settings._dirty = false


## A pack folder of the session is a choice of its own: the settings show it (its path, apart from
## an installed pack of the same name), cycle from it, and drop it with any other choice.
func test_session_texture_pack_ends_with_any_choice() -> void:
	var saved: Variant = Settings.values.get("texture_pack")
	var saved_packs := Settings.texture_packs
	Settings.texture_packs = PackedStringArray(["a", "hd"])
	Settings.values["texture_pack"] = ""
	TexturePacks.use_for_session("user://elsewhere/hd/")
	expect_equal(TexturePacks.chosen(), "user://elsewhere/hd", "--texture-pack= wins over the setting")
	expect_equal(Settings.choices("texture_pack"), ["", "a", "hd", "user://elsewhere/hd"], "offered after the installed packs")
	expect_equal(TexturePacks.pack_dir("user://elsewhere/hd"), "user://elsewhere/hd", "a folder is read where it is")
	expect_equal(TexturePacks.pack_dir("hd"), TexturePacks.directory.path_join("hd"), "the installed pack of that name stays apart")
	Settings.cycle("texture_pack", -1)
	expect_equal(Settings.text("texture_pack"), "hd", "Left goes to the choice before it")
	expect(not Settings.session.has("texture_pack"), "and ends the session's")
	expect_equal(Settings.choices("texture_pack"), ["", "a", "hd"], "the folder is no choice any more")
	DirAccess.make_dir_recursive_absolute("user://test_session_pack/mypack")
	var absolute := ProjectSettings.globalize_path("user://test_session_pack/mypack")
	TexturePacks.use_for_session(absolute.get_base_dir() + "/./mypack/")
	expect_equal(TexturePacks.chosen(), absolute, "a folder is kept as its absolute path")
	expect_equal(TexturePacks.pack_dir(absolute), absolute, "and read there")
	DirAccess.remove_absolute("user://test_session_pack/mypack")
	DirAccess.remove_absolute("user://test_session_pack")
	TexturePacks.use_for_session("hd")
	expect_equal(TexturePacks.chosen(), "hd", "a name is no folder")
	expect_equal(TexturePacks.pack_dir(absolute), TexturePacks.directory.path_join(absolute),
		"a folder that is not the session's is read under the installed packs")
	expect_equal(TexturePacks.pack_dir("hd"), TexturePacks.directory.path_join("hd"), "a name is an installed pack")
	Settings.session.erase("texture_pack")
	Settings.texture_packs = saved_packs
	if saved == null:
		Settings.values.erase("texture_pack")
	else:
		Settings.values["texture_pack"] = saved
	TexturePacks.clear()
	Settings._dirty = false


func _key(code: Key, alt := false, echo := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.pressed = true
	event.physical_keycode = code
	event.alt_pressed = alt
	event.echo = echo
	return event


func test_fullscreen_setting_is_sanitized() -> void:
	expect_equal(GameSettings.sanitized({})["fullscreen"], false, "windowed by default")
	expect_equal(GameSettings.sanitized({"fullscreen": "yes"})["fullscreen"], false, "a bad value: the default")
	expect_equal(GameSettings.sanitized({"fullscreen": true})["fullscreen"], true, "a saved fullscreen kept")
	expect(InputRouter.FULLSCREEN_KEY in InputRouter.RESERVED_KEYS, "F11 is no layout's key")


func test_fullscreen_hotkeys_by_system() -> void:
	for os_name: String in ["Windows", "macOS", "Linux"]:
		var acts: bool = os_name == "Windows"
		expect_equal(GameSettings.is_fullscreen_hotkey(_key(KEY_F11), os_name), acts, "F11 on " + os_name)
		expect_equal(GameSettings.is_fullscreen_hotkey(_key(KEY_ENTER, true), os_name), acts, "Alt + Enter on " + os_name)
		expect_equal(GameSettings.is_fullscreen_hotkey(_key(KEY_KP_ENTER, true), os_name), acts, "Alt + keypad Enter on " + os_name)
	expect(not GameSettings.is_fullscreen_hotkey(_key(KEY_ENTER), "Windows"), "Enter alone is the right player's Start")
	expect(not GameSettings.is_fullscreen_hotkey(_key(KEY_F11, false, true), "Windows"), "a held key does not toggle again")
	var release := _key(KEY_F11)
	release.pressed = false
	expect(not GameSettings.is_fullscreen_hotkey(release, "Windows"), "a release does not toggle")


func test_alt_enter_is_not_a_button() -> void:
	expect(InputRouter.is_alt_enter(KEY_ENTER, true, "Windows"), "Alt + Enter on Windows")
	expect(InputRouter.is_alt_enter(KEY_KP_ENTER, true, "Windows"), "Alt + keypad Enter on Windows")
	expect(not InputRouter.is_alt_enter(KEY_ENTER, false, "Windows"), "Enter alone stays a button")
	expect(not InputRouter.is_alt_enter(KEY_SPACE, true, "Windows"), "another key with Alt stays a button")
	expect(not InputRouter.is_alt_enter(KEY_ENTER, true, "macOS"), "no hotkey, no mask elsewhere")


## The toggle reads the window's mode (a headless run's stays windowed): from windowed it turns the
## setting on, and a setting already on while the window is not fullscreen stays on (the window is
## made fullscreen to match, not the setting turned off).
func test_toggle_fullscreen_follows_the_window() -> void:
	if not Settings.fullscreen_offered():
		return
	var saved: Variant = Settings.values["fullscreen"]
	var was_dirty := Settings._dirty
	Settings.values["fullscreen"] = false
	Settings.toggle_fullscreen()
	expect_equal(Settings.flag("fullscreen"), true, "windowed window, setting off → on")
	Settings.toggle_fullscreen()
	expect_equal(Settings.flag("fullscreen"), true, "windowed window, setting already on: stays on")
	Settings.values["fullscreen"] = saved
	Settings._dirty = was_dirty


## The operator settings (issue n0madic/Tekken3Remake#30) default to the test menu's factory values
## (the GAME OPTIONS descriptors at 0x801FCB58, column +7) and reach ArcadeSettings as the
## cabinet's EEPROM bytes would.
func test_arcade_operator() -> void:
	var saved := Settings.values.duplicate(true)
	var dirty := Settings._dirty
	Settings.values = GameSettings.sanitized({})
	var s := Settings.arcade_operator()
	var factory := [s.difficulty, s.rounds_one, s.rounds_versus, s.life_one, s.life_versus, s.guard_damage,
		s.neutral_guard, s.round_time, s.reselect, s.versus_change, s.attract_sound, s.event_mode, s.hit_colour]
	expect_equal(factory, [1, 1, 1, 1, 3, 0, 1, 2, 1, 0, 1, 0, 0], "MEDIUM, 2 and 2 rounds, life -1 and +1, 40 s, ...")
	for key: String in GameSettings.OPERATOR_KEYS:
		var list: Array = (GameSettings.SCHEMA[key] as Array)[1]
		Settings.values[key] = list[list.size() - 1]
	var manifest: Dictionary = Assets.manifest
	Assets.manifest = manifest.duplicate()
	Assets.manifest["source"] = "jp_rev1"
	s = Settings.arcade_operator()
	expect_equal(s.difficulty, 1, "a disc's build offers the factory settings only")
	# The arcade's build, the one that reads them, offers every choice.
	Assets.manifest["source"] = AssetCatalog.ARCADE_SOURCE
	s = Settings.arcade_operator()
	Assets.manifest = manifest
	var last := [s.difficulty, s.rounds_one, s.rounds_versus, s.life_one, s.life_versus, s.guard_damage,
		s.neutral_guard, s.round_time, s.reselect, s.versus_change, s.event_mode, s.hit_colour]
	expect_equal(last, [4, 4, 4, 4, 4, 1, 0, 4, 0, 1, 1, 1], "each setting's last choice")
	Settings.values = saved
	Settings._dirty = dirty
