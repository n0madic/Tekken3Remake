class_name CatchUpEvents
extends RefCounted
## Rollback netplay's sounds, sparks and rumble of the frames the live flow stepped again
## (remake-plan.md#netplay). The live flow's frames are presented as they are stepped, some on
## predicted words; after a misprediction the frames from the copy on are stepped again, and their
## events are presented late, but only those not heard already. Every event presented answers for
## one event of the line shown: one of its own frame's (`_heard`), or, once a correction finds the
## line it was presented for wrong, none: then it is spare (`_spare`, by the frame it was presented
## as) until an event of a later line takes it. An event of a corrected frame takes a heard one
## with the same kind, fighter, a, b, c and id within WINDOW frames of it (a spark's point and drift
## move with the correction, its sound does not): one of the corrected frames' or a spare one (the
## frames before the correction were right, so their own events stay theirs). A new frame's events
## take the spare ones left (`present`): a correction that moves a sound a frame later than the
## newest corrected frame finds it heard all the same. What a wrong prediction played stays played.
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
## Kinds never taken as heard: a volume request also starts the track a MUSIC_PREPARE readied
## (AudioDirector), and one left out after a track request presented late would leave that track
## silent; made again, it fades to where the music already is.
const ALWAYS_PRESENTED: Array[int] = [SimEvents.Kind.MUSIC_VOLUME]
## The music's track requests (channel TRACK); MUSIC_VOLUME is channel VOLUME.
const TRACK_KINDS: Array[int] = [
	SimEvents.Kind.MUSIC, SimEvents.Kind.MUSIC_STOP, SimEvents.Kind.MUSIC_PREPARE, SimEvents.Kind.MUSIC_TRACK,
]
const TRACK := 0
const VOLUME := 1

var _heard: Dictionary[int, PackedInt64Array] = {}     ## frame → the keys of its own events, heard
var _spare: Dictionary[int, PackedInt64Array] = {}     ## frame → keys heard as it for a line found wrong
## Frame → the live line's latest [track, volume] request as of that frame (null: none yet).
var _line: Dictionary[int, Array] = {}
var _sounding: Array[SimEvents.Event] = [null, null]   ## the latest track and volume requests presented
var _newest := -1


## The identity of an event for matching: everything but where it happens.
static func key(e: SimEvents.Event) -> int:
	return hash([e.kind, e.fighter, e.a, e.b, e.c, e.id])


## Live frame `frame` was stepped (a new frame, in order): its events to present, without those
## a spare heard event within WINDOW frames answers for. Its EFFECTS_CLEAR stays all the same: it
## ends whatever started before it, effects started late included.
func present(frame: int, items: Array[SimEvents.Event]) -> Array[SimEvents.Event]:
	var shown: Array[SimEvents.Event] = []
	var keys := PackedInt64Array()
	for e in items:
		if e.kind in NOT_CAUGHT_UP:
			shown.append(e)
			continue
		var k := key(e)
		keys.append(k)
		if e.kind == SimEvents.Kind.EFFECTS_CLEAR or not _answered(_spare, frame, e, k):
			shown.append(e)
	_heard[frame] = keys
	_line[frame] = _channels(_line.get(frame - 1, [null, null]) as Array, items)
	_note(shown)
	_newest = maxi(_newest, frame)
	_forget()
	return shown


## The frames from `first` on were stepped again (`frames[i]`: frame first + i's events, in order).
## Per frame, the events not heard yet, now taken as heard; the last frame's list ends with the
## corrected line's latest track and volume requests where they differ from what was presented.
func correct(first: int, frames: Array[Array]) -> Array[Array]:
	var result: Array[Array] = []
	if frames.is_empty():
		return result
	var last := first + frames.size() - 1
	# Frames after the corrected ones (a correction stops short at a predicted transition screen)
	# were presented for the wrong line too: what they played is spare.
	for f in range(last + 1, _newest + 1):
		if _heard.has(f):
			var moved := _spare.get(f, PackedInt64Array()) as PackedInt64Array
			moved.append_array(_heard[f])
			_spare[f] = moved
			_heard.erase(f)
			_line.erase(f)
	# What may answer: the corrected frames' own heard events and the spare ones near them.
	var available: Dictionary[int, PackedInt64Array] = {}
	for f in range(first - WINDOW, last + WINDOW + 1):
		var keys := (_spare.get(f, PackedInt64Array()) as PackedInt64Array).duplicate()
		if f >= first and f <= last:
			keys.append_array(_heard.get(f, PackedInt64Array()) as PackedInt64Array)
		if not keys.is_empty():
			available[f] = keys
	var line: Array = _line.get(first - 1, [null, null])
	for i in frames.size():
		var f := first + i
		var missed: Array[SimEvents.Event] = []
		var keys := PackedInt64Array()
		for e: SimEvents.Event in frames[i]:
			if e.kind in NOT_CAUGHT_UP:
				continue
			var k := key(e)
			keys.append(k)
			if not _answered(available, f, e, k):
				missed.append(e)
		_heard[f] = keys
		line = _channels(line, frames[i])
		_line[f] = line
		_note(missed)
		result.append(missed)
	# Heard events no event of the corrected line took are spare.
	for f in range(first - WINDOW, last + WINDOW + 1):
		if available.has(f) and not available[f].is_empty():
			_spare[f] = available[f]
		else:
			_spare.erase(f)
	_newest = maxi(_newest, last)
	_forget()
	var final: Array[SimEvents.Event] = result[result.size() - 1]
	for channel: int in [TRACK, VOLUME]:
		var wanted := line[channel] as SimEvents.Event
		var sounding := _sounding[channel]
		if wanted != null and (sounding == null or key(wanted) != key(sounding)):
			final.append(wanted)
			_sounding[channel] = wanted
	return result


## Whether a heard event in `available` answers for `e` (key `k`) at `frame`: then it is taken.
static func _answered(available: Dictionary[int, PackedInt64Array], frame: int, e: SimEvents.Event, k: int) -> bool:
	return e.kind not in ALWAYS_PRESENTED and _take(available, frame, k)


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


## Frames more than HISTORY behind the newest are forgotten.
func _forget() -> void:
	for f: int in _heard.keys():
		if f < _newest - HISTORY:
			_heard.erase(f)
			_line.erase(f)
	for f: int in _spare.keys():
		if f < _newest - HISTORY:
			_spare.erase(f)
