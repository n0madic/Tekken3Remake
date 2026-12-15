extends SceneTree
## Standalone smoke test: godot --headless --path remake --script res://tests/neat_smoke.gd
const Population = preload("res://core/ai/neat_population.gd")
const Arcade = preload("res://app/neat_arcade.gd")
var failures := 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		printerr("NEAT FAIL: " + message)

func _initialize() -> void:
	var a := Population.new(12345)
	var b := Population.new(12345)
	var input := PackedFloat32Array([1.0, 0.5, 0.2, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0])
	check(a.evaluate(a.current(), input) == b.evaluate(b.current(), input), "same seed yields same outputs")
	check(a.evaluate(a.current(), input).size() == Population.OUTPUTS, "output count")
	for i in Population.SIZE * 8:
		var score := float(i % Population.SIZE) - 12.0
		a.record(score)
		b.record(score)
	check(a.generation == 8 and a.cursor == 0, "generation and cursor")
	check(a.champion_score == 11.0, "champion preserves best fitness")
	check(a.snapshot() == b.snapshot(), "deterministic evolution")
	check(a.next_node > Population.FIRST_HIDDEN, "node splitting occurred")
	check(a.population.size() == Population.SIZE, "population size stays constant")
	var c := Population.new(987)
	# Round trip through Godot's local, object-free binary format.
	var serialized := var_to_bytes(a.snapshot())
	var restored: Variant = bytes_to_var(serialized)
	check(restored is Dictionary, "checkpoint decoded")
	if restored is Dictionary:
		check(c.restore(restored as Dictionary), "checkpoint restored")
		check(a.snapshot() == c.snapshot(), "checkpoint preserves population and RNG")
		check(a.evaluate(a.best(), input) == c.evaluate(c.best(), input), "champion inference survives reload")
		for i in Population.SIZE:
			a.record(float(i))
			c.record(float(i))
		check(a.snapshot() == c.snapshot(), "resumed evolution is deterministic")
	check(not c.restore({}), "invalid checkpoint rejected")
	for g in a.population:
		var output := a.evaluate(g, input)
		for value in output:
			check(is_finite(value) and absf(value) <= 1.0, "finite bounded activation")
	var arcade := Arcade.new(42, false)
	check(arcade.agent.side == 0 and arcade.agent.training, "Arcade uses NEAT on player one")
	var initial := arcade.agent.arcade_difficulty
	for i in 20:
		arcade.agent.record_arcade_result(1.0)
	check(arcade.agent.arcade_difficulty > initial, "winning increases COM difficulty")
	var high := arcade.agent.arcade_difficulty
	for i in 40:
		arcade.agent.record_arcade_result(0.0)
	check(arcade.agent.arcade_difficulty < high, "losing reduces COM difficulty")
	check(arcade.agent.arcade_matches == 60, "curriculum counts results")
	check(Arcade.com_parameters(-1.0, -9) == Vector2i(0, 0), "COM minimum bounds")
	check(Arcade.com_parameters(2.0, 100) == Vector2i(2, 9), "COM maximum bounds")
	if failures == 0:
		print("NEAT smoke checks passed")
	quit(0 if failures == 0 else 1)
