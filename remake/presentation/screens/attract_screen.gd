class_name AttractScreen
extends ScreenCanvas
## Draws the attract loop's 2D screens (FUN_8004FA38, FUN_800DAAD8): the transition screen's
## `NAMCO PRESENTS.` with its subtracted fade, and the title picture with its prompt, logo and
## copyright, the texts in the game's font at the original positions.

const PICTURE_BLACK := 0
const PICTURE_TITLE_PROMPT := 2
const PICTURE_TITLE_LOGO := 3
const PICTURE_TITLE_COPYRIGHT := 4
const PICTURE_TITLE := 5
const PROMPT_BLINK := 0x30                ## the prompt shows while bit 4 or 5 of the frame counter is set
const FADE_END := 0x100                   ## the fade level from which the line shows in full
const FADE_BOX := Vector2i(0x87, 0x12)    ## the fade's TILE over the line, from its position

var data: ScreenData
var title_texture: Texture2D
var logo_texture: Texture2D
var presents_mode := -1
var presents_level := 0
var picture := -1
var frame_count := 0
var prompt := 1                           ## which start prompt: no pad, P1, P2, both
var _drawn := PackedInt32Array()          ## what the last drawing showed (show_frame redraws on a change)


var enbu_variant := false
var locale: TextLocale                    ## the texts' language (the copyright; the USA title picture)


func setup(hud_data: HudData, screens: ScreenData, enbu: bool) -> void:
	setup_canvas(hud_data)
	# The title picture and the logo are drawn filtered; the texts' pass keeps the glyphs' pixels.
	texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE
	add_pass(CanvasItemMaterial.BLEND_MODE_MIX, _texts)
	add_pass(CanvasItemMaterial.BLEND_MODE_SUB, _fade)
	data = screens
	enbu_variant = enbu
	reload_pictures()


## The title picture of title.ovl, or the copy enbu.ovl shows after the demonstration.
func setup_variant(enbu: bool) -> void:
	if enbu != enbu_variant:
		enbu_variant = enbu
		reload_pictures()


## The pictures of the variant in the texts' language (the USA title picture in English), from
## the texture pack in use.
func reload_pictures() -> void:
	if data == null:
		return
	var suffix := "_enbu" if enbu_variant else ""
	var title := data.directory.path_join("title%s.png" % suffix)
	title_texture = TexturePacks.texture(locale.file_or("title%s.png" % suffix, title) if locale != null else title)
	logo_texture = TexturePacks.texture(data.directory.path_join("namco%s.png" % suffix))
	_drawn = PackedInt32Array()
	redraw()


func set_locale(texts: TextLocale) -> void:
	locale = texts
	if data != null:
		reload_pictures()


func show_frame(presents: int, level: int, kind: int, frames: int) -> void:
	presents_mode = presents
	presents_level = level
	picture = kind
	frame_count = frames
	# Only what the drawing reads: the fade level while the line fades in, the prompt and its blink
	# on the title with the prompt.
	var with_prompt := picture == PICTURE_TITLE_PROMPT
	var shown := PackedInt32Array([presents_mode, presents_level if presents_mode == 0 else 0, picture,
		frame_count & PROMPT_BLINK if with_prompt else 0, prompt if with_prompt else 0])
	if shown != _drawn:
		_drawn = shown
		redraw()


## The texts this frame draws, in the texts' language, each at its pen position.
func lines() -> Array[ScreenData.Text]:
	var out: Array[ScreenData.Text] = []
	if presents_mode == 0 or presents_mode == 1:
		var x := 0                           # the parts are one line: each follows the ones before
		for t in data.presents:
			var shown := _shown(t)
			out.append(t.drawn_as(shown, t.at + Vector2i(x, 0)))
			x += text_width(shown, t.font)
	if picture == PICTURE_TITLE_PROMPT and frame_count & PROMPT_BLINK:
		var p := data.prompts[clampi(prompt, 0, data.prompts.size() - 1)]
		out.append(p.drawn_as(_shown(p), p.at))
	if picture >= PICTURE_TITLE_PROMPT and picture <= PICTURE_TITLE_COPYRIGHT:
		for t in data.copyright:
			out.append(_centred_on_original(t))
	return out


## The grey the fade's subtractive TILE takes from the line this frame: 255 less the fade level
## while the line fades (0: nothing).
func presents_shade() -> int:
	return 0xFF - presents_level if presents_mode == 0 and presents_level < FADE_END else 0


func _draw() -> void:
	if data == null or size.y < 1.0:
		return
	begin()
	if (presents_mode >= 0 and presents_mode <= 2) or picture == PICTURE_BLACK:
		black()
	if picture >= PICTURE_TITLE_PROMPT and picture <= PICTURE_TITLE:
		black()
		image(title_texture, 0, 0, SCREEN.x, SCREEN.y)
		if picture == PICTURE_TITLE_PROMPT or picture == PICTURE_TITLE_LOGO:
			image(logo_texture, data.logo_at.x, data.logo_at.y)


func _texts() -> void:
	for t in lines():
		text(t.text, t.font, t.colour, t.at.x, t.at.y)


func _fade() -> void:
	var shade := presents_shade()
	if shade > 0:
		var at := data.presents[0].at
		fill(at.x, at.y, FADE_BOX.x, FADE_BOX.y, Color8(shade, shade, shade))


## A line in the texts' language, centred where the original line's text (without its leading
## spaces) is: the original keeps its position, the USA release's lines of other lengths centre
## on it.
func _centred_on_original(t: ScreenData.Text) -> ScreenData.Text:
	var body := t.text.strip_edges()
	var lead := t.text.length() - t.text.strip_edges(true, false).length()
	var centre := t.at.x + text_width(t.text.left(lead), t.font) + text_width(body, t.font) / 2.0
	var shown := _shown(t).strip_edges()
	return t.drawn_as(shown, Vector2i(floori(centre - text_width(shown, t.font) / 2.0), t.at.y))


## A text in the texts' language, in the font's codes: the converted texts write the font's @, its
## © glyph, as ©.
func _shown(t: ScreenData.Text) -> String:
	var codes := t.text.replace("©", "@")
	return codes if locale == null else locale.text("title", codes)
