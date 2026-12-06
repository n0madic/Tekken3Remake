class_name NetPlay
extends Node
## Autoload `Net`: the owner of a netplay session over the scene changes (remake-plan.md#netplay).
## The Network tab of the settings (or `--host` / `--join`) hosts or joins; once both sides are
## connected and compatible and the host has sent START, the game scene is loaded again and builds
## the session's flow (app/game.gd); when the session ends the scene is loaded once more and the
## offline game goes on at the main menu with a message why.
##
## Each physics tick, before the game's (priority -90; the pads are read at -100), it polls the
## session: packets in, pings and keepalives out, timeouts. The game then gives NetRollback its
## word. The converted data's and the code's digests for HELLO (SimDataDigest, SimCodeDigest) are
## computed once, in a Thread, the first time a session is asked for, and the self-test (NetBench) times the simulation and its
## state copy in another meanwhile; HELLO's prediction is the least of the self-test's and what the
## latest session's own costs afford (NetCosts, kept in `costs_path`). UPnP forwards the host's
## port, also in a Thread.
##
## A host whose player left before START (refused at HELLO, silent, gone, or quitting) waits for
## the next one on the same port, its UPnP mapping kept: once the finished session's transport has
## let the port go (CLOSING_MS), it listens again (`_rehost_pending`; the Network tab shows the
## last attempt's end under its status). Only this side's own cancel or failure stops hosting.
##
## TODO: stage 3 (remake-plan.md#netplay): a WebRTC transport for the web builds.

signal changed                             ## the status shown on the Network tab changed

const DEFAULT_PORT := 31313
const GAME_SCENE := "res://app/game.tscn"
const LOG_PATH := "user://netplay/last_session.bin"
## A finished session's transport is still serviced this long, so its last reliable packets (BYE)
## leave (EnetTransport.LINGER_MS, with a margin).
const CLOSING_MS := 1500

enum Phase { IDLE, PREPARING, HOSTING, JOINING, HANDSHAKE, SESSION }

var session: NetSession
var upnp := UpnpMapper.new()
var use_upnp := true                       ## forward the host's port by UPnP
var forced_delay := 0                      ## input delay in frames, 0 = from the round trip
var log_path := LOG_PATH                   ## where the finished session's log goes
## Where this device's session costs are kept between runs; "" (`--fresh`, the tests): neither
## read nor written, the run's sessions alone count.
var costs_path := NetCosts.PATH
var lag_ms := 0                            ## `--net-lag`: the delay of what this side sends
var lag_loss := 0.0                        ## `--net-lag`: the share of its input packets lost
var prediction_limit := -1                 ## `--net-prediction`: the most HELLO offers (-1: no limit)
## The game's START template for a host: () -> NetProtocol.Start (seed, english, rules, progress).
var host_config: Callable
var port := 0                              ## the port hosted on or joined
var address := ""                          ## the address joined
var connect_error := ""                    ## why the last host or join failed before a session
var hosting_role := false                  ## the last `host` or `join` was a host
var end_reason := NetSession.EndReason.NONE   ## the last session's end, for the message after it
var end_detail := ""
var ended_by_peer := false
## The offline game's progress (GameProgress.save_data()) as it left for a session, unsaved changes
## included; the game takes it back after the session (`take_offline_progress`).
var offline_progress := PackedByteArray()
var bench: NetBench                        ## the self-test's result, once it is done (kept for the run)
var _costs: NetCosts                       ## the latest session's costs, read when first needed
var _hello: NetProtocol.Hello
var _digest_thread: Thread
var _bench_thread: Thread
var _queued := Callable()                  ## the host or join waiting for the data digest
var _in_game := false                      ## the game scene was loaded again for the session
var _returning := false                    ## the next game scene comes back from a session
var _closing: NetSession                   ## a finished session whose transport still lingers
var _closing_until := 0
var _rehost_pending := false               ## the host listens again once `_closing` let the port go
var _upnp_state := UpnpMapper.State.IDLE


func _ready() -> void:
	process_physics_priority = -90         # after the pads (-100), before the game
	process_mode = Node.PROCESS_MODE_ALWAYS
	if offered():
		_parse_arguments(DevOptions.arguments())


## `--host[=port]`, `--join=address[:port]`, `--net-delay=<n>`, `--net-log=<file>`: a session from
## the command line (tests, two windows on one machine), started once the game is up; without UPnP.
## `--net-rollback=<on|off>` sets the Rollback setting for the session (never saved); `--fresh`
## neither reads nor writes the session costs (`costs_path`);
## `--net-lag=<ms>[,<loss>]` delays what this side sends and loses that share of its input
## packets (LagTransport), so two processes on one machine see a real network;
## `--net-prediction=<n>` offers at most n frames of prediction in HELLO (0: none), so two such
## processes predict unevenly as a fast machine and a slow phone do.
func _parse_arguments(args: PackedStringArray) -> void:
	var start := Callable()
	for arg in args:
		var value := arg.get_slice("=", 1)
		if arg == "--host" or arg.begins_with("--host="):
			start = host.bind(value.to_int() if arg.contains("=") else DEFAULT_PORT)
		elif arg.begins_with("--join="):
			var target := parse_address(value, DEFAULT_PORT)
			start = join.bind(target[0], target[1])
		elif arg.begins_with("--net-delay="):
			forced_delay = clampi(value.to_int(), 0, NetProtocol.MAX_DELAY)
		elif arg.begins_with("--net-log="):
			log_path = value
		elif arg == "--fresh":
			costs_path = ""
		elif arg.begins_with("--net-rollback="):
			Settings.session["net_rollback"] = value != "off"
		elif arg.begins_with("--net-prediction="):
			prediction_limit = clampi(value.to_int(), 0, NetProtocol.MAX_PREDICTION)
		elif arg.begins_with("--net-lag="):
			var lag := LagTransport.parse(value)
			if lag.is_empty():
				Log.warning("netplay: --net-lag=%s is not <ms>[,<loss>]" % value)
			else:
				lag_ms = lag[0] as int
				lag_loss = lag[1] as float
	if start.is_valid():
		use_upnp = false
		start.call_deferred()


## Whether this build offers netplay: not on the web (no UDP) and not in the arcade build.
func offered() -> bool:
	return not OS.has_feature("web") and Assets.is_available() and not Assets.arcade_only()


func phase() -> Phase:
	if _queued.is_valid():
		return Phase.PREPARING
	if _rehost_pending:
		return Phase.HOSTING
	if session == null:
		return Phase.IDLE
	match session.state:
		NetSession.State.CONNECTING:
			return Phase.HOSTING if session.is_host else Phase.JOINING
		NetSession.State.HANDSHAKE:
			return Phase.HANDSHAKE
		NetSession.State.STARTING, NetSession.State.RUNNING:
			return Phase.SESSION
	return Phase.IDLE


## Hosting or joining, not yet in a session (the Network tab's buttons cancel it).
func busy() -> bool:
	return phase() in [Phase.PREPARING, Phase.HOSTING, Phase.JOINING, Phase.HANDSHAKE]


func hosting() -> bool:
	return busy() and hosting_role


func joining() -> bool:
	return busy() and not hosting_role


## Whether the game plays a session: from START (the flow is built) to the end.
func in_session() -> bool:
	return phase() == Phase.SESSION


## Waits for one player on UDP `p` (forwarded by UPnP when `use_upnp`).
func host(p: int) -> void:
	cancel()
	connect_error = ""
	end_reason = NetSession.EndReason.NONE
	hosting_role = true
	port = p
	_with_hello(_open_host)


## Connects to the host at `a` (a name or an IP) on UDP `p`.
func join(a: String, p: int) -> void:
	cancel()
	connect_error = ""
	end_reason = NetSession.EndReason.NONE
	hosting_role = false
	address = a
	port = p
	_with_hello(_open_join)


## Stops hosting or joining (a session already started ends as a quit).
func cancel() -> void:
	_queued = Callable()
	if session != null:
		session.end(NetSession.EndReason.QUIT)
		_finish()
	_rehost_pending = false                # after `_finish`, which may ask for it
	upnp.close()
	changed.emit()


## The application ends: a session ends as a quit (its log saved), with no scene change.
func shutdown() -> void:
	_in_game = false
	cancel()
	upnp.close(true)
	_join_threads()


## The application quits (also without `shutdown`, as the test runner does): the threads still
## working end first.
func _exit_tree() -> void:
	_join_threads()


func _join_threads() -> void:
	if _digest_thread != null:
		_digest_thread.wait_to_finish()
		_digest_thread = null
	if _bench_thread != null:
		_bench_thread.wait_to_finish()
		_bench_thread = null


## Whether this game scene comes back from a session (asked once, by the new scene).
func take_return() -> bool:
	var returning := _returning
	_returning = false
	return returning


## The offline progress kept over the session (empty when none was handed over); asked once.
func take_offline_progress() -> PackedByteArray:
	var kept := offline_progress
	offline_progress = PackedByteArray()
	return kept


## Why the last session or attempt ended, for the player (empty when this side cancelled it).
func end_message() -> String:
	if not connect_error.is_empty():
		return tr("NET_END_FAILED") % connect_error
	match end_reason:
		NetSession.EndReason.NORMAL:
			return tr("NET_END_NORMAL")
		NetSession.EndReason.QUIT:
			return tr("NET_END_QUIT") if ended_by_peer else ""
		NetSession.EndReason.LOST:
			return tr("NET_END_LOST")
		NetSession.EndReason.DESYNC:
			return tr("NET_END_DESYNC") % ProjectSettings.globalize_path(log_path)
		NetSession.EndReason.INCOMPATIBLE:
			return tr("NET_END_INCOMPATIBLE_PEER") if ended_by_peer else tr("NET_END_INCOMPATIBLE") % end_detail
		NetSession.EndReason.PROTOCOL:
			return tr("NET_END_PROTOCOL")
		NetSession.EndReason.FAILED:
			return tr("NET_END_FAILED") % end_detail
	return ""


## The local network's IPv4 addresses for the host's status line.
func lan_addresses() -> PackedStringArray:
	var out := PackedStringArray()
	for a: String in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
			out.append(a)
	return out


## Parses `host[:port]` (a bare IPv6 address has no port); the port is `default_port` when absent.
static func parse_address(text: String, default_port: int) -> Array:
	var t := text.strip_edges()
	var p := default_port
	if t.count(":") == 1:
		var tail := t.get_slice(":", 1)
		if not tail.is_valid_int():
			return [t, -1]
		p = tail.to_int()
		t = t.get_slice(":", 0)
	return [t, p if p > 0 and p < 65536 else -1]


func _physics_process(_delta: float) -> void:
	_poll_digest()
	upnp.poll()
	if upnp.state != _upnp_state:
		_upnp_state = upnp.state
		changed.emit()
	var now := Time.get_ticks_msec()
	if _closing != null:
		_closing.poll(now)
		if now >= _closing_until:
			_closing = null
	if _rehost_pending and _closing == null:
		_rehost_pending = false
		_open_host(false)
	if session == null:
		return
	var before := session.state
	session.poll(now)
	if session.state == NetSession.State.STARTING and not _in_game:
		_enter_game()
	elif session.state == NetSession.State.ENDED:
		_finish()
	if session == null or session.state != before:
		changed.emit()


## Runs `then` once this side's HELLO is known (its data digest computed in a Thread, the self-test
## run in another).
func _with_hello(then: Callable) -> void:
	if _hello != null:
		_hello.prediction = prediction()
		then.call()
		return
	_queued = then
	changed.emit()
	if _digest_thread == null:
		_digest_thread = Thread.new()
		_digest_thread.start(_digests)
	if _bench_thread == null and bench == null:
		_bench_thread = Thread.new()
		_bench_thread.start(NetBench.measure.bind(0, NetBench.SELF_TEST_MS))


func _poll_digest() -> void:
	if _bench_thread != null and not _bench_thread.is_alive():
		bench = _bench_thread.wait_to_finish()
		_bench_thread = null
		Log.info(bench.summary())
	if _digest_thread == null or _digest_thread.is_alive() or _bench_thread != null:
		return
	var digests: Dictionary = _digest_thread.wait_to_finish()
	_digest_thread = null
	var code := digests["code"] as PackedByteArray
	if code.is_empty():
		# An export without the netplay digest plugin: its code is unknown, so no peer can be trusted.
		_queued = Callable()
		_fail("this build does not know its own code (exported without addons/netplay_digest)")
		return
	_hello = NetProtocol.Hello.new()
	_hello.code_digest = code
	_hello.source = Assets.source()
	_hello.prediction = prediction()
	_hello.sim_digest = digests["base"] as PackedByteArray
	for key: String in ["ja", "en"]:
		var d := digests[key] as PackedByteArray
		if not d.is_empty():
			_hello.set(key + "_digest", d)
	var then := _queued
	_queued = Callable()
	if then.is_valid():
		then.call()


## The Thread's work: "code", SimCodeDigest's, and SimDataDigest's digests of the converted data
## (not computed without the code's: such a build plays nothing).
static func _digests() -> Dictionary:
	var code := SimCodeDigest.of()
	if code.is_empty():
		return {"code": code}
	Log.info("netplay: the code digest is %s" % code.hex_encode())
	var digests := SimDataDigest.compute(AssetCatalog.ROOT)
	digests["code"] = code
	return digests


## HELLO's prediction: the self-test's, or less when the latest session's costs afford less (and
## at most `--net-prediction`'s).
func prediction() -> int:
	var c := costs()
	var p := c.prediction(bench)
	if bench != null and p < bench.prediction():
		Log.info("netplay: sessions here cost %s: the prediction is %d (the self-test's %d)" % [c.describe(), p,
			bench.prediction()])
	if prediction_limit >= 0 and p > prediction_limit:
		p = prediction_limit
		Log.info("netplay: the prediction is %d (--net-prediction)" % p)
	return p


## The latest session's costs (from `costs_path` the first time).
func costs() -> NetCosts:
	if _costs == null:
		_costs = NetCosts.read(costs_path) if costs_path else NetCosts.new()
	return _costs


## A finished session's costs (NetRollback.costs) for the next HELLO, written to `costs_path`.
func keep_costs(measured: NetCosts) -> void:
	var c := costs()
	if not c.take(measured):
		return
	Log.info("netplay: this session's fights cost %s here" % c.describe())
	if costs_path and not c.write(costs_path):
		Log.warning("netplay: the session costs count for this run only")


## `transport` behind `--net-lag`'s delay and losses, when asked for.
func _lagged(transport: NetTransport) -> NetTransport:
	if lag_ms == 0 and lag_loss == 0.0:
		return transport
	Log.info("netplay: sending %d ms late, losing %.0f%% of the input packets (--net-lag)" % [lag_ms, lag_loss * 100.0])
	return LagTransport.new(transport, lag_ms, lag_loss)


## Listens on `port`; `map`: forwards it by UPnP too (a host listening again keeps its mapping).
func _open_host(map := true) -> void:
	if not _valid_port():
		return
	var transport := EnetTransport.new()
	if transport.host(port) != OK:
		_fail(transport.error_text)
		return
	var config: NetProtocol.Start = host_config.call() if host_config.is_valid() else NetProtocol.Start.new()
	_begin(NetSession.new(_lagged(transport), true, _hello, config))
	if use_upnp and map:
		upnp.open(port)
	Log.info("netplay: hosting on UDP port %d" % port)


func _open_join() -> void:
	if not _valid_port():
		return
	var transport := EnetTransport.new()
	if transport.join(address, port) != OK:
		_fail(transport.error_text)
		return
	_begin(NetSession.new(_lagged(transport), false, _hello))
	Log.info("netplay: joining %s:%d" % [address, port])


func _valid_port() -> bool:
	if port > 0 and port < 65536:
		return true
	_fail("invalid port")
	return false


func _begin(s: NetSession) -> void:
	session = s
	session.forced_delay = forced_delay
	session.begin(Time.get_ticks_msec())
	changed.emit()


func _fail(text: String) -> void:
	connect_error = text
	upnp.close()
	changed.emit()


## START is here: the game scene is loaded again and builds the session's flow (app/game.gd reads
## `session.start_message` and calls `session.ready`). Every local device drives this side's player.
func _enter_game() -> void:
	_in_game = true
	Settings.save()
	Pads.solo_player = session.local_player
	get_tree().change_scene_to_file.call_deferred(GAME_SCENE)


## Whether a host goes on waiting after session `s` ended: a player had connected, the session ended
## before START, and not by this side's own quit (a cancel, the application's end) nor its own
## failure (it would fail again with the next player).
static func rehosts(s: NetSession) -> bool:
	if not s.is_host or not s.connected or s.start_message != null:
		return false
	if s.ended_by_peer:
		return true
	return s.end_reason != NetSession.EndReason.QUIT and s.end_reason != NetSession.EndReason.FAILED


## The session ended: its log, the reason for the message, the offline game again (a host whose
## player left before START waits for the next one: `rehosts`).
func _finish() -> void:
	var s := session
	session = null
	end_reason = s.end_reason
	end_detail = s.end_detail
	ended_by_peer = s.ended_by_peer
	if s.start_message != null:
		s.save_log(log_path)
	_closing = s
	_closing_until = Time.get_ticks_msec() + CLOSING_MS
	_rehost_pending = rehosts(s)
	if _rehost_pending:
		Log.info("netplay: the other player left before the start; hosting again on UDP port %d" % port)
	else:
		upnp.close()
	Pads.solo_player = -1
	if _in_game:
		_in_game = false
		_returning = true
		# A game scene that never took the session (no READY) is still on its way from START: it
		# finds no session and returns by itself; loading another would throw that return away.
		if s.ready_sent:
			get_tree().change_scene_to_file.call_deferred(GAME_SCENE)
	changed.emit()
