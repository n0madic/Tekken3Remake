class_name EffectPoolHash
extends RefCounted
## A running hash of the effect pool after each simulated frame: a
## characterization, not a proof against the game. No trace holds the objects' fields (the shared `rand()`
## guards their draws and the hit segments their reach), so what the presentation reads from them (model,
## flipbook frame, position, counters) is guarded only by this. A change that is meant to move the pool has
## to move the hashes with it (tests/support/effect_pool_hashes.gd); one that is not must leave them as they are.

var value: int:
	get:
		return _hash.value

var _hash := FnvHash.new()


func add(pool: EffectPool) -> void:
	pool.mix_into(_hash)
