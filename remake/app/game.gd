extends GameShell
## The game (remake-plan.md, M3): the whole frame loop of GameFlow from boot, with every mode, the
## screens, the fights, the movies and the music, and the progress kept in the save file.
##
## Each physics tick is one step of GameFlow with both pads' physical words; the views of the
## state the step left read what it did, the audio director plays its sound requests and the pad
## vibration its patterns. A tap or click is the first pad's Start.
##
## Select on the main menu (which the game does not read there) opens the remake's settings
## (SettingsView); the flow waits while they are open. The Gameplay fixes apply to the game from
## the next mode started, the text region at once.
##
## A netplay session (the autoload `Net`, remake-plan.md#netplay) loads this scene again: the flow
## is built from the host's START (its seed, rules, text language and progress; no movies, no
## Theater music) and the game runs as on a console with two pads, from the main menu: the client is
## player 2. The settings open over the main menu on either side, but the game does not wait: while
## they are open this side's word is none, and those the session fixes stand (SettingsView); their
## Network tab disconnects. Each tick gives the session this side's pad word (its devices; a tap and
## the focus pause when they press its player's Start; Escape on a pause menu) and steps the frames
## it gives (NetRollback): in lockstep once both sides' words are there; in rollback the shown flow
## runs ahead on predicted words while a second, confirmed flow steps the frames with both words,
## and a misprediction makes the shown flow the confirmed one again and steps it on (what the
## corrected frames played that was not heard is played then: CatchUpEvents). The fight's view is
## built for the confirmed flow's fight. Every CHECKPOINT_INTERVAL confirmed frames the state digest
## goes to the other side. The game's own card reads find no save and its saves succeed on both
## sides; the host writes the confirmed flow's progress to its card when the game saves (unless
## `--fresh`), the client never. The main menu's EXIT (DISCONNECT there) or the settings' Disconnect
## ends the session; the scene is loaded again and the offline game goes on at the main menu, the
## host's with the session's progress.
##
## Command line (after `--`): `--screenshot=<path>` saves the frame after `--frames=<n>` steps
## and quits; `--speed=<n>` runs n steps per physics tick; `--seed=<n>` fixes the random
## generators; `--no-movies` plays as a build without movies does; `--stats` shows the frame
## and step timings (F3 toggles them); `--fresh` ignores the save file; `--unlock` opens every character,
## costume and mode for the session without saving that; `--texture-pack=<name or folder>` uses an
## installed texture pack or a pack's folder for the session (the setting unchanged), `--graphics=<preset>`
## a graphics preset for the session. For development `--replay=<scenario>`
## plays a flow trace's pads (`--replay-frames=<n>`: its first n steps), `--pads=<file>` a pad
## script after it. On the web the same options come from the page's query string. `--m0` opens
## the character viewer, `--fight` the M2 VS set-up, `--stages` the stage viewer (on a disc's
## conversion: they read the PlayStation's data). In a netplay session `--pads` gives this side's
## word (its player's column) and `--net-frames=<n>` ends the session and quits after n confirmed frames (or
## quits as soon as the session ends);
## `--host`, `--join`, `--net-delay`, `--net-rollback`, `--net-lag` and `--net-log` are the autoload
## Net's. `--net-replay=<log>`
## plays a session's log (NetLog) offline, as that session's flow, and compares its state digests
## with the log's checkpoints (the first difference is logged; a desync on one machine), then quits.
## `--bench-net[=frames]` runs netplay's self-test (NetBench) for that many fight steps, logs the
## step times and quits.

const M0_SCENE := "res://app/m0_viewer.tscn"
const FIGHT_SCENE := "res://app/fight.tscn"
const STAGES_SCENE := "res://app/stage_viewer.tscn"
const ARCADE_SCENE := "res://app/arcade_game.tscn"
## The development scenes the command line opens at once, in priority order.
const DEV_SCENES := {"--m0": M0_SCENE, "--stages": STAGES_SCENE, "--fight": FIGHT_SCENE}
const FLOW_TRACE_READER := "res://dev/flow_trace.gd"
const ENBU_STAGE := "e"
## The builds that have no EXIT on the main menu: a web page stays open after the game ends, and an
## iOS app that ends itself looks like a crash.
const NO_QUIT_FEATURES := ["web", "ios"]
## The game's overlays by logical id (the loader's slots): the screens' drawing reads their tables.
const OVERLAY_NAMES := {0: "arcade", 1: "practice", 4: "select", 5: "title", 6: "ranking", 8: "ending", 9: "result"}
const END_MESSAGE_MS := 6000               ## how long the reason a netplay session ended shows
## A session log's replay after a frame: it plays on, is over with every checkpoint matched (the
## log's end, or EXIT on its last frame), or is over with a difference.
enum NetReplay { PLAYING, MATCHED, DIFFERS }


## What one step of the flow leaves to its presentation (_sim_step → _present).
class StepOutcome:
	var waiting := false                   ## a blocking movie held the flow before the step
	var handled := 0                       ## the events already handled while it waited
	var save := false                      ## the progress goes to the memory card
	var replayed_movie := false            ## a trace replay's blocking movie finished at once


var flow: GameFlow
var content: FightContent
var effect_data: EffectData
var hud_data: HudData
var screens: ScreenData
var ram: GameRam
var vram_system: VramImage
var card := ProgressCard.new()
var audio := AudioDirector.new()
var vibration: PadVibration
var enbu_view := EnbuView.new()
var enbu_assets: EnbuAssets
var fight_view: FightView
var backdrop: StageBackdrop               ## the ranking's turning stage
var hud := FightHud.new()
var pause_view := PauseMenuView.new()
var bars := FramingBars.new()
var attract_screen := AttractScreen.new()
var main_menu_view := MainMenuView.new()
var options_view := OptionsView.new()
var select_view := SelectView.new()
var quick_view := QuickSelectView.new()
var vs_view := VsView.new()
var result_view := ResultView.new()
var ranking_view := RankingView.new()
var ending_view := EndingView.new()
var practice_view := PracticeView.new()
var move_list_view := MoveListView.new()
var mode_hud := ModeHudView.new()
var team_icons := TeamIconsView.new()
var movie := MoviePlayer.new()
var mask := ScreenMask.new()
var fade := FadeOverlay.new()
var blackout := ColorRect.new()
var rule_set := RuleSet.original()
var locale: TextLocale
var movies: Dictionary = {}
var seed := -1
var skip_movies := false
var fresh := false
var unlock_all := false
var replay_name := ""
var dev_screen := ""
const NeatArcade = preload("res://app/neat_arcade.gd")
var _neat_arcade: NeatArcade
var _neat_arcade_requested := false
var _neat_arcade_persistent := true
var _replay: Object                        ## the flow trace a replay reads its pads from
var replay_frames := -1                    ## the replay's steps played (−1: all)
var _fight_loads := -1
var _model_loads := PackedInt32Array()     ## FightSimulation.model_loads the fight view shows
var _fight_view_due := false               ## a new fight was set up: _show builds its view
var _slots := PackedInt32Array([-1, -1])
var _step_usec := 0.0
var _tap := false
var _prev_pads := 0                       ## both pads the step before (Select opens the settings on a press)
var _stepped := false                      ## the last physics tick stepped the flow (else the views stand still)
var _joypads := 0                          ## gamepads connected (the title's start prompt)
var _fading_views: Array[ScreenCanvas] = []   ## the screens with a fade of their own
var _pause_owed := false                   ## the window lost focus in a fight: its pause opens as soon as one can
var net_start: NetProtocol.Start           ## the netplay session this scene plays (null offline)
var _net_frames := -1                      ## `--net-frames`: session frames before this side quits
var _net_escape := false                   ## an Escape on an open pause menu not yet in a recorded word
var _rollback: NetRollback                 ## the session's flows (`flow` is the live one); null offline
var _catch_up := CatchUpEvents.new()       ## what the session's presented frames played
var _net_waiting := false                  ## "Waiting for opponent…" shows
var _message_until := -1                   ## when the message line hides (Time.get_ticks_msec(), −1: never)
var _net_replay: NetLog                    ## `--net-replay`: the session log played
var _net_replay_checkpoints: Dictionary[int, int] = {}   ## its checkpoints: frame → digest
var _bench_frames := 0                     ## `--bench-net`: the self-test's steps (0: not asked)


func _ready() -> void:
	var args := DevOptions.arguments()
	# A conversion from MAME's set alone is another game: its own flow, views and rules. The
	# development scenes read the PlayStation's data, which it does not have.
	var scene := ARCADE_SCENE if Assets.is_available() and Assets.arcade_only() else ""
	for flag: String in DEV_SCENES:
		if flag in args:
			if scene.is_empty():
				scene = DEV_SCENES[flag] as String
			else:
				Log.warning("game: %s needs a disc's conversion; this one is the arcade's" % flag)
			break
	if not scene.is_empty():
		set_physics_process(false)
		set_process(false)
		get_tree().change_scene_to_file.call_deferred(scene)
		return
	_parse_arguments(args)
	if _bench_frames > 0:
		_run_bench()
		return
	if Net.in_session():
		net_start = Net.session.start_message
	elif _net_replay != null:
		net_start = _net_replay_start()
	if _neat_arcade_requested and net_start == null and replay_name.is_empty() and _pad_script.is_empty() and dev_screen.is_empty():
		# Keep automated play out of the user's original progress/memory card.
		fresh = true
		unlock_all = true
		skip_movies = true
		options.stats = true
		var neat_seed := seed if seed >= 0 else Time.get_ticks_usec() & 0x7FFFFFFF
		_neat_arcade = NeatArcade.new(neat_seed, _neat_arcade_persistent)
	Net.host_config = _net_config
	get_tree().auto_accept_quit = false
	add_child(audio)
	add_child(enbu_view)
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	for view: Control in [bars, team_icons, hud, mode_hud, pause_view, practice_view, move_list_view, attract_screen, main_menu_view, options_view,
			select_view, quick_view, vs_view, result_view, ranking_view, ending_view, mask, movie]:
		layer.add_child(view)
	var top := CanvasLayer.new()
	top.layer = 10
	add_child(top)
	top.add_child(blackout)
	top.add_child(fade)
	top.add_child(message)
	top.add_child(stats)
	top.add_child(touch)
	top.add_child(settings_button)
	top.add_child(settings_view)
	Pads.escape_rules = _escape_rules
	_fading_views = [quick_view, result_view, ranking_view]
	_joypads = Input.get_connected_joypads().size()
	Input.joy_connection_changed.connect(func(_device: int, _connected: bool) -> void:
		_joypads = Input.get_connected_joypads().size())
	_follow_settings()
	blackout.color = Color.BLACK
	blackout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	blackout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_setup_labels()
	movie.visible = false
	movie.finished.connect(_on_movie_finished)
	if not Assets.is_available() or not FileAccess.file_exists(Assets.path("tables/flow.json")):
		message.text = Assets.missing_message()
		message.visible = true
		set_physics_process(false)
		return
	_load()
	_wait_for_gesture()


func _load() -> void:
	content = FightContent.load_from(AssetCatalog.ROOT)
	locale = TextLocale.load_from(AssetCatalog.ROOT)
	content.locale = locale
	effect_data = EffectData.load_from(Assets.path("effects"))
	hud_data = HudData.load_from(Assets.path("hud"))
	var screens_dir := Assets.path("screens")
	screens = ScreenData.load_from(screens_dir)
	ram = GameRam.load_from(screens_dir)
	ram.locale = locale
	vram_system = VramImage.load_system(screens_dir.path_join("vram_system.bin"))
	vibration = PadVibration.new(content.tables.vibration)
	audio.use_tables(content.tables)
	var data := FlowData.load_from(Assets.path("tables/flow.json"))
	if not replay_name.is_empty():
		_load_replay()
	# A trace replay keeps the game's own list of modes, with no EXIT; a session's flows have it on
	# every platform (it ends the session: NetRollback.enter_session).
	if _replay == null and net_start == null and not NO_QUIT_FEATURES.any(OS.has_feature):
		MainMenu.add_exit(data)
	if net_start != null:
		seed = net_start.seed
	if seed < 0:
		seed = Time.get_ticks_usec() & 0x7FFFFFFF
	# The seed repeats a session with `--seed=<n>`.
	Log.debug("game: seed %d" % seed)
	# A trace replay runs the original rules, as the game does; a session the host's.
	if net_start != null:
		rule_set = RuleSet.from_bits(net_start.rules)
	elif _replay == null:
		_apply_rules()
	flow = _new_flow(data)
	if flow.movies_available:
		movies = JsonFile.read(Assets.path("movies/movies.json"))
	# A fresh game (`--fresh`, a replay), a netplay client and a session log's replay leave the save
	# file as it is; a host saves the session's progress (`_host_write`).
	var own_card := not fresh and (net_start == null or _hosting())
	card.reads = own_card
	card.writes = own_card
	card.auto_save_default = own_card
	card.unlock_all = unlock_all and (net_start == null or _hosting())
	card.defaults = flow.progress.save_data()
	card.select(Settings.number("memory_card"))
	_use_card(flow)
	if _replay != null:
		# The trace's pokes (unlocks the scenario starts with).
		for poke: PackedInt64Array in _replay.call("pokes"):
			flow.progress.put8(poke[0] - GameProgress.BASE, poke[1])
	_map_blocks()
	enbu_view.setup(content.stage(ENBU_STAGE), effect_data)
	attract_screen.setup(hud_data, screens, false)
	main_menu_view.setup(hud_data, TexturePacks.texture(screens_dir.path_join("title.png")))
	options_view.setup(hud_data, ram, vram_system, screens_dir)
	settings_view.pad_texture = options_view.pads[0]
	select_view.setup(hud_data, ram, vram_system, screens_dir)
	quick_view.setup(hud_data, ram, vram_system)
	vs_view.setup(hud_data, ram, vram_system, screens_dir)
	result_view.setup(hud_data, ram, vram_system, screens_dir)
	ranking_view.setup(hud_data, ram, vram_system, screens_dir)
	ending_view.setup(hud_data, ram, vram_system, screens_dir)
	practice_view.setup(hud_data, ram, vram_system)
	move_list_view.setup(hud_data, ram, vram_system, AssetCatalog.ROOT)
	mode_hud.setup_modes(hud_data, ram, vram_system, content.mode_ram("force"), screens_dir)
	team_icons.setup_psx(hud_data, ram, vram_system)
	pause_view.setup(hud)
	_apply_texts()
	if net_start != null:
		_start_session()
	elif Net.take_return():
		if _net_frames >= 0:
			_quit.call_deferred()            # `--net-frames`: the session ended first
		else:
			_return_from_session()


## A flow of this game's content, data and rules, with its movies, music and attract hooks.
func _new_flow(data: FlowData) -> GameFlow:
	var f := GameFlow.new(content, data, rule_set, seed)
	f.performance_factory = _new_performance
	f.movies_available = Assets.has_group("movies") and not skip_movies and net_start == null
	f.theater.music_available = Assets.has_group("music")
	return f


## `f` reads and writes the memory card (ProgressCard), from its fresh progress.
func _use_card(f: GameFlow) -> void:
	card.fresh_progress(f.progress)
	f.card_loader = card.read
	f.options.save_writer = card.write


## The session's flow from the host's progress, at the main menu; its digest tells the other side
## that both start from the same state. In rollback a second flow, the confirmed one (NetRollback),
## starts the same way, on a side that predicts (one whose window is 0 steps the confirmed frames
## alone, as in lockstep). A host's card is read first: leaving OPTIONS saves as it says
## (ProgressCard.saves_options).
func _start_session() -> void:
	if _net_replay != null:
		_enter_session(flow, true)
		Log.info("game: replaying a session log of %d frames (player %d's side), seed %d" % [_net_replay.frames(),
			_net_replay.local_player + 1, seed])
		if _net_replay.code_digest != SimCodeDigest.of():
			Log.warning("game: the session log was played by another build of the game; its checkpoints may differ")
		return
	var s := Net.session
	if _hosting():
		card.read()
	var confirmed: GameFlow = null
	if s.rollback and s.window > 0:
		confirmed = _new_flow(flow.data)
		# The attract demonstration shows the live flow's performance: the confirmed one's has no view.
		confirmed.performance_factory = func(number: int) -> EnbuPerformance: return _enbu_assets().performance(number)
		_enter_session(confirmed, true)
	_enter_session(flow, confirmed == null)
	_rollback = NetRollback.new(s, flow, confirmed)
	var digest := StateDigest.of(flow)
	if confirmed != null and StateDigest.of(confirmed) != digest:
		# The live flow would show frames the confirmed one never steps: no prediction then.
		Log.error("netplay: the two flows of one START differ; the live flow does not run ahead")
		s.set_window(0)
	s.ready(digest)
	var mode := "lockstep"
	if s.rollback:
		mode = "rollback (window %d, %+.1f frames ahead)" % [s.window, s.lead] if _rollback.rollback() \
			else "lockstep, the other side predicts (%+.1f frames ahead)" % s.lead
	Log.info("game: netplay session as player %d, seed %d, delay %d, %s" % [s.local_player + 1, seed, s.delay, mode])


## A session's flow (NetRollback.enter_session) with a session's card hooks: the game's own reads
## find no save and its saves succeed, on both sides alike; the frames of the flow that `saves` (the
## confirmed one) are the session's, and its saves write the host's card.
func _enter_session(f: GameFlow, saves: bool) -> void:
	f.card_loader = func() -> PackedByteArray: return PackedByteArray()
	f.options.save_writer = _host_write if saves else func(_bytes: PackedByteArray) -> int: return SaveStore.CARD_DONE
	NetRollback.enter_session(f, net_start)


## Whether this scene plays a session as its host (not as the client, not a session log's replay).
func _hosting() -> bool:
	return net_start != null and _net_replay == null and Net.session != null and Net.session.is_host


## The session's progress to the host's card (the client's, a fresh host's and a replay's write
## nothing: ProgressCard.writes). The game is told the save succeeded whatever happens, as the other
## side's game is: a failure is only logged.
func _host_write(bytes: PackedByteArray) -> int:
	if card.write(bytes) != SaveStore.CARD_DONE:
		Log.warning("game: the session's progress could not be saved to %s" % card.store.progress_path)
	return SaveStore.CARD_DONE


## Whether the game saves after a step: it asked to (the auto save), or it left OPTIONS and the
## card saves the options then (ProgressCard.saves_options).
func _saves(requested: bool, left_options: bool, progress: GameProgress) -> bool:
	return requested or (left_options and card.saves_options(progress))


## The flow the fight's view, HUD and voices are built for: the confirmed one in rollback (a fight
## the live flow loaded on predicted words may yet not happen), else the one shown.
func _view_flow() -> GameFlow:
	return _rollback.confirmed if _rollback != null else flow


## `--net-replay`: the session's START from its log, and its checkpoints.
func _net_replay_start() -> NetProtocol.Start:
	var m := NetProtocol.Start.new()
	m.seed = _net_replay.seed
	m.english = _net_replay.english
	m.rules = _net_replay.rules
	m.progress = _net_replay.progress
	for i in range(0, _net_replay.checkpoints.size(), 2):
		_net_replay_checkpoints[_net_replay.checkpoints[i]] = _net_replay.checkpoints[i + 1]
	return m


## After a session: this side's own progress again (as the offline game left it, unsaved changes
## included; else the memory card's), at the main menu (through the transition screen, as a memory
## card switch goes), with the reason the session ended. The card is read either way: its save
## decides what leaving OPTIONS and `--unlock` write (ProgressCard).
func _return_from_session() -> void:
	var kept := Net.take_offline_progress()
	if kept.is_empty():
		card.load_into(flow.progress)
	else:
		card.read()
		flow.progress.load_save_data(kept)
	flow.menu.enter_with_progress()
	_show_message(Net.end_message(), END_MESSAGE_MS)


## The host's START template for Net: a new seed (`--seed` keeps one), the Gameplay fixes, the
## texts' language and this game's progress.
func _net_config() -> NetProtocol.Start:
	var m := NetProtocol.Start.new()
	m.seed = options.seed if options.seed >= 0 else Time.get_ticks_usec() & 0x7FFFFFFF
	m.english = Settings.text("game_texts") == "english"
	m.rules = RuleSet.with_gameplay_fixes().to_bits() if Settings.flag("gameplay_fixes") else 0
	m.rollback = Settings.flag("net_rollback")
	if flow != null:
		m.progress = flow.progress.save_data()
	return m


## A message over the game for `ms` milliseconds (an empty text shows nothing).
func _show_message(text: String, ms: int) -> void:
	message.text = text
	message.visible = not text.is_empty()
	_message_until = Time.get_ticks_msec() + ms if message.visible else -1


## `--replay`: the flow trace's reader is development tooling (`dev/`), which exported builds leave
## out (a web page's `?replay=` reaches here too); without it, or without the trace, the game starts
## as usual.
func _load_replay() -> void:
	if not ResourceLoader.exists(FLOW_TRACE_READER):
		Log.warning("game: --replay needs the tests (%s), not in this build" % FLOW_TRACE_READER)
		replay_name = ""
		return
	var reader := load(FLOW_TRACE_READER) as GDScript
	_replay = reader.call("load_scenario", replay_name) as Object
	if _replay == null:
		Log.warning("game: no flow trace %s" % replay_name)
		replay_name = ""
		return
	# A replay starts from the trace's progress, never the card's.
	fresh = true
	var header: Dictionary = _replay.get("header")
	seed = (header["scenario"] as Dictionary)["seed"]


## The remake's byte blocks at their game addresses, for the screens' drawing.
func _map_blocks() -> void:
	ram.map(GameProgress.BASE, flow.progress)
	ram.map(ModeRegion.BASE, flow.region)
	ram.map(CharacterSelect.BASE, flow.select.ctx)
	ram.map(CharacterSelect.CELLS_BASE, flow.select.cells)
	ram.map(RankingScreen.TABLE_BASE, flow.ranking.table)
	ram.map(RankingScreen.NAME_BASE, flow.ranking.name)
	ram.map(RankingScreen.BACKDROP_BASE, flow.ranking.backdrop)
	ram.map(ResultScreens.BASE, flow.results.state)
	ram.map(ResultScreens.BANNER_BASE, flow.results.banner)
	ram.map(PracticeMode.BASE, flow.practice.s)


func _parse_arguments(args: PackedStringArray) -> void:
	options = DevOptions.parse(args)
	seed = options.seed
	_neat_arcade_requested = "--neat-arcade" in args and not OS.has_feature("web")
	_neat_arcade_persistent = not ("--neat-fresh" in args)
	for arg in args:
		var value := arg.get_slice("=", 1)
		if arg == "--no-movies":
			skip_movies = true
		elif arg == "--fresh":
			fresh = true
		elif arg == "--unlock":
			unlock_all = true
		elif arg.begins_with("--texture-pack="):
			TexturePacks.use_for_session(value)
		elif arg.begins_with("--screen="):
			dev_screen = value
		elif arg.begins_with("--replay="):
			replay_name = value
		elif arg.begins_with("--replay-frames="):
			replay_frames = value.to_int()
		elif arg.begins_with("--pads="):
			_load_pad_script(value)
		elif arg.begins_with("--net-frames="):
			_net_frames = value.to_int()
		elif arg == "--bench-net":
			_bench_frames = NetBench.FRAMES
		elif arg.begins_with("--bench-net="):
			_bench_frames = maxi(1, value.to_int())
		elif arg.begins_with("--net-replay="):
			_net_replay = NetLog.from_bytes(FileAccess.get_file_as_bytes(value))
			if _net_replay == null:
				Log.warning("game: %s is no session log of version %d" % [value, NetLog.VERSION])


func _new_performance(number: int) -> EnbuPerformance:
	var assets := _enbu_assets()
	enbu_view.load_demo(assets.demo(number), assets.models(number))
	return assets.performance(number)


## The attract demonstrations' assets, loaded when first needed.
func _enbu_assets() -> EnbuAssets:
	if enbu_assets == null:
		enbu_assets = EnbuAssets.load_from(Assets.path(""))
	return enbu_assets


## `--bench-net`: the self-test, its numbers logged, then the game quits.
func _run_bench() -> void:
	set_physics_process(false)
	set_process(false)
	if Assets.is_available():
		Log.info(NetBench.measure(_bench_frames, 0).summary())
	else:
		Log.warning("game: --bench-net needs the converted assets")
	get_tree().quit()


## An offline game that leaves for a netplay session (Net loads the scene again): its progress, not
## all of it saved on the card, waits in Net for the game after the session. A host's session that
## ends leaves its own instead (the confirmed flow's: the host goes on with what it played); a
## client's game takes its offline progress back.
func _exit_tree() -> void:
	if net_start == null and flow != null and Net.in_session():
		Net.offline_progress = flow.progress.save_data()
	if _rollback != null:
		if _rollback.session.is_host:
			Net.offline_progress = _rollback.confirmed.progress.save_data()
		Log.info(_rollback.summary())
		Log.info(_rollback.session.link_summary())
		Net.keep_costs(_rollback.costs())


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_PREDELETE:
			OrphanNodes.free_all(self)
		NOTIFICATION_WM_CLOSE_REQUEST:
			_quit()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_pause_owed = flow != null and flow.state == GameFlow.State.FIGHT and not flow.pause_menu_open()
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			# A mobile app does not step in the background: its pause comes after the return. A
			# fight that was not yet open to a pause (its intro) does not pause a player who is back.
			_pause_owed = _pause_owed and flow != null and flow.pause_pad() >= 0


func _quit() -> void:
	Net.shutdown()
	Settings.save()
	movie.stop()
	audio.stop_all()
	PadVibration.stop_motors()
	set_physics_process(false)
	DevOptions.quit_after_drain(get_tree())


## The settings' Gameplay fixes on the rule set the game shares (RuleSet is read by the fights and
## the progress rules, so it is changed in place).
func _apply_rules() -> void:
	rule_set.set_gameplay_fixes(Settings.flag("gameplay_fixes"))


## The game texts' language on everything that shows them (a trace replay keeps the Japanese
## release's, as the traces were recorded).
func _apply_texts() -> void:
	locale.english = net_start.english if net_start != null \
		else Settings.text("game_texts") == "english" and _replay == null
	flow.data.localize(locale)
	attract_screen.set_locale(locale)
	pause_view.locale = locale
	select_view.vram = _select_vram()
	movie.captions = MovieCaptions.load_from(locale.file_or("captions.json",
		Assets.path("movies").path_join("captions.json")))
	_reload_pictures()


## The pictures the 2D views took from TexturePacks when they were set up, again: for the texts'
## language (the USA title) and after the texture pack or filter changed (the fighters and stages
## reload their own, FighterView and StageView). The settings change these over the main menu
## while the game stands: its picture is drawn again at once.
func _reload_pictures() -> void:
	main_menu_view.title = TexturePacks.texture(_screen_file("title.png"))
	main_menu_view.redraw()
	attract_screen.reload_pictures()
	pause_view.reset_pictures()
	for view: PsxCanvas in [options_view, select_view, vs_view, result_view]:
		view.reload_pictures()
	settings_view.pad_texture = options_view.pads[0]
	settings_view.queue_redraw()


## A converted screen file in the texts' language: the USA one when English is on and it exists.
func _screen_file(name: String) -> String:
	return locale.file_or(name, Assets.path("screens/" + name))


## The select screen's VRAM: the system textures and select.ovl's pictures (the USA names in
## English).
func _select_vram() -> VramImage:
	var image := vram_system.duplicate_image()
	image.upload_file(_screen_file("select.tims"))
	return image


func _on_setting_changed(key: String) -> void:
	super(key)
	match key:
		"gameplay_fixes":
			if _replay == null and net_start == null:
				_apply_rules()
		"game_texts":
			if net_start == null:
				_apply_texts()
		"stage_backdrops":
			_rebuild_stages()


## Whether the settings may open: on the main menu's list (not while it opens or leaves), in a
## session too (not in a replay).
func _settings_allowed() -> bool:
	return flow != null and flow.state == GameFlow.State.MENU and flow.sub == 1 and _replay == null \
		and _net_replay == null


## A tap waiting for the next step is dropped as the settings open or close: the step does not run
## while they are open, and the tap was meant for them (a tap on the gear with the touch controls
## hidden arrives first as an emulated click, which the gear does not take).
func _open_settings() -> void:
	if _settings_allowed() and not settings_view.visible:
		_tap = false
		settings_view.open()
		_show_touch()


func _on_settings_closed() -> void:
	_tap = false
	_release_pads = true
	_show_touch()
	# A session keeps its card (SettingsView.SESSION_FIXED).
	if net_start == null and Settings.number("memory_card") != card.card:
		_switch_card()


## Another memory card: its progress replaces the one in memory (a card with no save starts fresh),
## and the main menu opens again through the transition screen, so that its entries and the key
## configuration follow the new progress.
func _switch_card() -> void:
	card.select(Settings.number("memory_card"))
	card.load_into(flow.progress)
	flow.goto_transition(GameFlow.State.MENU)


func _unhandled_input(event: InputEvent) -> void:
	# With the touch controls shown, Start is their button: other taps do nothing.
	if touch.visible:
		return
	var finger := event as InputEventScreenTouch
	var click := event as InputEventMouseButton
	if (finger != null and finger.pressed) or (click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT):
		_tap = true


func _physics_process(_delta: float) -> void:
	# Android's Back backs out of the settings but does not open them from the main menu.
	Pads.back_allowed = flow.state != GameFlow.State.MENU or settings_view.visible
	settings_button.visible = _settings_allowed() and not settings_view.visible
	settings_button.place(touch.top_left_free if touch.visible else Rect2())
	touch.set_shoulders(TouchControls.shoulders_shown(flow, maxi(Pads.solo_player, 0)))
	touch.set_playback(_playback())
	if _net_replay != null:
		_net_replay_tick()
		return
	if net_start != null:
		_net_settings()
		_net_tick()
		_rumble()
		return
	if Pads.escape_pressed and flow.pause_menu_open():
		flow.escape_pressed = true
	_stepped = false
	for i in options.speed:
		var pads := _pads()
		if _neat_arcade != null and not settings_view.visible:
			pads = _neat_arcade.pads(flow, pads)
		steps += 1
		if settings_view.visible:
			settings_view.handle(pads[0] | pads[1])
		elif _settings_allowed() and (pads[0] | pads[1]) & ~_prev_pads & PadState.SELECT:
			_open_settings()
		else:
			_step(pads)
		_prev_pads = pads[0] | pads[1]
		if options.screenshot_due(steps):
			options.capture(get_viewport(), _quit)
			set_physics_process(false)
			return
	_rumble()


## Whether the touch controls show only Select and Start: over what Start skips (movies, the
## title and demonstration; not a replay, where a held kick picks the win pose) and the records
## pages without a name to enter, which Start leaves.
func _playback() -> bool:
	if SkipButtons.skippable(flow, movie.playing):
		return true
	return flow.state in [GameFlow.State.RANKING_LOAD, GameFlow.State.RANKING] and flow.progress.name_entry == 0


## What the keyboard's Escape does on this screen: the pause in a fight, a move list's exit and a
## movie skip (Start), back out of the options and Theater (Select), and back to the main menu
## from the character selects (Start + Select, the game's own way out); elsewhere Select, which no
## screen there reads. On an open pause menu it presses nothing: GameFlow leaves the menu.
func _escape_buttons() -> int:
	if movie.playing:
		return PadState.START
	if flow.pause_menu_open():
		return 0
	match flow.state:
		GameFlow.State.FIGHT, GameFlow.State.PREPARE, GameFlow.State.VS:
			return PadState.START
		GameFlow.State.SELECT, GameFlow.State.QUICK_SELECT:
			return PadState.START | PadState.SELECT
	return PadState.SELECT


## What Escape stands for on the screen showing now and who it presses for (InputRouter asks before
## it reads the pads of a frame).
func _escape_rules() -> Vector2i:
	if flow == null:
		return Vector2i(PadState.START, -1)
	return Vector2i(_escape_buttons(), flow.escape_pad(Pads.escape_owner()))


## This step's pads: the players', a trace replay's or the pad script's.
func _pads() -> PackedInt32Array:
	var pads := PackedInt32Array([Pads.held[0], Pads.held[1]])
	if _replay != null:
		var frames: int = _replay.get("frames")
		if steps >= (frames if replay_frames < 0 else mini(frames, replay_frames)):
			_replay = null
		else:
			pads = PackedInt32Array([_replay.call("pad", steps, 0), _replay.call("pad", steps, 1)])
	if _replay == null and not _pad_script.is_empty():
		var scripted: Vector2i = _pad_script.pop_front()
		pads = PackedInt32Array([scripted.x, scripted.y])
	return pads


## One step of the game and everything that shows it. `local`: the pads are this machine's, and the
## skip buttons, a tap and the focus pause go into them (a session's are in the words already).
func _step(pads: PackedInt32Array, local := true) -> void:
	var outcome := _sim_step(pads, local)
	if outcome != null:
		_present(outcome)


## The flow's step itself with this machine's edits of the pads (`local`); null when it quit.
func _sim_step(pads: PackedInt32Array, local: bool) -> StepOutcome:
	# A trace replay keeps its pads.
	if _replay == null and local:
		pads = SkipButtons.apply(pads, flow, movie.playing)
	if _release_pads and local:
		_release_pads = pads[0] | pads[1] != 0
		pads = PackedInt32Array([0, 0])
	if _tap and local:
		var tap_pad := flow.tap_pad()
		if tap_pad >= 0:
			pads[tap_pad] |= PadState.START
		_tap = false
	if local:
		_apply_focus_pause(pads)
	var outcome := StepOutcome.new()
	outcome.waiting = flow.movie_blocking
	outcome.handled = flow.sim.events.items.size() if outcome.waiting else 0
	if not dev_screen.is_empty() and flow.state in [GameFlow.State.TITLE, GameFlow.State.MENU]:
		_open_dev_screen()
	var started := Time.get_ticks_usec()
	var in_options := flow.state == GameFlow.State.OPTIONS
	var prior_state := int(flow.state)
	var prior_sub := flow.sub
	flow.step(pads)
	if _neat_arcade != null and local:
		_neat_arcade.after_step(flow, prior_sub, prior_state)
	_stepped = true
	if flow.quit_requested:
		# A session log's replay ends there itself (_net_replay_frame).
		if _net_replay == null:
			_quit()
		return null
	# The harness's movies end on their first frame: the frame that started a blocking one finishes
	# now, and its outputs after the movie are handled with the others.
	outcome.replayed_movie = flow.movie_started >= 0 and (_replay != null or net_start != null)
	if outcome.replayed_movie:
		flow.finish_movie(pads)
		flow.movie_result = 1
	# Leaving OPTIONS saves the options (ProgressCard): the game would keep them until its next
	# auto save.
	outcome.save = _saves(flow.save_requested, in_options and flow.state != GameFlow.State.OPTIONS, flow.progress)
	_step_usec = lerpf(_step_usec, Time.get_ticks_usec() - started, 0.05)
	return outcome


## Everything that shows the step just taken: the fight's view, sound, rumble, the memory card,
## movies, the overlays and the views.
func _present(outcome: StepOutcome) -> void:
	# A new fight: its view is built by _show, and the last fight's rumble stops before this step's
	# own starts.
	if _view_flow().sim.loads != _fight_loads:
		_fight_loads = _view_flow().sim.loads
		_fight_view_due = true
		vibration.clear()
	if outcome.waiting and flow.movie_blocking:
		if movie.playing and SkipButtons.skips_blocking_movie(flow):
			# The movie ends; the next step finishes the frame that started it.
			movie.stop()
		return
	audio.soundtrack = flow.progress.bgm
	audio.fight_round = flow.fight.rounds_played if flow.fight != null else 0
	audio.set_mono(flow.progress.speaker == GameProgress.SPEAKER_MONO)
	audio.handle(flow.sim.events, outcome.handled)
	for i in range(outcome.handled, flow.sim.events.items.size()):
		var e := flow.sim.events.items[i]
		if e.kind == SimEvents.Kind.VIBRATE:
			vibration.vibrate(e.a, e.b)
	if outcome.save and card.write(flow.progress.save_data()) != SaveStore.CARD_DONE:
		flow.save_failed()
	if flow.movie_started >= 0 and not outcome.replayed_movie:
		_start_movie(flow.movie_started, flow.movie_blocking)
	if movie.playing and not flow.movie_blocking and not (flow.state == GameFlow.State.TITLE and flow.sub == 2):
		movie.stop()
	_overlays()
	_show()


## A session's tick (NetRollback): this side's word, the frames the session gives stepped, and the
## new frame presented. In lockstep a frame comes once both sides' words are there (the session
## waits otherwise, and "Waiting for opponent…" shows after NetSession.WAIT_MESSAGE_MS); in rollback
## the shown flow runs ahead on predicted words, and a correction presents what its frames played
## that was not heard (CatchUpEvents) before the new frame, whose own events go through the journal
## too, or shows the corrected frame again when there is no new one (when the correction stepped
## the live flow again: a copy alone leaves the mispredicted frame's outputs, and the screen keeps
## that frame until the next). An Escape on an open pause menu travels as the word's Escape bit.
func _net_tick() -> void:
	_stepped = false
	var s := Net.session
	if s == null:
		return                              # ended: Net loads the offline game
	if s.state == NetSession.State.RUNNING:
		var skip := s.should_skip_tick()
		_rollback.tick(_net_word(s.local_player, s.records_local()), skip)
		var confirmed := _rollback.confirmed
		if _saves(_rollback.save_requested, _rollback.left_options, confirmed.progress):
			_host_write(confirmed.progress.save_data())
		if _rollback.corrected:
			_present_corrected()
		if _rollback.new_frame:
			steps += 1
			_stepped = true
			_step_usec = lerpf(_step_usec, _rollback.last_step_usec, 0.05)
			if _rollback.rollback():
				# The frame's events the views and the sound get: those a wrong prediction played a
				# frame or two before stay out (the frame's output, stepped over by the next one).
				flow.sim.events.items.assign(_catch_up.present(s.frame - 1, flow.sim.events.items))
			_present(StepOutcome.new())
		elif _rollback.corrected and _rollback.restepped:
			_overlays()
			_show(false)
		if _net_frames >= 0 and _rollback.stepped >= _net_frames:
			_quit()
			return
		if _rollback.new_frame and options.screenshot_due(steps):
			options.capture(get_viewport(), _quit)
			set_physics_process(false)
			return
	if s.waiting() != _net_waiting:
		_net_waiting = not _net_waiting
		message.text = tr("NET_WAITING")
		message.visible = _net_waiting


## The corrected frames' sounds, effects and rumble that were not presented (CatchUpEvents), in
## their order and with their rounds, before the new frame's.
func _present_corrected() -> void:
	var missed := _catch_up.correct(_rollback.corrected_first, _rollback.corrected_events)
	for i in missed.size():
		var items: Array[SimEvents.Event] = []
		items.assign(missed[i])
		if items.is_empty():
			continue
		audio.fight_round = _rollback.corrected_rounds[i]
		audio.handle_catch_up(items)
		# A fight the view was not built for (loaded on predicted words) starts no effect in it.
		if fight_view != null and flow.sim.loads == _fight_loads and flow.sim.model_loads == _model_loads:
			fight_view.catch_up(items, flow.sim)
		for e in items:
			if e.kind == SimEvents.Kind.VIBRATE:
				vibration.vibrate(e.a, e.b)


## `--net-replay`: the log's next frame, its digest compared with the log's checkpoint there.
func _net_replay_tick() -> void:
	_stepped = false
	if _net_replay_frame() != NetReplay.PLAYING:
		_quit()
		return
	if options.screenshot_due(steps):
		options.capture(get_viewport(), _quit)
		set_physics_process(false)


## The session log's next frame, its checkpoint compared (the result logged once the replay is
## over). A session that ended at EXIT logged EXIT's frame last: choosing it before is a difference.
func _net_replay_frame() -> NetReplay:
	if steps >= _net_replay.frames():
		Log.info("game: the session log ends after %d frames, every checkpoint matched" % steps)
		return NetReplay.MATCHED
	var p0 := _net_replay.pads[steps * 2]
	var p1 := _net_replay.pads[steps * 2 + 1]
	if (p0 | p1) & NetProtocol.ESCAPE_BIT and flow.pause_menu_open():
		flow.escape_pressed = true
	steps += 1
	_step(PackedInt32Array([p0 & NetProtocol.PAD_MASK, p1 & NetProtocol.PAD_MASK]), false)
	if _net_replay_checkpoints.has(steps) and StateDigest.of(flow) != _net_replay_checkpoints[steps]:
		Log.error("game: the replay's state differs from the log's at frame %d (state %d sub %d)" % [steps,
			flow.state, flow.sub])
		return NetReplay.DIFFERS
	if not flow.quit_requested:
		return NetReplay.PLAYING
	if steps < _net_replay.frames():
		Log.error("game: the replay chose EXIT at frame %d of the log's %d" % [steps, _net_replay.frames()])
		return NetReplay.DIFFERS
	Log.info("game: the session log ends at EXIT after %d frames, every checkpoint matched" % steps)
	return NetReplay.MATCHED


## The settings in a session, every tick: this side's Select opens them where they may open (as
## offline), and while they are open its pads drive them (its word is none: `_net_word`).
func _net_settings() -> void:
	var held := Pads.held[Net.session.local_player] if Net.session != null else 0
	if settings_view.visible:
		settings_view.handle(held)
	elif _settings_allowed() and held & ~_prev_pads & PadState.SELECT:
		_open_settings()
	_prev_pads = held


## This side's word for the session: its player's pad (every local device), or the pad script's
## column; a tap and the focus pause as Start where the game takes one on this side's player's pad
## (a tap or pause for the other player's pad presses nothing: it would make this side a challenger);
## Escape on an open pause menu. The tap, the pause, an Escape and the pad script's lines are spent
## only on a tick whose word the session records (`records`); on a stalled tick the session keeps
## the word it has. None while the settings are open, nor until the buttons that closed them are
## released.
func _net_word(player: int, records: bool) -> int:
	# Escape is a one-tick press: one during a stall waits for the next recorded word.
	_net_escape = _net_escape or (Pads.escape_pressed and flow.pause_menu_open())
	if not records:
		return 0
	if settings_view.visible:
		_tap = false
		_net_escape = false
		return 0
	if _release_pads:
		_release_pads = Pads.held[player] != 0
		return 0
	var word := Pads.held[player]
	if not _pad_script.is_empty():
		var scripted: Vector2i = _pad_script.pop_front()
		word = scripted.x if player == 0 else scripted.y
	if _tap:
		if flow.tap_pad() == player:
			word |= PadState.START
		_tap = false
	if _take_focus_pause() == player:
		word |= PadState.START
	if _net_escape and flow.pause_menu_open():
		word |= NetProtocol.ESCAPE_BIT
	_net_escape = false
	return word


## A fight whose window lost focus (or went to the background) opens its pause as the human's Start
## would, as soon as the round state takes one; a trace replay and the pad script keep their pads.
func _apply_focus_pause(pads: PackedInt32Array) -> void:
	if _replay != null or not _pad_script.is_empty():
		_pause_owed = false
		return
	var pad := _take_focus_pause()
	if pad >= 0:
		pads[pad] |= PadState.START


## The pad the owed focus pause presses Start on now, −1 for none: it waits for a round state that
## takes one and is spent then, whoever's pad it is (or outside a fight).
func _take_focus_pause() -> int:
	if not _pause_owed:
		return -1
	if flow.state != GameFlow.State.FIGHT:
		_pause_owed = false
		return -1
	var pad := flow.pause_pad()
	if pad >= 0:
		_pause_owed = false
	return pad


## `--screen`: the Theater (as its menu entry opens it), an arcade ending for player 1's costume
## key (`ending:<key>`, Paul's by default), or an attract demonstration (`enbu:<0-2>`, the first by
## default; any of them, whatever the progress has unlocked).
func _open_dev_screen() -> void:
	var kind := dev_screen.get_slice(":", 0)
	var number := dev_screen.get_slice(":", 1).to_int()
	dev_screen = ""
	match kind:
		"enbu":
			# The title's way into the demonstration: attract step 1 (FUN_8004FBE0).
			flow.progress.attract_step = 1
			flow.goto_transition(GameFlow.State.TITLE)
			flow.progress.demo_number = clampi(number, 0, _enbu_assets().data.demos.size() - 1)
			return
		"theater":
			flow.fight.human_mask = 0
		"ending":
			flow.fight.human_mask = 1
			flow.fight.fighters[0].costume_key = number
	flow.goto_screen_loader(GameFlow.State.ENDING)


## The overlays the loader put in its slots: their tables join the game memory the views read.
func _overlays() -> void:
	for slot in 2:
		if flow.slots[slot] != _slots[slot]:
			_slots[slot] = flow.slots[slot]
			if OVERLAY_NAMES.has(_slots[slot]):
				ram.load_overlay(str(OVERLAY_NAMES[_slots[slot]]))


## The views of the state the step left; `advance` false: the same frame again from a corrected
## state (rollback netplay), the views' own clocks standing.
func _show(advance := true) -> void:
	var state := flow.state
	var sub := flow.sub
	var frames := flow.fight.vblank
	# The fighters of a new fight: the stage and models are built again; a model swapped in during
	# the fight replaces only its own. In rollback the shown flow's fight must be the one built.
	if _fight_view_due:
		_fight_view_due = false
		_model_loads = _view_flow().sim.model_loads.duplicate()
		_build_fight_view()
	elif _view_flow().sim.model_loads != _model_loads:
		_replace_fighters()
	# TODO: in rollback a model swapped in during a fight (Tekken Force's enemies and boss, the Ogre
	# scene's new costume) reaches the live flow before the confirmed one the models follow, so the
	# fight view hides for the frames between: a frame or two at a short round trip (seven swaps in
	# a Tekken Force session between two machines showed nothing to the eye); the Ogre scene was not
	# looked at.
	var fighting := fight_view != null and flow.showing_fight() and flow.sim.loads == _fight_loads \
		and flow.sim.model_loads == _model_loads
	if fight_view != null:
		fight_view.visible = fighting
		if fighting:
			fight_view.apply(flow.sim, advance)
	# The Ogre scene draws no HUD (its engine calls are the stage, the two fighters and the fade).
	var hud_shown := fighting and not (sub >= MatchFlow.Sub.OGRE_DISPLAY_ON and sub <= MatchFlow.Sub.OGRE_DISPLAY_OFF)
	hud.visible = hud_shown
	pause_view.visible = hud_shown
	if hud_shown:
		hud.flow_texts = flow.texts.duplicate()
		hud.show_state(flow.sim)
		pause_view.show_state(flow.sim)
	mode_hud.show_state(flow.sim, hud_shown, flow.globals.player_active)
	team_icons.show_state(flow.sim, hud_shown)
	practice_view.visible = fighting and flow.region.mode == GameMode.PRACTICE
	if practice_view.visible:
		practice_view.show_state(flow)
	if fighting:
		move_list_view.show_state(flow)
	else:
		move_list_view.visible = false
	var enbu := state == GameFlow.State.ENBU
	if flow.performed and flow.performance != null and flow.performance.drawn:
		enbu_view.apply(flow.performance)
	enbu_view.visible = enbu and flow.performed and flow.performance != null and flow.performance.drawn
	attract_screen.setup_variant(enbu)
	attract_screen.prompt = 3 if _joypads >= 2 else 1
	attract_screen.show_frame(flow.presents_mode, flow.presents_level, flow.picture, frames)
	main_menu_view.visible = state == GameFlow.State.MENU
	if main_menu_view.visible:
		main_menu_view.show_state(flow.menu, frames)
	options_view.visible = state == GameFlow.State.OPTIONS
	if options_view.visible:
		options_view.show_state(flow)
	select_view.visible = state == GameFlow.State.SELECT
	if select_view.visible:
		select_view.show_state(flow)
	# The quick select's context lies in the screen overlays' slot: it is read only in its state. Its
	# first sub-states draw nothing (the last visit's frame must not show), but start its counters.
	var quick := state == GameFlow.State.QUICK_SELECT
	quick_view.visible = quick and sub > 1
	if quick:
		ram.map(QuickSelect.BASE, flow.quick.ctx)
		quick_view.show_state(flow)
	else:
		ram.unmap(flow.quick.ctx)
	# The VS screen stays while the fighters load (FightMain's sub-states 3 and 4 draw nothing).
	vs_view.visible = state == GameFlow.State.VS or (state == GameFlow.State.FIGHT and (sub == 3 or sub == 4))
	if vs_view.visible:
		vs_view.show_state(flow)
	result_view.visible = state >= GameFlow.State.TEAM_RESULT and state <= GameFlow.State.FORCE_RESULT
	if result_view.visible:
		result_view.show_state(flow)
	ranking_view.visible = state == GameFlow.State.RANKING
	if ranking_view.visible:
		ranking_view.show_state(flow)
	_ranking_backdrop(state == GameFlow.State.RANKING and flow.ranking.table.u16(RankingScreen.T_MODE) != RankingScreen.TableMode.HIDDEN)
	ending_view.visible = state == GameFlow.State.ENDING and not movie.playing
	if ending_view.visible:
		ending_view.show_state(flow)
	mask.visible = not fighting and not enbu_view.visible and not (backdrop != null and backdrop.visible)
	blackout.visible = flow.globals.display_on == 0 and not movie.playing
	var levels := flow.fades.duplicate()
	for view in _fading_views:
		if view.visible and view.fade_level != ScreenCanvas.NO_FADE:
			levels.append(view.fade_level)
	fade.show_levels(levels)


## The ranking's stage (ranking.ovl FUN_800C390C picks it, FUN_800C3AAC turns the camera).
func _ranking_backdrop(shown: bool) -> void:
	if not shown:
		if backdrop != null:
			backdrop.visible = false
		return
	var stage := flow.fight.stage
	if backdrop == null or backdrop.number != stage:
		if backdrop != null:
			backdrop.queue_free()
		backdrop = StageBackdrop.new()
		add_child(backdrop)
		backdrop.setup(content.stage_number(stage))
	backdrop.visible = true
	# RankingScreen makes the turning backdrop camera the game's camera (FUN_80046458).
	backdrop.show_view(flow.sim.camera.view.copy(), flow.sub <= 2)


func _build_fight_view() -> void:
	if fight_view != null:
		fight_view.queue_free()
		fight_view = null
	var fight := _view_flow().fight
	if fight.fighters[0].body == null:
		return
	var models: Array[CharacterModel] = []
	var slots := PackedInt32Array()
	var keys := PackedInt32Array()
	var chars := PackedInt32Array()
	# The records that fight: Tekken Force's third too (Tekken Ball's third is the ball's
	# stand-in attacker and is not drawn).
	for p in fight.count:
		var f := fight.fighters[p]
		models.append(content.model(f.costume_slot))
		slots.append(f.costume_slot)
		keys.append(f.costume_key)
		chars.append(f.char_id)
	_set_audio_fighters()
	fight_view = FightView.new()
	add_child(fight_view)
	var stage := content.stage_number(fight.stage)
	var light_stage: StageData = null
	if fight.mode == GameMode.FORCE and TekkenForce.tile_only_level(fight.region.fight_index):
		light_stage = content.stage_number(TekkenForce.TILE_ONLY_LIGHT_STAGE)
	fight_view.setup(stage, effect_data, models, slots, chars, light_stage)
	fight_view.setup_modes(stage, fight.tables, content.mode_ram("volley") if fight.mode == GameMode.BALL else null)
	hud.setup(hud_data, keys)
	practice_view.camera = fight_view.rig.camera


## The records whose model changed since the fight view showed them.
func _replace_fighters() -> void:
	var shown := _view_flow()
	var fight := shown.fight
	for i in _model_loads.size():
		if shown.sim.model_loads[i] == _model_loads[i]:
			continue
		_model_loads[i] = shown.sim.model_loads[i]
		var f := fight.fighters[i]
		if fight_view != null and i < fight_view.fighters.size():
			fight_view.replace_fighter(i, content.model(f.costume_slot), f.costume_slot)
		hud.set_costume(i, f.costume_key)
	_set_audio_fighters()


## The two fighters whose voices the audio plays.
func _set_audio_fighters() -> void:
	var fighters := _view_flow().fight.fighters
	audio.set_fighters(PackedInt32Array([fighters[0].costume_slot, fighters[1].costume_slot]),
		PackedInt32Array([fighters[0].char_id, fighters[1].char_id]))


func _rumble() -> void:
	vibration.drive(PadVibration.NO_PADS if settings_view.visible else flow.globals.controller)


## The views whose stage follows the Stage backdrops setting, as it changes (a fight's view is
## built for each fight): the attract demonstration's stage is built again, with the models of the
## demonstration the flow holds (a session's settings stay open as the game goes on into one, and a
## rollback copy keeps a performance of the same demonstration without making it anew), the
## ranking's backdrop when next shown.
func _rebuild_stages() -> void:
	enbu_view.queue_free()
	enbu_view = EnbuView.new()
	add_child(enbu_view)
	enbu_view.setup(content.stage(ENBU_STAGE), effect_data)
	if flow.performance != null:
		var assets := _enbu_assets()
		enbu_view.load_demo(assets.demo(flow.performance_demo), assets.models(flow.performance_demo))
	if backdrop != null:
		backdrop.queue_free()
		backdrop = null


func _process(_delta: float) -> void:
	if flow == null:
		return
	if _message_until >= 0 and Time.get_ticks_msec() >= _message_until:
		message.visible = false
		_message_until = -1
	if stats.visible:
		stats.text = "%s  state %d sub %d  step %d  %.0f µs" % [options.render_stats(get_viewport()), flow.state,
			flow.sub, steps, _step_usec]
		if _rollback != null:
			stats.text += "  " + _rollback.stats_line()
		if _neat_arcade != null:
			stats.text += "\n" + _neat_arcade.status()
	var window := get_viewport().get_visible_rect().size
	# A tick that did not step (the settings open, a wait) leaves the game on its last step:
	# interpolating would swing the poses back and forth between the last two.
	var interpolated := Settings.flag("interpolation") and _stepped
	var fraction := options.weight(Engine.get_physics_interpolation_fraction()) if interpolated else 1.0
	var surround := Settings.text("framing") == "stage"
	# Each 3D view has its own camera: the one shown must be the current one.
	if fight_view != null and fight_view.visible:
		fight_view.rig.camera.make_current()
		fight_view.interpolate(fraction, window)
		bars.frame(fight_view.rig.visible_rect, fight_view.clear_colour if surround else Color.BLACK)
		hud.place(fight_view.rig.frame_rect)
		mode_hud.place(fight_view.rig.frame_rect)
		team_icons.place(fight_view.rig.frame_rect)
		practice_view.place(fight_view.rig.frame_rect)
		move_list_view.place(fight_view.rig.frame_rect)
		RenderingServer.set_default_clear_color(fight_view.clear_colour)
		bars.visible = true
	elif backdrop != null and backdrop.visible:
		backdrop.rig.camera.make_current()
		backdrop.interpolate(fraction, window)
		RenderingServer.set_default_clear_color(Color.BLACK)
		bars.visible = false
	elif enbu_view.visible:
		enbu_view.rig.camera.make_current()
		enbu_view.interpolate(fraction, window)
		bars.frame(enbu_view.rig.visible_rect, Color.BLACK)
		RenderingServer.set_default_clear_color(Color.BLACK)
		bars.visible = true
	else:
		RenderingServer.set_default_clear_color(Color.BLACK)
		bars.visible = false


## A movie of the title (`title`) or of the ending and the Theater (`ending`, played inside a
## frame: the flow waits for it).
func _start_movie(which: int, blocking: bool) -> void:
	var list: Array = movies.get("ending" if blocking else "title", [])
	if which < 0 or which >= list.size():
		flow.movie_result = 1
		return
	var entry: Dictionary = list[which]
	var level: float = entry.get("volume", 127)
	if blocking:
		audio.stop_all()
	if not movie.play(Assets.path("movies"), entry, level / 127.0, which if blocking else -1):
		flow.movie_result = 1


func _on_movie_finished() -> void:
	if flow.movie_blocking or (flow.state == GameFlow.State.TITLE and flow.sub == 2):
		flow.movie_result = 1
