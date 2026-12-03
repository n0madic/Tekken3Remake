class_name PracticeFrameDataTracker
extends RefCounted
## The frame data of one fighter across exchanges: the last attack's startup window, the
## exchange's frame advantage from the END windows and the contact frame, the PUNISH windows of
## a blocked move's recovery and of a whiffed move's recovery, and the COUNTER flag. `update`
## reads the fighters after a simulation step and keeps only display state.

static var next_serial := 1

var data := PracticeFrameData.new()
var advantage_serial := 0
var _last_move: MoveRow = null
var _last_pose_frame := -1
var _in_contact := false
var _blocked_frames := 0
var _whiff_frames := 0
var _whiff_move: MoveRow = null
var _last_fighter_contact := 0
var _last_opponent_contact := 0
var _last_opponent_hit_freeze := 0
var _last_opponent_whiffed := 0
var _last_opponent_in_reaction := 0
var _last_opponent_in_air := 0
var _pending := false
var _pending_attacker: MoveRow = null
var _pending_victim: MoveRow = null
var _pending_contact := 0


## Reads the frame's state: a new attack refreshes the startup window, a blocked or whiffed
## move opens the PUNISH window of its remaining recovery, a hit freezes the exchange's
## advantage at the moment of contact, and the exchange resolves into the formula when the
## victim's reaction starts.
func update(fighter: FighterState, opponent: FighterState) -> void:
	var live := PracticeFrameData.read(fighter, opponent)
	var move := fighter.pose_move
	var started := live.has_attack and (move != _last_move or fighter.pose_frame < _last_pose_frame)
	if started:
		data.has_attack = true
		data.startup = live.startup
		data.active_first = live.active_first
		data.active_last = live.active_last
		data.punish = false
		data.whiff_punish = false
		data.counter = false
	if opponent.contact_this_move != 0 and _last_opponent_contact == 0 and fighter.guarded != 0:
		if opponent.pose_move != null:
			var end := opponent.pose_move.end_window_start()
			if end > opponent.pose_frame:
				_blocked_frames = end - opponent.pose_frame
			else:
				_blocked_frames = opponent.pose_move.length - opponent.pose_frame
			_blocked_frames = maxi(0, _blocked_frames)
	if opponent.whiffed != 0 and opponent.pose_move != null:
		var whiff_end := opponent.pose_move.end_window_start()
		if whiff_end > opponent.pose_frame:
			_whiff_frames = whiff_end - opponent.pose_frame
		else:
			_whiff_frames = opponent.pose_move.length - opponent.pose_frame
		_whiff_frames = maxi(0, _whiff_frames)
		_whiff_move = opponent.pose_move
	if fighter.in_reaction != 0:
		_blocked_frames = 0
		_whiff_frames = 0
	var hit_now := fighter.contact_this_move != 0 and opponent.was_hit_this_move != 0 and opponent.guarded == 0 \
		and (_last_fighter_contact == 0 or (opponent.hit_freeze != 0 and _last_opponent_hit_freeze == 0))
	var blocked_now := fighter.contact_this_move != 0 and opponent.guarded != 0 and _last_fighter_contact == 0
	if (hit_now or blocked_now) and fighter.pose_move != null:
		_pending_attacker = fighter.pose_move
		_pending_victim = opponent.pose_move
		_pending_contact = fighter.pose_frame
		_pending = true
	if _pending and opponent.pose_move != null and opponent.pose_move != _pending_victim \
			and (opponent.in_reaction != 0 or opponent.in_air != 0 or opponent.guarded_prev != 0 or opponent.guard != 0):
		if _pending_attacker != null:
			if PracticeFrameData.formula_known(_pending_attacker, opponent.pose_move):
				data.advantage = PracticeFrameData.formula_advantage(_pending_attacker, opponent.pose_move, _pending_contact)
				data.advantage_known = true
			else:
				data.advantage_known = false
			advantage_serial = next_serial
			next_serial += 1
		_pending = false
	if hit_now:
		data.advantage = live.advantage
		var block_punish := _blocked_frames > 0 \
			and _last_opponent_whiffed == 0 and _last_opponent_in_reaction == 0 and _last_opponent_in_air == 0
		var whiff_punish := not block_punish and _whiff_frames > 0 and _whiff_move != null \
			and opponent.pose_move == _whiff_move \
			and opponent.pose_frame > opponent.pose_move.active_last \
			and _last_opponent_in_reaction == 0 and _last_opponent_in_air == 0
		data.punish = block_punish or whiff_punish
		data.whiff_punish = whiff_punish
		data.counter = opponent.counter_hit != 0
	var contact := _contact(fighter, opponent)
	if contact and not _in_contact:
		data.advantage = live.advantage
	_in_contact = contact
	_last_move = move
	_last_pose_frame = fighter.pose_frame
	_last_fighter_contact = fighter.contact_this_move
	_last_opponent_contact = opponent.contact_this_move
	_last_opponent_hit_freeze = opponent.hit_freeze
	_last_opponent_whiffed = opponent.whiffed
	_last_opponent_in_reaction = opponent.in_reaction
	_last_opponent_in_air = opponent.in_air
	if _blocked_frames > 0:
		_blocked_frames -= 1
	if _whiff_frames > 0:
		_whiff_frames -= 1
	data.status = live.status
	data.distance = live.distance


static func _contact(fighter: FighterState, opponent: FighterState) -> bool:
	return fighter.in_reaction != 0 or opponent.in_reaction != 0 \
		or fighter.in_air != 0 or opponent.in_air != 0 \
		or fighter.hit_freeze != 0 or opponent.hit_freeze != 0 \
		or fighter.contact_this_move != 0 or opponent.contact_this_move != 0
