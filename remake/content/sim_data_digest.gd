class_name SimDataDigest
extends RefCounted
## A digest of the converted files the deterministic simulation reads (`imported/`), so that two
## netplay peers can refuse each other when their conversions differ. The manifest holds no content
## hash (adding one would force every user to reconvert), so the digest is computed at run time.
##
## The files are the loaders' own, by their folders and names: FightContent (load_from, bank,
## model, mode_ram, level_script, move_text), FightTables and FlowData (`tables/`), MotionBank
## (`motion/`), CharacterModel (`characters/costume_*/model.json`, `mesh.bin.gz`), GameRam
## (`screens/ram.json` and the images it lists), the Tekken Force level scripts
## (`stages/<letter>/level.bin`) and the attract demonstrations' scripts (`enbu/enbu.json`,
## EnbuAssets). Presentation-only files (pictures, textures, music, movies, the
## stages' looks, the texture index) are left out. The move lists, which `core` reads in the
## language shown, have digests of their own: the Japanese ones and the USA release's English ones.
##
## Each file adds its path relative to the root, then its size and bytes, in sorted path order: the
## digest depends neither on the root nor on the order a directory lists its files.
## compute is a plain static function that touches no autoload or scene tree, so it may run in a
## Thread.

const TABLES := "tables"                 ## FightTables, FlowData (`tables/flow.json`), CameraTables' streams
const CHARACTERS := "characters"
const COSTUME_PREFIX := "costume_"       ## FightContent.model: `characters/costume_%02d`
const MODEL_FILES: Array[String] = ["model.json", "mesh.bin.gz"]   ## CharacterModel.load_from
const MOVE_LIST := "move_list.bin"       ## FightContent.move_text: a costume's Japanese move list
const USA_MOVE_LISTS := "move_lists"     ## ... the USA release's, under TextLocale.USA_DIR
const SCREENS := "screens"               ## FightContent.mode_ram: GameRam.load_from(`screens`)
const RAM_INDEX := "ram.json"            ## GameRam.load_from: the images its entries name by "file"
const STAGES := "stages"
const LEVEL_SCRIPT := "level.bin"        ## FightContent.level_script: `stages/<letter>/level.bin`
const ENBU_SCRIPTS := "enbu/enbu.json"   ## EnbuAssets.load_from: the attract demonstrations
const IGNORED_SUFFIXES: Array[String] = [".import", ".remap", ".uid"]   ## Godot's files beside the data
const CHUNK := 1 << 20                   ## bytes hashed per read


## The digests of the converted game under `root` (`res://imported/`): "base", the 32-byte SHA-256
## of every file the simulation reads but the move lists; "ja" and "en", those of the Japanese and
## the English move lists (an empty PackedByteArray when the conversion has none).
static func compute(root: String) -> Dictionary:
	var started := Time.get_ticks_usec()
	var base := _sorted(_sim_files(root))
	var japanese := _sorted(_japanese_move_lists(root))
	var english := _sorted(_english_move_lists(root))
	var bytes := PackedInt64Array([0])
	var result := {
		"base": _digest(root, base, bytes),
		"ja": _digest(root, japanese, bytes),
		"en": _digest(root, english, bytes),
	}
	Log.info("SimDataDigest: %d files (%.1f MB), %d Japanese and %d English move lists in %d ms" % [
		base.size(), bytes[0] / 1048576.0, japanese.size(), english.size(),
		(Time.get_ticks_usec() - started) / 1000])
	return result


## The relative paths of the simulation's files but the move lists, as a set.
static func _sim_files(root: String) -> Dictionary:
	var files := {}
	for folder: String in [TABLES, FightContent.MOTION]:
		for name: String in _files_in(root, folder):
			files[folder.path_join(name)] = true
	for costume: String in _costumes(root):
		for name: String in MODEL_FILES:
			_add_existing(files, root, costume.path_join(name))
	var ram_index := SCREENS.path_join(RAM_INDEX)
	if FileAccess.file_exists(root.path_join(ram_index)):
		files[ram_index] = true
		var index: Dictionary = JsonFile.read(root.path_join(ram_index))
		for block: String in index:
			var entry: Dictionary = index[block]
			_add_existing(files, root, SCREENS.path_join(str(entry.get("file", ""))))
	for letter: String in FightContent.STAGE_LETTERS:
		_add_existing(files, root, STAGES.path_join(letter).path_join(LEVEL_SCRIPT))
	_add_existing(files, root, ENBU_SCRIPTS)
	return files


static func _japanese_move_lists(root: String) -> Dictionary:
	var files := {}
	for costume: String in _costumes(root):
		_add_existing(files, root, costume.path_join(MOVE_LIST))
	return files


static func _english_move_lists(root: String) -> Dictionary:
	var files := {}
	var folder := TextLocale.USA_DIR.path_join(USA_MOVE_LISTS)
	for name: String in _files_in(root, folder):
		files[folder.path_join(name)] = true
	return files


## The costume folders under `characters/`, relative to the root.
static func _costumes(root: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir := root.path_join(CHARACTERS)
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for name: String in DirAccess.get_directories_at(dir):
		if name.begins_with(COSTUME_PREFIX):
			out.append(CHARACTERS.path_join(name))
	return out


## The data files of a folder (not its subfolders), without Godot's import files.
static func _files_in(root: String, folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir := root.path_join(folder)
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for name: String in DirAccess.get_files_at(dir):
		if not IGNORED_SUFFIXES.any(func(suffix: String) -> bool: return name.ends_with(suffix)):
			out.append(name)
	return out


static func _add_existing(files: Dictionary, root: String, relative: String) -> void:
	if FileAccess.file_exists(root.path_join(relative)):
		files[relative] = true


static func _sorted(files: Dictionary) -> PackedStringArray:
	var out := PackedStringArray(files.keys())
	out.sort()
	return out


## SHA-256 over each file's path, size and bytes in the given order (empty for no file); adds the
## bytes read to `total[0]`.
static func _digest(root: String, paths: PackedStringArray, total: PackedInt64Array) -> PackedByteArray:
	if paths.is_empty():
		return PackedByteArray()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for relative: String in paths:
		var f := FileAccess.open(root.path_join(relative), FileAccess.READ)
		if f == null:
			Log.error("SimDataDigest: cannot read %s (%s)" % [relative, error_string(FileAccess.get_open_error())])
			continue
		var header := relative.to_utf8_buffer()
		header.append(0)
		var size := PackedByteArray()
		size.resize(8)
		size.encode_u64(0, f.get_length())
		header.append_array(size)
		ctx.update(header)
		while f.get_position() < f.get_length():
			ctx.update(f.get_buffer(CHUNK))
		total[0] += f.get_length()
	return ctx.finish()
