class_name SessionPlay
extends RefCounted
## A netplay session's whole game as the tests play it (tests/game/test_net_*.gd): the flows built
## from START as the game builds them (NetRollback.enter_session; the attract demonstrations'
## performances too, for a main menu left idle), and the host's hands in the main menu: one press
## every MENU_PERIOD frames moves the cursor to a mode's entry and chooses it. From an exit frame
## the host leaves the mode with the game's soft reset (Start held, Select pressed again and
## again) and chooses EXIT, which ends the session.

## Frames between two menu presses: more than any input delay, so that the press before shows on
## the side's flow before the next is chosen.
const MENU_PERIOD := NetProtocol.MAX_DELAY + 4
const SELECT_PERIOD := 8                ## frames between the soft reset's Select presses
## Random pads hold neither Start nor Select: no pause, no soft reset by chance.
const RANDOM_MASK := 0xFFFF & ~(PadState.START | PadState.SELECT)

static var _enbu: EnbuAssets


## The session's flow from `start` on `content` and `data` (TestSuite's), its rules XORed with
## `rules_flip`.
static func flow(content: FightContent, data: FlowData, start: NetProtocol.Start, rules_flip := 0) -> GameFlow:
	if _enbu == null:
		_enbu = EnbuAssets.load_from(AssetCatalog.ROOT)
	var f := GameFlow.new(content, data, RuleSet.from_bits(start.rules ^ rules_flip), start.seed)
	f.performance_factory = _enbu.performance
	NetRollback.enter_session(f, start)
	return f


## Whether the main menu takes a choice on `flow`.
static func in_menu(flow: GameFlow) -> bool:
	return flow.state == GameFlow.State.MENU and flow.sub == 1


## The host's word for session frame `frame` in the main menu as `flow` shows it: towards the entry
## of `mode` (MainMenu.MODE_EXIT: EXIT), then the choice.
static func menu_word(flow: GameFlow, frame: int, mode: int) -> int:
	if frame % MENU_PERIOD != 0:
		return 0
	var target := -1
	for i in flow.menu.entries.size():
		if flow.menu.entries[i].entry.mode == mode:
			target = i
	var cursor := flow.progress.menu_cursor
	if target < 0:
		return 0
	if cursor < target:
		return PadState.DOWN
	if cursor > target:
		return PadState.UP
	return PadState.CROSS


## The host's word for session frame `frame` while it leaves a mode: Start held, Select pressed every
## other SELECT_PERIOD frames.
static func reset_word(frame: int) -> int:
	return PadState.START | (PadState.SELECT if (frame / SELECT_PERIOD) % 2 == 1 else 0)


## A side's word for frame `frame` as `flow` shows the game: in the main menu the host picks `mode`
## (EXIT from `exit_frame` on) and the client waits; on the transition screen and the menu's other
## sub-states nobody presses (a word reaches the flow `delay` frames later: one chosen there would
## press in the menu); from `exit_frame` the host leaves the mode; else `played`, the side's own pads.
static func word(flow: GameFlow, host: bool, frame: int, mode: int, exit_frame: int, played: int) -> int:
	if in_menu(flow):
		if not host:
			return 0
		return menu_word(flow, frame, MainMenu.MODE_EXIT if frame >= exit_frame else mode)
	if flow.state == GameFlow.State.MENU or flow.state == GameFlow.State.TRANSITION:
		return 0
	if frame >= exit_frame:
		return reset_word(frame) if host else 0
	return played
