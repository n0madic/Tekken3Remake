extends SceneTree
## Standalone smoke test: godot --headless --path remake --script res://tests/neat_smoke.gd
const Population = preload("res://core/ai/neat_population.gd")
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
	if failures == 0:
		print("NEAT smoke checks passed")
	quit(0 if failures == 0 else 1)
