class_name OptionsView
extends PsxCanvas
## The options (title.ovl FUN_800DE480's drawing, menu_sim.option_list_draw, records and key
## configuration): the options backdrop, the page title in font 1, items in font 0 (the cursor's
## item in colour 5 on a pulsing bar, the others 10; a value equal to its default in colour 1,
## else 6, right-aligned in the value column), the records tables, the memory card's messages and
## both players' key configuration.

const BAR := 0xFF4020                ## FUN_800DC838's cursor bar (a GPU colour word)
const MODE_ICONS := 0x800EB45C       ## title.ovl: per mode (u32 mode, u32 uv|clut)
const MODE_ICON_GREY := 0x7E5E
const RECORD_ROW_Y := 0x92
const RECORD_ROW := 0x14
const ORDINALS := ["ST", "ND", "RD", "TH"]
const CARD_MESSAGES := {1: ["SAVE OK!", 1], 6: ["NO TEKKEN3 FILE!", 5], 2: ["SAVE ERROR!", 2]}
const LOAD_MESSAGES := {1: ["LOAD OK!", 1], 6: ["NO TEKKEN3 FILE!", 5], 2: ["LOAD ERROR!", 2]}

## The memory card screens' strings (title.ovl; a prompt is a format that places and colours its text).
const PROMPT_LOAD := 0x800B98F0
const PROMPT_CANCEL := 0x800B9910
const PROMPT_SAVE := 0x800B99C8
const PROMPT_YES := 0x800B9A1C
const PROMPT_NO := 0x800B9A3C
const MESSAGE_INITIALIZE := 0x800B99B0
const MESSAGE_Y := 0x168
const PROMPT_FIRST := [0, 4, 0x15, 2, 6]    ## the first line's arguments: font, column, row, two colours
const PROMPT_SECOND := [0, 4, 0x17, 5, 6]
## FUN_800DC6B4: the four button pictures (uv | clut << 16) in the prompts' blank places, with their x
## from PAD_PICTURES_X.
const PAD_PICTURES := [0x7ED4E060, 0x7ED5E06C, 0x7ED6E078, 0x7ED7E084]
const PAD_PICTURE_DX := [0, 0x12, 0x24, 0x50]
const PAD_PICTURES_X := 0x98
const PAD_PICTURES_Y := 0x19C
const PAD_PICTURE_SIZE := Vector2i(0xC, 0x14)
const PAD_PICTURE_TPAGE := 0x1F
## KEY CONFIGURATION's button boxes (FUN_800DEA48, FUN_800DE838).
const KEY_BOX_SIZE := Vector2i(0x40, 0x16)
const KEY_LINE := 0x12               ## a list line
const KEY_LIST_HEIGHT := 0xD8        ## the open box's extra height: twelve more lines
const KEY_NAME_ADVANCE := 9          ## FUN_800DE838 centres a name at nine pixels a character
const KEY_LINE_ENDS := 0x800B9B84    ## title.ovl: per pad (analog, then the others) each button's u16 x, y
const KEY_LINE_ENDS_DIGITAL := 0x20
const PAD_ANALOG := 9
const KEY_OPENING_LAYER := 4         ## the ordering table entry of an opening or open box (its cursor's: + 1)
const KEY_CLOSING_LAYER := 3
## ▲ STEP and ▼ STEP's arrows: u on texture page 0xB (title.ovl's archive member 8), drawn through
## the font colour's CLUT (0x7E10 | colour).
const KEY_ARROWS := {10: 0x80, 11: 0x8A}
const KEY_ARROW_SIZE := Vector2i(0xA, 0x10)
const KEY_ARROW_CLUT := 0x7E10
const KEY_ARROW_TPAGE := 0xB

var picture_texture: Texture2D
var pads: Array[Texture2D] = []
var options: OptionsScreen
var flow: GameFlow
var frame_count := 0


func setup(hud_data: HudData, game_ram: GameRam, image: VramImage, screens_dir: String) -> void:
	var own := image.duplicate_image()
	own.upload_file(screens_dir.path_join("options.tims"))
	setup_psx(hud_data, game_ram, own)
	pictures_dir = screens_dir
	reload_pictures()


## The options backdrop and the pad pictures, from the texture pack in use.
func reload_pictures() -> void:
	picture_texture = TexturePacks.texture(pictures_dir.path_join("options.png"))
	pads.clear()
	for i in 2:
		pads.append(TexturePacks.texture(pictures_dir.path_join("pad_%d.png" % i)))


func show_state(game: GameFlow) -> void:
	flow = game
	options = game.options
	frame_count = game.fight.vblank
	queue_redraw()


func _title_colour() -> int:
	return 1 if flow.progress.options_colour != 0 else 6




func _draw() -> void:
	begin()
	black()
	image(picture_texture, 0, 0, SCREEN.x, SCREEN.y)
	if options == null or flow.sub != 1:
		return
	match options.page:
		0, 1:
			_list(options.page)
		OptionsScreen.PAGE_RECORDS:
			_records()
		OptionsScreen.PAGE_CARD:
			_list(OptionsScreen.PAGE_CARD)
			_card_message()
		OptionsScreen.PAGE_KEYS:
			_keys()


## FUN_800DC838: the cursor bar behind an option (pulsing).
func _glow(x: float, y: float, w: float, pulse := true) -> void:
	var c := BAR
	if pulse:
		c = scale_colour(BAR, (triangle(frame_count << 4) >> 1) + 0x80)
	fill(x - 3, y - 3, w + 6, 0x16, psx(c))


func _list(p: int) -> void:
	var page: Dictionary = flow.data.option_pages[p]
	var title := str(page["title"])
	if not title.is_empty():
		text(title, 1, _title_colour(), JsonFile.number(page["x"]), JsonFile.number(page["y"]))
	var x := JsonFile.number(page["list_x"])
	var y := JsonFile.number(page["list_y"])
	var spacing := JsonFile.number(page["spacing"])
	var width := JsonFile.number(page["value_width"])
	var items: Array = page["items"]
	for i in items.size():
		if options.item_hidden(p, i):
			continue
		var e: Dictionary = items[i]
		var label := str(e["label"])
		var colour := 10
		var layout := JsonFile.number(e["layout"])
		if i == options.cursors[p]:
			colour = 5
			_glow(x, y, text_width(label, 0) if layout == 1 else width)
		text(label, 0, colour, x, y)
		var values: Array = e["values"]
		if layout == 2 and not values.is_empty():
			var v := options.item_value(p, i)
			var shown := str(values[clampi(v, 0, values.size() - 1)])
			var default_value := JsonFile.number(e["kind"]) != 0 and JsonFile.number(e["value"]) == v
			text(shown, 0, 1 if default_value else 6, x + width - text_width(shown, 0), y)
		y += spacing
	if p == 1:
		_mode_boxes(items[options.cursors[1]] as Dictionary)


## FUN_800DC914: the pictures of the modes the item applies to (greyed without the mode's bit).
func _mode_boxes(item: Dictionary) -> void:
	var mask := JsonFile.number(item["modes"])
	var n := options.modes.size()
	fill(0xF6, 0x28, 0x62, n * 0xE + 4, psx(0xC0C0C0))
	fill(0xF7, 0x2A, 0x60, n * 0xE, Color.BLACK)
	for i in n:
		var m := options.modes[i]
		var uv := 0
		for k in flow.data.option_modes.size():
			if ram.u32(MODE_ICONS + 8 * k) == m:
				uv = ram.u32(MODE_ICONS + 8 * k + 4)
		if not (mask >> (m & 31)) & 1:
			uv = (uv & 0xFFFF) | (MODE_ICON_GREY << 16)
		sprt(0xF7, 0x2A + 0xE * i, 0x60, 0xE, uv, 0xB)


func _records() -> void:
	text("RECORDS", 1, 6, 0x8B, 0x28)
	var sub := options.record_page
	centred(flow.data.record_titles[sub], 0, 6, 0xB8, 0x5A)
	text("PAGE:%d" % (sub + 1), 0, 6, 0xE, 2)
	var ids := options.record_lists[sub]
	var top := options.record_tops[sub]
	var progress := flow.progress
	for i in mini(ids.size() - top, 10):
		var row := top + i
		var y := RECORD_ROW_Y + RECORD_ROW * i
		var id := ids[row]
		var ordinal: String = ORDINALS[row % 10 if row < 4 else 3]
		text(_rank_format() % [mini(row + 1, 99), ordinal], 0, 6, 0x12, y)
		match sub:
			0:
				_name(id, y)
				var t := mini(progress.time_record(id), 359_999)
				var sec := t / 60
				text("%02d'%02d\"%02d" % [sec / 60, sec % 60, (t % 60) * 100 / 60], 0, 6, 0xC6, y)
				text(progress.time_record_name(id), 0, 6, 0x132, y)
			1:
				var s := progress.survivor(id)
				_name(s.x >> 2, y)
				text("%3d %s" % [s.y, "WIN" if s.y == 1 else "WINS"], 0, 6, 0xC6, y)
				text(progress.survivor_name(id), 0, 6, 0x132, y)
			2:
				_name(id, y)
				var share := RankingScreen.permille(progress.usage(id), options.record_total)
				text("%d.%d%%" % [share / 10, share % 10], 0, 1 if share >= 1000 else 6, 0xE1, y)
				text("%d" % progress.usage(id), 0, 6, 0x120, y)
			3:
				_name(id, y)
				var w := progress.stat(id, 1)
				var l := progress.stat(id, 2)
				var rate := RankingScreen.permille(w, w + l)
				text("%d.%d%%" % [rate / 10, rate % 10], 0, 6, 0xAB, y)
				text("%d" % w, 0, 6, 0xEA, y)
				text("%d" % l, 0, 6, 0x120, y)


## The records' rank: the USA release pads it to two digits.
func _rank_format() -> String:
	return ram.locale.record_rank if ram.locale != null and ram.locale.english else "%d%s"


func _name(character: int, y: float) -> void:
	var record := flow.fight.tables.character(character * 4)
	centred(str(record["name"]), 0, 6, 0x7E, y)


func _card_message() -> void:
	var sub := options.subs[OptionsScreen.PAGE_CARD]
	if sub == 0:
		return
	var state := options.card_state
	var prompts := card_prompts(sub, state)
	if not prompts.is_empty():
		if state == 4:
			centred(ram.string(MESSAGE_INITIALIZE), 0, 7, 0xB8, MESSAGE_Y)
		_card_prompts(prompts)
		return
	if state == 0:
		return
	var table := LOAD_MESSAGES if sub == 2 else CARD_MESSAGES
	var e: Array = table.get(state, ["SOMETHING MESSAGE", 3])
	var colour: int = e[1]
	centred(str(e[0]), 0, colour, 0xB8, MESSAGE_Y)


## The prompts (title.ovl string addresses) memory card screen `sub` (1 save, 2 load, 3 auto save)
## shows in `state` (0 asking, else the card's result + 1; FUN_800DD544, 800DD198, 800DD9E4):
## Start to do it and any other button to leave. Empty when the screen shows a message.
static func card_prompts(sub: int, state: int) -> Array[int]:
	match sub:
		1:
			if state == 0 or state == 4:
				return [PROMPT_SAVE, PROMPT_CANCEL]
		2:
			if state == 0:
				return [PROMPT_LOAD, PROMPT_CANCEL]
		3:
			if state == 4 or state == 6:
				return [PROMPT_YES, PROMPT_NO]
	return []


## FUN_800DC6B4 and the two prompt lines.
func _card_prompts(prompts: Array[int]) -> void:
	print_fmt(ram.string(prompts[0]), PROMPT_FIRST)
	print_fmt(ram.string(prompts[1]), PROMPT_SECOND)
	for i in PAD_PICTURES.size():
		var dx: int = PAD_PICTURE_DX[i]
		var uv_clut: int = PAD_PICTURES[i]
		sprt(PAD_PICTURES_X + dx, PAD_PICTURES_Y, PAD_PICTURE_SIZE.x, PAD_PICTURE_SIZE.y, uv_clut, PAD_PICTURE_TPAGE)


## FUN_800DF630: both players' pad pictures, button boxes, VIBRATION, DEFAULT and EXIT.
func _keys() -> void:
	text("KEY CONFIGURATION", 1, _title_colour(), 0x4A, 0x28)
	for rec in options.keys:
		var x := rec.x + 0x14
		var y := rec.y
		image(pads[0], x, y + 0x88)
		for row in key_box_order(rec.rows):
			_key_box(rec, row)
		_item("SETTING", rec.selected == 0, x, y + 0x154)
		var vib := flow.progress.u8(0x1C + rec.player)
		_item("VIBRATION    " + ("YES" if vib != 0 else " NO"), rec.selected == 1, x, y + 0x16E)
		_item("DEFAULT", rec.selected == 2, x, y + 0x188)
		_item("EXIT", rec.selected == 3, x, y + 0x1A2)


## The ordering table entry a button's box is drawn in: its own layer when closed, 3 while it
## closes, 4 while it opens or is open (FUN_800DEA48).
static func key_box_layer(row: OptionsScreen.KeyRow) -> int:
	match row.state:
		0:
			return row.layer
		1, 2:
			return KEY_OPENING_LAYER
	return KEY_CLOSING_LAYER


## The boxes back to front, as the game's ordering table draws them: entry by entry, and in an
## entry the box filed last first (the rows are filed in order).
static func key_box_order(rows: Array[OptionsScreen.KeyRow]) -> Array[OptionsScreen.KeyRow]:
	var n := rows.size()
	var key := func(row: OptionsScreen.KeyRow) -> int: return key_box_layer(row) * n + n - 1 - rows.find(row)
	var order: Array[OptionsScreen.KeyRow] = []
	order.assign(rows)
	order.sort_custom(func(a: OptionsScreen.KeyRow, b: OptionsScreen.KeyRow) -> bool: return (key.call(a) as int) < (key.call(b) as int))
	return order


## The actions a box lists: all of them while it opens or is open, else the button's own.
static func key_box_actions(state: int, current: int) -> Array[int]:
	var actions: Array[int] = []
	if state == 1 or state == 2:
		actions.assign(range(OptionsScreen.KEY_ACTIONS))
	else:
		actions.append(current)
	return actions


## FUN_800DE838's colour of an action: 5 for the button's own on an open list, 10 for one another
## button has (`used`: a bit per action), else 6.
static func key_action_colour(action: int, selected: bool, used: int) -> int:
	if selected:
		return 5
	return 10 if (used >> action) & 1 else 6


## `a` moved k/8 of the way to `b`, truncated towards `a` (FUN_800DEA48's box movement).
static func lerp8(a: int, b: int, k: int) -> int:
	return a + (((b - a) * k) >> 3) if a < b else a - (((a - b) * k) >> 3)


## FUN_800DEA48: a button's box, moving over 8 frames between its place and the list's: the
## button's action, or while the box opens and is open the whole list, the button's own action on
## the pulsing bar; and the leader line from the box to the button on the pad picture.
func _key_box(rec: OptionsScreen.KeyRecord, row: OptionsScreen.KeyRow) -> void:
	var k := row.open
	var l := row.layout
	var current := flow.progress.button_action(rec.player, row.button)
	var x := rec.x + lerp8(l[0], l[2], k)
	var top := rec.y + lerp8(l[1], l[3], k)
	var height := (KEY_LIST_HEIGHT * k) >> 3
	var colour := psx(row.colour)
	var from := Vector2(x + lerp8(l[4], l[6], k), top + lerp8(l[5], l[7], k))
	var end := KEY_LINE_ENDS + (0 if rec.pad_kind == PAD_ANALOG else KEY_LINE_ENDS_DIGITAL) + 4 * row.button
	var tip := Vector2(rec.x + ram.u16(end), rec.y + ram.u16(end + 2))
	flat_triangle(from, from + Vector2(5, 0), tip, colour)
	line(from.x + 2, from.y, tip.x, tip.y, colour)
	fill(x, top, KEY_BOX_SIZE.x, KEY_BOX_SIZE.y + height, colour)
	fill(x + 1, top + 2, KEY_BOX_SIZE.x - 2, KEY_BOX_SIZE.y - 4 + height, Color.BLACK)
	var actions := key_box_actions(row.state, current)
	var listed := actions.size() > 1
	actions.reverse()                # filed in order, drawn last first
	if listed:
		actions.erase(current)
		actions.append(current)      # the cursor's action is one entry nearer
	for action in actions:
		var line_y := rec.y + lerp8(l[1], l[3] + KEY_LINE * action, k)
		var selected := listed and action == current
		_key_action(x, line_y, action, selected, rec.used if listed else 0)


## FUN_800DE838: an action centred in its box, the STEPs with their arrow; the cursor's on a
## pulsing bar.
func _key_action(x: float, y: float, action: int, selected: bool, used: int) -> void:
	var colour := key_action_colour(action, selected, used)
	if selected:
		fill(x + 1, y + 2, KEY_BOX_SIZE.x - 2, KEY_BOX_SIZE.y - 4, psx(scale_colour(BAR, (triangle(frame_count << 4) >> 1) + 0x80)))
	var name := flow.data.key_names[action]
	text(name, 0, colour, x + 0x20 - ((name.length() * KEY_NAME_ADVANCE) >> 1), y + 3)
	if KEY_ARROWS.has(action):
		var u: int = KEY_ARROWS[action]
		sprt(x + 8, y + 3, KEY_ARROW_SIZE.x, KEY_ARROW_SIZE.y, u | (KEY_ARROW_CLUT | colour) << 16, KEY_ARROW_TPAGE)


func _item(label: String, selected: bool, x: float, y: float) -> void:
	if selected:
		_glow(x, y, text_width(label, 0))
	text(label, 0, 5 if selected else 10, x, y)
