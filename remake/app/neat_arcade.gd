extends RefCounted
## Offline PlayStation Arcade autoplay. The NEAT policy occupies the human's pad;
## the original COM, ladder, bosses, round logic and transitions remain intact.

const Opponent = preload("res://app/neat_opponent.gd")
var agent: Opponent
var rng := RandomNumberGenerator.new()
var _pulse_frame := 0
var _selection := -1
var _retry_stage := -1
var _retries := 0
var _live := false
var _was_fight := false
var _last_load := -1
var _last_pick := -1
var _level := 0
var _group := 0

func _init(seed_value: int, persistent: bool) -> void:
	agent = Opponent.new(true, seed_value, persistent)
	agent.side = 0
	agent.arcade_training = true
	rng.seed = seed_value ^ 0xACAD
	# Older checkpoints already contain learned weights, but no curriculum history.
	if agent.arcade_matches == 0 and not agent.engine.champion.is_empty():
		agent.arcade_difficulty = clampf(0.15 + maxf(0.0, agent.engine.champion_score) / 1000.0, 0.15, 0.45)

func _pulse(word: int) -> int:
	return word if _pulse_frame % 12 == 0 else 0

func _choose_cell(g: GameFlow) -> int:
	var cells: Array[int] = []
	var alternate: Array[int] = []
	for i in CharacterSelect.CELL_COUNT:
		var key := g.select.cell_key(i)
		if key < 0 or key >= CharacterSelect.NO_CELL:
			continue
		cells.append(i)
		if key != _last_pick:
			alternate.append(i)
	if not alternate.is_empty():
		cells = alternate
	return -1 if cells.is_empty() else cells[rng.randi_range(0, cells.size() - 1)]

static func com_parameters(difficulty: float, stage: int) -> Vector2i:
	var d := clampf(difficulty, 0.0, 1.0)
	return Vector2i(mini(2, floori(d * 3.0)), clampi(roundi(d * 7.0) + clampi(stage / 3, 0, 2), 0, 9))

func _apply_com(g: GameFlow) -> void:
	# The real CPU tables have difficulty groups 0..2 and levels 0..9.
	var params := com_parameters(agent.arcade_difficulty, g.region.fight_index)
	_group = params.x
	_level = params.y
	g.fight.ai_difficulty = _group
	g.fight.ai_level = _level

func pads(g: GameFlow, physical: PackedInt32Array) -> PackedInt32Array:
	_pulse_frame += 1
	_was_fight = false
	# Human intervention can pause/resume an active match; never let player 2 join.
	if g.state == GameFlow.State.FIGHT and g.sub == MatchFlow.Sub.FIGHT and (g.pause_menu_open() or g.fight.paused_player != 0):
		return PackedInt32Array([physical[0], 0])
	var word := 0
	match g.state:
		GameFlow.State.TITLE, GameFlow.State.ENBU, GameFlow.State.RANKING, GameFlow.State.ENDING:
			word = _pulse(PadState.START)
		GameFlow.State.MENU:
			_live = false
			_selection = -1
			_retry_stage = -1
			_retries = 0
			if g.sub == 1:
				for i in g.menu.entries.size():
					if g.menu.entries[i].entry.mode == GameMode.ARCADE:
						g.progress.menu_cursor = i
						break
				g.progress.quick_select = 0
				g.progress.character_change = 0
				g.progress.round_time = 2
				g.progress.fight_count = 1
				word = _pulse(PadState.START)
		GameFlow.State.SELECT:
			if g.region.mode == GameMode.ARCADE and g.sub == 1:
				if g.select.r32(0, CharacterSelect.R_STATE) == CharacterSelect.CHOOSING:
					if _selection < 0:
						_selection = _choose_cell(g)
						if _selection >= 0:
							_last_pick = g.select.cell_key(_selection)
							Log.info("NEAT Arcade: selected fighter id %d" % _last_pick)
					if _selection >= 0:
						g.select.w32(0, CharacterSelect.R_CELL, _selection)
						word = _pulse(PadState.SQUARE)
				else:
					word = _pulse(PadState.START)
			elif g.sub == 0:
				_selection = -1
		GameFlow.State.FIGHT:
			if g.region.mode != GameMode.ARCADE:
				word = _pulse(PadState.START)
			else:
				match g.sub:
					MatchFlow.Sub.ROUND_START:
						_apply_com(g)
						if not _live:
							agent.begin_match()
							_live = true
						if _last_load != g.sim.loads:
							_last_load = g.sim.loads
							Log.info("NEAT Arcade: stage %d, COM group %d level %d" % [g.region.fight_index + 1, _group, _level])
					MatchFlow.Sub.FIGHT:
						_was_fight = _live
						word = agent.pad(g.fight)
						if g.fight.round_state > RoundState.FIGHT:
							word = _pulse(PadState.START)
						if physical[0] & PadState.START:
							word = PadState.START
					MatchFlow.Sub.CONTINUE_START, MatchFlow.Sub.CONTINUE:
						# Two retries per stage, then let Game Over start a new random run.
						if _retry_stage != g.region.fight_index:
							_retry_stage = g.region.fight_index
							_retries = 0
						if _retries < 2:
							word = _pulse(PadState.START)
						else:
							word = _pulse(PadState.SQUARE)
					MatchFlow.Sub.OGRE:
						word = _pulse(PadState.START)
	# Use the standard physical pad mapping; the automated session has its own fresh card.
	return PackedInt32Array([word, 0])

func after_step(g: GameFlow, prior_sub: int, prior_state: int) -> void:
	if _was_fight:
		agent.observe(g.fight)
		# Ordinary round transitions keep the same genome. Ogre's transformation
		# is also a continuation, not a completed match.
		var ended := g.state != GameFlow.State.FIGHT or g.sub in [
			MatchFlow.Sub.NEXT_FIGHT, MatchFlow.Sub.CONTINUE_START, MatchFlow.Sub.GAME_OVER_START]
		if ended and g.fight.match_result != 0:
			agent.finish(g.fight)
			_live = false
		elif g.state != GameFlow.State.FIGHT or g.sub == MatchFlow.Sub.EXIT:
			_live = false
	if prior_state == GameFlow.State.FIGHT and prior_sub == MatchFlow.Sub.CONTINUE and g.state == GameFlow.State.FIGHT and g.sub == MatchFlow.Sub.NEXT_FIGHT:
		_retries += 1
	# MatchFlow's True Ogre setup loads fresh CPU parameters on the next round.
	if g.state == GameFlow.State.FIGHT and g.region.mode == GameMode.ARCADE and g.sub == MatchFlow.Sub.ROUND_START:
		_apply_com(g)

func status() -> String:
	return agent.status() + " | group %d level %d" % [_group, _level]
