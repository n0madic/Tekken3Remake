class_name StateCopy
extends RefCounted
## One copy of a whole flow's state into another flow (GameFlow.copy_state_from): rollback netplay's
## live flow takes the confirmed flow's state after a misprediction and steps again from there.
##
## Each state class copies its own fields (`copy_state_from(src, memo)`), by these rules:
## - the objects other code holds on to (the flow, its screens, the simulation, the fight, the
##   fighter records, the byte blocks and every sub-object their owner never replaces) are copied
##   in place: views, GameRam and the screens' WeakRefs keep pointing at the right objects;
## - objects the simulation replaces as it runs (joint frames, effect objects, the VS screen's
##   objects) are new copies made through this memo, which keeps an object shared by two fields
##   shared in the copy (the joints a fighter draws share most of their frames with its joints);
## - packed arrays are assigned a duplicate, never written element by element nor resized in place,
##   so an array that is a table's own (a push table, a reaction record) stays untouched;
## - shared read-only data stays shared: move rows, motion banks, character models, the tables, the
##   merged move index of the round (`FightState.slots`);
## - fighter references become the destination's record of the same index;
## - configuration (callables, weak references, systems, rules, flow data, fight content), computed
##   properties and the outputs a step clears before it writes them are not copied.
##
## Every mode's state is copied (a frame waiting for a movie is not: sessions play none). The
## destination steps at least one frame before it is drawn: until then its outputs (sounds, fades,
## texts) are still those of its own last frame.
## tests/core/test_state_copy.gd proves the copy complete and a rollback equal to a straight run.

## The deepest misprediction a copy supports: the live flow runs at most this many frames past the
## confirmed one (netplay's prediction window must not exceed it).
const MAX_PREDICTION := 8
## ReplayState's recorded ring is copied only around the frames a misprediction can have written:
## this many slots on either side of the source's recording slot, and the slots from 0 on (a round
## started on a predicted frame records from slot 0).
const RING_WINDOW := MAX_PREDICTION + 1

## The destination's pose solver (a system: the destination's bodies keep using their own).
var solver: PoseSolver
var _copies := {}                                ## source object → its copy in the destination
var _src_fighters: Array[FighterState] = []
var _dst_fighters: Array[FighterState] = []


func _init(source: FightState, destination: FightState) -> void:
	_src_fighters = source.fighters
	_dst_fighters = destination.fighters


## The destination's copy of `src` made or registered earlier in this copy, or null.
func copy_of(src: Object) -> Object:
	return _copies.get(src) as Object


## Registers `dst` as the destination's copy of `src`.
func put(src: Object, dst: Object) -> void:
	_copies[src] = dst


## The destination's copy of `src`, which must have been registered before (null for null).
func registered(src: Object) -> Object:
	if src == null:
		return null
	var dst := copy_of(src)
	assert(dst != null, "state copy: %s was not copied before it is referenced" % src)
	return dst


## The destination's fighter record of a source fighter record (null for null).
func fighter(src: FighterState) -> FighterState:
	if src == null:
		return null
	var i := _src_fighters.find(src)
	assert(i >= 0, "state copy: a fighter reference outside the fight's records")
	return _dst_fighters[i]


## A copy of each joint frame in `frames`, shared frames shared in the copy.
func joint_frames(frames: Array[JointFrame]) -> Array[JointFrame]:
	var out: Array[JointFrame] = []
	out.resize(frames.size())
	for i in frames.size():
		out[i] = joint_frame(frames[i])
	return out


## The destination's copy of a view: the simulation's own views map to the destination's (registered
## first, FightSimulation), a view kept from an earlier frame (a popup's) is copied once.
func view_matrix(src: ViewMatrix) -> ViewMatrix:
	if src == null:
		return null
	var dst := _copies.get(src) as ViewMatrix
	if dst == null:
		dst = ViewMatrix.new()
		dst.copy_state_from(src)
		_copies[src] = dst
	return dst


## The destination's copy of a camera view: the fight camera's own view maps to the destination's
## (registered first, CameraDirector), another is copied once (a view kept as two fields stays one).
func camera_view(src: CameraView) -> CameraView:
	if src == null:
		return null
	var dst := _copies.get(src) as CameraView
	if dst == null:
		dst = src.copy()
		_copies[src] = dst
	return dst


func joint_frame(src: JointFrame) -> JointFrame:
	if src == null:
		return null
	var dst := _copies.get(src) as JointFrame
	if dst == null:
		dst = JointFrame.new(src.rot.duplicate(), src.t.duplicate())
		_copies[src] = dst
	return dst
