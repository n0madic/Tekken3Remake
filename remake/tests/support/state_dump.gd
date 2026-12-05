class_name StateDump
extends RefCounted
## A deep dump of a game flow's state for the state copy tests (tests/core/test_state_copy.gd): every
## script variable of every object reachable from the root, in declaration order, arrays element by
## element, packed arrays by value. An object met again is written as a reference to the first visit's
## number, so two dumps are equal only when the objects shared within each state are the same. Shared
## read-only data (move rows, motion banks, character models, the tables, the content and flow data,
## the merged move index of the round) is written as a key that is the same for every load of the
## content, and is not walked: flows with their own FightContent dump alike. Callables and weak
## references are configuration and left out.
##
## `hash_of` is cheap enough for every frame; `lines_of` names each value by its path, for the report
## of the first difference.

enum Kind { WALKED, MOVE_ROW, MOTION_BANK, MODEL, NAMED }

## The shared read-only classes written by name alone.
static var NAMED: Array[Script] = [FightContent, FlowData, FightTables, AiTables, CameraTables, FighterTables, PoseTables, GameRam,
	TextLocale, StageData, HudData, EffectData, ScreenData, MotionSet, EnbuData, EnbuAssets]
## Fields that hold a table shared by reference with the content (per class name): written as a
## hash of the table's content, worked out once per table.
const SHARED_TABLES := {"FightState": ["slots"]}
const TABLE_CACHE := 16
const CORE := "res://core/"

static var _tables: Array[Array] = []   ## [table, key] for the tables met lately
static var _kinds := {}                 ## Script → Kind
static var _names := {}                 ## Script → the class's name in the dump ("Outer.Inner" for an inner class)
static var _props := {}                 ## Script → PackedStringArray of its script variables
static var _plain := {}                 ## Script → PackedStringArray of its script variables without accessors

var _full := false
var _keyed := true
var _ignore := {}                       ## class name → Array of field names left out ("*": all of them)
var _values := []                       ## hash mode: every value in walking order
var _lines := PackedStringArray()       ## full mode: "path = value" per value
var _ids := {}                          ## object → its first visit's number (differences: its counterpart)
var _seen_b := {}                       ## differences: the second state's objects met


## A hash of the dump of `root`, without the fields `ignore` names (class name → field names, "*"
## for all of the class's fields).
static func hash_of(root: Object, ignore := {}) -> int:
	var d := StateDump.new()
	d._ignore = ignore
	d._object(root, "")
	return d._values.hash()


## The dump of `root`, a line per value, without the fields `ignore` names.
static func lines_of(root: Object, ignore := {}) -> PackedStringArray:
	var d := StateDump.new()
	d._full = true
	d._ignore = ignore
	d._object(root, "")
	return d._lines


## A hash of everything under `root` with nothing keyed (the content's tables and move rows).
static func content_hash(root: Object) -> int:
	var d := StateDump.new()
	d._keyed = false
	d._object(root, "")
	return d._values.hash()


## The first lines where two dumps differ (at most `count`), or "" when they are equal.
static func difference(a: PackedStringArray, b: PackedStringArray, count := 6) -> String:
	var out := PackedStringArray()
	var n := mini(a.size(), b.size())
	for i in n:
		if a[i] != b[i]:
			out.append("  - %s\n  + %s" % [a[i], b[i]])
			if out.size() >= count:
				break
	if out.is_empty() and a.size() != b.size():
		out.append("  dumps of %d and %d lines" % [a.size(), b.size()])
	return "\n".join(out)


## Whether `o` is shared read-only data, written as a key and not walked.
static func is_shared(o: Object) -> bool:
	var script := o.get_script() as Script
	return script != null and _kind(script) != Kind.WALKED


## The name `o`'s class has in the dump.
static func class_of(o: Object) -> String:
	var script := o.get_script() as Script
	return _name(script) if script != null else o.get_class()


## `o`'s script variables that are fields (no computed properties).
static func fields_of(o: Object) -> PackedStringArray:
	var script := o.get_script() as Script
	var p: Variant = _plain.get(script)
	if p != null:
		return p as PackedStringArray
	var computed := {}
	var s := script
	while s != null:
		for name in _accessor_names(s):
			computed[name] = true
		s = s.get_base_script()
	var names := PackedStringArray()
	for name in _properties(o, script):
		if not computed.has(name):
			names.append(name)
	_plain[script] = names
	return names


## The paths under two states where both hold the same walked object or the same packed array
## (shared data and the fields `ignore` names left out): a copy must share nothing else.
static func shared_paths(a: Object, b: Object, ignore := {}) -> PackedStringArray:
	var d := StateDump.new()
	d._ignore = ignore
	var out := PackedStringArray()
	d._shared(a, b, "", out)
	return out


## The fields that differ between two states walked side by side, one line per class and field
## ("Class.field at path: a | b"); an object shared within one state and not within the other
## differs too. Shared data compares by its key, fields `ignore` names are left out.
static func differences(a: Object, b: Object, ignore := {}) -> PackedStringArray:
	var d := StateDump.new()
	d._ignore = ignore
	var found := {}
	d._differ(a, b, "", "", found)
	return PackedStringArray(found.values())


func _differ(a: Variant, b: Variant, field: String, path: String, found: Dictionary) -> void:
	if found.has(field):
		return
	if typeof(a) != typeof(b):
		found[field] = "%s at %s: %s | %s" % [field, path, _short(a), _short(b)]
		return
	match typeof(a):
		TYPE_OBJECT:
			var oa := a as Object
			var ob := b as Object
			if oa == null or ob == null or oa is WeakRef or oa.get_script() == null or ob.get_script() == null:
				if (oa == null) != (ob == null) or (oa != null and oa.get_script() != ob.get_script()):
					found[field] = "%s at %s: %s | %s" % [field, path, _short(a), _short(b)]
				return
			if is_shared(oa) or is_shared(ob):
				var ka := _key_of(oa)
				var kb := _key_of(ob)
				if ka != kb:
					found[field] = "%s at %s: %s | %s" % [field, path, ka, kb]
				return
			var mapped: Variant = _ids.get(oa)
			if mapped != null:
				if mapped != ob:
					found[field] = "%s at %s: an object shared differently" % [field, path]
				return
			if _seen_b.has(ob):
				found[field] = "%s at %s: an object shared differently" % [field, path]
				return
			_ids[oa] = ob
			_seen_b[ob] = true
			var cls := class_of(oa)
			if cls != class_of(ob):
				found[field] = "%s at %s: %s | %s" % [field, path, cls, class_of(ob)]
				return
			var skip: Variant = _ignore.get(cls)
			if skip != null and "*" in (skip as Array):
				return
			for name in _properties(oa, oa.get_script() as Script):
				if skip == null or not name in (skip as Array):
					_differ(oa.get(name), ob.get(name), cls + "." + name, path + "." + name, found)
		TYPE_ARRAY:
			var xa: Array = a
			var xb: Array = b
			if xa.size() != xb.size():
				found[field] = "%s at %s: %d | %d elements" % [field, path, xa.size(), xb.size()]
				return
			for i in xa.size():
				_differ(xa[i], xb[i], field, "%s[%d]" % [path, i], found)
		TYPE_DICTIONARY:
			var da: Dictionary = a
			var db: Dictionary = b
			if da.size() != db.size() or not da.keys().all(func(k: Variant) -> bool: return db.has(k)):
				found[field] = "%s at %s: keys %s | %s" % [field, path, da.keys(), db.keys()]
				return
			for k: Variant in da:
				_differ(da[k], db[k], field, "%s{%s}" % [path, str(k)], found)
		TYPE_CALLABLE, TYPE_SIGNAL:
			pass
		_:
			if a != b:
				found[field] = "%s at %s: %s | %s" % [field, path, _short(a), _short(b)]


func _key_of(o: Object) -> String:
	var d := StateDump.new()
	d._full = true
	d._object(o, "")
	return d._lines[0].substr(3) if d._lines.size() > 0 else ""


static func _short(v: Variant) -> String:
	var text := var_to_str(v) if typeof(v) != TYPE_OBJECT or v == null else class_of(v as Object)
	return text if text.length() <= 80 else text.substr(0, 77) + "..."


func _shared(a: Variant, b: Variant, path: String, out: PackedStringArray) -> void:
	if typeof(a) != typeof(b):
		return
	match typeof(a):
		TYPE_OBJECT:
			var oa := a as Object
			var ob := b as Object
			if oa == null or ob == null or oa is WeakRef or oa.get_script() == null or is_shared(oa):
				return
			if oa == ob:
				out.append(path)
				return
			if _ids.has(oa):
				return
			_ids[oa] = true
			var cls := class_of(oa)
			var skip: Variant = _ignore.get(cls)
			var tables: Variant = SHARED_TABLES.get(cls)
			if skip != null and "*" in (skip as Array):
				return
			for name in fields_of(oa):
				if (skip != null and name in (skip as Array)) or (tables != null and name in (tables as Array)):
					continue
				if name in ob:
					_shared(oa.get(name), ob.get(name), path + "." + name, out)
		TYPE_ARRAY:
			var xa: Array = a
			var xb: Array = b
			if is_same(xa, xb) and not xa.is_empty():
				out.append(path)
				return
			for i in mini(xa.size(), xb.size()):
				_shared(xa[i], xb[i], "%s[%d]" % [path, i], out)
		TYPE_DICTIONARY:
			var da: Dictionary = a
			var db: Dictionary = b
			if is_same(da, db) and not da.is_empty():
				out.append(path)
				return
			for k: Variant in da:
				if db.has(k):
					_shared(da[k], db[k], "%s{%s}" % [path, str(k)], out)
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, \
				TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, \
				TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_VECTOR4_ARRAY:
			if is_same(a, b):
				out.append(path)


func _emit(path: String, v: Variant) -> void:
	if _full:
		_lines.append("%s = %s" % [path, var_to_str(v)])
	else:
		_values.append(v)


func _walk(v: Variant, path: String) -> void:
	match typeof(v):
		TYPE_OBJECT:
			_object(v as Object, path)
		TYPE_ARRAY:
			var a: Array = v
			_emit(path, Vector2i(-1, a.size()))
			for i in a.size():
				_walk(a[i], "%s[%d]" % [path, i] if _full else "")
		TYPE_DICTIONARY:
			var d: Dictionary = v
			var keys := d.keys()
			keys.sort_custom(func(x: Variant, y: Variant) -> bool: return str(x) < str(y))
			_emit(path, Vector2i(-2, d.size()))
			for k: Variant in keys:
				_emit(path, k)
				_walk(d[k], "%s{%s}" % [path, str(k)] if _full else "")
		TYPE_CALLABLE, TYPE_SIGNAL:
			pass
		_:
			_emit(path, v)


func _object(o: Object, path: String) -> void:
	if o == null:
		_emit(path, null)
		return
	if o is WeakRef:
		return
	var script := o.get_script() as Script
	if script == null:
		_emit(path, o.get_class())
		return
	if _keyed:
		match _kind(script):
			Kind.MOVE_ROW:
				var row := o as MoveRow
				_emit(path, "MoveRow %s %d" % [row.bank.name if row.bank != null else "-", row.index])
				return
			Kind.MOTION_BANK:
				_emit(path, "MotionBank " + (o as MotionBank).name)
				return
			Kind.MODEL:
				var model := o as CharacterModel
				_emit(path, "CharacterModel %s %d" % [model.name, model.costume_slot])
				return
			Kind.NAMED:
				_emit(path, _names[script])
				return
	var seen: Variant = _ids.get(o)
	if seen != null:
		_emit(path, Vector2i(-3, seen as int))
		return
	var id := _ids.size()
	_ids[o] = id
	var cls := _name(script)
	_emit(path, Vector2i(-4, id))
	_emit(path, cls)
	var tables: Variant = SHARED_TABLES.get(cls)
	var skip: Variant = _ignore.get(cls)
	if skip != null and "*" in (skip as Array):
		return
	for name in _properties(o, script):
		if skip != null and name in (skip as Array):
			continue
		var v: Variant = o.get(name)
		var sub := path + "." + name if _full else ""
		if _keyed and tables != null and name in (tables as Array):
			_emit(sub, _table_key(v))
			continue
		match typeof(v):
			TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY, TYPE_CALLABLE, TYPE_SIGNAL:
				_walk(v, sub)
			_:
				if _full:
					_lines.append("%s = %s" % [sub, var_to_str(v)])
				else:
					_values.append(v)


## A shared table's key: the hash of its content, worked out once per table (by identity).
func _table_key(v: Variant) -> String:
	for entry: Array in _tables:
		if is_same(entry[0], v):
			return entry[1] as String
	var d := StateDump.new()
	d._walk(v, "")
	var key := "table %d" % d._values.hash()
	_tables.append([v, key])
	if _tables.size() > TABLE_CACHE:
		_tables.pop_front()
	return key


static func _kind(script: Script) -> Kind:
	var k: Variant = _kinds.get(script)
	if k != null:
		return k as Kind
	var kind := Kind.WALKED
	if script == MoveRow:
		kind = Kind.MOVE_ROW
	elif script == MotionBank:
		kind = Kind.MOTION_BANK
	elif script == CharacterModel:
		kind = Kind.MODEL
	else:
		var s := script
		while s != null and kind == Kind.WALKED:
			if s in NAMED:
				kind = Kind.NAMED
			s = s.get_base_script()
	_kinds[script] = kind
	_name(script)
	return kind


static func _name(script: Script) -> String:
	var n: Variant = _names.get(script)
	if n == null:
		_name_inner_classes()
		n = _names.get(script)
	if n == null:
		var name := String(script.get_global_name())
		n = name if not name.is_empty() else "(inner class)"
		_names[script] = n
	return n as String


## Names every global class of core/ and the classes declared inside them ("Outer.Inner"): inner
## classes have neither a global name nor a path of their own.
static func _name_inner_classes() -> void:
	if _names.has(StateDump):
		return
	_names[StateDump] = "StateDump"
	for entry in ProjectSettings.get_global_class_list():
		var path := entry["path"] as String
		if not path.begins_with(CORE):
			continue
		var outer := load(path) as Script
		if outer != null:
			_name_script(outer, str(entry["class"]))


static func _name_script(script: Script, name: String) -> void:
	_names[script] = name
	var constants := script.get_script_constant_map()
	for key: String in constants:
		var c: Variant = constants[key]
		if not c is Script:
			continue
		var inner := c as Script
		if not _names.has(inner) and String(inner.get_global_name()).is_empty():
			_name_script(inner, name + "." + key)


static func _properties(o: Object, script: Script) -> PackedStringArray:
	var p: Variant = _props.get(script)
	if p != null:
		return p as PackedStringArray
	var names := PackedStringArray()
	for prop in o.get_property_list():
		if (prop["usage"] as int) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			names.append(prop["name"] as String)
	_props[script] = names
	return names


## The variables `script` declares with accessors (`var name: Type:` and an indented get/set block),
## read from its source.
static func _accessor_names(script: Script) -> PackedStringArray:
	var out := PackedStringArray()
	var re := RegEx.create_from_string("^\\s*var\\s+(\\w+)\\s*:\\s*[\\w\\.\\[\\]]+\\s*:\\s*(#.*)?$")
	for line in script.source_code.split("\n"):
		var m := re.search(line)
		if m != null:
			out.append(m.get_string(1))
	return out
