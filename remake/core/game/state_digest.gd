class_name StateDigest
extends RefCounted
## A digest of the game's state after a step, for a netplay session's check that both sides still
## play the same game (the session compares one every 60 frames, and the first one before frame 0):
## the state and sub-state, the random generators and frame counters, the progress, the mode region
## and the select screens' byte blocks, the players' globals and key tables, the rules, the round,
## the fighters' places, motion and health, the effect pool, Tekken Ball's and Tekken Force's blocks,
## and the screens' own state (the main menu, the options, Theater, the result screens, the ranking,
## the Ogre scene, the ending's roll, the attract demonstration). Not every field: a difference
## anywhere else reaches these within a few frames.


static func of(g: GameFlow) -> int:
	var h := FnvHash.new()
	var fight := g.fight
	var sim := g.sim
	for v: int in [g.state, g.sub, fight.rng.state, fight.camera_rng, fight.frame_rng, fight.vblank,
			sim.main_state, sim.state_timer, fight.round_state, fight.timer, fight.human_mask, fight.stage,
			fight.music, fight.rules.to_bits()]:
		h.mix(v)
	for block: ByteBlock in [g.progress, g.region, g.quick.ctx, g.select.ctx, g.select.cells]:
		h.mix_bytes(block.bytes)
	var gl := g.globals
	for values: PackedInt32Array in [gl.player_char, gl.player_costume, gl.player_cpu, gl.player_active,
			gl.controller, sim.pads.repeat]:
		h.mix_ints(values)
	h.mix(g.key_tables.size())
	for table: PackedInt32Array in g.key_tables:
		h.mix_ints(table)
	h.mix(fight.fighters.size())
	for f: FighterState in fight.fighters:
		for v: int in [f.char_id, f.costume_key, f.is_cpu, f.pos_x, f.pos_y, f.pos_z, f.facing, f.vel_x, f.vel_y,
				f.vel_z, f.health, f.round_wins, f.pose_frame, f.move_frame, f.state, f.move_slot]:
			h.mix(v)
	fight.effects.mix_into(h)
	_mix_modes(h, g)
	return h.value


## The modes' blocks and the screens' state, which a fight may never read back.
static func _mix_modes(h: FnvHash, g: GameFlow) -> void:
	var fight := g.fight
	h.mix(int(fight.ball != null) | int(fight.force != null) << 1 | int(g.performance != null) << 2)
	if fight.ball != null:
		h.mix_bytes(fight.ball.v.bytes)
		h.mix_bytes(fight.ball.b.bytes)
	if fight.force != null:
		h.mix_bytes(fight.force.v.bytes)
	for block: ByteBlock in [g.results.state, g.ranking.table, g.ranking.name]:
		h.mix_bytes(block.bytes)
	var options := g.options
	var ogre := g.match_flow.ogre
	var roll := g.ending.roll
	for v: int in [g.menu.chosen, g.menu.players, options.page, options.card_state, g.theater.kind,
			g.theater.cursor, g.theater.focus, ogre.state, ogre.frame, ogre.cursor, roll.phase, roll.clock,
			roll.end, g.performance_demo]:
		h.mix(v)
	h.mix_ints(options.cursors)
	h.mix_ints(options.subs)
	for key in options.keys:
		h.mix(key.selected)
		h.mix(key.used)
	var p := g.performance
	if p != null:
		for v: int in [p.phase, p.frame, p.cursor, p.fade_level]:
			h.mix(v)
		for sf in p.fighters:
			h.mix(sf.state)
			h.mix(sf.fighter.pose_frame)
