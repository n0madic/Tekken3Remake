class_name NetLog
extends RefCounted
## The record of one netplay session (NetSession.log): its configuration, the pad words of both
## players for every simulated frame and this side's checkpoint digests, so a desync can be
## replayed offline on one machine. Little-endian binary: magic "T3NL", version, then the fields
## in the order below.

const MAGIC := 0x4C4E3354                  ## "T3NL" read as a little-endian u32
const VERSION := 4                         ## 4: a session starts at the main menu, EXIT ends it

var protocol := NetProtocol.VERSION
var source := ""
var sim_digest := PackedByteArray()
var code_digest := PackedByteArray()   ## SimCodeDigest of the build that played it
var seed := 0
var rules := 0
var english := false
var progress := PackedByteArray()
var local_player := 0
var delay := 1
var rollback := false                      ## the session predicted (the words are the real ones all the same)
## Per simulated frame: player 1's word, player 2's word (bits 0–15 pad, bit 16 Escape).
var pads := PackedInt32Array()
## Per checkpoint of this side: frame, digest.
var checkpoints := PackedInt64Array()
var end_reason := 0
var end_detail := ""


func frames() -> int:
	return pads.size() / 2


func to_bytes() -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.big_endian = false
	b.put_u32(MAGIC)
	b.put_u16(VERSION)
	b.put_u16(protocol)
	_put_bytes(b, source.to_ascii_buffer())
	_put_bytes(b, sim_digest)
	_put_bytes(b, code_digest)
	b.put_u32(seed & NetProtocol.U32_MASK)
	b.put_u32(rules & NetProtocol.U32_MASK)
	b.put_u8(1 if english else 0)
	_put_bytes(b, progress)
	b.put_u8(local_player)
	b.put_u8(delay)
	b.put_u8(1 if rollback else 0)
	b.put_u32(frames())
	for i in frames() * 2:
		b.put_u32(pads[i])
	b.put_u32(checkpoints.size() / 2)
	for i in checkpoints.size():
		b.put_64(checkpoints[i])
	b.put_u8(end_reason)
	_put_bytes(b, end_detail.to_utf8_buffer())
	return b.data_array


## The log in `bytes`, or null when they are not a complete log of this version.
static func from_bytes(bytes: PackedByteArray) -> NetLog:
	var b := StreamPeerBuffer.new()
	b.big_endian = false
	b.data_array = bytes
	if bytes.size() < 8 or b.get_u32() != MAGIC or b.get_u16() != VERSION:
		return null
	var result := NetLog.new()
	result.protocol = b.get_u16()
	var source: Variant = _get_bytes(b)
	var digest: Variant = _get_bytes(b)
	var code: Variant = _get_bytes(b)
	if source == null or digest == null or code == null or b.get_available_bytes() < 9:
		return null
	result.source = (source as PackedByteArray).get_string_from_ascii()
	result.sim_digest = digest as PackedByteArray
	result.code_digest = code as PackedByteArray
	result.seed = b.get_u32()
	result.rules = b.get_u32()
	result.english = b.get_u8() == 1
	var progress: Variant = _get_bytes(b)
	if progress == null or b.get_available_bytes() < 7:
		return null
	result.progress = progress as PackedByteArray
	result.local_player = b.get_u8()
	result.delay = b.get_u8()
	result.rollback = b.get_u8() == 1
	var frame_count := b.get_u32()
	if b.get_available_bytes() < frame_count * 8 + 4:
		return null
	result.pads.resize(frame_count * 2)
	for i in frame_count * 2:
		result.pads[i] = b.get_u32()
	var count := b.get_u32()
	if b.get_available_bytes() < count * 16 + 1:
		return null
	result.checkpoints.resize(count * 2)
	for i in count * 2:
		result.checkpoints[i] = b.get_64()
	result.end_reason = b.get_u8()
	var detail: Variant = _get_bytes(b)
	if detail == null or b.get_available_bytes() != 0:
		return null
	result.end_detail = (detail as PackedByteArray).get_string_from_utf8()
	return result


## Writes the log to `path` (its directory created); returns the error.
func save(path: String) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if err != OK:
		return err
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(to_bytes())
	file.close()
	return OK


static func _put_bytes(b: StreamPeerBuffer, bytes: PackedByteArray) -> void:
	b.put_u32(bytes.size())
	b.put_data(bytes)


## A length-prefixed byte string, or null when the buffer ends first.
static func _get_bytes(b: StreamPeerBuffer) -> Variant:
	if b.get_available_bytes() < 4:
		return null
	var size := b.get_u32()
	if b.get_available_bytes() < size:
		return null
	return b.get_data(size)[1] as PackedByteArray
