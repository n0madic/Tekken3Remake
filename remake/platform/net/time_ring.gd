class_name TimeRing
extends RefCounted
## The latest times of an event, each with a count (a fixed number of entries, the oldest dropped),
## to sum those in a recent span: a netplay session's packets at its end.

var _times := PackedInt64Array()
var _counts := PackedInt32Array()
var _added := 0


func _init(slots: int) -> void:
	_times.resize(slots)
	_counts.resize(slots)


func add(t: int, count := 1) -> void:
	var i := _added % _times.size()
	_times[i] = t
	_counts[i] = count
	_added += 1


## The counts of the entries kept that are later than `t`.
func count_after(t: int) -> int:
	var n := 0
	for i in mini(_added, _times.size()):
		if _times[i] > t:
			n += _counts[i]
	return n
