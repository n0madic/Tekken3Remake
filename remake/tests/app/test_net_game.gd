extends TestSuite
## The game scene in a netplay session (app/game.gd with the autoload Net, the session over an
## in-memory link): built from the host's START it has no EXIT, no movies, no memory card and no
## settings, and starts VS MODE as the bare flow does (the client's READY with that flow's digest
## runs the session); it steps only on the ticks the session gives a frame (and then does not
## interpolate), says it waits for the other player during a stall, and ends the session when VS
## MODE is left. In rollback it keeps a second, confirmed flow that the fight's view is built for,
## runs the shown one at most the window ahead, and a predicted end waits for the confirmed flow.
## After a session the offline game opens at the main menu with the reason and the progress it
## left with.

const SEED := 4321
const TICK_MS := 17
const HANDSHAKE_TICKS := 300
const PLAY_TICKS := 40
const STALL_TICKS := 60                 ## past NetSession.WAIT_MESSAGE_MS
const KEPT_UNLOCKED := 0x2A5A            ## an unlock mask no card starts with


var _link: LoopbackTransport.Link
var _host: NetSession
var _client: NetSession
var _now := 0


func test_session_scene() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data())
	expect(_run_until(_both_starting), "both sides start")
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	Net.set_physics_process(false)
	Net.session = _host
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	tree.root.add_child(game)
	var flow := game.get("flow") as GameFlow
	var card := game.get("card") as ProgressCard
	expect(game.get("net_start") != null, "the scene plays the session")
	expect(not flow.movies_available, "no movies")
	expect(not card.reads and not card.writes, "no memory card")
	expect(flow.data.menu_entries.all(func(e: FlowData.MenuEntry) -> bool: return e.mode != MainMenu.MODE_EXIT),
		"no EXIT")
	expect(not (game.call("_settings_allowed") as bool), "no settings")
	expect_equal(flow.state, GameFlow.State.PREPARE, "VS MODE starts at once")
	expect_equal(flow.region.mode, GameMode.VS, "VS MODE")
	# The bare flow from the same START: its digest is the scene's, or the host would see a desync.
	reference.progress.load_save_data(_host.start_message.progress)
	reference.menu.start_from_boot(GameMode.VS, 1)
	_client.ready(StateDigest.of(reference))
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)

	for i in PLAY_TICKS:
		_tick()
		_client.advance(0)
		game.call("_net_tick")
	expect(game.get("steps") as int > 0, "the game stepped")
	expect_equal(game.get("steps"), _host.frame, "one step per frame the session gave")
	var message := game.get("message") as Label
	expect(not message.visible, "no waiting message while both play")

	# The client goes silent: the host stalls, the game stands (and does not interpolate).
	var steps := game.get("steps") as int
	for i in STALL_TICKS:
		_link.now_ms += TICK_MS
		_now += TICK_MS
		_host.poll(_now)
		game.call("_net_tick")
	expect(game.get("steps") as int <= steps + _host.delay, "the game waits for the other side's words")
	expect(not (game.get("_stepped") as bool), "a tick without a step is not interpolated")
	expect(message.visible and message.text == tr("NET_WAITING"), "the waiting message shows")

	# Leaving VS MODE ends the session.
	flow.goto_transition(GameFlow.State.MENU)
	expect(_run_until(_ended_after_tick.bind(game)), "the session ends")
	expect_equal(_host.end_reason, NetSession.EndReason.NORMAL, "normally")

	game.free()
	Net.session = null
	Net.set_physics_process(true)
	Pads.solo_player = -1
	tree.auto_accept_quit = accept_quit


func test_rollback_session_scene() -> void:
	var reference := imported_flow(SEED)
	if reference == null:
		return
	_connect(reference.progress.save_data(), 8)
	expect(_run_until(_both_starting), "both sides start")
	expect(_host.rollback, "the session predicts")
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	Net.set_physics_process(false)
	Net.session = _host
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	tree.root.add_child(game)
	var flow := game.get("flow") as GameFlow
	var rollback := game.get("_rollback") as NetRollback
	expect(rollback != null and rollback.rollback(), "two flows")
	expect(rollback.live == flow and rollback.confirmed != flow, "the shown flow is the live one")
	expect((game.call("_view_flow") as GameFlow) == rollback.confirmed, "the fight's view follows the confirmed flow")
	reference.progress.load_save_data(_host.start_message.progress)
	reference.menu.start_from_boot(GameMode.VS, 1)
	_client.ready(StateDigest.of(reference))
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)
	for i in PLAY_TICKS:
		_tick()
		_client.advance(0)
		game.call("_net_tick")
	var shown := game.get("steps") as int
	expect(rollback.stepped > 0 and shown >= rollback.stepped, "both flows stepped (%d confirmed, %d shown)" % [
		rollback.stepped, shown])
	# The client goes silent: the live flow runs up to the window ahead, then waits.
	for i in STALL_TICKS:
		_link.now_ms += TICK_MS
		_now += TICK_MS
		_host.poll(_now)
		game.call("_net_tick")
	expect_equal(_host.frame, _host.confirmed() + _host.window, "the live flow waits at the window's end")
	var message := game.get("message") as Label
	expect(message.visible and message.text == tr("NET_WAITING"), "the waiting message shows")
	for i in PLAY_TICKS:
		_tick()
		_client.advance(0)
		game.call("_net_tick")
	expect(not message.visible, "the words come again: the message goes")
	# A predicted end: the live flow stands, the session goes on until the confirmed flow ends it.
	flow.goto_transition(GameFlow.State.MENU)
	var frame := _host.frame
	for i in PLAY_TICKS:
		_tick()
		_client.advance(0)
		game.call("_net_tick")
	expect_equal(_host.state, NetSession.State.RUNNING, "no end before the confirmed flow's")
	expect_equal(_host.frame, frame, "the live flow stands at the transition screen")
	expect_equal(rollback.stepped, frame, "while the confirmed flow comes up to it")
	# The words stop while it stands there: the wait shows as at the window's end.
	for i in STALL_TICKS:
		_link.now_ms += TICK_MS
		_now += TICK_MS
		_host.poll(_now)
		game.call("_net_tick")
	expect(message.visible and message.text == tr("NET_WAITING"), "the waiting message shows at the transition screen too")
	game.free()
	Net.session = null
	Net.set_physics_process(true)
	Pads.solo_player = -1
	tree.auto_accept_quit = accept_quit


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
	var tree := Engine.get_main_loop() as SceneTree
	var accept_quit := tree.auto_accept_quit
	Net.set_physics_process(false)
	Net.session = _host
	var game := (load("res://app/game.gd") as GDScript).new() as Node
	tree.root.add_child(game)
	var rollback := game.get("_rollback") as NetRollback
	expect(rollback != null and not rollback.rollback(), "one flow")
	reference.progress.load_save_data(_host.start_message.progress)
	reference.menu.start_from_boot(GameMode.VS, 1)
	_client.ready(StateDigest.of(reference))
	expect(_run_until(_host_running), "the session runs (%s)" % _host.end_detail)
	for i in PLAY_TICKS:
		_tick()
		_client.advance(0)
		game.call("_net_tick")
	expect(rollback.stepped > 0, "the game stepped")
	expect_equal([game.get("steps"), _host.frame], [rollback.stepped, rollback.stepped], "only confirmed frames")
	expect_equal(rollback.rollbacks, 0, "nothing to correct")
	game.free()
	Net.session = null
	Net.set_physics_process(true)
	Pads.solo_player = -1
	tree.auto_accept_quit = accept_quit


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
	tree.root.add_child(game)
	var flow := game.get("flow") as GameFlow
	var message := game.get("message") as Label
	expect(game.get("net_start") == null, "offline")
	expect_equal(flow.progress.unlocked, KEPT_UNLOCKED, "the offline progress comes back, not the card's")
	expect(Net.offline_progress.is_empty(), "taken once")
	expect_equal(flow.state, GameFlow.State.TRANSITION, "through the transition screen")
	expect_equal(flow.progress.transition_target, GameFlow.State.MENU, "to the main menu")
	expect(flow.data.menu_entries.any(func(e: FlowData.MenuEntry) -> bool: return e.mode == MainMenu.MODE_EXIT),
		"the offline menu has EXIT again")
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


func _both_starting() -> bool:
	return _host.state == NetSession.State.STARTING and _client.state == NetSession.State.STARTING


func _host_running() -> bool:
	return _host.state == NetSession.State.RUNNING


## One more game tick with the client playing on; whether the host's session has ended.
func _ended_after_tick(game: Node) -> bool:
	_client.advance(0)
	game.call("_net_tick")
	return _host.state == NetSession.State.ENDED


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
