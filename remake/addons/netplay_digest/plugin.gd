@tool
extends EditorPlugin
## Adds the digest of the simulation's sources (SimCodeDigest.EXPORT_FILE) to every export: an
## exported build has no sources to hash, and netplay's HELLO compares the digests
## (remake-plan.md#netplay). Enabled in project.godot, so headless exports run it too.

var _export := DigestExport.new()


func _enter_tree() -> void:
	add_export_plugin(_export)


func _exit_tree() -> void:
	remove_export_plugin(_export)


class DigestExport:
	extends EditorExportPlugin

	func _get_name() -> String:
		return "NetplayCodeDigest"

	func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		var text := SimCodeDigest.export_text()
		if text.is_empty():
			Log.error("netplay: no simulation sources to digest; this build cannot play over the network")
			return
		add_file(SimCodeDigest.EXPORT_FILE, text.to_utf8_buffer(), false)
		Log.info("netplay: the code digest %s goes into the export" % text)
