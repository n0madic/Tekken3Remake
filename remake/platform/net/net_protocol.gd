class_name NetProtocol
extends RefCounted
## The binary messages of netplay (delay-based lockstep and rollback, remake-plan.md): little-endian
## fields written with `PackedByteArray.encode_*`, never Variants. Every packet starts with the
## magic "T3NP", the protocol version (u16) and the message type (u8); that header keeps its
## layout in every version, so a peer of another version is recognised (`peek_version`) rather
## than taken for garbage. The decoders check every length and range and return null on any
## malformed packet; nothing of a peer's packet is trusted before it decodes.

const VERSION := 5                         ## 5: a session is the whole game from the main menu
const MAGIC := 0x504E3354                  ## "T3NP" read as a little-endian u32
const HEADER_SIZE := 7
## Message types.
const HELLO := 1
const START := 2
const READY := 3
const INPUT := 4
const BYE := 5

const SOURCE_MAX := 16                     ## characters of `manifest.source`, printable ASCII
const DIGEST_SIZE := 32                    ## SHA-256 of the converted data (SimDataDigest) or code (SimCodeDigest)
const PROGRESS_SIZE := GameProgress.SAVE_BLOCK + GameProgress.RECORDS_SIZE  ## GameProgress.save_data()
const MAX_DELAY := 8                       ## input delay in frames
## Frames a side's live flow may run past the last frame with both words (rollback's window): as
## many as the state copy's replay ring window covers.
const MAX_PREDICTION := StateCopy.MAX_PREDICTION
const MAX_INPUT_FRAMES := 64               ## frames of one INPUT
const PAD_MASK := 0xFFFF
const ESCAPE_BIT := 0x10000                ## the Escape key in an input word (the pause menu's exit)
const WORD_MASK := PAD_MASK | ESCAPE_BIT
const U32_MASK := 0xFFFFFFFF
const NO_CHECKPOINT := U32_MASK            ## INPUT's checkpoint frame when there is none yet

const _HELLO_FIXED := HEADER_SIZE + 1 + 4 * DIGEST_SIZE + 1
const _START_SIZE := HEADER_SIZE + 4 + 1 + 1 + 4 + PROGRESS_SIZE + 1
const _READY_SIZE := HEADER_SIZE + 8
const _INPUT_FIXED := HEADER_SIZE + 4 + 4 + 1 + 4 + 4 + 4 + 4 + 8
const _BYE_SIZE := HEADER_SIZE + 1


## A decoded message; `type` is one of the message type constants.
class Message:
	extends RefCounted
	var type := 0


## Sent by both sides once connected: what must match before a session can start.
class Hello:
	extends Message
	var source := ""                       ## manifest.source: the release converted from
	var sim_digest := PackedByteArray()    ## of the data the simulation reads
	var ja_digest := PackedByteArray()     ## of the Japanese move lists, zeros when absent
	var en_digest := PackedByteArray()     ## of the English move lists, zeros when absent
	var code_digest := PackedByteArray()   ## of the code that decides the simulation (SimCodeDigest)
	## The frames this side can predict and step again in one tick (NetBench), 0..MAX_PREDICTION;
	## 0: lockstep only.
	var prediction := 0

	func _init() -> void:
		type = HELLO
		sim_digest.resize(DIGEST_SIZE)
		ja_digest.resize(DIGEST_SIZE)
		en_digest.resize(DIGEST_SIZE)
		code_digest.resize(DIGEST_SIZE)


## Host → client: the session's configuration, from which both sides build the same flow.
class Start:
	extends Message
	var seed := 0                          ## u32
	var delay := 1                         ## input delay in frames, 1..MAX_DELAY
	var english := false                   ## the text language (move list lengths are sim state)
	var rules := 0                         ## RuleSet bits, u32
	var progress := PackedByteArray()      ## the host's GameProgress.save_data(), PROGRESS_SIZE bytes
	var rollback := false                  ## both sides predict (else lockstep)

	func _init() -> void:
		type = START
		progress.resize(PROGRESS_SIZE)


## The StateDigest of the flow just built from START, before frame 0.
class Ready:
	extends Message
	var digest := 0                        ## 64 bits

	func _init() -> void:
		type = READY


## The sender's input words, acknowledgement, pace, clock and latest checkpoint.
class InputFrames:
	extends Message
	var ack := -1                          ## last frame of the receiver's input held without a gap
	var first := 0                         ## frame of words[0]
	var words := PackedInt32Array()        ## bits 0–15 pad, bit 16 Escape; at most MAX_INPUT_FRAMES
	var next_frame := 0                    ## the sender's next frame to simulate
	var ping_ms := 0                       ## the sender's clock, u32 (0 = none)
	var echo_ms := 0                       ## the receiver's last ping plus the time it was held, u32 (0 = none)
	var checkpoint_frame := -1             ## -1 = none
	var checkpoint_digest := 0

	func _init() -> void:
		type = INPUT


class Bye:
	extends Message
	var reason := 0                        ## NetSession.EndReason

	func _init() -> void:
		type = BYE


## The encoded message, or an empty array when a field does not fit the protocol.
static func encode(message: Message) -> PackedByteArray:
	if message is Hello:
		return _encode_hello(message as Hello)
	if message is Start:
		return _encode_start(message as Start)
	if message is Ready:
		return _encode_ready(message as Ready)
	if message is InputFrames:
		return _encode_input(message as InputFrames)
	if message is Bye:
		return _encode_bye(message as Bye)
	return PackedByteArray()


## The message in `bytes`, or null when it is not a well-formed packet of this version.
static func decode(bytes: PackedByteArray) -> Message:
	if peek_version(bytes) != VERSION:
		return null
	match bytes[6]:
		HELLO:
			return _decode_hello(bytes)
		START:
			return _decode_start(bytes)
		READY:
			return _decode_ready(bytes)
		INPUT:
			return _decode_input(bytes)
		BYE:
			return _decode_bye(bytes)
	return null


## The protocol version of a packet with the magic, -1 when it has none.
static func peek_version(bytes: PackedByteArray) -> int:
	if bytes.size() < HEADER_SIZE or bytes.decode_u32(0) != MAGIC:
		return -1
	return bytes.decode_u16(4)


static func _header(type: int, size: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(size)
	b.encode_u32(0, MAGIC)
	b.encode_u16(4, VERSION)
	b[6] = type
	return b


static func _encode_hello(m: Hello) -> PackedByteArray:
	var source := m.source.to_ascii_buffer()
	if source.size() != m.source.length() or not _printable(source) or source.size() > SOURCE_MAX \
			or m.sim_digest.size() != DIGEST_SIZE \
			or m.ja_digest.size() != DIGEST_SIZE or m.en_digest.size() != DIGEST_SIZE \
			or m.code_digest.size() != DIGEST_SIZE \
			or m.prediction < 0 or m.prediction > MAX_PREDICTION:
		return PackedByteArray()
	var b := _header(HELLO, _HELLO_FIXED + source.size())
	b[HEADER_SIZE] = source.size()
	var at := HEADER_SIZE + 1
	for part: PackedByteArray in [source, m.sim_digest, m.ja_digest, m.en_digest, m.code_digest]:
		for i in part.size():
			b[at + i] = part[i]
		at += part.size()
	b[at] = m.prediction
	return b


static func _decode_hello(b: PackedByteArray) -> Hello:
	if b.size() < _HELLO_FIXED:
		return null
	var length := b[HEADER_SIZE]
	if length > SOURCE_MAX or b.size() != _HELLO_FIXED + length:
		return null
	var at := HEADER_SIZE + 1
	var source := b.slice(at, at + length)
	if not _printable(source):
		return null
	var m := Hello.new()
	m.source = source.get_string_from_ascii()
	at += length
	m.sim_digest = b.slice(at, at + DIGEST_SIZE)
	m.ja_digest = b.slice(at + DIGEST_SIZE, at + 2 * DIGEST_SIZE)
	m.en_digest = b.slice(at + 2 * DIGEST_SIZE, at + 3 * DIGEST_SIZE)
	m.code_digest = b.slice(at + 3 * DIGEST_SIZE, at + 4 * DIGEST_SIZE)
	m.prediction = b[at + 4 * DIGEST_SIZE]
	if m.prediction > MAX_PREDICTION:
		return null
	return m


## Whether every byte is printable ASCII (a source name never needs more, and a decoder that
## parsed UTF-8 would log a peer's invalid bytes as errors).
static func _printable(bytes: PackedByteArray) -> bool:
	for c: int in bytes:
		if c < 0x20 or c > 0x7E:
			return false
	return true


static func _encode_start(m: Start) -> PackedByteArray:
	if m.progress.size() != PROGRESS_SIZE or m.delay < 1 or m.delay > MAX_DELAY:
		return PackedByteArray()
	var b := _header(START, _START_SIZE)
	var at := HEADER_SIZE
	b.encode_u32(at, m.seed & U32_MASK)
	b[at + 4] = m.delay
	b[at + 5] = 1 if m.english else 0
	b.encode_u32(at + 6, m.rules & U32_MASK)
	at += 10
	for i in PROGRESS_SIZE:
		b[at + i] = m.progress[i]
	b[at + PROGRESS_SIZE] = 1 if m.rollback else 0
	return b


static func _decode_start(b: PackedByteArray) -> Start:
	if b.size() != _START_SIZE:
		return null
	var at := HEADER_SIZE
	var delay := b[at + 4]
	var english := b[at + 5]
	var rollback := b[at + 10 + PROGRESS_SIZE]
	if delay < 1 or delay > MAX_DELAY or english > 1 or rollback > 1:
		return null
	var m := Start.new()
	m.seed = b.decode_u32(at)
	m.delay = delay
	m.english = english == 1
	m.rules = b.decode_u32(at + 6)
	m.progress = b.slice(at + 10, at + 10 + PROGRESS_SIZE)
	m.rollback = rollback == 1
	return m


static func _encode_ready(m: Ready) -> PackedByteArray:
	var b := _header(READY, _READY_SIZE)
	b.encode_s64(HEADER_SIZE, m.digest)
	return b


static func _decode_ready(b: PackedByteArray) -> Ready:
	if b.size() != _READY_SIZE:
		return null
	var m := Ready.new()
	m.digest = b.decode_s64(HEADER_SIZE)
	return m


static func _encode_input(m: InputFrames) -> PackedByteArray:
	var count := m.words.size()
	if count > MAX_INPUT_FRAMES or m.first < 0 or m.first > U32_MASK or m.ack < -1 \
			or m.next_frame < 0 or m.checkpoint_frame < -1:
		return PackedByteArray()
	var b := _header(INPUT, _INPUT_FIXED + 4 * count)
	var at := HEADER_SIZE
	b.encode_u32(at, m.ack & U32_MASK)
	b.encode_u32(at + 4, m.first)
	b[at + 8] = count
	at += 9
	for w: int in m.words:
		if w & ~WORD_MASK:
			return PackedByteArray()
		b.encode_u32(at, w)
		at += 4
	b.encode_u32(at, m.next_frame & U32_MASK)
	b.encode_u32(at + 4, m.ping_ms & U32_MASK)
	b.encode_u32(at + 8, m.echo_ms & U32_MASK)
	b.encode_u32(at + 12, m.checkpoint_frame & U32_MASK)
	b.encode_s64(at + 16, m.checkpoint_digest)
	return b


static func _decode_input(b: PackedByteArray) -> InputFrames:
	if b.size() < _INPUT_FIXED:
		return null
	var at := HEADER_SIZE
	var count := b[at + 8]
	if count > MAX_INPUT_FRAMES or b.size() != _INPUT_FIXED + 4 * count:
		return null
	var m := InputFrames.new()
	var ack := b.decode_u32(at)
	m.ack = -1 if ack == U32_MASK else ack
	m.first = b.decode_u32(at + 4)
	at += 9
	m.words.resize(count)
	for i in count:
		var w := b.decode_u32(at)
		if w & ~WORD_MASK:
			return null
		m.words[i] = w
		at += 4
	m.next_frame = b.decode_u32(at)
	m.ping_ms = b.decode_u32(at + 4)
	m.echo_ms = b.decode_u32(at + 8)
	var checkpoint := b.decode_u32(at + 12)
	m.checkpoint_frame = -1 if checkpoint == NO_CHECKPOINT else checkpoint
	m.checkpoint_digest = b.decode_s64(at + 16)
	return m


static func _encode_bye(m: Bye) -> PackedByteArray:
	if m.reason < 0 or m.reason > 0xFF:
		return PackedByteArray()
	var b := _header(BYE, _BYE_SIZE)
	b[HEADER_SIZE] = m.reason
	return b


static func _decode_bye(b: PackedByteArray) -> Bye:
	if b.size() != _BYE_SIZE:
		return null
	var m := Bye.new()
	m.reason = b[HEADER_SIZE]
	return m
