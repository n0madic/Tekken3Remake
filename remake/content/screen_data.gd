class_name ScreenData
extends RefCounted
## The attract loop's 2D screen data (`imported/screens/`, tools/remake_import/screens.py):
## the title pictures' directory, and the texts with their original font, colour and position on
## the 368 × 480 screen.


class Text:
	var text: String
	var font: int
	var colour: int
	var at: Vector2i                     ## the pen position the line starts at

	## This text written as `shown` from `pen`.
	func drawn_as(shown: String, pen: Vector2i) -> Text:
		return ScreenData._text(shown, font, colour, pen)


var directory: String
var presents: Array[Text] = []       ## one line in parts of a colour each, all at the line's position
var prompts: Array[Text] = []        ## no pad, P1, P2, both
var copyright: Array[Text] = []
var logo_at: Vector2i


static func load_from(dir: String) -> ScreenData:
	var data: Dictionary = JsonFile.read(dir.path_join("screens.json"))
	var s := ScreenData.new()
	s.directory = dir
	var presents: Dictionary = data.get("presents", {})
	var at := JsonFile.ints(presents.get("at", [0, 0]))
	var presents_font: int = presents.get("font", 0)
	for part: Dictionary in presents.get("parts", []):
		var colour: int = part["colour"]
		s.presents.append(_text(str(part["text"]), presents_font, colour, Vector2i(at[0], at[1])))
	var prompts: Dictionary = data.get("start_prompts", {})
	var prompt_font: int = prompts.get("font", 0)
	var prompt_colour: int = prompts.get("colour", 5)
	var centre: int = prompts.get("centre_x", 184)
	var prompt_y: int = prompts.get("y", 0)
	for p: Dictionary in prompts.get("texts", []):
		# The game's table gives each prompt's half width; its pen starts that far left of centre.
		var half_width: int = p["half_width"]
		s.prompts.append(_text(str(p["text"]), prompt_font, prompt_colour, Vector2i(centre - half_width, prompt_y)))
	for c: Dictionary in data.get("copyright", []):
		var pen := JsonFile.ints(c["at"])
		var font: int = c["font"]
		var colour: int = c["colour"]
		s.copyright.append(_text(str(c["text"]), font, colour, Vector2i(pen[0], pen[1])))
	var logo := JsonFile.ints(data.get("logo_at", [0, 0]))
	s.logo_at = Vector2i(logo[0], logo[1])
	return s


static func _text(text: String, font: int, colour: int, at: Vector2i) -> Text:
	var t := Text.new()
	t.text = text
	t.font = font
	t.colour = colour
	t.at = at
	return t
