class_name FnvHash
extends RefCounted
## A running FNV-style hash of integers, kept to 48 bits so that a test table, a message and a
## network packet hold it exactly. Used for the effect pool's characterization hashes
## (tests/support/effect_pool_hash.gd) and the netplay state digest (StateDigest).

const OFFSET := 0x811C9DC5
const PRIME := 0x100000001B3
const MASK := 0xFFFFFFFFFFFF

var value := OFFSET


func mix(v: int) -> void:
	value = ((value ^ v) * PRIME) & MASK


func mix_ints(values: PackedInt32Array) -> void:
	mix(values.size())
	for v: int in values:
		mix(v)


## The bytes four at a time (little-endian words), the size first.
func mix_bytes(bytes: PackedByteArray) -> void:
	mix(bytes.size())
	var whole := bytes.size() & ~3
	for v: int in bytes.slice(0, whole).to_int32_array():
		mix(v)
	for i in range(whole, bytes.size()):
		mix(bytes[i])
