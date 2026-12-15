extends RefCounted
## Opt-in player-2 pad controller. Training uses the original CPU on player 1; play
## uses a frozen champion and adjusts reaction speed/noise only between matches.

const Population = preload("res://core/ai/neat_population.gd")
const SAVE := "user://neat_population.dat"
const VERSION := 1
const ACTIONS := [0, 1, 2, PadState.DOWN, PadState.UP, PadState.SQUARE,
	PadState.TRIANGLE, PadState.CROSS, PadState.CIRCLE, 1 | PadState.SQUARE,
	2 | PadState.TRIANGLE, PadState.DOWN | PadState.CROSS, PadState.SQUARE | PadState.CROSS]

var engine: Population
var training := false
var side := 1
var arcade_training := false
var arcade_difficulty := 0.15
var arcade_skill := 0.5
var arcade_matches := 0
var persistent := true
var difficulty := 0.5
var skill := 0.5
var frames := 0
var score := 0.0
var _decision_left := 0
var _action := 0
var _last_hit := -1000
var _last_guard := false
var _active := false
var _old_health := 0.0
var _old_enemy := 0.0
var _old_dist := 0
var _old_round := 0
var _old_clock := 0
var _word := 0
var _last_word := 0
var _rng := RandomNumberGenerator.new()

func _init(train: bool, seed_value: int, save_enabled: bool) -> void:
	training = train
	persistent = save_enabled
	engine = Population.new(seed_value)
	_rng.seed = seed_value ^ 0x51A7
	if persistent:
		_load()

func begin_match() -> void:
	frames = 0
	score = 0.0
	_decision_left = 0
	_action = 0
	_last_hit = -1000
	_last_guard = false
	_active = false
	_last_word = 0

static func _health(f: FighterState) -> float:
	return clampf(float(f.health) / float(maxi(1, f.health_max)), 0.0, 1.0)

static func _combat(f: FightState) -> bool:
	return f.round_state == RoundState.FIGHT and f.pause_shown == 0 and f.paused_player == 0 and f.replay_playing == 0 and f.freeze == 0 and f.no_damage == 0

func pad(f: FightState) -> int:
	_active = _combat(f)
	if not _active:
		_decision_left = 0
		_last_word = 0
		return 0
	var self_f := f.fighters[side]
	var enemy := f.fighters[1 - side]
	_old_health = _health(self_f)
	_old_enemy = _health(enemy)
	_old_dist = f.fighter_distance
	_old_round = f.rounds_played
	_old_clock = f.fight_clock
	if _decision_left <= 0:
		var features := PackedFloat32Array([_old_health, _old_enemy,
			clampf(float(_old_dist) / 3500.0, 0.0, 1.0),
			1.0 if enemy.attack != 0 else 0.0,
			1.0 if self_f.in_reaction != 0 else 0.0,
			1.0 if enemy.in_reaction != 0 else 0.0,
			1.0 if self_f.in_air != 0 else 0.0,
			1.0 if enemy.in_air != 0 else 0.0, 1.0])
		var outputs := engine.evaluate(engine.current() if training else engine.best(), features)
		_action = 0
		for i in range(1, outputs.size()):
			if outputs[i] > outputs[_action]:
				_action = i
		if not training and _rng.randf() < lerpf(0.40, 0.02, difficulty):
			_action = _rng.randi_range(0, ACTIONS.size() - 1)
		_decision_left = 4 if training else roundi(lerpf(12.0, 2.0, difficulty))
	_decision_left -= 1
	var raw := int(ACTIONS[_action])
	var forward := PadState.RIGHT if self_f.screen_x < enemy.screen_x else PadState.LEFT
	var back := PadState.LEFT if forward == PadState.RIGHT else PadState.RIGHT
	_word = raw & ~3
	if raw & 1:
		_word |= forward
	if raw & 2:
		_word |= back
	# A released frame between repeated face-button decisions permits fresh presses.
	if _decision_left == 0 and (_last_word & _word & PadState.FACE_BUTTONS) != 0:
		_word &= ~PadState.FACE_BUTTONS
	_last_word = _word
	return _word

func observe(f: FightState) -> void:
	if not _active or f.rounds_played != _old_round or f.replay_playing != 0:
		return
	var me := f.fighters[side]
	var enemy := f.fighters[1 - side]
	var dealt := maxf(0.0, _old_enemy - _health(enemy))
	var taken := maxf(0.0, _old_health - _health(me))
	if f.fight_clock <= _old_clock and dealt == 0.0 and taken == 0.0:
		return
	frames += 1
	score += dealt * 100.0 - taken * 75.0
	if dealt > 0.0:
		if frames - _last_hit <= 45:
			score += dealt * 20.0
		_last_hit = frames
	var guarding := me.guarded != 0
	if guarding and not _last_guard:
		score += 0.25
	_last_guard = guarding
	if _old_dist > 1500 and f.fighter_distance < _old_dist:
		score += minf(float(_old_dist - f.fighter_distance) / 4000.0, 0.03)
	if _word == 0 and dealt == 0.0:
		score -= 0.012
	# Survival is intentionally tiny relative to damage and winning.
	if frames <= 3600:
		score += 0.001 * _health(me)

func finish(f: FightState) -> void:
	if frames == 0 or f.match_result == 0:
		return
	var result := f.match_result
	var fitness := score + 35.0 * float(f.fighters[side].round_wins - f.fighters[1 - side].round_wins)
	if result == side + 1:
		fitness += 100.0
	elif result == 2 - side:
		fitness -= 60.0
	if training:
		engine.record(fitness)
		if arcade_training:
			var won := 1.0 if result == side + 1 else (0.5 if result == 3 else 0.0)
			record_arcade_result(won)
	else:
		var player_result := 1.0 if result == 1 else (0.0 if result == 2 else 0.5)
		skill = lerpf(skill, player_result, 0.2)
		difficulty = clampf(difficulty + clampf((skill - 0.5) * 0.20, -0.08, 0.08), 0.0, 1.0)
	if persistent:
		_save()
	Log.info("NEAT: fitness %.2f, generation %d, next genome %d/%d, difficulty %.2f" %
		[fitness, engine.generation, engine.cursor + 1, Population.SIZE, difficulty])

func record_arcade_result(won: float) -> void:
	arcade_skill = lerpf(arcade_skill, clampf(won, 0.0, 1.0), 0.18)
	arcade_difficulty = clampf(arcade_difficulty + clampf((arcade_skill - 0.5) * 0.12, -0.05, 0.05), 0.0, 1.0)
	arcade_matches += 1

func status() -> String:
	if arcade_training:
		return "NEAT Arcade | gen %d | genome %d/%d | fitness %.1f | COM %d%% | matches %d" % [engine.generation, engine.cursor + 1, Population.SIZE, score, arcade_difficulty * 100.0, arcade_matches]
	return "NEAT %s | gen %d | genome %d/%d | fitness %.1f | difficulty %.0f%%" % [
		"training" if training else "play", engine.generation, engine.cursor + 1, Population.SIZE, score, difficulty * 100.0]

func _read(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 16 * 1024 * 1024:
		return false
	var raw: Variant = file.get_var(false)
	if not raw is Dictionary:
		return false
	var data: Dictionary = raw as Dictionary
	if int(data.get("version", -1)) != VERSION or not data.get("engine") is Dictionary:
		return false
	if not engine.restore(data["engine"] as Dictionary):
		return false
	difficulty = clampf(float(data.get("difficulty", 0.5)), 0.0, 1.0)
	skill = clampf(float(data.get("skill", 0.5)), 0.0, 1.0)
	arcade_difficulty = clampf(float(data.get("arcade_difficulty", 0.15)), 0.0, 1.0)
	arcade_skill = clampf(float(data.get("arcade_skill", 0.5)), 0.0, 1.0)
	arcade_matches = maxi(0, int(data.get("arcade_matches", 0)))
	_rng.state = int(data.get("play_rng", _rng.state))
	return true

func _load() -> void:
	if _read(SAVE):
		return
	if _read(SAVE + ".bak"):
		Log.warning("NEAT: recovered backup checkpoint")
	elif FileAccess.file_exists(SAVE):
		Log.warning("NEAT: checkpoint invalid; starting new population")

func _save() -> void:
	var temp := SAVE + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		Log.warning("NEAT: could not open checkpoint")
		return
	file.store_var({"version": VERSION, "engine": engine.snapshot(), "difficulty": difficulty,
		"skill": skill, "play_rng": _rng.state, "arcade_difficulty": arcade_difficulty,
		"arcade_skill": arcade_skill, "arcade_matches": arcade_matches}, false)
	file.flush()
	var err := file.get_error()
	file.close()
	if err != OK:
		Log.warning("NEAT: checkpoint write failed")
		return
	var path := ProjectSettings.globalize_path(SAVE)
	var backup := ProjectSettings.globalize_path(SAVE + ".bak")
	var pending := ProjectSettings.globalize_path(temp)
	if FileAccess.file_exists(SAVE):
		# Keep a known valid backup rather than replacing it with a corrupt primary.
		var primary := FileAccess.open(SAVE, FileAccess.READ)
		var prior: Variant = null
		if primary != null and primary.get_length() <= 16 * 1024 * 1024:
			prior = primary.get_var(false)
			primary.close()
		var valid := false
		if prior is Dictionary:
			var previous: Dictionary = prior as Dictionary
			if int(previous.get("version", -1)) == VERSION and previous.get("engine") is Dictionary:
				var probe := Population.new(1)
				valid = probe.restore(previous["engine"] as Dictionary)
		if valid:
			if DirAccess.rename_absolute(path, backup) != OK:
				Log.warning("NEAT: backup rotation failed; keeping primary")
				return
		else:
			if DirAccess.remove_absolute(path) != OK:
				Log.warning("NEAT: could not replace invalid primary")
				return
	if DirAccess.rename_absolute(pending, path) != OK:
		Log.warning("NEAT: checkpoint rename failed; backup retained")
