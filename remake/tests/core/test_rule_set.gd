extends TestSuite
## The rules as a word (RuleSet.to_bits / from_bits, a netplay session's rules): every fix flag has
## its bit, and a word gives the same rules back.


func test_every_fix_flag_has_a_bit() -> void:
	var names: Array[String] = []
	for property: Dictionary in RuleSet.new().get_property_list():
		var field: String = property["name"]
		if field.begins_with(RuleSet.FIX_PREFIX):
			names.append(field)
	expect_equal(RuleSet.FLAGS.size(), names.size(), "one bit per fix flag")
	for field in names:
		expect(RuleSet.FLAGS.has(field), "%s has a bit" % field)


func test_word_round_trip() -> void:
	expect_equal(RuleSet.original().to_bits(), 0, "the original rules")
	expect_equal(RuleSet.with_gameplay_fixes().to_bits(), (1 << RuleSet.FLAGS.size()) - 1, "every fix")
	for i in RuleSet.FLAGS.size():
		var field: String = RuleSet.FLAGS[i]
		var rules := RuleSet.from_bits(1 << i)
		expect(rules.get(field) as bool, "bit %d sets %s" % [i, field])
		expect_equal(rules.to_bits(), 1 << i, "%s alone" % field)
