class_name TimeHistogram
extends RefCounted
## Times in microseconds counted in BUCKET_USEC buckets (the last one takes everything longer),
## with their exact count and sum: the mean and the percentiles of a whole session's steps in a
## fixed memory (a two-hour session in rollback steps a million frames and more).

const BUCKET_USEC := 10
const BUCKETS := 10000                     ## up to 100 ms

var count := 0
var total_usec := 0
var _buckets := PackedInt32Array()


func _init() -> void:
	_buckets.resize(BUCKETS)


func add(usec: int) -> void:
	_buckets[clampi(usec / BUCKET_USEC, 0, BUCKETS - 1)] += 1
	count += 1
	total_usec += usec


## The mean in milliseconds (exact); 0 with nothing counted.
func mean_ms() -> float:
	return total_usec / 1000.0 / count if count > 0 else 0.0


## The time that `fraction` of them do not exceed (0.99: the 99th percentile), in milliseconds, to
## its bucket's lower bound; 0 with nothing counted.
func fraction_ms(fraction: float) -> float:
	if count == 0:
		return 0.0
	var rank := clampi(ceili(fraction * count), 1, count)
	var seen := 0
	for i in BUCKETS:
		seen += _buckets[i]
		if seen >= rank:
			return i * BUCKET_USEC / 1000.0
	return (BUCKETS - 1) * BUCKET_USEC / 1000.0
