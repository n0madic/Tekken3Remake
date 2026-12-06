class_name LagTransport
extends NetTransport
## A development wrapper around a real transport (`--net-lag=<ms>[,<loss>]`): what this side sends
## leaves `delay_ms` later, and its unreliable packets are lost with probability `loss`. Two
## processes on one machine then see a real network's latency and losses (rollback corrects only
## when the other side's words come late). One delay for every packet keeps the reliable ones in
## order. Closing sends what is held at once: the inner transport lingers for its last packets.

var inner: NetTransport
var delay_ms := 0
var loss := 0.0
var clock := Time.get_ticks_msec            ## the time in milliseconds (tests give their own)
var rng := RandomNumberGenerator.new()
var _held: Array[Array] = []                ## [due ms, reliable, bytes], in sending order


func _init(wrapped: NetTransport, delay: int, lost: float) -> void:
	inner = wrapped
	delay_ms = delay
	loss = lost
	rng.randomize()
	_mirror()


## `--net-lag=<ms>[,<loss>]`: [delay ms, loss] (loss 0..1, or a percentage above 1); [] when the
## text is not one.
static func parse(text: String) -> Array:
	var parts := text.split(",")
	if parts.size() > 2 or not parts[0].is_valid_int() or parts[0].to_int() < 0:
		return []
	var lost := 0.0
	if parts.size() == 2:
		if not parts[1].is_valid_float():
			return []
		lost = parts[1].to_float()
		if lost > 1.0:
			lost /= 100.0
		if lost < 0.0 or lost > 1.0:
			return []
	return [parts[0].to_int(), lost]


func send_reliable(bytes: PackedByteArray) -> void:
	_held.append([_now() + delay_ms, true, bytes])


func send_unreliable(bytes: PackedByteArray) -> void:
	if rng.randf() < loss:
		return
	_held.append([_now() + delay_ms, false, bytes])


func poll() -> Array[PackedByteArray]:
	_send(_now())
	var packets := inner.poll()
	_mirror()
	return packets


func datagrams_within(span_ms: int) -> Vector2i:
	return inner.datagrams_within(span_ms)


func held_packets() -> int:
	return _held.size()


func close() -> void:
	_send(-1)
	inner.close()
	_mirror()


## Passes on the held packets due by `now` (all of them for −1).
func _send(now: int) -> void:
	var due := 0
	while due < _held.size() and (now < 0 or (_held[due][0] as int) <= now):
		var bytes := _held[due][2] as PackedByteArray
		if _held[due][1] as bool:
			inner.send_reliable(bytes)
		else:
			inner.send_unreliable(bytes)
		due += 1
	if due > 0:
		_held = _held.slice(due)


func _mirror() -> void:
	state = inner.state
	error_text = inner.error_text
	send_errors = inner.send_errors


func _now() -> int:
	return clock.call() as int
