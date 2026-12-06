class_name TimeHistogram
extends RefCounted
## Times in microseconds counted in buckets of `bucket_usec` (the last one takes everything longer),
## with their exact count and sum: the mean and the percentiles of a whole session's steps or round
## trips in a fixed memory (a two-hour session in rollback steps a million frames and more).

const BUCKET_USEC := 10                    ## the default: a frame's steps and copies
const BUCKETS := 10000                     ## up to 100 ms

var count := 0
var total_usec := 0
var bucket_usec := BUCKET_USEC
var _buckets := PackedInt32Array()


func _init(width_usec := BUCKET_USEC, buckets := BUCKETS) -> void:
	bucket_usec = width_usec
	_buckets.resize(buckets)


func add(usec: int) -> void:
	_buckets[clampi(usec / bucket_usec, 0, _buckets.size() - 1)] += 1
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
	for i in _buckets.size():
		seen += _buckets[i]
		if seen >= rank:
			return i * bucket_usec / 1000.0
	return (_buckets.size() - 1) * bucket_usec / 1000.0
