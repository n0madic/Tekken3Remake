class_name FrameDataOverlay
extends Control
## Practice's frame data: a panel per fighter with the current attack's startup and active
## frames, the latest exchange's frame advantage (mirrored between the panels), status, distance
## and the exchange's PUNISH and COUNTER badges. It reads the fight after each simulation step
## and never changes it; outside practice, or with ATTACK DATA off, it draws nothing.

const LABEL_KEYS: PackedStringArray = ["FRAME_DATA_STARTUP", "FRAME_DATA_ADVANTAGE", "FRAME_DATA_STATUS", "FRAME_DATA_DISTANCE"]
const P1_COLOUR := Color(0.235, 0.847, 0.91)
const P2_COLOUR := Color(0.91, 0.251, 0.251)
const PANEL_COLOUR := Color(0.027, 0.063, 0.149, 0.84)
const PANEL_BORDER := Color(0.45, 0.58, 0.72, 0.28)
const LABEL_COLOUR := Color(0.612, 0.784, 0.91)
const VALUE_COLOUR := Color(0.949, 0.949, 0.902)
const PUNISH_COLOUR := Color(1.0, 0.784, 0.102)
const WHIFF_PUNISH_COLOUR := Color8(0, 206, 140)
const COUNTER_COLOUR := P2_COLOUR
const BADGE_HOLD_MS := 1800

var flow: GameFlow
var _trackers: Array[PracticeFrameDataTracker] = []
var _exchange_owner := -1
var _exchange_value := 0
var _exchange_known := true
var _exchange_valid := false
var _was_whiffed := false
var _seen_serial := PackedInt32Array([0, 0])
var _punish_hold := PackedInt64Array([0, 0])
var _punish_whiff := PackedByteArray([0, 0])
var _counter_hold := PackedInt64Array([0, 0])
var _was_punish := PackedByteArray([0, 0])
var _was_counter := PackedByteArray([0, 0])
var _last_sim_frame := -1
var _was_in_practice := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_reset()


## The fight steps at 60 Hz while this control draws at the display's rate: a tracker may only
## see each simulation frame once, and a new practice session starts from a clean exchange.
func _process(_delta: float) -> void:
	var in_practice := _in_practice()
	if in_practice and not _was_in_practice:
		_reset()
	_was_in_practice = in_practice
	if _active():
		var frame := flow.fight.frame_counter
		if frame != _last_sim_frame:
			_last_sim_frame = frame
			_update()
	else:
		_last_sim_frame = -1
	queue_redraw()


func _reset() -> void:
	_trackers = [PracticeFrameDataTracker.new(), PracticeFrameDataTracker.new()]
	_exchange_owner = -1
	_exchange_value = 0
	_exchange_known = true
	_exchange_valid = false
	_was_whiffed = false
	_seen_serial = PackedInt32Array([0, 0])
	_punish_hold = PackedInt64Array([0, 0])
	_punish_whiff = PackedByteArray([0, 0])
	_counter_hold = PackedInt64Array([0, 0])
	_was_punish = PackedByteArray([0, 0])
	_was_counter = PackedByteArray([0, 0])
	_last_sim_frame = -1


func _update() -> void:
	var fighters := flow.fight.fighters
	_trackers[0].update(fighters[0], fighters[1])
	_trackers[1].update(fighters[1], fighters[0])
	var whiffed := fighters[0].whiffed != 0 or fighters[1].whiffed != 0
	if whiffed and not _was_whiffed:
		_exchange_valid = false
		_exchange_owner = -1
		_exchange_value = 0
		_exchange_known = true
	_was_whiffed = whiffed
	var best := -1
	var best_serial := -1
	for i in 2:
		var serial := _trackers[i].advantage_serial
		if serial > _seen_serial[i]:
			_seen_serial[i] = serial
			if serial > best_serial:
				best_serial = serial
				best = i
	if best >= 0:
		_exchange_valid = true
		_exchange_owner = best
		_exchange_value = _trackers[best].data.advantage
		_exchange_known = _trackers[best].data.advantage_known
	var now := Time.get_ticks_msec()
	for i in 2:
		var d := _trackers[i].data
		if d.punish and _was_punish[i] == 0:
			_punish_hold[i] = now + BADGE_HOLD_MS
			_punish_whiff[i] = 1 if d.whiff_punish else 0
		_was_punish[i] = 1 if d.punish else 0
		if d.counter and _was_counter[i] == 0:
			_counter_hold[i] = now + BADGE_HOLD_MS
		_was_counter[i] = 1 if d.counter else 0


func _in_practice() -> bool:
	return flow != null and flow.state == GameFlow.State.FIGHT and flow.region.mode == GameMode.PRACTICE \
		and flow.fight != null and flow.fight.practice_intro == 0 and flow.practice != null


func _active() -> bool:
	return _in_practice() and flow.practice.s.u8(PracticeMode.PAUSED) == 0 \
		and flow.practice.s.u8(PracticeMode.ATTACK_DATA) != 0


func _draw() -> void:
	if not _active():
		return
	var view := size
	if view.x < 320.0 or view.y < 200.0:
		return
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var u := clampf(view.y / 1080.0, 0.75, 1.6)
	var font_size := maxi(12, roundi(17.0 * u))
	var line := float(font_size) * 1.5
	var pad := 12.0 * u
	var margin_x := view.x / 13.0
	var margin_y := 20.0 * u
	var panel_w := minf(380.0 * u, view.x * 0.28)
	var panel_h := pad * 2.0 + float(font_size) + line * 4.0 + 8.0 * u
	var key_band := 0.0
	if flow.practice.s.u8(PracticeMode.KEY_DISPLAY) != 0:
		key_band = view.y * 0.17
	var y := view.y - margin_y - panel_h - key_band
	var p1_advantage := mirrored_advantage(_exchange_owner, _exchange_value, 0)
	var p2_advantage := mirrored_advantage(_exchange_owner, _exchange_value, 1)
	var now := Time.get_ticks_msec()
	var p1_punish := _trackers[0].data.punish or now < _punish_hold[0]
	var p2_punish := _trackers[1].data.punish or now < _punish_hold[1]
	var p1_whiff := _trackers[0].data.whiff_punish or (_punish_whiff[0] != 0 and now < _punish_hold[0])
	var p2_whiff := _trackers[1].data.whiff_punish or (_punish_whiff[1] != 0 and now < _punish_hold[1])
	var p1_counter := _trackers[0].data.counter or now < _counter_hold[0]
	var p2_counter := _trackers[1].data.counter or now < _counter_hold[1]
	_panel(Rect2(margin_x, y, panel_w, panel_h), P1_COLOUR, "P1", _trackers[0].data, font, font_size, line, pad,
		p1_advantage, _exchange_valid, _exchange_known, p1_punish, p1_whiff, p1_counter)
	_panel(Rect2(view.x - margin_x - panel_w, y, panel_w, panel_h), P2_COLOUR, "P2", _trackers[1].data, font, font_size,
		line, pad, p2_advantage, _exchange_valid, _exchange_known, p2_punish, p2_whiff, p2_counter)


## The advantage of one exchange from its owner's point of view: the other panel shows the
## opposite number, so a +13 exchange is +13 on one side and -13 on the other.
static func mirrored_advantage(owner: int, value: int, player: int) -> int:
	return value if owner == player else -value


func _panel(rect: Rect2, accent: Color, title: String, data: PracticeFrameData, font: Font, font_size: int,
		line: float, pad: float, advantage: int, valid: bool, known: bool, punish: bool, whiff: bool,
		counter: bool) -> void:
	draw_rect(rect, PANEL_COLOUR)
	draw_rect(Rect2(rect.position, Vector2(rect.size.x, maxf(1.0, pad / 6.0))), accent)
	draw_rect(rect, PANEL_BORDER, false, 1.0)
	var tx := rect.position.x + pad
	var ty := rect.position.y + pad + float(font_size)
	var outline := maxi(1, roundi(pad / 12.0))
	_outlined(font, Vector2(tx, ty), title, font_size, accent, outline)
	var badge_right := rect.end.x - pad
	if punish:
		badge_right = _badge(font, badge_right, ty, tr("FRAME_DATA_PUNISH"),
			WHIFF_PUNISH_COLOUR if whiff else PUNISH_COLOUR, font_size, outline)
	if counter:
		_badge(font, badge_right, ty, tr("FRAME_DATA_COUNTER"), COUNTER_COLOUR, font_size, outline)
	var advantage_text := "---"
	if valid:
		advantage_text = ("+" if advantage >= 0 else "") + str(advantage) if known else tr("FRAME_DATA_KD")
	var values := PackedStringArray([_startup_text(data), advantage_text,
		tr(StringName("FRAME_DATA_" + data.status)), data.distance_text()])
	var ly := ty + line
	for i in LABEL_KEYS.size():
		_outlined(font, Vector2(tx, ly), tr(LABEL_KEYS[i]), font_size, LABEL_COLOUR, outline)
		var value := values[i]
		var w := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		_outlined(font, Vector2(rect.end.x - pad - w, ly), value, font_size, VALUE_COLOUR, outline)
		ly += line


func _startup_text(data: PracticeFrameData) -> String:
	if not data.has_attack:
		return "---"
	return tr("FRAME_DATA_STARTUP_FORMAT") % [data.startup, data.active_first, data.active_last]


func _badge(font: Font, right: float, y: float, text: String, colour: Color, font_size: int,
		outline: int) -> float:
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var at := right - width
	_outlined(font, Vector2(at, y), text, font_size, colour, outline)
	return at - float(font_size) * 0.6


func _outlined(font: Font, at: Vector2, text: String, font_size: int, colour: Color, outline: int) -> void:
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, outline, Color(0.0, 0.0, 0.0, 0.8))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, colour)
