@tool
class_name SimCodeDigest
extends RefCounted
## A digest of the remake's code that decides the simulation, so that two netplay peers whose
## builds would step differently refuse each other at HELLO instead of going out of step in a
## session (remake-plan.md#netplay). It covers the sources of `core/` and `content/` (the
## simulation and its loaders) and NetRollback's step (which turns the Escape bit into the pause
## menu's exit); presentation, UI and platform code are left out, so their changes never refuse.
##
## Each source adds its path relative to the root, then its text's size and bytes with CRLF read as
## LF (a Windows checkout of the same commit gives the same digest), in sorted path order.
##
## An exported build has no sources (Godot exports the scripts as binary tokens): the export plugin
## (`addons/netplay_digest/`) computes the digest from the project's sources at export and adds it
## to the build as EXPORT_FILE, which `of` reads where it finds no source. A build exported without
## the plugin has neither, and `of` is empty: such a build cannot play over the network.
##
## Only static functions that touch no autoload or scene tree: `of` may run in a Thread, and the
## editor runs this script for the export plugin (hence @tool).

const ROOT := "res://"
const FOLDERS: Array[String] = ["core", "content"]
const FILES: Array[String] = ["app/net_rollback.gd"]
const SUFFIX := ".gd"
## The digest in an exported build, as lowercase hex (the export plugin's `export_text`).
const EXPORT_FILE := "res://platform/net/sim_code_digest.txt"
const DIGEST_SIZE := 32                  ## SHA-256
const HEX_DIGITS := "0123456789abcdef"


## This build's code digest: from the sources under `root` when there are any, else from the
## export file `export_path`; empty when there is neither.
static func of(root := ROOT, export_path := EXPORT_FILE) -> PackedByteArray:
	var paths := sources(root)
	if not paths.is_empty():
		return digest(root, paths)
	if not FileAccess.file_exists(export_path):
		return PackedByteArray()
	var text := FileAccess.get_file_as_string(export_path).strip_edges().to_lower()
	if text.length() != DIGEST_SIZE * 2:
		return PackedByteArray()
	for c in text:
		if not HEX_DIGITS.contains(c):
			return PackedByteArray()
	return text.hex_decode()


## The export file's text for the sources under `root`: the digest in lowercase hex; empty when
## there is no source.
static func export_text(root := ROOT) -> String:
	var paths := sources(root)
	return digest(root, paths).hex_encode() if not paths.is_empty() else ""


## The sources the digest covers under `root`, relative to it, sorted.
static func sources(root: String) -> PackedStringArray:
	var out := PackedStringArray()
	for folder in FOLDERS:
		_collect(root, folder, out)
	for file in FILES:
		if _listed(root, file):
			out.append(file)
	out.sort()
	return out


## SHA-256 over each source's path, size and text (CRLF as LF), in the given order.
static func digest(root: String, paths: PackedStringArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for relative in paths:
		var text := FileAccess.get_file_as_bytes(root.path_join(relative)).get_string_from_utf8().replace("\r\n", "\n")
		var body := text.to_utf8_buffer()
		var header := relative.to_utf8_buffer()
		header.append(0)
		var size := PackedByteArray()
		size.resize(8)
		size.encode_u64(0, body.size())
		header.append_array(size)
		ctx.update(header)
		ctx.update(body)
	return ctx.finish()


## Whether `relative` is a file of its folder's listing. Sources are found by listing, not by
## FileAccess.file_exists: a game run from an exported pack lists the pack (`x.gdc`, `x.gd.remap`),
## while FileAccess may still find a source on disk in the folder it was started from.
static func _listed(root: String, relative: String) -> bool:
	var dir := root.path_join(relative.get_base_dir())
	return DirAccess.dir_exists_absolute(dir) and DirAccess.get_files_at(dir).has(relative.get_file())


## The sources in `folder` (relative to `root`) and its subfolders, appended to `out`.
static func _collect(root: String, folder: String, out: PackedStringArray) -> void:
	var dir := root.path_join(folder)
	if not DirAccess.dir_exists_absolute(dir):
		return
	for name in DirAccess.get_files_at(dir):
		if name.ends_with(SUFFIX):
			out.append(folder.path_join(name))
	for name in DirAccess.get_directories_at(dir):
		_collect(root, folder.path_join(name), out)
