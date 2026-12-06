class_name LoopbackTransport
extends NetTransport
## One end of an in-memory NetTransport pair for the netplay tests: a shared Link holds the clock,
## the two inboxes and a seeded bad network. Reliable packets arrive in order and none is lost;
## unreliable ones are delayed by latency plus jitter, and may be lost, duplicated or held back
## behind later ones. Nothing moves until the test advances `link.now_ms` and polls.


## The wire between the two ends (no references to them, so nothing forms a cycle).
class Link:
	extends RefCounted
	var now_ms := 0
	var latency_ms := 0                    ## one way
	var jitter_ms := 0                     ## added to each packet, uniform in 0..jitter_ms
	var loss := 0.0                        ## probabilities, unreliable packets only
	var duplicate := 0.0
	var reorder := 0.0
	var reorder_ms := 40                   ## the extra delay of a packet held back
	## > 0: from `burst_from_ms` on, the packets sent in the first `burst_ms` of every
	## `burst_every_ms` are held until its end, as Wi-Fi's power save holds a station's packets.
	var burst_every_ms := 0
	var burst_ms := 0
	var burst_from_ms := 0
	var bursts := 0                        ## packets held so
	var silent_to := -1                    ## >= 0: the end no unreliable packet reaches (a one-way outage)
	var silent := false                    ## no unreliable packet reaches either end (a Wi-Fi roam)
	var connect_ms := 0                    ## when the ends connect
	var refuse := ""                       ## non-empty: the connection fails with this text
	var rng := RandomNumberGenerator.new()
	var sent := 0
	var lost := 0
	var duplicated := 0
	var held_back := 0
	var _inbox: Array[Array] = [[], []]    ## per end: [deliver_at, seq, bytes]
	var _reliable_at: Array[int] = [0, 0]  ## per end: when its last reliable packet arrives
	var _closed_at: Array[int] = [-1, -1]  ## per end: when the other end's close reaches it
	var _seq := 0

	func _init(seed := 1) -> void:
		rng.seed = seed

	func _post(to: int, bytes: PackedByteArray, reliable: bool) -> void:
		sent += 1
		var at := now_ms + latency_ms + rng.randi_range(0, jitter_ms)
		if burst_every_ms > 0 and now_ms >= burst_from_ms:
			var phase := (now_ms - burst_from_ms) % burst_every_ms
			if phase < burst_ms:
				at += burst_ms - phase
				bursts += 1
		if reliable:
			at = maxi(at, _reliable_at[to])
			_reliable_at[to] = at
			_queue(to, at, bytes)
			return
		if rng.randf() < loss or to == silent_to or silent:
			lost += 1
			return
		if rng.randf() < reorder:
			held_back += 1
			at += reorder_ms
		_queue(to, at, bytes)
		if rng.randf() < duplicate:
			duplicated += 1
			_queue(to, now_ms + latency_ms + rng.randi_range(0, jitter_ms + reorder_ms), bytes)

	func _queue(to: int, at: int, bytes: PackedByteArray) -> void:
		_seq += 1
		_inbox[to].append([at, _seq, bytes])

	func _take(to: int) -> Array[PackedByteArray]:
		var due: Array = []
		var rest: Array = []
		for entry: Array in _inbox[to]:
			if (entry[0] as int) <= now_ms:
				due.append(entry)
			else:
				rest.append(entry)
		_inbox[to] = rest
		due.sort_custom(func(a: Array, b: Array) -> bool:
			if a[0] != b[0]:
				return (a[0] as int) < (b[0] as int)
			return (a[1] as int) < (b[1] as int))
		var out: Array[PackedByteArray] = []
		for entry: Array in due:
			out.append(entry[2] as PackedByteArray)
		return out

	func _close(from: int) -> void:
		var to := 1 - from
		if _closed_at[to] < 0:
			_closed_at[to] = maxi(now_ms + latency_ms, _reliable_at[to])


var link: Link
var side := 0


## The two ends of a new link: [0] the host's, [1] the client's.
static func pair(the_link: Link) -> Array[LoopbackTransport]:
	var ends: Array[LoopbackTransport] = []
	for i in 2:
		var t := LoopbackTransport.new()
		t.link = the_link
		t.side = i
		ends.append(t)
	return ends


func send_reliable(bytes: PackedByteArray) -> void:
	if state == State.CONNECTED:
		link._post(1 - side, bytes, true)


func send_unreliable(bytes: PackedByteArray) -> void:
	if state == State.CONNECTED:
		link._post(1 - side, bytes, false)


func poll() -> Array[PackedByteArray]:
	if state == State.CONNECTING and link.now_ms >= link.connect_ms:
		if link.refuse.is_empty():
			state = State.CONNECTED
		else:
			state = State.FAILED
			error_text = link.refuse
	if state != State.CONNECTED:
		return []
	var packets := link._take(side)
	var closed_at := link._closed_at[side]
	if closed_at >= 0 and link.now_ms >= closed_at:
		state = State.CLOSED
		error_text = "connection lost"
	return packets


func close() -> void:
	if state == State.CONNECTED:
		link._close(side)
	super.close()
