class_name PracticeFrameData
extends RefCounted
## The numbers practice's overlay shows for one fighter: the current attack's startup and active
## frames, the last exchange's frame advantage, the status, the distance to the opponent and the
## exchange's badges.

const UNITS_PER_METRE := 1000.0

var has_attack := false
var startup := 0
var active_first := 0
var active_last := 0
var advantage := 0
var status := "STANDING"
var distance := 0.0
var punish := false                 ## the hit landed in the recovery of a blocked or whiffed move
var whiff_punish := false           ## that move was whiffed, not blocked
var counter := false                ## the hit was a counter hit
var advantage_known := true


static func read(fighter: FighterState, opponent: FighterState) -> PracticeFrameData:
	var data := PracticeFrameData.new()
	var move := fighter.pose_move
	if move != null and is_attack(move) and move.active_last > 0 and fighter.pose_frame < move.length:
		data.has_attack = true
		data.startup = move.active_first
		data.active_first = move.active_first
		data.active_last = move.active_last
	data.advantage = remaining(opponent) - remaining(fighter)
	data.status = status_of(fighter)
	var dx := float(fighter.pos_x - opponent.pos_x)
	var dz := float(fighter.pos_z - opponent.pos_z)
	data.distance = sqrt(dx * dx + dz * dz) / UNITS_PER_METRE
	return data


static func is_attack(move: MoveRow) -> bool:
	return move.attack_record >= 0 or move.builtin_attack >= 0


static func remaining(fighter: FighterState) -> int:
	var move := fighter.pose_move
	if move == null:
		return 0
	if fighter.in_reaction == 0 and fighter.in_air == 0 \
			and fighter.hit_freeze == 0 and fighter.guarded_prev == 0 and fighter.guard == 0 \
			and not is_attack(move):
		return 0
	return maxi(0, move.length - fighter.pose_frame)


static func status_of(fighter: FighterState) -> String:
	if fighter.in_air != 0:
		return "AIRBORNE"
	if fighter.crouch_move != 0:
		return "CROUCHING"
	return "STANDING"


func startup_text() -> String:
	if not has_attack:
		return "---"
	return "%d (ACTIVE %d - %d)" % [startup, active_first, active_last]


func advantage_text() -> String:
	if not advantage_known:
		return "KD"
	return ("+" if advantage >= 0 else "") + str(advantage)


## The exchange's advantage: the victim's remaining END window against the attacker's, moved by
## the contact frame and the attacker's hitstop. END 0/0 is unknown and shown as KD.
static func formula_advantage(attacker_move: MoveRow, victim_move: MoveRow, contact_frame: int) -> int:
	var attacker_window := attacker_move.end_window_start()
	var victim_window := victim_move.end_window_start()
	if attacker_window <= 0 or victim_window <= 0:
		return 0
	return victim_window - attacker_window + contact_frame + attacker_move.hit_freeze


static func formula_known(attacker_move: MoveRow, victim_move: MoveRow) -> bool:
	return attacker_move.end_window_start() > 0 and victim_move.end_window_start() > 0


func distance_text() -> String:
	return "%.2f" % distance


func lines() -> PackedStringArray:
	return PackedStringArray(["STARTUP " + startup_text(), "ADV " + advantage_text(),
		"STATUS " + status, "DIST " + distance_text()])
