extends RefCounted
## Feed-forward NEAT: historical edge/split markings, topology mutation, compatibility
## species, fitness sharing, crossover and champion preservation. No game-state dependency.

const INPUTS := 9
const OUTPUTS := 13
const FIRST_HIDDEN := INPUTS + OUTPUTS
const SIZE := 24
const MAX_EDGES := 256
const THRESHOLD := 1.4

var rng := RandomNumberGenerator.new()
var generation := 0
var cursor := 0
var population: Array[Dictionary] = []
var champion: Dictionary = {}
var champion_score := -1.0e20
var marks: Dictionary = {}
var splits: Dictionary = {}
var ranks: Dictionary = {}
var next_node := FIRST_HIDDEN
var next_mark := 0

func _init(seed_value: int = 1) -> void:
	rng.seed = seed_value
	for n in FIRST_HIDDEN:
		ranks[n] = 0.0 if n < INPUTS else 1.0
	for i in SIZE:
		var edges: Dictionary = {}
		for a in INPUTS:
			for b in range(INPUTS, FIRST_HIDDEN):
				if rng.randf() < 0.25 or a == INPUTS - 1:
					edges[_mark(a, b)] = [a, b, rng.randf_range(-1.0, 1.0), true]
		population.append({"edges": edges, "score": 0.0})

func _mark(a: int, b: int) -> int:
	var key := "%d:%d" % [a, b]
	if not marks.has(key):
		marks[key] = next_mark
		next_mark += 1
	return int(marks[key])

func _nodes(edges: Dictionary) -> Array[int]:
	var nodes: Array[int] = []
	for n in FIRST_HIDDEN:
		nodes.append(n)
	for item: Array in edges.values():
		for n: int in [int(item[0]), int(item[1])]:
			if not nodes.has(n):
				nodes.append(n)
	nodes.sort_custom(func(a: int, b: int) -> bool:
		var ra := float(ranks[a])
		var rb := float(ranks[b])
		return a < b if ra == rb else ra < rb)
	return nodes

func evaluate(genome: Dictionary, features: PackedFloat32Array) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(OUTPUTS)
	if features.size() != INPUTS:
		return result
	var edges: Dictionary = genome["edges"] as Dictionary
	var values: Dictionary = {}
	for n in INPUTS:
		values[n] = features[n]
	for n in _nodes(edges):
		if n < INPUTS:
			continue
		var total := 0.0
		for e: Array in edges.values():
			if bool(e[3]) and int(e[1]) == n:
				total += float(values.get(int(e[0]), 0.0)) * float(e[2])
		values[n] = tanh(total)
	for n in OUTPUTS:
		result[n] = float(values[INPUTS + n])
	return result

func _mutate(genome: Dictionary) -> void:
	var edges: Dictionary = genome["edges"] as Dictionary
	for e: Array in edges.values():
		if rng.randf() < 0.85:
			e[2] = clampf(float(e[2]) + rng.randfn(0.0, 0.35), -5.0, 5.0)
		if rng.randf() < 0.02:
			e[3] = not bool(e[3])
	if edges.size() < MAX_EDGES and rng.randf() < 0.25:
		var nodes := _nodes(edges)
		for attempt in 20:
			var a := nodes[rng.randi_range(0, nodes.size() - 1)]
			var b := nodes[rng.randi_range(0, nodes.size() - 1)]
			if float(ranks[a]) >= float(ranks[b]):
				continue
			var mark := _mark(a, b)
			if not edges.has(mark):
				edges[mark] = [a, b, rng.randf_range(-1.0, 1.0), true]
				break
	if edges.size() + 2 > MAX_EDGES or rng.randf() >= 0.12:
		return
	var enabled: Array[int] = []
	for mark: int in edges:
		var edge: Array = edges[mark] as Array
		if bool(edge[3]):
			enabled.append(mark)
	if enabled.is_empty():
		return
	var old := enabled[rng.randi_range(0, enabled.size() - 1)]
	var e: Array = edges[old] as Array
	var a := int(e[0])
	var b := int(e[1])
	var rank := (float(ranks[a]) + float(ranks[b])) * 0.5
	if rank <= float(ranks[a]) or rank >= float(ranks[b]):
		return
	if not splits.has(old):
		splits[old] = next_node
		ranks[next_node] = rank
		next_node += 1
	var node := int(splits[old])
	e[3] = false
	edges[_mark(a, node)] = [a, node, 1.0, true]
	edges[_mark(node, b)] = [node, b, float(e[2]), true]

func _distance(a: Dictionary, b: Dictionary) -> float:
	var ea: Dictionary = a["edges"] as Dictionary
	var eb: Dictionary = b["edges"] as Dictionary
	var shared := 0
	var delta := 0.0
	for mark: int in ea:
		if eb.has(mark):
			var x: Array = ea[mark] as Array
			var y: Array = eb[mark] as Array
			shared += 1
			delta += absf(float(x[2]) - float(y[2]))
	var unmatched := ea.size() + eb.size() - 2 * shared
	return 2.0 * float(unmatched) / float(maxi(1, maxi(ea.size(), eb.size()))) + 0.5 * delta / float(maxi(1, shared))

func _cross(a: Dictionary, b: Dictionary) -> Dictionary:
	if float(b["score"]) > float(a["score"]):
		return _cross(b, a)
	var ea: Dictionary = a["edges"] as Dictionary
	var eb: Dictionary = b["edges"] as Dictionary
	var child: Dictionary = {}
	for mark: int in ea:
		var x: Array = ea[mark] as Array
		var selected := x
		if eb.has(mark):
			var y: Array = eb[mark] as Array
			if rng.randf() < 0.5:
				selected = y
			selected = selected.duplicate()
			if not bool(x[3]) or not bool(y[3]):
				selected[3] = rng.randf() >= 0.75
		child[mark] = selected.duplicate()
	return {"edges": child, "score": 0.0}

func current() -> Dictionary:
	return population[cursor]

func best() -> Dictionary:
	return current() if champion.is_empty() else champion

func record(score: float) -> void:
	if not is_finite(score):
		return
	population[cursor]["score"] = score
	if score > champion_score:
		champion_score = score
		champion = current().duplicate(true)
	cursor += 1
	if cursor == SIZE:
		_evolve()

func _evolve() -> void:
	population.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))
	var species: Array[Array] = []
	for genome in population:
		var assigned := false
		for group in species:
			if _distance(genome, group[0] as Dictionary) < THRESHOLD:
				group.append(genome)
				assigned = true
				break
		if not assigned:
			species.append([genome])
	var floor_score := float(population[SIZE - 1]["score"])
	var weights := PackedFloat32Array()
	var total := 0.0
	for group in species:
		var weight := 0.0
		for member: Dictionary in group:
			weight += float(member["score"]) - floor_score + 0.01
		weight /= float(group.size())
		total += weight
		weights.append(total)
	var next: Array[Dictionary] = []
	var elite: Dictionary = population[0].duplicate(true)
	elite["score"] = 0.0
	next.append(elite)
	while next.size() < SIZE:
		var draw := rng.randf() * total
		var index := 0
		while index < weights.size() - 1 and draw > weights[index]:
			index += 1
		var group := species[index]
		var pool := maxi(1, ceili(float(group.size()) * 0.5))
		var a: Dictionary = group[rng.randi_range(0, pool - 1)] as Dictionary
		var b: Dictionary = group[rng.randi_range(0, pool - 1)] as Dictionary
		var child := _cross(a, b)
		_mutate(child)
		next.append(child)
	population = next
	cursor = 0
	generation += 1

func snapshot() -> Dictionary:
	return {"population": population, "champion": champion, "champion_score": champion_score,
		"generation": generation, "cursor": cursor, "marks": marks, "splits": splits,
		"ranks": ranks, "next_node": next_node, "next_mark": next_mark,
		"seed": rng.seed, "rng_state": rng.state}

## Checkpoint is local trusted data; reject unsupported shape before replacing state.
func restore(data: Dictionary) -> bool:
	for key: String in ["population", "champion", "champion_score", "generation", "cursor", "marks",
			"splits", "ranks", "next_node", "next_mark", "seed", "rng_state"]:
		if not data.has(key):
			return false
	if not data["population"] is Array or not data["champion"] is Dictionary:
		return false
	for key: String in ["marks", "splits", "ranks"]:
		if not data[key] is Dictionary:
			return false
	var saved: Array = data["population"] as Array
	var saved_cursor := int(data["cursor"])
	if saved.size() != SIZE or saved_cursor < 0 or saved_cursor >= SIZE:
		return false
	var saved_ranks: Dictionary = data["ranks"] as Dictionary
	for n in FIRST_HIDDEN:
		if not saved_ranks.has(n):
			return false
	var all_genomes := saved.duplicate()
	var saved_champion: Dictionary = data["champion"] as Dictionary
	if not saved_champion.is_empty():
		all_genomes.append(saved_champion)
	for item: Variant in all_genomes:
		if not item is Dictionary:
			return false
		var g: Dictionary = item as Dictionary
		if not g.get("edges") is Dictionary or not g.has("score"):
			return false
		var edges: Dictionary = g["edges"] as Dictionary
		if edges.size() > MAX_EDGES:
			return false
		for raw: Variant in edges.values():
			if not raw is Array:
				return false
			var e: Array = raw as Array
			if e.size() != 4 or not saved_ranks.has(e[0]) or not saved_ranks.has(e[1]):
				return false
			if float(saved_ranks[e[0]]) >= float(saved_ranks[e[1]]) or not is_finite(float(e[2])):
				return false
	population.assign(saved)
	champion = saved_champion
	champion_score = float(data["champion_score"])
	generation = int(data["generation"])
	cursor = saved_cursor
	marks = data["marks"] as Dictionary
	splits = data["splits"] as Dictionary
	ranks = saved_ranks
	next_node = int(data["next_node"])
	next_mark = int(data["next_mark"])
	rng.seed = int(data["seed"])
	rng.state = int(data["rng_state"])
	return true
