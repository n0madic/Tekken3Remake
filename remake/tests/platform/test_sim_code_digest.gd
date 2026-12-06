extends TestSuite
## SimCodeDigest over small synthetic source trees, each test in its own folder (the runners share
## user://): the same sources give the same digest wherever they lie, CRLF or LF; a change in a
## source of core/, content/ or NetRollback changes it, a presentation source or a non-source file
## does not; a tree without sources reads the export file (what the export plugin writes), and
## without one the digest is empty. Then the project's own digest.

const TREES := "user://test_sim_code_digest"   ## each test writes TREES + a suffix

const SIM_SOURCES: Array[String] = [
	"core/game/game_flow.gd",
	"core/fight/deep/fight_math.gd",
	"content/fight_content.gd",
	"app/net_rollback.gd",
]
const OTHER_FILES: Array[String] = [
	"presentation/hud.gd",
	"app/game.gd",
	"platform/net/net_session.gd",
	"core/game/game_flow.gd.uid",
	"core/notes.txt",
]


func test_same_sources_same_digest() -> void:
	var a := TREES + "_same_a"
	var b := TREES + "_same_b"
	_build(a, "\n")
	_build(b, "\r\n")
	var first := SimCodeDigest.of(a, "")
	expect_equal(first.size(), SimCodeDigest.DIGEST_SIZE, "a SHA-256")
	expect_equal(SimCodeDigest.of(a, ""), first, "the same sources: the same digest")
	expect_equal(SimCodeDigest.of(b, ""), first, "elsewhere, with CRLF line ends")
	expect_equal(SimCodeDigest.sources(a), PackedStringArray([
		"app/net_rollback.gd", "content/fight_content.gd", "core/fight/deep/fight_math.gd", "core/game/game_flow.gd"]),
		"the simulation's sources, subfolders too, sorted")
	_remove(a)
	_remove(b)


func test_what_changes_the_digest() -> void:
	var root := TREES + "_changes"
	_build(root, "\n")
	var before := SimCodeDigest.of(root, "")
	for path in OTHER_FILES:
		_write(root, path, "changed\n")
	expect_equal(SimCodeDigest.of(root, ""), before, "presentation, platform and non-source files do not count")
	for path in SIM_SOURCES:
		_write(root, path, _text(path, "\n") + "# changed\n")
		expect(SimCodeDigest.of(root, "") != before, "a change in %s counts" % path)
		_write(root, path, _text(path, "\n"))
	expect_equal(SimCodeDigest.of(root, ""), before, "undone: the same digest again")
	DirAccess.rename_absolute(root.path_join("core/game/game_flow.gd"), root.path_join("core/game/game_flow2.gd"))
	expect(SimCodeDigest.of(root, "") != before, "a renamed source counts")
	_remove(root)


## An exported build: no sources, the export plugin's file; without one, no digest.
func test_export_file() -> void:
	var sources := TREES + "_export_sources"
	var built := TREES + "_export_build"
	_build(sources, "\n")
	var text := SimCodeDigest.export_text(sources)
	expect_equal(text, SimCodeDigest.of(sources, "").hex_encode(), "the export file holds the digest in hex")
	_remove(built)
	DirAccess.make_dir_recursive_absolute(built)
	var file := built.path_join("sim_code_digest.txt")
	expect_equal(SimCodeDigest.of(built, file).size(), 0, "no source and no export file: no digest")
	_write(built, "sim_code_digest.txt", text)
	expect_equal(SimCodeDigest.of(built, file), SimCodeDigest.of(sources, ""), "read back from the export file")
	_write(built, "core/game/game_flow.gdc", "binary tokens")
	expect_equal(SimCodeDigest.of(built, file), SimCodeDigest.of(sources, ""), "binary tokens are no sources")
	for bad: String in ["", "zz", text.substr(2), text + "00", text.to_upper().replace("A", "g")]:
		_write(built, "sim_code_digest.txt", bad)
		expect_equal(SimCodeDigest.of(built, file).size(), 0, "a damaged export file: no digest ('%s')" % bad)
	_write(built, "sim_code_digest.txt", text.to_upper() + "\n")
	expect_equal(SimCodeDigest.of(built, file), SimCodeDigest.of(sources, ""), "upper case and a line end are read")
	expect_equal(SimCodeDigest.export_text(built), "", "an export plugin without sources writes nothing")
	_remove(sources)
	_remove(built)


## The project's own sources.
func test_project() -> void:
	var sources := SimCodeDigest.sources(SimCodeDigest.ROOT)
	expect(sources.has("core/game/game_flow.gd") and sources.has("app/net_rollback.gd"), "the simulation's sources")
	expect(not sources.has("app/game.gd"), "not the app's other code")
	expect_equal(SimCodeDigest.of().size(), SimCodeDigest.DIGEST_SIZE, "a SHA-256")


static func _text(path: String, line_end: String) -> String:
	return line_end.join(PackedStringArray(["# %s" % path, "func f() -> int:", "	return 1", ""]))


func _build(root: String, line_end: String) -> void:
	_remove(root)
	for path in SIM_SOURCES:
		_write(root, path, _text(path, line_end))
	for path in OTHER_FILES:
		_write(root, path, _text(path, line_end))


static func _write(root: String, path: String, text: String) -> void:
	var full := root.path_join(path)
	DirAccess.make_dir_recursive_absolute(full.get_base_dir())
	var f := FileAccess.open(full, FileAccess.WRITE)
	f.store_string(text)
	f.close()


static func _remove(root: String) -> void:
	if not DirAccess.dir_exists_absolute(root):
		return
	for name in DirAccess.get_files_at(root):
		DirAccess.remove_absolute(root.path_join(name))
	for name in DirAccess.get_directories_at(root):
		_remove(root.path_join(name))
	DirAccess.remove_absolute(root)
