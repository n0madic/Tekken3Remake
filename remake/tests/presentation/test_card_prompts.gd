extends TestSuite
## The memory card screens ask with two prompt lines (title.ovl FUN_800DD198, 800DD544, 800DD9E4)
## until a card result puts its message in their place.


func _is_prompt(sub: int, state: int, first: int, second: int) -> bool:
	var prompts := OptionsView.card_prompts(sub, state)
	return prompts.size() == 2 and prompts[0] == first and prompts[1] == second


func test_save_asks_until_it_is_done() -> void:
	expect(_is_prompt(1, 0, OptionsView.PROMPT_SAVE, OptionsView.PROMPT_CANCEL), "CARD SAVE asks first")
	expect(_is_prompt(1, 4, OptionsView.PROMPT_SAVE, OptionsView.PROMPT_CANCEL), "an unformatted card asks again")
	for state: int in [1, 2, 3, 5, 6]:
		expect(OptionsView.card_prompts(1, state).is_empty(), "the result %d shows its message" % state)


func test_load_asks_once() -> void:
	expect(_is_prompt(2, 0, OptionsView.PROMPT_LOAD, OptionsView.PROMPT_CANCEL), "CARD LOAD asks first")
	for state: int in range(1, 7):
		expect(OptionsView.card_prompts(2, state).is_empty(), "the result %d shows its message" % state)


func test_auto_save_asks_yes_or_no() -> void:
	expect(_is_prompt(3, 4, OptionsView.PROMPT_YES, OptionsView.PROMPT_NO), "an unformatted card asks")
	expect(_is_prompt(3, 6, OptionsView.PROMPT_YES, OptionsView.PROMPT_NO), "a card with no file asks")
	for state: int in [0, 1, 2, 3, 5]:
		expect(OptionsView.card_prompts(3, state).is_empty(), "the result %d shows no prompt" % state)


func test_the_list_shows_no_prompt() -> void:
	expect(OptionsView.card_prompts(0, 0).is_empty(), "the list asks nothing")
