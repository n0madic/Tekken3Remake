extends TestSuite
## KEY CONFIGURATION's button boxes (title.ovl FUN_800DEA48, FUN_800DE838): an opening or open box
## lists all 13 actions, in the game's colours, over the other boxes; ▲ STEP and ▼ STEP have their
## arrows (issue n0madic/Tekken3Remake#43).

const FACE_ACTIONS := 0b1111        ## the face buttons' defaults in use: LP, RP, LK, RK
const ARROW_ROWS := Vector2i(4, 11)  ## the arrows' first and last filled rows (their outline is transparent)


func _row(state: int, layer: int) -> OptionsScreen.KeyRow:
	var row := OptionsScreen.KeyRow.new()
	row.state = state
	row.layer = layer
	return row


func test_an_opening_or_open_box_lists_every_action() -> void:
	for state: int in [1, 2]:
		var actions := OptionsView.key_box_actions(state, 12)
		expect_equal(actions.size(), OptionsScreen.KEY_ACTIONS, "state %d lists every action" % state)
		for i in actions.size():
			expect_equal(actions[i], i, "state %d line %d" % [state, i])


func test_a_closed_or_closing_box_shows_its_action() -> void:
	for state: int in [0, 3]:
		var actions := OptionsView.key_box_actions(state, 4)
		expect(actions.size() == 1 and actions[0] == 4, "state %d shows the button's own action" % state)


func test_action_colours() -> void:
	expect_equal(OptionsView.key_action_colour(1, true, FACE_ACTIONS), 5, "the cursor's action")
	expect_equal(OptionsView.key_action_colour(2, false, FACE_ACTIONS), 10, "an action another button has")
	expect_equal(OptionsView.key_action_colour(4, false, FACE_ACTIONS), 6, "a free action")


## Entry by entry (closed boxes in their layer, a closing box in 3, an opening or open one in 4),
## and in an entry the box filed last first.
func test_boxes_are_drawn_in_ordering_table_order() -> void:
	var rows: Array[OptionsScreen.KeyRow] = [_row(0, 0), _row(0, 0), _row(2, 1), _row(0, 1), _row(3, 0)]
	var order := OptionsView.key_box_order(rows)
	var expected: Array[OptionsScreen.KeyRow] = [rows[1], rows[0], rows[3], rows[4], rows[2]]
	expect(order == expected, "the open box last, the closing one before it")


func test_box_movement_truncates_towards_the_start() -> void:
	expect_equal(OptionsView.lerp8(18, 105, 4), 61, "moving right")
	expect_equal(OptionsView.lerp8(114, 74, 3), 99, "moving up")
	expect_equal(OptionsView.lerp8(18, 105, 8), 105, "all the way")
	expect_equal(OptionsView.lerp8(114, 74, 0), 114, "not yet")


## The converted options pictures hold the STEP arrows (title.ovl's archive member 8): the up one
## narrow at the top, the down one at the bottom.
func test_step_arrows_are_converted() -> void:
	var screens := AssetCatalog.ROOT.path_join("screens")
	if not require(screens.path_join("options.tims")):
		return
	var vram := VramImage.load_system(screens.path_join("vram_system.bin"))
	vram.upload_file(screens.path_join("options.tims"))
	var widths: Array[Vector2i] = []
	for action: int in [10, 11]:
		var u: int = OptionsView.KEY_ARROWS[action]
		var size := OptionsView.KEY_ARROW_SIZE
		var image := vram.sprite(u, 0, size.x, size.y, OptionsView.KEY_ARROW_CLUT | 6, OptionsView.KEY_ARROW_TPAGE).get_image()
		widths.append(Vector2i(_opaque(image, ARROW_ROWS.x), _opaque(image, ARROW_ROWS.y)))
	expect(widths[0].x > 0 and widths[0].x < widths[0].y, "▲ STEP's arrow points up (%s); convert again" % widths[0])
	expect(widths[1].y > 0 and widths[1].x > widths[1].y, "▼ STEP's arrow points down (%s); convert again" % widths[1])


static func _opaque(image: Image, y: int) -> int:
	var n := 0
	for x in image.get_width():
		if image.get_pixel(x, y).a > 0:
			n += 1
	return n
