class_name NetSession
extends RefCounted
## One netplay session (remake-plan.md): delay-based lockstep, or rollback, over a NetTransport,
## where the two sides exchange nothing but their 16-bit pad words per frame (the core simulation
## is deterministic). No Node and no clock of its own: the owner calls `poll(now_ms)` every tick
## with its time, so the tests drive it deterministically.
##
## IDLE → CONNECTING (`begin`) → HANDSHAKE (transport connected: HELLO both ways, pings) →
## STARTING (the host chose the delay and sent START; the owner builds the flow from
## `start_message` and calls `ready` with its StateDigest) → RUNNING (both READY digests equal;
## `advance` gives each frame's pads) → ENDED (`end_reason`, `end_detail`).
##
## Input: the word sampled on the tick that first asks for frame `frame` belongs to frame
## `frame + delay`, recorded once; while the other side's word for `frame` is missing, `advance`
## stalls and samples nothing, so the delay stays exactly `delay` frames. Frames 0..delay-1 are
## zeros on both sides. Every `advance` (stalled or not) sends all local frames the other side has
## not acknowledged.
##
## Rollback (START's `rollback`, when the two sides' HELLO predictions lower the delay): the owner
## keeps a confirmed flow, stepped by `pads` up to `confirmed()`, and a live flow that runs up to
## `window` frames further with `live_pads`, where the other side's missing words are predicted
## (its last real word, without Escape). A real word that differs from the prediction the live flow
## used is a misprediction (`take_mismatch`): the owner copies the confirmed flow into the live one
## and steps it again. `frame` is the live flow's next frame; the log, the checkpoints and the end
## come from the confirmed flow (`set_stepped`), as in lockstep.
##
## The two sides may predict unevenly, one of them not at all (its window is 0: it steps the
## confirmed frames alone, as in lockstep). The delay is lowered by the mean of the two windows
## (`delay_reduction`), and the side that predicts more runs ahead of the other by half their
## difference (`lead`, kept by the pace): it waits for the other side's words longer, its live flow
## covering the wait, while the other gets the words it needs sooner.

enum State { IDLE, CONNECTING, HANDSHAKE, STARTING, RUNNING, ENDED }
## Why a session ended; also the reason a BYE carries.
enum EndReason { NONE, NORMAL, QUIT, LOST, DESYNC, INCOMPATIBLE, PROTOCOL, FAILED }

const FRAME_MS := 1000.0 / 60.0
const PING_SAMPLES := 5                    ## round trips measured before the host picks the delay
const PING_INTERVAL_MS := 15               ## pings while there is no input stream yet
## The jitter the measured delay covers at least: a frame, so each side keeps two frames or more
## over half the round trip. The handshake's spread mostly measures the 60 Hz ticks (a ping is seen
## at the other side's next tick, its echo at this side's), not Wi-Fi's bursts, which come seldom
## and are missed by its pings but met in the session (remake-plan.md#netplay).
const JITTER_FLOOR_MS := FRAME_MS
const KEEPALIVE_MS := 50                   ## an INPUT from `poll` when `advance` has sent none
const WAIT_MESSAGE_MS := 500               ## a stall this long shows "Waiting for opponent…"
## No valid packet this long ends a running session: a phone roaming between a Wi-Fi mesh's access
## points was cut off both ways for more than 5 s, the limit before (remake-plan.md#netplay).
const LOST_MS := 15000
## No valid packet this long ends a session before it runs (the handshake, the start): a side gone
## then holds the other no longer than before, and a host waits for the next player sooner.
const SETUP_LOST_MS := 5000
## The times of the latest packets received and inputs sent kept for `traffic_summary` (34 s of 60
## a second, more than LOST_MS).
const TRAFFIC_SLOTS := 2048
const CONNECT_TIMEOUT_MS := 10000          ## a join attempt (the host waits for a peer forever)
const MALFORMED_LIMIT := 30                ## more malformed packets in a row end the session
const CHECKPOINT_INTERVAL := 60            ## frames between the owner's `checkpoint` calls
const SYNC_WINDOW := 60                    ## frames over which the frame advantage is averaged
const INPUT_WINDOW := 256                  ## remote frames accepted beyond the last contiguous one
const CHECKPOINT_KEEP := 1024              ## frames of checkpoints kept for comparison
const MAX_RTT_MS := 60000                  ## longer round trips are bogus samples
## In rollback the delay is the measured one less the mean of the frames the two sides predict,
## each counted up to this many: deeper corrections cost more than a frame of delay.
const ROLLBACK_COVER := 4

var state := State.IDLE
var end_reason := EndReason.NONE
var end_detail := ""
var ended_by_peer := false                 ## the other side's BYE ended the session
var is_host := false
var local_player := 0                      ## 0 for the host (player 1), 1 for the client
## The delay the host uses instead of measuring (1..MAX_DELAY); 0 = choose from the round trip.
var forced_delay := 0
var delay := 0                             ## frames, from STARTING on
var rtt_ms := 0                            ## averaged round trip, rounded
var jitter_ms := 0                         ## half the spread of the handshake's round trips
var start_rtt_ms := 0                      ## the handshake's round trip (`rtt_ms` follows the session's)
## The round trips measured while RUNNING, in 1 ms buckets up to a second (`link_summary`).
var running_rtts := TimeHistogram.new(1000, 1000)
var hello: NetProtocol.Hello               ## this side's
var peer_hello: NetProtocol.Hello          ## the other side's, once received and compatible
## The host's wishes (seed, english preference, rules, progress); unused on the client.
var config: NetProtocol.Start
## The agreed configuration (delay and language decided), from STARTING on; null before.
var start_message: NetProtocol.Start
var frame := 0                             ## the next frame `advance` delivers (rollback: the live flow steps)
var rollback := false                      ## from STARTING on: START's choice
## From STARTING on: the frames past `confirmed()` the live flow may step (this side's HELLO
## prediction in rollback, else 0); `set_window` lowers it.
var window := 0
## From STARTING on, in rollback: this side's share of the frames the measured delay was lowered by,
## with its lead (`cover_of`); a window below it waits for the other side's words often.
var cover := 0
## From STARTING on, in rollback: the frames this side runs ahead of the other (behind when
## negative), `lead_of` the two predictions; 0 in lockstep.
var lead := 0.0
var stalls := 0                            ## stalls in the session (each a run of ticks without a frame)
var stalled_ticks := 0                     ## ticks spent in them
var skipped_ticks := 0                     ## ticks the pace left out
var dropped_packets := 0                   ## packets dropped as undecodable or unexpected
var ready_sent := false                    ## `ready` was called: the owner built the session's flow
var connected := false                     ## a peer connected and this side's HELLO went out

var _transport: NetTransport
var _now := 0
var _began_ms := 0
var _last_receive_ms := 0
var _last_input_ms := -1
var _malformed_run := 0
var _first_drop := ""                      ## why the first dropped packet was dropped
var _last_packet_ms := -1                  ## when the latest packet came, valid or not
var _received_at := TimeRing.new(TRAFFIC_SLOTS)   ## the packets received, valid or not
var _sent_at := TimeRing.new(TRAFFIC_SLOTS)       ## the inputs sent
var _rtt_samples := PackedInt32Array()
var _rtt := 0.0                            ## averaged round trip
var _last_echo := 0
var _peer_ping := 0                        ## the other side's last ping and when it arrived
var _peer_ping_at := 0
var _ready_digest := 0
var _ready_at := 0
var _peer_ready := false
var _peer_ready_digest := 0
var _local_words := PackedInt32Array()     ## per frame from 0
var _remote_words := PackedInt32Array()
var _remote_known := PackedByteArray()
var _remote_contiguous := 0                ## remote frames held from 0 without a gap
var _peer_ack := -1                        ## the last local frame the other side holds without a gap
var _peer_next := -1                       ## the other side's latest `frame`
var _stall_since := -1
var _local_checkpoints: Dictionary[int, int] = {}
var _peer_checkpoints: Dictionary[int, int] = {}
var _latest_checkpoint := -1
var _latest_digest := 0
var _log_checkpoints := PackedInt64Array()
var _advantage_sum := 0.0
var _advantage_count := 0
var _window_limit := 0
var _stepped := 0                          ## the frames the confirmed flow stepped: the log's length
## Frame → the other side's word the live flow stepped it with, a prediction, until the real word
## arrives.
var _predicted: Dictionary[int, int] = {}
var _mismatch := -1                        ## the earliest mispredicted frame since `take_mismatch`


## `host_config` is the host's START template (its delay and language are decided here); the
## client passes null. `hello` describes this side's data.
func _init(transport: NetTransport, host: bool, this_hello: NetProtocol.Hello,
		host_config: NetProtocol.Start = null) -> void:
	_transport = transport
	is_host = host
	local_player = 0 if host else 1
	hello = this_hello
	config = host_config if host_config != null or not host else NetProtocol.Start.new()


## The delay for a measured round trip: the frames a packet takes one way at worst (half the round
## trip and its jitter, at least JITTER_FLOOR_MS), plus one.
static func auto_delay(rtt: int, jitter: int) -> int:
	return clampi(ceili((rtt * 0.5 + maxf(jitter, JITTER_FLOOR_MS)) / FRAME_MS) + 1, 1, NetProtocol.MAX_DELAY)


## The frames rollback lowers the measured delay by when the two sides predict `a` and `b` frames:
## their mean, each counted up to ROLLBACK_COVER, rounded down. A word sent `delay` frames ahead
## reaches the other side half a round trip later; the side that waits for it longer covers the
## rest with its window, so the two windows share the round trip that the delay no longer covers.
static func delay_reduction(a: int, b: int) -> int:
	return floori((mini(a, ROLLBACK_COVER) + mini(b, ROLLBACK_COVER)) / 2.0)


## The frames a side predicting `mine` runs ahead of one predicting `theirs` (behind when negative):
## half the difference, each counted up to ROLLBACK_COVER. Ahead by as much, it gets the other
## side's words that much later in its own frames, the other its words that much sooner.
static func lead_of(mine: int, theirs: int) -> float:
	return (mini(mine, ROLLBACK_COVER) - mini(theirs, ROLLBACK_COVER)) / 2.0


## The frames past `confirmed()` a side predicting `mine` against `theirs` steps when the words come
## on time: its share of `delay_reduction` with its lead; never above its own window (at most
## ROLLBACK_COVER), 0 for a side that does not predict.
static func cover_of(mine: int, theirs: int) -> int:
	return maxi(ceili(delay_reduction(mine, theirs) + lead_of(mine, theirs)), 0)


func begin(now_ms: int) -> void:
	if state != State.IDLE:
		return
	_now = now_ms
	_began_ms = now_ms
	state = State.CONNECTING


## Receives and handles the packets of this tick, sends pings and keepalives and runs the
## timeouts. Call once per tick, before `advance`.
func poll(now_ms: int) -> void:
	_now = now_ms
	if state == State.IDLE:
		return
	var packets := _transport.poll()
	if state == State.ENDED:
		return                              # a closing transport still gets serviced
	if state == State.CONNECTING:
		match _transport.state:
			NetTransport.State.CONNECTED:
				_enter_handshake()
				if state == State.ENDED:
					return
			NetTransport.State.FAILED, NetTransport.State.CLOSED:
				_finish(EndReason.FAILED, _transport.error_text if _transport.error_text else "connection failed")
				return
			_:
				if not is_host and _now - _began_ms > CONNECT_TIMEOUT_MS:
					end(EndReason.FAILED, "no answer from the host")
				return
	for bytes: PackedByteArray in packets:
		_last_packet_ms = _now
		_received_at.add(_now)
		_receive(bytes)
		if state == State.ENDED:
			return
	if _transport.state != NetTransport.State.CONNECTED:
		_finish(EndReason.LOST, _transport.error_text if _transport.error_text else "connection closed")
		return
	var lost_ms := LOST_MS if state == State.RUNNING else SETUP_LOST_MS
	if _now - _last_receive_ms > lost_ms:
		end(EndReason.LOST, "no packets for %d s" % (lost_ms / 1000))
		return
	match state:
		State.HANDSHAKE:
			if is_host and peer_hello != null and _rtt_samples.size() >= PING_SAMPLES:
				_send_start()
			else:
				_send_input_after(PING_INTERVAL_MS)
		State.STARTING:
			_send_input_after(PING_INTERVAL_MS)
		State.RUNNING:
			_send_input_after(KEEPALIVE_MS)


## Called in STARTING once the flow is built from `start_message`: sends READY with its digest.
## RUNNING once the other side's READY is here with the same digest, DESYNC if it differs.
func ready(start_digest: int) -> void:
	if state != State.STARTING or ready_sent:
		return
	ready_sent = true
	_ready_digest = start_digest
	_ready_at = _now
	var m := NetProtocol.Ready.new()
	m.digest = start_digest
	_transport.send_reliable(NetProtocol.encode(m))
	_check_ready()


## The pads of frame `frame` as [player 1 pad, player 2 pad, Escape mask (bit 0 player 1, bit 1
## player 2)], then `frame` moves on; empty while the other side's word is missing (a stall) or
## outside RUNNING. `local_word` is this tick's pad word (bit 16 Escape); it becomes frame
## `frame + delay` the first time that frame is asked for, and is ignored while stalled. Lockstep
## (whatever the window) made of the steps below: `add_local`, `exchange`, `pads`, `set_frame` and
## `set_stepped`.
func advance(local_word: int) -> PackedInt32Array:
	if state != State.RUNNING:
		return PackedInt32Array()
	add_local(local_word)
	exchange()
	if frame >= confirmed():
		stall()
		return PackedInt32Array()
	var result := pads(frame)
	set_frame(frame + 1)
	set_stepped(frame)
	return result


## Whether this tick's word is still to be recorded: the tick that first asks for frame `frame`
## records frame `frame + delay`, and no other tick does.
func records_local() -> bool:
	return state == State.RUNNING and _local_words.size() == frame + delay


## Records `local_word` (bit 16 Escape) as frame `frame + delay` when `records_local`; else nothing.
func add_local(local_word: int) -> void:
	if records_local():
		_local_words.append(local_word & NetProtocol.WORD_MASK)


## Sends this tick's INPUT (every local frame the other side has not acknowledged, and `frame`) and
## samples the frame advantage. Once per running tick, after `add_local`.
func exchange() -> void:
	if state != State.RUNNING:
		return
	_send_input()
	_sample_advantage()


## The frames with both sides' words: 0 up to this.
func confirmed() -> int:
	return _remote_contiguous


## Whether frame `f` can be stepped now: both words are here, or (rollback) it is at most `window`
## frames past them.
func can_step(f: int) -> bool:
	return f < confirmed() + window and f < _local_words.size()


## The pads of frame `f` (< `confirmed()`), as `advance` gives them.
func pads(f: int) -> PackedInt32Array:
	var words := _pair(f)
	return pads_of(words[0], words[1])


## The pads the live flow steps frame `f` with (`can_step(f)`): the real words, or a prediction for
## the other side's missing one (its last real word before `f`, without Escape), kept until the
## real word arrives; a different one is a misprediction (`take_mismatch`). Stepping a frame again
## asks again: the prediction follows the words that have arrived since.
func live_pads(f: int) -> PackedInt32Array:
	var theirs := 0
	if f < _remote_known.size() and _remote_known[f]:
		theirs = _remote_words[f]
		_predicted.erase(f)
	else:
		theirs = _predict(f)
		_predicted[f] = theirs
	var mine := _local_words[f]
	return pads_of(mine, theirs) if local_player == 0 else pads_of(theirs, mine)


## The earliest frame the live flow stepped with a mispredicted word since the last call; -1 if none.
func take_mismatch() -> int:
	var m := _mismatch
	_mismatch = -1
	return m


## This tick could not step for want of the other side's words: the stall's clock starts.
func stall() -> void:
	stalled_ticks += 1
	if _stall_since < 0:
		_stall_since = _now
		stalls += 1


## The next frame to step is `f` (a later one: the stall ends).
func set_frame(f: int) -> void:
	assert(f > frame, "netplay: the live flow's frame only moves on")
	_stall_since = -1
	frame = f


## The confirmed flow has stepped `f` frames (all < `confirmed()`): the session log holds as many.
func set_stepped(f: int) -> void:
	_stepped = f


## Lowers the live flow's window (its steps grew dearer); never above this side's HELLO prediction.
func set_window(p: int) -> void:
	window = clampi(p, 0, _window_limit)


## This side's StateDigest after frame `frame_number` (every CHECKPOINT_INTERVAL frames). A
## different digest of the other side for the same frame ends the session with DESYNC.
func checkpoint(frame_number: int, digest: int) -> void:
	if state != State.RUNNING:
		return
	_local_checkpoints[frame_number] = digest
	_latest_checkpoint = frame_number
	_latest_digest = digest
	_log_checkpoints.append(frame_number)
	_log_checkpoints.append(digest)
	for f: int in _local_checkpoints.keys():
		if f < frame_number - CHECKPOINT_KEEP:
			_local_checkpoints.erase(f)
	for f: int in _peer_checkpoints.keys():
		if f < frame_number:
			_peer_checkpoints.erase(f)
	if _peer_checkpoints.has(frame_number):
		_compare_checkpoint(frame_number, _peer_checkpoints[frame_number])


## Whether to leave this tick out (no `advance`): true at most once per SYNC_WINDOW frames, when
## this side ran ahead of the other by more than a frame beyond its `lead` on average, so the two
## clocks keep their distance instead of one side stalling again and again. With the other side's
## rule the frame advantage stays within a frame of the lead.
func should_skip_tick() -> bool:
	if state != State.RUNNING or _advantage_count < SYNC_WINDOW:
		return false
	var average := _advantage_sum / _advantage_count
	_advantage_sum = 0.0
	_advantage_count = 0
	if average <= 1.0 + lead:
		return false
	skipped_ticks += 1
	return true


## The margin each side keeps, in milliseconds, over half the handshake's round trip: the delay
## with what rollback lowered it by (`delay_reduction`: each side waits for the other's words as
## lockstep would at that delay, its window covering the rest).
func margin_ms() -> float:
	var reduction := delay_reduction(hello.prediction, peer_hello.prediction) if rollback else 0
	return (delay + reduction) * FRAME_MS - start_rtt_ms * 0.5


## The connection's statistics for the log at the session's end: the handshake's round trip, the
## session's (median, 95th and 99th percentiles, longest), and the margin: a round trip longer than
## the handshake's by more than the margin, all of it one way's, stalls the side it reaches.
func link_summary() -> String:
	var h := running_rtts
	return "netplay: link: round trip %d ms ± %d at the start, in session p50 %d ms p95 %d ms p99 %d ms max %d ms (%d samples); delay %d, a margin of %d ms" % [
		start_rtt_ms, jitter_ms, roundi(h.fraction_ms(0.5)), roundi(h.fraction_ms(0.95)), roundi(h.fraction_ms(0.99)),
		roundi(h.fraction_ms(1.0)), h.count, delay, roundi(margin_ms())]


## The packets received from the other side (valid or not) in the last `ms` milliseconds.
func received_within(ms: int) -> int:
	return _received_at.count_after(_now - ms)


## The inputs this side sent in the last `ms` milliseconds.
func sent_within(ms: int) -> int:
	return _sent_at.count_after(_now - ms)


## The packets both ways for the log at the session's end. Over the last LOST_MS a side that heard
## nothing while it kept sending, against one that kept hearing it, tells a one-way outage below
## the game from a game that went quiet; the socket's datagrams tell the network (nothing reached
## the socket) from the transport (it dropped what came, or never sent what it was given).
func traffic_summary() -> String:
	var last := "%d ms ago" % (_now - _last_packet_ms) if _last_packet_ms >= 0 else "never"
	var text := "netplay: packets: the last from the other side %s; in the last %d s %d received and %d inputs sent" % [
		last, LOST_MS / 1000, received_within(LOST_MS), sent_within(LOST_MS)]
	var datagrams := _transport.datagrams_within(LOST_MS)
	if datagrams.x >= 0:
		text += ", the socket %d datagrams sent and %d received" % [datagrams.x, datagrams.y]
	var held := _transport.held_packets()
	if held > 0:
		text += ", %d held back for --net-lag" % held
	return text + "; %d dropped%s, %d the transport could not send" % [dropped_packets,
		" (the first: %s)" % _first_drop if _first_drop else "", _transport.send_errors]


## How long the session has been waiting for the other side: the current stall, or the wait for
## its READY; 0 when not waiting.
func stalled_ms() -> int:
	if state == State.RUNNING and _stall_since >= 0:
		return _now - _stall_since
	if state == State.STARTING and ready_sent:
		return _now - _ready_at
	return 0


## Whether to show "Waiting for opponent…".
func waiting() -> bool:
	return stalled_ms() >= WAIT_MESSAGE_MS


## Ends the session (BYE to the other side when connected). Nothing happens once ENDED.
func end(reason: EndReason, detail := "") -> void:
	if state == State.ENDED:
		return
	if state != State.IDLE and _transport.state == NetTransport.State.CONNECTED:
		var m := NetProtocol.Bye.new()
		m.reason = reason
		_transport.send_reliable(NetProtocol.encode(m))
	_finish(reason, detail)


## The session so far: configuration, both players' words per simulated frame, checkpoints.
func session_log() -> NetLog:
	var result := NetLog.new()
	result.source = hello.source
	result.sim_digest = hello.sim_digest
	result.code_digest = hello.code_digest
	if start_message != null:
		result.seed = start_message.seed
		result.rules = start_message.rules
		result.english = start_message.english
		result.progress = start_message.progress
	result.local_player = local_player
	result.delay = delay
	result.rollback = rollback
	var frames := mini(_stepped, _remote_contiguous)
	result.pads.resize(frames * 2)
	for f in frames:
		var words := _pair(f)
		result.pads[f * 2] = words[0]
		result.pads[f * 2 + 1] = words[1]
	result.checkpoints = _log_checkpoints
	result.end_reason = end_reason
	result.end_detail = end_detail
	return result


func save_log(path: String) -> Error:
	var err := session_log().save(path)
	if err != OK:
		Log.warning("netplay: cannot write the session log %s (%s)" % [path, error_string(err)])
	return err


func _finish(reason: EndReason, detail: String) -> void:
	end_reason = reason
	end_detail = detail
	state = State.ENDED
	var traffic := traffic_summary() if connected else ""   # before closing sends what is held
	_transport.close()
	Log.info("netplay: session ended: %s%s" % [EndReason.keys()[reason], " (%s)" % detail if detail else ""])
	if traffic:
		Log.info(traffic)


func _enter_handshake() -> void:
	_last_receive_ms = _now
	state = State.HANDSHAKE
	var bytes := NetProtocol.encode(hello)
	if bytes.is_empty():
		# The other side would drop an empty HELLO and wait for one forever.
		end(EndReason.FAILED, "this game's data cannot be described to the other side")
		return
	_transport.send_reliable(bytes)
	connected = true
	_send_input()


## Both sides' input buffers with the agreed delay: frames 0..delay-1 are zeros already held.
func _enter_starting() -> void:
	frame = 0
	_stepped = 0
	rollback = start_message.rollback
	_window_limit = mini(hello.prediction, NetProtocol.MAX_PREDICTION) if rollback else 0
	window = _window_limit
	cover = cover_of(hello.prediction, peer_hello.prediction) if rollback else 0
	lead = lead_of(hello.prediction, peer_hello.prediction) if rollback else 0.0
	_predicted.clear()
	_mismatch = -1
	_local_words.resize(delay)
	_local_words.fill(0)
	_remote_words.resize(delay)
	_remote_words.fill(0)
	_remote_known.resize(delay)
	_remote_known.fill(1)
	_remote_contiguous = delay
	_peer_ack = delay - 1
	state = State.STARTING


func _send_start() -> void:
	var m := NetProtocol.Start.new()
	m.seed = config.seed
	m.rules = config.rules
	m.progress = config.progress
	m.english = config.english if _common_language(config.english) else not config.english
	_measure_rtt()
	var reduction := delay_reduction(hello.prediction, peer_hello.prediction)
	m.rollback = config.rollback and reduction > 0
	var measured := auto_delay(rtt_ms, jitter_ms)
	if m.rollback:
		measured = maxi(measured - reduction, 1)
	m.delay = clampi(forced_delay, 1, NetProtocol.MAX_DELAY) if forced_delay > 0 else measured
	var bytes := NetProtocol.encode(m)
	if bytes.is_empty():
		end(EndReason.FAILED, "the session configuration does not fit the protocol")
		return
	start_message = m
	delay = m.delay
	_transport.send_reliable(bytes)
	Log.info("netplay: start, round trip %d ms ± %d, delay %d, %s" % [rtt_ms, jitter_ms, delay,
		"rollback (prediction %d and %d, the host %+.1f frames ahead)" % [hello.prediction, peer_hello.prediction,
		lead_of(hello.prediction, peer_hello.prediction)] if m.rollback else "lockstep"])
	_enter_starting()


func _check_ready() -> void:
	if not (ready_sent and _peer_ready):
		return
	if _ready_digest != _peer_ready_digest:
		end(EndReason.DESYNC, "the start states differ")
	else:
		state = State.RUNNING


func _receive(bytes: PackedByteArray) -> void:
	var m := NetProtocol.decode(bytes)
	if m == null:
		var version := NetProtocol.peek_version(bytes)
		if version >= 0 and version != NetProtocol.VERSION and peer_hello == null:
			end(EndReason.INCOMPATIBLE, "protocol version %d, this side has %d" % [version, NetProtocol.VERSION])
			return
		_malformed("undecodable packet")
		return
	var valid := false
	match m.type:
		NetProtocol.HELLO:
			valid = _on_hello(m as NetProtocol.Hello)
		NetProtocol.START:
			valid = _on_start(m as NetProtocol.Start)
		NetProtocol.READY:
			valid = _on_ready(m as NetProtocol.Ready)
		NetProtocol.INPUT:
			valid = _on_input(m as NetProtocol.InputFrames)
		NetProtocol.BYE:
			_on_bye(m as NetProtocol.Bye)
			return
	if state == State.ENDED:
		return
	if not valid:
		_malformed("unexpected message %d in state %s" % [m.type, State.keys()[state]])
		return
	_malformed_run = 0
	_last_receive_ms = _now


func _malformed(what: String) -> void:
	_malformed_run += 1
	dropped_packets += 1
	if _first_drop.is_empty():
		_first_drop = what
	Log.debug("netplay: dropped a packet: " + what)
	if _malformed_run > MALFORMED_LIMIT:
		end(EndReason.PROTOCOL, "malformed packets")


func _on_hello(m: NetProtocol.Hello) -> bool:
	if state != State.HANDSHAKE or peer_hello != null:
		return false
	var refusal := ""
	if m.source != hello.source:
		refusal = "the other side's game is converted from '%s', this side's from '%s'" % [m.source, hello.source]
	elif m.code_digest != hello.code_digest:
		refusal = "the other side runs another build of the game"
	elif m.sim_digest != hello.sim_digest:
		refusal = "the game data differ"
	else:
		peer_hello = m
		if not (_common_language(true) or _common_language(false)):
			refusal = "no move list language in common"
	if refusal:
		end(EndReason.INCOMPATIBLE, refusal)
	return true


func _on_start(m: NetProtocol.Start) -> bool:
	if is_host or state != State.HANDSHAKE or peer_hello == null:
		return false
	if not _common_language(m.english):
		end(EndReason.INCOMPATIBLE, "the host chose a move list language this side lacks")
		return true
	start_message = m
	delay = m.delay
	_measure_rtt()
	_enter_starting()
	return true


func _on_ready(m: NetProtocol.Ready) -> bool:
	if state != State.STARTING or _peer_ready:
		return false
	_peer_ready = true
	_peer_ready_digest = m.digest
	_check_ready()
	return true


func _on_input(m: NetProtocol.InputFrames) -> bool:
	if state != State.HANDSHAKE and state != State.STARTING and state != State.RUNNING:
		return false
	if state == State.HANDSHAKE:
		if not m.words.is_empty():
			return false
		_on_ping(m)
		return true
	# Frames beyond the window, acknowledgements or a pace beyond what was sent (and what the other
	# side may predict): not a peer of ours.
	var end_frame := m.first + m.words.size()
	if end_frame > _remote_contiguous + INPUT_WINDOW or m.ack >= _local_words.size() \
			or m.next_frame > _local_words.size() + _peer_window():
		return false
	for i in m.words.size():
		var f := m.first + i
		if f < _remote_contiguous:
			continue
		if f >= _remote_known.size():
			_remote_words.resize(f + 1)
			_remote_known.resize(f + 1)
		if _remote_known[f]:
			if _remote_words[f] != m.words[i]:
				return false                # a frame's word never changes
			continue
		_remote_words[f] = m.words[i]
		_remote_known[f] = 1
		if _predicted.has(f):
			if _predicted[f] != m.words[i]:
				_mismatch = f if _mismatch < 0 else mini(_mismatch, f)
			_predicted.erase(f)
	while _remote_contiguous < _remote_known.size() and _remote_known[_remote_contiguous]:
		_remote_contiguous += 1
	_peer_ack = maxi(_peer_ack, m.ack)
	_peer_next = maxi(_peer_next, m.next_frame)
	_on_ping(m)
	if m.checkpoint_frame >= 0:
		_peer_checkpoint(m.checkpoint_frame, m.checkpoint_digest)
	return true


## A round trip from the echo of one of this side's pings (the other side adds how long it held
## it), and the other side's ping to echo.
func _on_ping(m: NetProtocol.InputFrames) -> void:
	# Only a later ping: a duplicated or held-back packet's older one would make the echo old and
	# the other side's round trip long by the time it was held back.
	if m.ping_ms != 0 and (_peer_ping == 0 or _newer(m.ping_ms, _peer_ping)):
		_peer_ping = m.ping_ms
		_peer_ping_at = _now
	if m.echo_ms == 0 or not _newer(m.echo_ms, _last_echo):
		return
	_last_echo = m.echo_ms
	var rtt := (_ping_clock() - m.echo_ms) & NetProtocol.U32_MASK
	if rtt > MAX_RTT_MS:
		return
	if state == State.RUNNING:
		_rtt += (rtt - _rtt) / 8.0
		rtt_ms = roundi(_rtt)
		running_rtts.add(rtt * 1000)
	elif _rtt_samples.size() < PING_SAMPLES * 4:
		_rtt_samples.append(rtt)


func _on_bye(m: NetProtocol.Bye) -> void:
	var reason := EndReason.PROTOCOL
	if m.reason > EndReason.NONE and m.reason <= EndReason.FAILED:
		reason = m.reason as EndReason
	ended_by_peer = true
	_finish(reason, "ended by the other side")


func _peer_checkpoint(f: int, digest: int) -> void:
	if _local_checkpoints.has(f):
		_compare_checkpoint(f, digest)
	elif f > _latest_checkpoint and not _peer_checkpoints.has(f):
		_peer_checkpoints[f] = digest


func _compare_checkpoint(f: int, digest: int) -> void:
	if _local_checkpoints[f] != digest:
		end(EndReason.DESYNC, "frame %d" % f)


## The round trip and jitter of the handshake's samples.
func _measure_rtt() -> void:
	if _rtt_samples.is_empty():
		return
	var total := 0
	var low := _rtt_samples[0]
	var high := low
	for rtt: int in _rtt_samples:
		total += rtt
		low = mini(low, rtt)
		high = maxi(high, rtt)
	_rtt = float(total) / _rtt_samples.size()
	rtt_ms = roundi(_rtt)
	start_rtt_ms = rtt_ms
	jitter_ms = (high - low + 1) / 2


## This side's frame advantage: its frame against the other side's, projected half a round trip
## on from its latest report.
func _sample_advantage() -> void:
	if _peer_next < 0:
		return
	_advantage_sum += frame - (_peer_next + _rtt * 0.5 / FRAME_MS)
	_advantage_count += 1


func _send_input_after(interval_ms: int) -> void:
	if _last_input_ms < 0 or _now - _last_input_ms >= interval_ms:
		_send_input()


func _send_input() -> void:
	var m := NetProtocol.InputFrames.new()
	m.ack = _remote_contiguous - 1
	m.first = _peer_ack + 1
	m.words = _local_words.slice(m.first, mini(_local_words.size(), m.first + NetProtocol.MAX_INPUT_FRAMES))
	m.next_frame = frame
	m.ping_ms = _ping_clock()
	if _peer_ping != 0:
		m.echo_ms = (_peer_ping + _now - _peer_ping_at) & NetProtocol.U32_MASK
	m.checkpoint_frame = _latest_checkpoint
	m.checkpoint_digest = _latest_digest
	_transport.send_unreliable(NetProtocol.encode(m))
	_last_input_ms = _now
	_sent_at.add(_now)


## The ping clock: milliseconds since `begin` plus one, as u32 (0 means no ping).
func _ping_clock() -> int:
	var t := (_now - _began_ms + 1) & NetProtocol.U32_MASK
	return t if t != 0 else 1


## Whether u32 clock value `a` is later than `b` (with wrapping).
static func _newer(a: int, b: int) -> bool:
	var d := (a - b) & NetProtocol.U32_MASK
	return d != 0 and d < 0x80000000


## The frames past this side's input the other side's live flow may step.
func _peer_window() -> int:
	return mini(peer_hello.prediction, NetProtocol.MAX_PREDICTION) if rollback else 0


## The other side's word predicted for frame `f`: its last real word before `f`, without Escape (a
## one-tick press is never repeated).
func _predict(f: int) -> int:
	var g := mini(f, _remote_known.size()) - 1
	while g >= 0 and not _remote_known[g]:
		g -= 1
	return _remote_words[g] & NetProtocol.PAD_MASK if g >= 0 else 0


## Pads as `advance` gives them, from both players' words (bit 16 Escape).
static func pads_of(p1: int, p2: int) -> PackedInt32Array:
	var escape := (1 if p1 & NetProtocol.ESCAPE_BIT else 0) | (2 if p2 & NetProtocol.ESCAPE_BIT else 0)
	return PackedInt32Array([p1 & NetProtocol.PAD_MASK, p2 & NetProtocol.PAD_MASK, escape])


## Both players' words of frame `f` (bit 16 Escape).
func _pair(f: int) -> PackedInt32Array:
	var mine := _local_words[f]
	var theirs := _remote_words[f]
	return PackedInt32Array([mine, theirs] if local_player == 0 else [theirs, mine])


func _common_language(english: bool) -> bool:
	if peer_hello == null:
		return false
	var mine := hello.en_digest if english else hello.ja_digest
	var theirs := peer_hello.en_digest if english else peer_hello.ja_digest
	return mine == theirs and mine.count(0) != mine.size()
