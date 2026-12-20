extends TestSuite
## The game scene in a netplay session (app/game.gd with the autoload Net, the session over an
## in-memory link): built from the host's START it has no movies and no Theater music, EXIT reading
## DISCONNECT in its main menu, card hooks that find no save and always succeed, and starts at the
## main menu through the transition screen as the bare session flow does (NetRollback.enter_session:
## the client's READY with that flow's digest runs the session); it steps only on the ticks the
## session gives a frame (and then does not interpolate), says it waits for the other player during
## a stall, and ends the session when its player chooses EXIT, the host's progress then the offline
## game's. In rollback it keeps a second, confirmed flow that the fight's view is built for and runs
## the shown one at most the window ahead, past the transition screen too. The host writes the
## session's progress when the game saves; a client has no card. The settings open in the session's
## main menu without holding the game up, and disconnect. A session's log replays in the scene to
## its EXIT. Stage backdrops changed while an attract demonstration plays build its view again with
## its models. After a session the offline game opens at the main menu with the reason and the
## progress it left with, its card read. The scenes here are fresh (`--fresh`), or use a file of the
## test's own.

const SEED := 4321
const TICK_MS := 17
const HANDSHAKE_TICKS := 300
const PLAY_TICKS := 40
const MENU_TICKS := 600                 ## through the transition screen to the main menu, and a choice there
const STALL_TICKS := 60                 ## past NetSession.WAIT_MESSAGE_MS
const KEPT_UNLOCKED := 0x2A5A            ## an unlock mask no card starts with
const DEMO := 0                         ## an attract demonstration
const SAVE_PATH := "user://test_net_game_progress_%d.json"   ## the host's card in the save test (per process)
const LOG_PATH := "user://test_net_game_session_%d.bin"      ## Net's session log in the settings test


var _link: LoopbackTransport.Link
var _host: NetSession
var _client: NetSession
var _now := 0
var _accept_quit := false


func test_session_scene() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data())
	expect(_run_until(_both_starting), "both sides start")
	var game := _game(_host)
	var flow := game.get("flow") as GameFlow
	var card := game.get("card") as ProgressCard
	expect(game.get("net_start") != null, "the scene plays the session")
	expect(not flow.movies_available and not flow.theater.music_available, "no movies, no Theater music")
	expect(not card.reads and not card.writes, "a fresh host has no memory card")
	expect((flow.card_loader.call() as PackedByteArray).is_empty(), "the game's card read finds no save")
	expect_equal(flow.options.save_writer.call(flow.progress.save_data()), SaveStore.CARD_DONE, "and its save succeeds")
	expect(flow.data.menu_entries.any(func(e: FlowData.MenuEntry) -> bool:
		return e.mode == MainMenu.MODE_EXIT and e.text == MainMenu.DISCONNECT_TEXT), "DISCONNECT in the main menu")
	expect(not (game.call("_settings_allowed") as bool), "no settings on the transition screen")
	expect_equal([flow.state, flow.progress.transition_target], [GameFlow.State.TRANSITION, GameFlow.State.MENU],
		"to the main menu through the transition screen")
	_ready_client(reference)
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)

	for i in PLAY_TICKS:
		_play_tick(game)
	expect(game.get("steps") as int > 0, "the game stepped")
	expect_equal(game.get("steps"), _host.frame, "one step per frame the session gave")
	var message := game.get("message") as Label
	expect(not message.visible, "no waiting message while both play")

	# The client goes silent: the host stalls, the game stands (and does not interpolate).
	var steps := game.get("steps") as int
	_silent_ticks(game)
	expect(game.get("steps") as int <= steps + _host.delay, "the game waits for the other side's words")
	expect(not (game.get("_stepped") as bool), "a tick without a step is not interpolated")
	expect(message.visible and message.text == tr("NET_WAITING"), "the waiting message shows")

	# EXIT ends the session; the host goes on with the session's progress.
	expect(_choose_exit(game), "the main menu takes EXIT")
	expect(_run_until(_ended_after_tick.bind(game), MENU_TICKS), "the session ends")
	expect_equal(_host.end_reason, NetSession.EndReason.NORMAL, "normally")
	expect(flow.quit_requested, "on the frame EXIT was chosen")
	expect_equal(_close(game), flow.progress.save_data(), "the host's offline game goes on from the session's progress")
	_expect_log_replays(_host.session_log())


func test_rollback_session_scene() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data(), 8)
	expect(_run_until(_both_starting), "both sides start")
	expect(_host.rollback, "the session predicts")
	var game := _game(_host)
	var flow := game.get("flow") as GameFlow
	var rollback := game.get("_rollback") as NetRollback
	expect(rollback != null and rollback.rollback(), "two flows")
	expect(rollback.live == flow and rollback.confirmed != flow, "the shown flow is the live one")
	expect((game.call("_view_flow") as GameFlow) == rollback.confirmed, "the fight's view follows the confirmed flow")
	expect(flow.options.save_writer != rollback.confirmed.options.save_writer, "only the confirmed flow's saves write")
	expect_equal(StateDigest.of(rollback.confirmed), StateDigest.of(flow), "the two flows start alike")
	_ready_client(reference)
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)
	# The client is silent from the start: the live flow runs up to the window ahead, through the
	# transition screen too, then waits.
	_silent_ticks(game)
	expect_equal(_host.frame, _host.confirmed() + _host.window, "the live flow waits at the window's end")
	expect_equal([flow.state, rollback.confirmed.state], [GameFlow.State.MENU, GameFlow.State.TRANSITION],
		"past the transition screen, while the confirmed flow stands on it")
	var message := game.get("message") as Label
	expect(message.visible and message.text == tr("NET_WAITING"), "the waiting message shows")
	for i in PLAY_TICKS:
		_play_tick(game)
	expect(not message.visible, "the words come again: the message goes")
	var shown := game.get("steps") as int
	expect(rollback.stepped > 0 and shown >= rollback.stepped, "both flows stepped (%d confirmed, %d shown)" % [
		rollback.stepped, shown])
	# The confirmed flow's EXIT ends the session; the host goes on with the confirmed progress.
	expect(_choose_exit(game), "the main menu takes EXIT")
	expect(_run_until(_ended_after_tick.bind(game), MENU_TICKS), "the session ends")
	expect_equal(_host.end_reason, NetSession.EndReason.NORMAL, "normally")
	expect(rollback.confirmed.quit_requested, "on the confirmed frame EXIT was chosen")
	var progress := rollback.confirmed.progress.save_data()
	expect_equal(_close(game), progress, "the host's offline game goes on from the confirmed progress")
	_expect_log_replays(_host.session_log())


## A host that cannot predict against a client that can: a rollback session, the client running
## ahead and correcting for both, but the scene builds one flow and steps the confirmed frames, as
## in lockstep.
func test_session_scene_without_prediction() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data(), 0, 8)
	expect(_run_until(_both_starting), "both sides start")
	expect(_host.rollback and _host.window == 0 and _host.lead < 0.0, "a rollback session, this side predicting nothing")
	var game := _game(_host)
	var rollback := game.get("_rollback") as NetRollback
	expect(rollback != null and not rollback.rollback(), "one flow")
	_ready_client(reference)
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)
	for i in PLAY_TICKS:
		_play_tick(game)
	expect(rollback.stepped > 0, "the game stepped")
	expect_equal([game.get("steps"), _host.frame], [rollback.stepped, rollback.stepped], "only confirmed frames")
	expect_equal(rollback.rollbacks, 0, "nothing to correct")
	_close(game)


## The host's card holds the session's progress: the auto save of the transition screen (the game's
## own request, on the confirmed frame) and the options' own SAVE are written, and the game hears
## that they succeeded.
func test_host_saves_the_session() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data())
	expect(_run_until(_both_starting), "both sides start")
	var game := _game(_host)
	var flow := game.get("flow") as GameFlow
	var card := game.get("card") as ProgressCard
	var path := SAVE_PATH % OS.get_process_id()
	_remove_save(path)
	card.store.progress_path = path
	card.writes = true                     # the test's own file stands for the host's card
	_ready_client(reference)
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)
	flow.progress.auto_save = 1
	flow.globals.save_pending = 1
	for i in MENU_TICKS:
		if FileAccess.file_exists(path) or flow.state != GameFlow.State.TRANSITION:
			break
		_play_tick(game)
	var saved := card.store.load_progress()
	expect(not saved.is_empty() and saved[GameProgress.AUTO_SAVE] == 1, "the transition screen's auto save is written")
	expect_equal(flow.globals.save_error, 0, "and succeeded")
	_remove_save(path)
	expect_equal(flow.options.save_writer.call(flow.progress.save_data()), SaveStore.CARD_DONE, "the options' SAVE succeeds")
	expect(not card.store.load_progress().is_empty(), "and is written")
	_remove_save(path)
	_close(game)


## The settings in a session: this side's Select opens them over the main menu, and while they
## are open its word is none and the game goes on; the settings the session fixes stand; the
## Network tab shows the session and its Disconnect ends it for both (a quit to the other side).
func test_settings_in_a_session() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data())
	expect(_run_until(_both_starting), "both sides start")
	var game := _game(_host)
	var flow := game.get("flow") as GameFlow
	var view := game.get("settings_view") as SettingsView
	_ready_client(reference)
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)
	for i in MENU_TICKS:
		if flow.state == GameFlow.State.MENU and flow.sub == 1:
			break
		_play_tick(game)
	expect(game.call("_settings_allowed") as bool, "the settings may open on the main menu")
	Pads.held[0] = PadState.SELECT
	game.call("_net_settings")
	expect(view.visible, "Select opens them")
	Pads.held[0] = PadState.CROSS
	expect_equal(game.call("_net_word", 0, true), 0, "this side's word is none while they are open")
	Pads.held[0] = 0
	game.call("_net_settings")
	var steps := game.get("steps") as int
	for i in PLAY_TICKS:
		_play_tick(game)
	expect(game.get("steps") as int > steps, "the game goes on")

	var fixes := _row("gameplay_fixes")
	var before := Settings.flag("gameplay_fixes")
	expect(SettingsView.fixed(fixes) and SettingsView.fixed(_row("memory_card")) and SettingsView.fixed(_row("unlock_all")),
		"the session fixes the Gameplay fixes, the card and Unlock all")
	expect(not SettingsView.fixed(_row("volume_music")), "not the volumes")
	view.call("_change", fixes, 1)
	expect_equal(Settings.flag("gameplay_fixes"), before, "a fixed setting stands")
	var leave := _row(SettingsView.NET_LEAVE)
	expect(view.shown(leave) and not view.shown(_row("net_host")) and not view.shown(_row("net_join")),
		"the Network tab has Disconnect, not hosting or joining")
	expect_equal(view.net_status(), tr("NET_STATUS_SESSION") % [1, _host.delay], "and the session's status")

	var log_path := Net.log_path
	Net.log_path = LOG_PATH % OS.get_process_id()
	view.call("_change", leave, 1)
	expect(not view.visible, "Disconnect closes the settings")
	expect_equal(_host.end_reason, NetSession.EndReason.QUIT, "and ends the session as a quit")
	expect(Net.session == null, "Net lets it go")
	for i in HANDSHAKE_TICKS:
		if _client.state == NetSession.State.ENDED:
			break
		_tick()
	expect(_client.ended_by_peer and _client.end_reason == NetSession.EndReason.QUIT, "the other side hears the quit")
	_remove_save(Net.log_path)
	Net.log_path = log_path
	Net.end_reason = NetSession.EndReason.NONE
	_close(game)


## Stage backdrops changed while the attract demonstration plays (a session's settings stay open as
## the game goes on into one): the demonstration's view is built again with its models.
func test_backdrops_change_during_a_demonstration() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data())
	expect(_run_until(_both_starting), "both sides start")
	var game := _game(_host)
	var flow := game.get("flow") as GameFlow
	flow.performance = game.call("_new_performance", DEMO) as EnbuPerformance
	flow.performance_demo = DEMO
	game.call("_rebuild_stages")
	var view := game.get("enbu_view") as EnbuView
	expect(not view.models.is_empty(), "the new view has the demonstration's models")
	_close(game)


## After a session the card is read even when the offline progress comes back: leaving OPTIONS saves
## as the card's AUTO SAVE says (ProgressCard.saves_options), not as an empty card would.
func test_return_reads_the_card() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	game.set("fresh", true)
	tree.root.add_child(game)
	var flow := game.get("flow") as GameFlow
	var card := game.get("card") as ProgressCard
	var path := SAVE_PATH % OS.get_process_id()
	card.store.progress_path = path
	card.reads = true                      # the test's own file stands for the card
	var saved := flow.progress.save_data()
	saved[GameProgress.AUTO_SAVE] = 1
	expect_equal(card.store.save_progress(saved), SaveStore.CARD_DONE, "the card holds a save with AUTO SAVE on")
	var kept := GameProgress.new()
	kept.load_save_data(saved)
	kept.auto_save = 0
	Net.offline_progress = kept.save_data()
	game.call("_return_from_session")
	expect_equal(flow.progress.auto_save, 0, "the offline progress comes back")
	expect(card.saves_options(flow.progress), "leaving OPTIONS saves, as the card's AUTO SAVE was on")
	_remove_save(path)
	game.free()
	tree.auto_accept_quit = accept_quit


## A client's game has no memory card, whatever its options.
func test_client_has_no_card() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data())
	expect(_run_until(_both_starting), "both sides start")
	var game := _game(_client, false)
	var card := game.get("card") as ProgressCard
	expect(game.get("net_start") != null, "the scene plays the session")
	expect(not card.reads and not card.writes, "neither read nor written")
	expect(_close(game).is_empty(), "its offline game takes its own progress back")


func test_return_from_session() -> void:
	if not require(AssetCatalog.ROOT.path_join("tables/flow.json")):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	Net.end_reason = NetSession.EndReason.LOST
	Net.connect_error = ""
	Net._returning = true
	# The offline game's progress as it left for the session (not all of it saved on the card).
	var kept := GameProgress.new()
	kept.unlocked = KEPT_UNLOCKED
	Net.offline_progress = kept.save_data()
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	game.set("fresh", true)                 # the return reads the card: not the owner's
	tree.root.add_child(game)
	var flow := game.get("flow") as GameFlow
	var message := game.get("message") as Label
	expect(game.get("net_start") == null, "offline")
	expect_equal(flow.progress.unlocked, KEPT_UNLOCKED, "the offline progress comes back, not the card's")
	expect(Net.offline_progress.is_empty(), "taken once")
	expect_equal(flow.state, GameFlow.State.TRANSITION, "through the transition screen")
	expect_equal(flow.progress.transition_target, GameFlow.State.MENU, "to the main menu")
	expect(flow.data.menu_entries.any(func(e: FlowData.MenuEntry) -> bool:
		return e.mode == MainMenu.MODE_EXIT and e.text == MainMenu.EXIT_TEXT), "the offline menu has EXIT again")
	expect(message.visible and message.text == tr("NET_END_LOST"), "the reason shows")
	expect(not Net.take_return(), "asked once")
	game.free()
	Net.end_reason = NetSession.EndReason.NONE
	tree.auto_accept_quit = accept_quit


## Two sessions over a link with a little latency, both beginning; `prediction` > 0: rollback. The
## client predicts `client_prediction` frames (-1: as many as the host).
func _connect(progress: PackedByteArray, prediction := 0, client_prediction := -1) -> void:
	_link = LoopbackTransport.Link.new(5)
	_link.latency_ms = 10
	_now = 0
	var ends := LoopbackTransport.pair(_link)
	var hello := NetProtocol.Hello.new()
	hello.source = Assets.source()
	hello.ja_digest.fill(1)
	hello.prediction = prediction
	var client_hello := NetProtocol.Hello.new()
	client_hello.source = hello.source
	client_hello.ja_digest = hello.ja_digest
	client_hello.prediction = prediction if client_prediction < 0 else client_prediction
	var config := NetProtocol.Start.new()
	config.seed = SEED
	config.progress = progress
	config.rollback = prediction > 0 or client_prediction > 0
	_host = NetSession.new(ends[0], true, hello, config)
	_client = NetSession.new(ends[1], false, client_hello)
	_host.begin(0)
	_client.begin(0)


## The game scene for `session` (Net's, whose ticks the test drives); `fresh`: it neither reads nor
## writes the save file.
func _game(session: NetSession, fresh := true) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	_accept_quit = tree.auto_accept_quit
	Net.set_physics_process(false)
	Net.session = session
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	game.set("fresh", fresh)
	tree.root.add_child(game)
	return game


## The scene freed and Net as it was; the progress the scene left for the offline game (taken).
func _close(game: Node) -> PackedByteArray:
	game.free()
	Net.session = null
	Net.set_physics_process(true)
	Pads.solo_player = -1
	(Engine.get_main_loop() as SceneTree).auto_accept_quit = _accept_quit
	return Net.take_offline_progress()


## The bare session flow from the host's START: its digest is the scene's, or the host would see a
## desync. The client's READY carries it.
func _ready_client(reference: GameFlow) -> void:
	NetRollback.enter_session(reference, _host.start_message)
	_client.ready(StateDigest.of(reference))


## The scene replays `log` (`--net-replay`), a session that ended at EXIT, to its last frame: every
## checkpoint matches, and EXIT is chosen on that frame.
func _expect_log_replays(log: NetLog) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	_accept_quit = tree.auto_accept_quit
	log.code_digest = SimCodeDigest.of()    # the test's HELLO carries none: this build played it
	var script := load("res://app/game.gd") as GDScript
	var results := script.get_script_constant_map()["NetReplay"] as Dictionary   # game.gd's NetReplay
	var game := script.new() as Node
	game.set("fresh", true)
	game.set("_net_replay", log)
	tree.root.add_child(game)
	game.set_physics_process(false)
	var result := results["PLAYING"] as int
	for i in log.frames() + 1:
		result = game.call("_net_replay_frame") as int
		if result != results["PLAYING"]:
			break
	var flow := game.get("flow") as GameFlow
	expect_equal(result, results["MATCHED"], "the log replays with every checkpoint matched")
	expect_equal(game.get("steps"), log.frames(), "to its last frame")
	expect(flow.quit_requested, "where EXIT is chosen")
	_close(game)


## Once the main menu takes a choice, the host's pads move its cursor down to the last entry (EXIT)
## and choose it; false if the menu never opened.
func _choose_exit(game: Node) -> bool:
	var flow := game.get("flow") as GameFlow
	for i in MENU_TICKS:
		if flow.state == GameFlow.State.MENU and flow.sub == 1:
			break
		_play_tick(game)
	if flow.state != GameFlow.State.MENU or flow.sub != 1:
		return false
	var script := game.get("_pad_script") as Array[Vector2i]
	for i in flow.menu.entries.size() - 1 - flow.progress.menu_cursor:
		script.append_array([Vector2i(PadState.DOWN, 0), Vector2i(0, 0)])
	script.append(Vector2i(PadState.CROSS, 0))
	return true


## A settings row by its key.
static func _row(key: String) -> int:
	for i in SettingsView.ROWS.size():
		if (SettingsView.ROWS[i] as Array)[0] == key:
			return i
	return -1


static func _remove_save(path: String) -> void:
	for file: String in [path, path + SaveStore.TEMPORARY_SUFFIX]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)


func _both_starting() -> bool:
	return _host.state == NetSession.State.STARTING and _client.state == NetSession.State.STARTING


func _host_running() -> bool:
	return _host.state == NetSession.State.RUNNING


## One more game tick with the client playing on; whether the host's session has ended.
func _ended_after_tick(game: Node) -> bool:
	_client.advance(0)
	game.call("_net_tick")
	return _host.state == NetSession.State.ENDED


## A tick of both sides: the client plays no pad, the host's game ticks.
func _play_tick(game: Node) -> void:
	_tick()
	_client.advance(0)
	game.call("_net_tick")


## Ticks with the client silent: only the host's game runs.
func _silent_ticks(game: Node) -> void:
	for i in STALL_TICKS:
		_link.now_ms += TICK_MS
		_now += TICK_MS
		_host.poll(_now)
		game.call("_net_tick")


func _tick() -> void:
	_now += TICK_MS
	_link.now_ms = _now
	_host.poll(_now)
	_client.poll(_now)


func _run_until(done: Callable, limit := HANDSHAKE_TICKS) -> bool:
	for i in limit:
		if done.call():
			return true
		_tick()
	return done.call() as bool
