extends TestSuite
## SimDataDigest over a small synthetic conversion written by each test in its own folder (the
## runners share user://): the same files give the same digest wherever they lie and in whatever
## order they were written, also in a Thread; a byte of any file the simulation reads changes
## "base", a presentation file does not; the move lists have digests of their own, empty without
## files. Then the real conversion's digest and the time it takes.

const TREES := "user://test_sim_data_digest"   ## each test writes TREES + a suffix
const DIGEST_BYTES := 32
const REAL_LIMIT_MS := 10000                    ## generous: the real conversion hashes some 30 MB

## One file of each kind the simulation reads (screens/ram.json is written by _build).
const SIM_FILES: Array[String] = [
	"tables/fight.json",
	"tables/flow.json",
	"motion/divmot00.json.gz",
	"motion/divmot00.poses.bin.gz",
	"motion/divmot00.camera.bin",
	"characters/costume_00/model.json",
	"characters/costume_00/mesh.bin.gz",
	"screens/ram/exe.bin",
	"screens/ram/force.bin",
	"stages/p/level.bin",
	"enbu/enbu.json",
]
## Files the simulation does not read.
const IGNORED_FILES: Array[String] = [
	"characters/costume_00/texture.png",
	"characters/costume_00/move_glyphs.png",
	"screens/title.tims",
	"screens/ram/unlisted.bin",                 ## not named by ram.json
	"stages/p/stage.json",
	"stages/p/floor.png",
	"music/track_01.ogg",
	"movies/opening.ogv",
	"texture_index.json",
	"tables/fight.json.import",
]
const JAPANESE_MOVE_LIST := "characters/costume_00/move_list.bin"
const ENGLISH_MOVE_LIST := "usa/move_lists/costume_00.bin"


func test_same_files_same_digest() -> void:
	var a := TREES + "_same_a"
	var b := TREES + "_same_b"
	_build(a, false)
	_build(b, true)
	var first := SimDataDigest.compute(a)
	expect_equal((first["base"] as PackedByteArray).size(), DIGEST_BYTES, "base is a SHA-256")
	expect_equal(SimDataDigest.compute(a)["base"], first["base"], "the same files: the same digest")
	expect_equal(SimDataDigest.compute(b)["base"], first["base"], "elsewhere, written in another order")
	var thread := Thread.new()
	thread.start(func() -> Dictionary: return SimDataDigest.compute(a))
	var threaded: Dictionary = thread.wait_to_finish()
	expect_equal(threaded["base"], first["base"], "computed in a Thread")
	expect_equal(first["ja"], PackedByteArray(), "no Japanese move list: empty")
	expect_equal(first["en"], PackedByteArray(), "no English move list: empty")
	_remove(a)
	_remove(b)


func test_sim_file_changes_base() -> void:
	var root := TREES + "_sim"
	_build(root, false)
	var original := _digest(root, "base")
	for relative: String in SIM_FILES:
		_write(root, relative, _changed(relative))
		expect(_digest(root, "base") != original, "a byte of %s changes base" % relative)
		_write(root, relative, _content(relative))
	expect_equal(_digest(root, "base"), original, "restored files: the first digest")
	_write_ram_index(root, {"0": "aside"})
	expect(_digest(root, "base") != original, "ram.json changes base")
	_write_ram_index(root, {})
	_write(root, "motion/divmot01.json.gz", _content("motion/divmot01.json.gz"))
	expect(_digest(root, "base") != original, "another motion bank changes base")
	_remove(root)


func test_presentation_files_ignored() -> void:
	var root := TREES + "_presentation"
	_build(root, false)
	var original := _digest(root, "base")
	for relative: String in IGNORED_FILES:
		_write(root, relative, _changed(relative))
		expect_equal(_digest(root, "base"), original, "%s leaves base" % relative)
	_write(root, "music/track_02.ogg", _content("music/track_02.ogg"))
	_write(root, "stages/p/panorama.bin", _content("stages/p/panorama.bin"))
	expect_equal(_digest(root, "base"), original, "new presentation files leave base")
	_remove(root)


func test_move_lists() -> void:
	var root := TREES + "_move_lists"
	_build(root, false)
	var none := SimDataDigest.compute(root)
	_write(root, JAPANESE_MOVE_LIST, _content(JAPANESE_MOVE_LIST))
	var japanese := SimDataDigest.compute(root)
	expect_equal((japanese["ja"] as PackedByteArray).size(), DIGEST_BYTES, "a Japanese move list: its digest")
	expect_equal(japanese["base"], none["base"], "the move lists leave base")
	expect_equal(japanese["en"], PackedByteArray(), "still no English move list")
	_write(root, ENGLISH_MOVE_LIST, _content(ENGLISH_MOVE_LIST))
	var both := SimDataDigest.compute(root)
	expect_equal((both["en"] as PackedByteArray).size(), DIGEST_BYTES, "an English move list: its digest")
	expect_equal(both["ja"], japanese["ja"], "the English move lists leave ja")
	expect_equal(both["base"], none["base"], "and base")
	_write(root, JAPANESE_MOVE_LIST, _changed(JAPANESE_MOVE_LIST))
	expect(_digest(root, "ja") != (both["ja"] as PackedByteArray), "a byte of a Japanese move list changes ja")
	expect_equal(_digest(root, "en"), both["en"], "not en")
	_write(root, ENGLISH_MOVE_LIST, _changed(ENGLISH_MOVE_LIST))
	expect(_digest(root, "en") != (both["en"] as PackedByteArray), "a byte of an English move list changes en")
	_remove(root)


## The real conversion, when there is one: every digest and the time (logged).
func test_real_conversion() -> void:
	if not require(AssetCatalog.MANIFEST):
		return
	var started := Time.get_ticks_msec()
	var digest := SimDataDigest.compute(AssetCatalog.ROOT)
	var elapsed := Time.get_ticks_msec() - started
	Log.info("test_sim_data_digest: the real conversion's digest took %d ms" % elapsed)
	expect_equal((digest["base"] as PackedByteArray).size(), DIGEST_BYTES, "base is a SHA-256")
	var root := AssetCatalog.ROOT
	expect_equal((digest["ja"] as PackedByteArray).size(),
		DIGEST_BYTES if FileAccess.file_exists(root.path_join(JAPANESE_MOVE_LIST)) else 0, "ja")
	expect_equal((digest["en"] as PackedByteArray).size(),
		DIGEST_BYTES if FileAccess.file_exists(root.path_join(ENGLISH_MOVE_LIST)) else 0, "en")
	expect(elapsed < REAL_LIMIT_MS, "the digest took %d ms (at most %d)" % [elapsed, REAL_LIMIT_MS])


## One of SimDataDigest.compute's digests.
func _digest(root: String, key: String) -> PackedByteArray:
	return SimDataDigest.compute(root)[key]


## A synthetic conversion: SIM_FILES, IGNORED_FILES and screens/ram.json (written in reverse order
## when `reverse`).
func _build(root: String, reverse: bool) -> void:
	_remove(root)
	var files: Array[String] = []
	files.append_array(SIM_FILES)
	files.append_array(IGNORED_FILES)
	if reverse:
		files.reverse()
		_write_ram_index(root, {})
	for relative: String in files:
		_write(root, relative, _content(relative))
	if not reverse:
		_write_ram_index(root, {})


## screens/ram.json naming exe.bin and force.bin (not unlisted.bin), with texts kept aside in exe.
func _write_ram_index(root: String, strings: Dictionary) -> void:
	var index := {
		"exe": {"base": 0x80010000, "file": "ram/exe.bin", "strings": strings},
		"force": {"base": 0x800B0A10, "file": "ram/force.bin"},
	}
	_write(root, "screens/ram.json", JSON.stringify(index, "\t").to_utf8_buffer())


func _content(relative: String) -> PackedByteArray:
	return ("contents of " + relative).to_utf8_buffer()


## _content with its last byte changed.
func _changed(relative: String) -> PackedByteArray:
	var data := _content(relative)
	data[data.size() - 1] ^= 1
	return data


func _write(root: String, relative: String, data: PackedByteArray) -> void:
	var path := root.path_join(relative)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if not expect(f != null, "cannot write %s" % path):
		return
	f.store_buffer(data)
	f.close()


func _remove(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for sub: String in d.get_directories():
		_remove(path.path_join(sub))
	for file: String in d.get_files():
		d.remove(file)
	DirAccess.remove_absolute(path)
