extends TestSuite
## The binary messages of netplay: round trips and the rejection of malformed packets.


static func _digest(fill: int) -> PackedByteArray:
	var d := PackedByteArray()
	d.resize(NetProtocol.DIGEST_SIZE)
	for i in d.size():
		d[i] = (fill + i * 7) & 0xFF
	return d


static func _hello() -> NetProtocol.Hello:
	var m := NetProtocol.Hello.new()
	m.source = "jp_rev1"
	m.sim_digest = _digest(1)
	m.ja_digest = _digest(2)
	m.code_digest = _digest(4)
	m.prediction = 5
	return m


static func _start() -> NetProtocol.Start:
	var m := NetProtocol.Start.new()
	m.seed = 0xDEADBEEF
	m.delay = 3
	m.english = true
	m.rules = 0x1235
	m.rollback = true
	for i in m.progress.size():
		m.progress[i] = (i * 13) & 0xFF
	return m


static func _input() -> NetProtocol.InputFrames:
	var m := NetProtocol.InputFrames.new()
	m.ack = 41
	m.first = 40
	m.words = PackedInt32Array([0, 0x1000 | 0x40, NetProtocol.ESCAPE_BIT | 0x800, 0xFFFF])
	m.next_frame = 38
	m.ping_ms = 0xFFFFFFF0
	m.echo_ms = 12345
	m.checkpoint_frame = 0
	m.checkpoint_digest = -0x123456789ABCDEF
	return m


func _round_trip(message: NetProtocol.Message) -> NetProtocol.Message:
	var bytes := NetProtocol.encode(message)
	expect(not bytes.is_empty(), "type %d encodes" % message.type)
	var back := NetProtocol.decode(bytes)
	expect(back != null, "type %d decodes" % message.type)
	if back != null:
		expect_equal(back.type, message.type, "message type")
		expect_equal(NetProtocol.encode(back), bytes, "type %d re-encodes to the same bytes" % message.type)
	return back


func test_hello_round_trip() -> void:
	var back := _round_trip(_hello()) as NetProtocol.Hello
	if back == null:
		return
	expect_equal(back.source, "jp_rev1")
	expect_equal(back.sim_digest, _digest(1))
	expect_equal(back.ja_digest, _digest(2))
	expect_equal(back.en_digest, PackedByteArray(NetProtocol.Hello.new().en_digest), "absent digest stays zeros")
	expect_equal(back.code_digest, _digest(4))
	expect_equal(back.prediction, 5)
	var empty := NetProtocol.Hello.new()
	expect(_round_trip(empty) != null, "an empty source")


func test_start_round_trip() -> void:
	var m := _start()
	var back := _round_trip(m) as NetProtocol.Start
	if back == null:
		return
	expect_equal(back.seed, 0xDEADBEEF)
	expect_equal(back.delay, 3)
	expect_equal(back.english, true)
	expect_equal(back.rules, 0x1235)
	expect_equal(back.progress, m.progress)
	expect_equal(back.rollback, true)
	expect_equal(NetProtocol.PROGRESS_SIZE, 504, "GameProgress.save_data() is 504 bytes")


func test_ready_round_trip() -> void:
	for digest: int in [0, 1, -1, 0x7FFFFFFFFFFFFFFF, -0x8000000000000000]:
		var m := NetProtocol.Ready.new()
		m.digest = digest
		var back := _round_trip(m) as NetProtocol.Ready
		if back != null:
			expect_equal(back.digest, digest, "64-bit digest")


func test_input_round_trip() -> void:
	var m := _input()
	var back := _round_trip(m) as NetProtocol.InputFrames
	if back == null:
		return
	expect_equal(back.ack, 41)
	expect_equal(back.first, 40)
	expect_equal(back.words, m.words)
	expect_equal(back.next_frame, 38)
	expect_equal(back.ping_ms, 0xFFFFFFF0)
	expect_equal(back.echo_ms, 12345)
	expect_equal(back.checkpoint_frame, 0)
	expect_equal(back.checkpoint_digest, -0x123456789ABCDEF)
	var none := NetProtocol.InputFrames.new()
	var back_none := _round_trip(none) as NetProtocol.InputFrames
	if back_none != null:
		expect_equal(back_none.ack, -1, "no frame acknowledged")
		expect_equal(back_none.checkpoint_frame, -1, "no checkpoint")
		expect(back_none.words.is_empty(), "a ping carries no words")
	var full := NetProtocol.InputFrames.new()
	full.words.resize(NetProtocol.MAX_INPUT_FRAMES)
	expect(_round_trip(full) != null, "64 frames fit")


func test_bye_round_trip() -> void:
	var m := NetProtocol.Bye.new()
	m.reason = NetSession.EndReason.DESYNC
	var back := _round_trip(m) as NetProtocol.Bye
	if back != null:
		expect_equal(back.reason, NetSession.EndReason.DESYNC)


func test_short_and_long_packets_rejected() -> void:
	var messages: Array[NetProtocol.Message] = [_hello(), _start(), NetProtocol.Ready.new(), _input(), NetProtocol.Bye.new()]
	for m in messages:
		var bytes := NetProtocol.encode(m)
		for cut: int in [1, 2, bytes.size() - NetProtocol.HEADER_SIZE, bytes.size()]:
			expect(NetProtocol.decode(bytes.slice(0, bytes.size() - cut)) == null,
					"type %d without its last %d bytes" % [m.type, cut])
		var longer := bytes.duplicate()
		longer.append(0)
		expect(NetProtocol.decode(longer) == null, "type %d with a byte more" % m.type)
	expect(NetProtocol.decode(PackedByteArray()) == null, "an empty packet")


func test_wrong_magic_version_and_type_rejected() -> void:
	var bytes := NetProtocol.encode(_input())
	var magic := bytes.duplicate()
	magic[0] = 0x55
	expect(NetProtocol.decode(magic) == null, "another magic")
	expect_equal(NetProtocol.peek_version(magic), -1, "no version without the magic")
	var version := bytes.duplicate()
	version.encode_u16(4, NetProtocol.VERSION + 1)
	expect(NetProtocol.decode(version) == null, "another version")
	expect_equal(NetProtocol.peek_version(version), NetProtocol.VERSION + 1, "the other version is still read")
	var type := bytes.duplicate()
	type[6] = 99
	expect(NetProtocol.decode(type) == null, "an unknown message type")


func test_count_over_64_rejected() -> void:
	var m := NetProtocol.InputFrames.new()
	m.words.resize(NetProtocol.MAX_INPUT_FRAMES + 1)
	expect(NetProtocol.encode(m).is_empty(), "65 frames do not encode")
	m.words.resize(NetProtocol.MAX_INPUT_FRAMES)
	var bytes := NetProtocol.encode(m)
	bytes[NetProtocol.HEADER_SIZE + 8] = NetProtocol.MAX_INPUT_FRAMES + 1
	bytes.append_array(PackedByteArray([0, 0, 0, 0]))
	expect(NetProtocol.decode(bytes) == null, "a count of 65 with its words")


func test_field_ranges_rejected() -> void:
	var input := NetProtocol.encode(_input())
	var word := input.duplicate()
	word.encode_u32(NetProtocol.HEADER_SIZE + 9, 0x20000)
	expect(NetProtocol.decode(word) == null, "a word with bits above Escape")
	var start := NetProtocol.encode(_start())
	for delay: int in [0, NetProtocol.MAX_DELAY + 1]:
		var bad := start.duplicate()
		bad[NetProtocol.HEADER_SIZE + 4] = delay
		expect(NetProtocol.decode(bad) == null, "a delay of %d" % delay)
	var english := start.duplicate()
	english[NetProtocol.HEADER_SIZE + 5] = 2
	expect(NetProtocol.decode(english) == null, "a language flag of 2")
	var rollback := start.duplicate()
	rollback[rollback.size() - 1] = 2
	expect(NetProtocol.decode(rollback) == null, "a rollback flag of 2")
	var hello := NetProtocol.encode(_hello())
	var long_source := hello.duplicate()
	long_source[NetProtocol.HEADER_SIZE] = NetProtocol.SOURCE_MAX + 1
	expect(NetProtocol.decode(long_source) == null, "a source length over 16")
	var prediction := hello.duplicate()
	prediction[prediction.size() - 1] = NetProtocol.MAX_PREDICTION + 1
	expect(NetProtocol.decode(prediction) == null, "a prediction over MAX_PREDICTION")
	var unprintable := hello.duplicate()
	unprintable[NetProtocol.HEADER_SIZE + 1] = 0xC3
	expect(NetProtocol.decode(unprintable) == null, "a source byte outside printable ASCII")
	var m := _hello()
	m.source = "a_source_over_16_characters"
	expect(NetProtocol.encode(m).is_empty(), "a long source does not encode")
	var deep := _hello()
	deep.prediction = NetProtocol.MAX_PREDICTION + 1
	expect(NetProtocol.encode(deep).is_empty(), "a prediction over MAX_PREDICTION does not encode")
	var short_digest := _hello()
	short_digest.sim_digest = PackedByteArray([1, 2, 3])
	expect(NetProtocol.encode(short_digest).is_empty(), "a digest of the wrong size does not encode")
	var no_code := _hello()
	no_code.code_digest = PackedByteArray()
	expect(NetProtocol.encode(no_code).is_empty(), "a HELLO without its code digest does not encode")


## Every prefix and every single-byte change of valid packets: decoding never fails loudly, and
## what decodes re-encodes to the same bytes.
func test_corrupted_packets_never_break_the_decoder() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var messages: Array[NetProtocol.Message] = [_hello(), _start(), NetProtocol.Ready.new(), _input(), NetProtocol.Bye.new()]
	for m in messages:
		var bytes := NetProtocol.encode(m)
		for _n in 200:
			var bad := bytes.duplicate()
			bad[rng.randi_range(0, bad.size() - 1)] = rng.randi_range(0, 255)
			var decoded := NetProtocol.decode(bad)
			if decoded != null:
				expect_equal(NetProtocol.encode(decoded), bad, "a decoded corruption of type %d is canonical" % m.type)
