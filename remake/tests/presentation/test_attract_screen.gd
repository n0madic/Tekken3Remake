extends TestSuite
## The attract loop's 2D screens (FUN_8004FA38, FUN_800DAAD8) write their texts in the game's own
## font at the original draw calls' positions, and fade `NAMCO PRESENTS.` by a subtracted grey.

const SCREENS := "res://imported/screens"
const HUD := "res://imported/hud"
const FONT := 0
const PRESENTS_TEXT := 1                      ## presents_mode: the line shown in full
const NO_PICTURE := -1
const BLINK_ON := 0x10                        ## a frame counter with the prompt shown
const DISC_DATA := true


func test_presents_line_is_one_run_in_two_colours() -> void:
	var view := _view()
	if view == null:
		return
	view.show_frame(PRESENTS_TEXT, 0, NO_PICTURE, 0)
	var lines := view.lines()
	if expect_equal(lines.size(), 2, "two parts"):
		_expect_line(lines[0], 2, Vector2i(117, 240))
		# The second part follows the first one's six characters, nine pixels each.
		_expect_line(lines[1], 6, Vector2i(171, 240))
	view.free()


func test_title_texts_at_the_original_positions() -> void:
	var view := _view()
	if view == null:
		return
	view.prompt = 1
	view.show_frame(-1, 0, AttractScreen.PICTURE_TITLE_PROMPT, BLINK_ON)
	var lines := view.lines()
	if expect_equal(lines.size(), 3, "the prompt and the copyright"):
		# 0xB8 less the prompt's half width of the game's table (90).
		_expect_line(lines[0], 5, Vector2i(94, 364))
		_expect_line(lines[1], 6, Vector2i(45, 412))
		# The second copyright line starts with six spaces at x 45.
		_expect_line(lines[2], 6, Vector2i(99, 432))
	view.show_frame(-1, 0, AttractScreen.PICTURE_TITLE_PROMPT, 0)
	expect_equal(view.lines().size(), 2, "the prompt blinks")
	view.show_frame(-1, 0, AttractScreen.PICTURE_TITLE, BLINK_ON)
	expect_equal(view.lines().size(), 0, "the plain title has no text")
	view.free()


func test_texts_use_the_game_font_glyphs() -> void:
	var view := _view()
	if view == null:
		return
	var font: HudData.FontInfo = view.hud.fonts[FONT]
	var glyphs := font.columns * 4              # the sheets hold four rows of characters
	var seen := ""
	for state: Array in [[PRESENTS_TEXT, NO_PICTURE], [-1, AttractScreen.PICTURE_TITLE_PROMPT]]:
		for prompt in view.data.prompts.size():
			view.prompt = prompt
			view.show_frame(state[0] as int, 0, state[1] as int, BLINK_ON)
			for line in view.lines():
				seen += line.text
				for i in line.text.length():
					var n := line.text.unicode_at(i) - font.first
					expect(n >= 0 and n < glyphs, "a glyph for %s in %s" % [line.text[i], line.text])
	expect(seen.contains("@"), "the copyright sign is the font's @")
	view.free()


## The USA release's copyright lines differ in length: each is centred where the original line's
## text is (made-up texts of the USA lengths).
func test_other_language_is_centred_on_the_original_line() -> void:
	var view := _view()
	if view == null:
		return
	var locale := TextLocale.new()
	var table := {}
	for i in view.data.copyright.size():
		table[view.data.copyright[i].text.replace("©", "@")] = ["A".repeat(34), "B".repeat(19)][i]
	locale.blocks = {"title": table}
	locale.english = true
	view.set_locale(locale)
	view.show_frame(-1, 0, AttractScreen.PICTURE_TITLE_LOGO, 0)
	var lines := view.lines()
	if expect_equal(lines.size(), 2, "the copyright"):
		expect_equal(lines[0].text, "A".repeat(34), "the other language's first line")
		_expect_line(lines[0], 6, Vector2i(31, 412))
		_expect_line(lines[1], 6, Vector2i(99, 432))
	view.free()


func test_presents_fade_subtracts_the_rest_of_the_level() -> void:
	var view := _view()
	if view == null:
		return
	var cases := [
		# presents mode, level, grey subtracted
		[0, 0, 255], [0, 8, 247], [0, 128, 127], [0, 248, 7], [0, 256, 0],
		[PRESENTS_TEXT, 0, 0], [2, 0, 0], [3, 0, 0],
	]
	for c: Array in cases:
		view.show_frame(c[0] as int, c[1] as int, NO_PICTURE, 0)
		expect_equal(view.presents_shade(), c[2], "mode %d, level %d" % [c[0], c[1]])
	view.free()


## The screen set up from the conversion; null, and the test skipped, without it.
func _view() -> AttractScreen:
	if not require(SCREENS.path_join("screens.json")) or not require(HUD.path_join("hud.json")):
		return null
	var view := AttractScreen.new()
	view.setup(HudData.load_from(HUD), ScreenData.load_from(SCREENS), false)
	return view


func _expect_line(line: ScreenData.Text, colour: int, at: Vector2i) -> void:
	expect_equal(line.font, FONT, "%s: font" % line.text)
	expect_equal(line.colour, colour, "%s: colour" % line.text)
	expect_equal(line.at, at, "%s: position" % line.text)
