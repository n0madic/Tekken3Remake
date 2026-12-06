extends TestSuite
## A netplay session's flow (NetRollback.enter_session and step_frame), as both sides and a log's
## replay build and step it: from START it has no movies and no Theater music, EXIT in its main menu
## (reading DISCONNECT), and opens the main menu through the transition screen as after a card read;
## a session frame that starts a movie (Theater's movie page) ends it within the frame, so that a
## state copy can take every session frame and the copy steps on as the original does.

const SEED := 77
const MOVIE_LIMIT := 1200               ## frames to reach Theater and choose a movie


func test_session_flow_starts_at_the_main_menu() -> void:
	var start := _start()
	if start == null:
		return
	# The game builds a side's two flows on one FlowData: both enter the session.
	SessionPlay.flow(_flow_content, _flow_data, start)
	var flow := SessionPlay.flow(_flow_content, _flow_data, start)
	expect(not flow.movies_available and not flow.theater.music_available, "no movies, no Theater music")
	var exits := flow.data.menu_entries.filter(func(e: FlowData.MenuEntry) -> bool: return e.mode == MainMenu.MODE_EXIT)
	expect_equal(exits.size(), 1, "one EXIT in the main menu")
	expect(exits.size() == 1 and (exits[0] as FlowData.MenuEntry).text == MainMenu.DISCONNECT_TEXT, "reading DISCONNECT")
	expect_equal(flow.progress.save_data(), start.progress, "the host's progress")
	expect_equal([flow.state, flow.progress.transition_target], [GameFlow.State.TRANSITION, GameFlow.State.MENU],
		"to the main menu through the transition screen")
	expect_equal([flow.progress.card_read, flow.region.loaded_mode_overlay], [1, 0xFF],
		"the card counts as read, no mode overlay is loaded")


func test_a_movie_ends_within_its_frame() -> void:
	var start := _start()
	if start == null:
		return
	var flow := SessionPlay.flow(_flow_content, _flow_data, start)
	var none := PackedInt32Array([0, 0, 0])
	var played := false
	for f in MOVIE_LIMIT:
		var word := 0
		if SessionPlay.in_menu(flow):
			word = SessionPlay.menu_word(flow, f, MainMenu.MODE_THEATER)
		elif flow.state == GameFlow.State.ENDING and flow.sub == 1 and f % SessionPlay.MENU_PERIOD == 0:
			word = PadState.CROSS
		var starting := flow.state == GameFlow.State.ENDING and flow.sub == 2
		NetRollback.step_frame(flow, PackedInt32Array([word, 0, 0]))
		if not starting:
			continue
		played = true
		expect(not flow.movie_blocking and flow.movie_started < 0, "the movie ends within the frame that starts it")
		expect_equal(flow.sub, 1, "back on the movie page")
		var copy := SessionPlay.flow(_flow_content, _flow_data, start)
		copy.copy_state_from(flow)
		expect_equal(StateDigest.of(copy), StateDigest.of(flow), "a copy takes that frame")
		NetRollback.step_frame(flow, none)
		NetRollback.step_frame(copy, none)
		expect_equal(StateDigest.of(copy), StateDigest.of(flow), "and steps on as the original")
		break
	expect(played, "Theater played a movie")


## A START with every mode and movie open, from the game's defaults; null (the test skipped) without
## the game.
func _start() -> NetProtocol.Start:
	var reference := imported_flow(SEED)
	if reference == null:
		return null
	ProgressRules.open_all(reference.progress)
	var start := NetProtocol.Start.new()
	start.seed = SEED
	start.progress = reference.progress.save_data()
	return start
