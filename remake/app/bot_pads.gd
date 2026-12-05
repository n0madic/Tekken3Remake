class_name BotPads
extends RefCounted
## Random pads for both players (the M2 set-up's `--autoplay`, netplay's self-test): a new
## direction and button set every few frames, never Start or Select (they would pause or leave).

const CHANGE_ODDS := 6                     ## a player's pad changes on one frame in this many

const DIRECTIONS := [0, PadState.LEFT, PadState.RIGHT, PadState.UP, PadState.DOWN]
const BUTTONS := [0, PadState.SQUARE, PadState.TRIANGLE, PadState.CROSS, PadState.CIRCLE]

var rng := RandomNumberGenerator.new()
var _pads := PackedInt32Array([0, 0])


func _init(seed: int) -> void:
	rng.seed = seed


## Both players' words for the next frame.
func next() -> PackedInt32Array:
	for p in 2:
		if rng.randi() % CHANGE_ODDS == 0:
			_pads[p] = (DIRECTIONS[rng.randi() % DIRECTIONS.size()] as int) | (BUTTONS[rng.randi() % BUTTONS.size()] as int)
	return _pads.duplicate()
