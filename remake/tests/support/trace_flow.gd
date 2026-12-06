class_name TraceFlow
extends RefCounted
## A flow trace's game as the harness plays it (tools/research/flow_trace.py): the flow takes the
## trace's pokes and the attract demonstrations' performances; each frame takes the trace's pads,
## its movies end on their first frame, and after it the harness's own changes are made from the
## flow's own state (Tekken Force's refill, the CPU's drain).

const REFILL_RULE := 4               ## flow_trace.py's refill header: HEALTH, REFILL_BELOW, TIMER_BELOW, TIMER_REFILL
const DRAIN_RULE := 3                ## flow_trace.py's drain header: HEALTH, IS_CPU, DRAIN_TO

static var _enbu: EnbuAssets

var trace: FlowTrace
var refill: Array = []               ## the trace's refill rule, empty for none
var drain: Array = []                ## the trace's drain rule, empty for none


func _init(scenario_trace: FlowTrace) -> void:
	trace = scenario_trace
	var rules: Array[Variant] = [trace.header.get("refill"), trace.header.get("drain")]
	refill = rules[0] as Array if rules[0] is Array else []
	drain = rules[1] as Array if rules[1] is Array else []


## Why the trace cannot be played (a rule recorded by an older flow_trace.py), or "".
func outdated() -> String:
	if not refill.is_empty() and refill.size() != REFILL_RULE:
		return "an older refill rule %s; re-record it with tools/research/flow_trace.py" % [refill]
	if not drain.is_empty() and drain.size() != DRAIN_RULE:
		return "an older drain rule %s; re-record it with tools/research/flow_trace.py" % [drain]
	return ""


func seed() -> int:
	return (trace.header["scenario"] as Dictionary)["seed"] as int


## A new flow (from TestSuite.imported_flow) set up as the trace's.
func prepare(flow: GameFlow) -> void:
	if _enbu == null:
		_enbu = EnbuAssets.load_from(AssetCatalog.ROOT)
	flow.performance_factory = _enbu.performance
	for poke in trace.pokes():
		flow.progress.put8(poke[0] - GameProgress.BASE, poke[1])


func pads(frame: int) -> PackedInt32Array:
	return PackedInt32Array([trace.pad(frame, 0), trace.pad(frame, 1)])


## One frame of `flow` on `frame_pads` as the harness plays it, its changes after it included.
func frame(flow: GameFlow, frame_pads: PackedInt32Array) -> void:
	step(flow, frame_pads)
	if not refill.is_empty():
		refill_after(flow, refill)
	if not drain.is_empty():
		drain_after(flow, drain)


## One frame as the harness plays it: its movies end on their first frame.
static func step(flow: GameFlow, frame_pads: PackedInt32Array) -> void:
	flow.step(frame_pads)
	while flow.movie_blocking:
		flow.movie_result = 1
		flow.step(frame_pads)
	if flow.movie_started >= 0:
		flow.movie_result = 1


## flow_trace.refill: the player's health back to its maximum and, while the round runs, the timer
## back to a minute when they run low in a Tekken Force fight, after the frame (as the harness
## does). `rule`: the health field, the health and timer limits, the timer's refill.
static func refill_after(flow: GameFlow, rule: Array) -> void:
	if flow.state != GameFlow.State.FIGHT or flow.region.mode != GameMode.FORCE:
		return
	var below: int = rule[1]
	var f := flow.fight.fighters[0]
	if f.health > 0 and f.health < below:
		f.health = f.health_max
	if flow.fight.round_state != RoundState.FIGHT:
		return
	var timer_below: int = rule[2]
	var timer_refill: int = rule[3]
	if flow.fight.timer > 0 and flow.fight.timer < timer_below:
		flow.fight.timer = timer_refill


## flow_trace.drain: while a round runs, a CPU fighter's health down to the rule's limit, after
## the frame (as the harness does). `rule`: the health field, the CPU flag field, the limit.
static func drain_after(flow: GameFlow, rule: Array) -> void:
	if flow.state != GameFlow.State.FIGHT or flow.fight.round_state != RoundState.FIGHT:
		return
	var limit: int = rule[2]
	for i in 2:
		var f := flow.fight.fighters[i]
		if f.is_cpu != 0 and f.health > limit:
			f.health = limit
