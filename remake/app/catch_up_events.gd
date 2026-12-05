class_name CatchUpEvents
extends RefCounted
## Rollback netplay's sounds, sparks and rumble of the frames the live flow stepped again
## (remake-plan.md#netplay). The live flow's frames are presented as they are stepped, some on
## predicted words; after a misprediction the frames from the copy on are stepped again, and their
## events are presented late, but only those not heard already: an event counts as heard when one
## with the same kind, fighter, a, b, c and id was presented as one of the corrected frames within
## WINDOW frames of it (a spark's point and drift move with the correction, its sound does not; the
## frames before the correction were right, so what they played is theirs). What a wrong prediction
## played stays played.
##
## The music is a state as much as an event: after a correction the corrected line's latest track
## and volume requests are made again when they differ from the latest ones presented (a pause
## opened on a mispredicted frame would keep the music low until the next round otherwise).

const WINDOW := 2
## Frames the journal keeps behind the newest one: a correction reaches at most the prediction
## window back, and its matches WINDOW frames further.
const HISTORY := 2 * (NetProtocol.MAX_PREDICTION + WINDOW)

## Kinds that are not presented late: the flags a shown frame raises for its views, and the fight's
## own requests (the simulation turns them into SHAKE and VIBRATE).
const NOT_CAUGHT_UP: Array[int] = [
	SimEvents.Kind.EFFECTS_DRAW, SimEvents.Kind.PAUSE_MENU, SimEvents.Kind.REPLAY_TEXT,
	SimEvents.Kind.MOVE_LIST, SimEvents.Kind.EFFECT_OBJECTS_DRAW, SimEvents.Kind.SHAKE_REQUEST,
	SimEvents.Kind.FIGHTER_VIBRATE,
]
## The music's track requests (channel TRACK); MUSIC_VOLUME is channel VOLUME.
const TRACK_KINDS: Array[int] = [
	SimEvents.Kind.MUSIC, SimEvents.Kind.MUSIC_STOP, SimEvents.Kind.MUSIC_PREPARE, SimEvents.Kind.MUSIC_TRACK,
]
const TRACK := 0
const VOLUME := 1

var _heard: Dictionary[int, PackedInt64Array] = {}     ## frame → the keys of the events presented as it
## Frame → the live line's latest [track, volume] request as of that frame (null: none yet).
var _line: Dictionary[int, Array] = {}
var _sounding: Array[SimEvents.Event] = [null, null]   ## the latest track and volume requests presented
var _newest := -1


## The identity of an event for matching: everything but where it happens.
static func key(e: SimEvents.Event) -> int:
	return hash([e.kind, e.fighter, e.a, e.b, e.c, e.id])


## Live frame `frame` was presented with these events (a new frame, in order).
func presented(frame: int, items: Array[SimEvents.Event]) -> void:
	var keys := PackedInt64Array()
	for e in items:
		if e.kind not in NOT_CAUGHT_UP:
			keys.append(key(e))
	_heard[frame] = keys
	_line[frame] = _channels(_line.get(frame - 1, [null, null]) as Array, items)
	_note(items)
	_newest = maxi(_newest, frame)
	for f: int in _heard.keys():
		if f < _newest - HISTORY:
			_heard.erase(f)
			_line.erase(f)


## The frames from `first` on were stepped again (`frames[i]`: frame first + i's events, in order).
## Per frame, the events not heard yet, now taken as heard; the last frame's list ends with the
## corrected line's latest track and volume requests where they differ from what was presented.
func correct(first: int, frames: Array[Array]) -> Array[Array]:
	var result: Array[Array] = []
	if frames.is_empty():
		return result
	var available: Dictionary[int, PackedInt64Array] = {}
	for f in range(first, first + frames.size()):
		if _heard.has(f):
			available[f] = _heard[f].duplicate()
	var line: Array = _line.get(first - 1, [null, null])
	for i in frames.size():
		var f := first + i
		var missed: Array[SimEvents.Event] = []
		var keys: PackedInt64Array = _heard.get(f, PackedInt64Array())
		for e: SimEvents.Event in frames[i]:
			if e.kind in NOT_CAUGHT_UP:
				continue
			var k := key(e)
			if not _take(available, f, k):
				missed.append(e)
				keys.append(k)
		_heard[f] = keys
		line = _channels(line, frames[i])
		_line[f] = line
		_note(missed)
		result.append(missed)
	_newest = maxi(_newest, first + frames.size() - 1)
	var last: Array[SimEvents.Event] = result[result.size() - 1]
	for channel: int in [TRACK, VOLUME]:
		var wanted := line[channel] as SimEvents.Event
		var sounding := _sounding[channel]
		if wanted != null and (sounding == null or key(wanted) != key(sounding)):
			last.append(wanted)
			_sounding[channel] = wanted
	return result


## Takes one heard event with key `k` within WINDOW frames of `frame` (nearest first) out of
## `available`; whether there was one.
static func _take(available: Dictionary[int, PackedInt64Array], frame: int, k: int) -> bool:
	for d in WINDOW * 2 + 1:
		var f := frame + (d + 1) / 2 * (1 if d % 2 == 1 else -1)
		if not available.has(f):
			continue
		var keys := available[f]
		var at := keys.find(k)
		if at >= 0:
			keys.remove_at(at)
			available[f] = keys
			return true
	return false


## The latest [track, volume] requests after `items`, from `before`.
static func _channels(before: Array, items: Array) -> Array:
	var result := before.duplicate()
	for e: SimEvents.Event in items:
		if e.kind in TRACK_KINDS:
			result[TRACK] = e
		elif e.kind == SimEvents.Kind.MUSIC_VOLUME:
			result[VOLUME] = e
	return result


## The requests that are now the latest presented.
func _note(items: Array) -> void:
	var latest := _channels(_sounding, items)
	_sounding[TRACK] = latest[TRACK] as SimEvents.Event
	_sounding[VOLUME] = latest[VOLUME] as SimEvents.Event
