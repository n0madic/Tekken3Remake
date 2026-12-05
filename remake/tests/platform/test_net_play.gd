extends TestSuite
## The autoload Net's own logic (NetPlay): the address a player types, the local addresses shown
## to the other player, and the message for each way a session or an attempt ends.


func test_parse_address() -> void:
	var cases := [
		["example.org", ["example.org", 31313]],
		[" example.org:4000 ", ["example.org", 4000]],
		["192.168.1.5:31400", ["192.168.1.5", 31400]],
		["192.168.1.5:0", ["192.168.1.5", -1]],
		["192.168.1.5:70000", ["192.168.1.5", -1]],
		["host:port", ["host:port", -1]],
		["::1", ["::1", 31313]],
		["", ["", 31313]],
	]
	for c: Array in cases:
		expect_equal(NetPlay.parse_address(c[0] as String, NetPlay.DEFAULT_PORT), c[1], "'%s'" % c[0])


func test_lan_addresses() -> void:
	for a: String in Net.lan_addresses():
		expect(a.is_valid_ip_address() and a.count(".") == 3, "%s is IPv4" % a)
		expect(not a.begins_with("127.") and not a.begins_with("169.254."), "%s is no loopback or link-local address" % a)


func test_end_messages() -> void:
	var saved := [Net.end_reason, Net.end_detail, Net.ended_by_peer, Net.connect_error]
	Net.connect_error = ""
	Net.end_detail = "the game data differ"
	var expected := {
		NetSession.EndReason.NONE: "",
		NetSession.EndReason.NORMAL: tr("NET_END_NORMAL"),
		NetSession.EndReason.LOST: tr("NET_END_LOST"),
		NetSession.EndReason.PROTOCOL: tr("NET_END_PROTOCOL"),
		NetSession.EndReason.INCOMPATIBLE: tr("NET_END_INCOMPATIBLE") % "the game data differ",
		NetSession.EndReason.FAILED: tr("NET_END_FAILED") % "the game data differ",
	}
	for reason: int in expected:
		Net.end_reason = reason as NetSession.EndReason
		expect_equal(Net.end_message(), expected[reason], "reason %d" % reason)
	Net.end_reason = NetSession.EndReason.QUIT
	Net.ended_by_peer = false
	expect_equal(Net.end_message(), "", "this side's own quit says nothing")
	Net.ended_by_peer = true
	expect_equal(Net.end_message(), tr("NET_END_QUIT"), "the other side left")
	Net.end_reason = NetSession.EndReason.INCOMPATIBLE
	expect_equal(Net.end_message(), tr("NET_END_INCOMPATIBLE_PEER"), "refused by the other side")
	Net.end_reason = NetSession.EndReason.DESYNC
	expect(Net.end_message().contains(ProjectSettings.globalize_path(Net.log_path)), "a desync names its log")
	Net.connect_error = "cannot listen on UDP port 1"
	expect_equal(Net.end_message(), tr("NET_END_FAILED") % "cannot listen on UDP port 1", "a failure before the session")
	Net.end_reason = saved[0] as NetSession.EndReason
	Net.end_detail = saved[1] as String
	Net.ended_by_peer = saved[2] as bool
	Net.connect_error = saved[3] as String
