extends TestSuite
## CatchUpEvents: the events of frames stepped again after a misprediction are presented late,
## but only those not heard within WINDOW frames (whatever their point); what the wrong line played
## that the corrected one did not take answers for the next corrections and new frames; the
## music's latest requests of the corrected line win where they differ from what was presented,
## and a volume request is never taken as heard.

const SOUND := SimEvents.Kind.SOUND
const VOLUME := SimEvents.Kind.MUSIC_VOLUME


static func _event(kind: int, a := 0, b := 0, point := PackedInt32Array()) -> SimEvents.Event:
	var e := SimEvents.Event.new(kind, 0, a, b)
	e.point = point
	return e


## Frames first.. presented as new frames, frame first + i with `events[i]`; per frame, what was shown.
static func _present(journal: CatchUpEvents, first: int, events: Array[Array]) -> Array[Array]:
	var shown: Array[Array] = []
	for i in events.size():
		var items: Array[SimEvents.Event] = []
		items.assign(events[i])
		shown.append(journal.present(first + i, items))
	return shown


static func _kinds(missed: Array[Array]) -> Array:
	var result := []
	for frame: Array in missed:
		var kinds := []
		for e: SimEvents.Event in frame:
			kinds.append([e.kind, e.a])
		result.append(kinds)
	return result


func test_heard_within_the_window() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 10, [[], [], [_event(SOUND, 7)], [], [], []])
	expect_equal(_kinds(journal.correct(12, [[], [_event(SOUND, 7)]])), [[], []], "a frame later: heard")
	journal = CatchUpEvents.new()
	_present(journal, 10, [[], [], [_event(SOUND, 7)], [], [], []])
	expect_equal(_kinds(journal.correct(13, [[], [], [_event(SOUND, 7)]])), [[], [], [[SOUND, 7]]],
		"three frames later: not heard")
	journal = CatchUpEvents.new()
	_present(journal, 10, [[_event(SOUND, 7)], [], []])
	expect_equal(_kinds(journal.correct(10, [[_event(SOUND, 8)], [], []])), [[[SOUND, 8]], [], []],
		"another sound is not heard")
	journal = CatchUpEvents.new()
	_present(journal, 10, [[_event(SOUND, 7)], [], []])
	expect_equal(_kinds(journal.correct(11, [[_event(SOUND, 7)], []])), [[[SOUND, 7]], []],
		"a sound of the frame before the corrected ones is that frame's own")


func test_point_and_drift_do_not_count() -> void:
	var journal := CatchUpEvents.new()
	var spark := _event(SimEvents.Kind.HIT_SPARK, 0, 30, PackedInt32Array([1, 2, 3]))
	_present(journal, 0, [[spark]])
	var moved := _event(SimEvents.Kind.HIT_SPARK, 0, 30, PackedInt32Array([9, 9, 9]))
	moved.vector = PackedInt32Array([1, 0, 0])
	expect_equal(_kinds(journal.correct(0, [[moved]])), [[]], "the same hit elsewhere: heard")


func test_each_heard_event_answers_for_one() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 0, [[_event(SOUND, 7)], [], []])
	expect_equal(_kinds(journal.correct(0, [[_event(SOUND, 7)], [_event(SOUND, 7)], []])), [[], [[SOUND, 7]], []],
		"two where one was heard: one is new")
	expect_equal(_kinds(journal.correct(0, [[_event(SOUND, 7)], [_event(SOUND, 7)], []])), [[], [], []],
		"caught up once: heard the next time")


func test_shown_frame_flags_are_not_caught_up() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 0, [[]])
	var flags: Array = []
	for kind: int in CatchUpEvents.NOT_CAUGHT_UP:
		flags.append(_event(kind))
	expect_equal(_kinds(journal.correct(0, [flags])), [[]], "flags and the fight's own requests stay out")


## A pause opened on a mispredicted frame lowered the music: the corrected line, without it, has
## the volume of before again.
func test_the_corrected_lines_music_wins() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 0, [[_event(SimEvents.Kind.MUSIC, 5), _event(VOLUME, 0x7F, 0)], [], [_event(VOLUME, 0x1E, 0x14)], []])
	var missed := journal.correct(2, [[], []])
	expect_equal(_kinds(missed), [[], [[VOLUME, 0x7F]]], "the volume of the corrected line")
	expect_equal(_kinds(journal.correct(2, [[], []])), [[], []], "once it sounds, nothing more")
	# The corrected line pauses where the presented one did not: its request is caught up, once.
	journal = CatchUpEvents.new()
	_present(journal, 0, [[_event(VOLUME, 0x7F, 0)], [], []])
	expect_equal(_kinds(journal.correct(1, [[_event(VOLUME, 0x1E, 0x14)], []])), [[[VOLUME, 0x1E]], []],
		"a request not heard, nothing added for the channel")
	# A track that changed only on the mispredicted line goes back.
	journal = CatchUpEvents.new()
	_present(journal, 0, [[_event(SimEvents.Kind.MUSIC, 5)], [_event(SimEvents.Kind.MUSIC_STOP)], []])
	expect_equal(_kinds(journal.correct(1, [[], []])), [[], [[SimEvents.Kind.MUSIC, 5]]], "the track again")
	journal = CatchUpEvents.new()
	_present(journal, 0, [[], [_event(VOLUME, 0x1E, 0x14)]])
	expect_equal(_kinds(journal.correct(1, [[]])), [[]], "no request before: nothing to go back to")


func test_the_journal_forgets_old_frames() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 0, [[_event(SOUND, 7)]])
	for f in range(1, CatchUpEvents.HISTORY + 3):
		journal.present(f, [] as Array[SimEvents.Event])
	expect_equal(_kinds(journal.correct(0, [[_event(SOUND, 7)]])), [[[SOUND, 7]]], "frame 0 is forgotten")


## The wrong line played a sound on frame 12, the corrected one plays it on 13, the new frame after
## the corrected ones: heard. On 15, three frames on, it is new.
func test_a_new_frame_takes_what_the_wrong_line_played() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 10, [[], [], [_event(SOUND, 7)]])
	expect_equal(_kinds(journal.correct(11, [[], []])), [[], []], "the corrected frames do not play it")
	expect_equal(_kinds(_present(journal, 13, [[_event(SOUND, 7)]])), [[]], "the next frame's is heard")
	expect_equal(_kinds(_present(journal, 14, [[_event(SOUND, 7)]])), [[[SOUND, 7]]], "once")
	journal = CatchUpEvents.new()
	_present(journal, 10, [[], [], [_event(SOUND, 7)]])
	journal.correct(11, [[], []])
	expect_equal(_kinds(_present(journal, 13, [[], [], [_event(SOUND, 7)]])), [[], [], [[SOUND, 7]]],
		"three frames later: new")
	# Without a correction nothing is spare: a new frame's events are all shown.
	journal = CatchUpEvents.new()
	_present(journal, 10, [[_event(SOUND, 7)]])
	expect_equal(_kinds(_present(journal, 11, [[_event(SOUND, 7)]])), [[[SOUND, 7]]], "a frame's own stay its own")


## A new frame's clear ends what started before it, effects started late too: never left out.
func test_a_new_frames_clear_stays() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 10, [[_event(SimEvents.Kind.EFFECTS_CLEAR)]])
	journal.correct(10, [[]])
	expect_equal(_kinds(_present(journal, 11, [[_event(SimEvents.Kind.EFFECTS_CLEAR)]])),
		[[[SimEvents.Kind.EFFECTS_CLEAR, 0]]], "the clear again")


## What the wrong line played before the corrected frames, and the corrected line of an earlier
## correction did not take, answers for the next correction's frames too.
func test_spare_events_before_the_correction() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 10, [[_event(SOUND, 7)], [], [], []])
	expect_equal(_kinds(journal.correct(10, [[], [], [], []])), [[], [], [], []], "the sound is spare")
	expect_equal(_kinds(journal.correct(12, [[_event(SOUND, 7)], []])), [[], []],
		"two frames after it, in the next correction: heard")
	expect_equal(_kinds(journal.correct(12, [[_event(SOUND, 7)], []])), [[], []], "and the next")


## A correction that stops at a predicted transition screen short of the frames shown: what they
## played is spare, and the frames shown again take it.
func test_a_correction_short_of_the_frames_shown() -> void:
	var journal := CatchUpEvents.new()
	_present(journal, 10, [[], [], [_event(SOUND, 7)], []])
	expect_equal(_kinds(journal.correct(10, [[]])), [[]], "stepped again up to frame 10")
	expect_equal(_kinds(_present(journal, 11, [[], [_event(SOUND, 7)], []])), [[], [], []],
		"frame 12 again: heard")


## The corrected line readies another track and turns its volume up on the same frame as the wrong
## line did: the volume request starts the readied track, so it is made again.
func test_the_volume_after_a_track_presented_late() -> void:
	var prepare := SimEvents.Kind.MUSIC_PREPARE
	var journal := CatchUpEvents.new()
	_present(journal, 10, [[], [_event(prepare, 3), _event(VOLUME, 0x7F, 0)], []])
	expect_equal(_kinds(journal.correct(11, [[_event(prepare, 4), _event(VOLUME, 0x7F, 0)], []])),
		[[[prepare, 4], [VOLUME, 0x7F]], []], "the new track and its volume")
	journal = CatchUpEvents.new()
	_present(journal, 10, [[_event(VOLUME, 0x7F, 0)]])
	journal.correct(10, [[]])
	expect_equal(_kinds(_present(journal, 11, [[_event(VOLUME, 0x7F, 0)]])), [[[VOLUME, 0x7F]]],
		"a new frame's volume request is never left out")
