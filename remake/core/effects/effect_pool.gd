class_name EffectPool
extends RefCounted
## The state of the effect objects (EffectObjects): the pool in allocation order and the
## globals of EffectsUpdate.

var objects: Array[EffectObjects.Obj] = []
var live := 0                       ## 0x800A965C: objects updated by the last EffectsUpdate
var replay_glows := 0               ## 0x800A0D38: the glows were re-created for the replay
var end_cleared := 0                ## 0x800A0D39: the pool was emptied for the round end
var burn_flags := 0                 ## 0x800AE39E: Gon's burning players (0x10 >> player)
var glow_mask := PackedInt32Array([0, 0])   ## 0x800A8B28: glowing joints per player
var counter := 0                    ## 0x80098BDC
var echo_voice := 0                 ## 0x800A0D40: SPU voice of the next replay echo
var segments: Array[Array] = [[], []]       ## projectile segments (start, end) per owner
var lights: Array[PackedInt32Array] = []    ## the frame's point lights (x, y, z, kind)


## Another fight's pool copied into this one in place (a state copy, StateCopy); this pool's objects
## are reused for the source's.
func copy_state_from(src: EffectPool) -> void:
	var n := src.objects.size()
	var kept := mini(objects.size(), n)
	objects.resize(n)
	for i in n:
		if i >= kept:
			objects[i] = EffectObjects.Obj.new()
		objects[i].copy_state_from(src.objects[i])
	live = src.live
	replay_glows = src.replay_glows
	end_cleared = src.end_cleared
	burn_flags = src.burn_flags
	glow_mask = src.glow_mask.duplicate()
	counter = src.counter
	echo_voice = src.echo_voice
	segments = src.segments.duplicate(true)
	lights = src.lights.duplicate(true)


## Every field of the pool into `h` (the effect pool's characterization hash and the netplay
## state digest): the objects in allocation order, the globals, the segments and the lights.
func mix_into(h: FnvHash) -> void:
	h.mix(objects.size())
	for o: EffectObjects.Obj in objects:
		for v: int in [o.type, o.flags, o.state, o.model, o.pitch, o.yaw, o.speed, o.vx, o.vy, o.vz, o.x, o.y, o.z,
				o.px, o.py, o.pz, o.a, o.b, o.c, o.d, o.clut, o.tpage, o.uv, o.uv_table, 1 if o.gone else 0]:
			h.mix(v)
	for v: int in [live, replay_glows, end_cleared, burn_flags, glow_mask[0], glow_mask[1], counter, echo_voice]:
		h.mix(v)
	for owner: Array in segments:
		h.mix(owner.size())
		for segment: PackedInt32Array in owner:
			for v: int in segment:
				h.mix(v)
	h.mix(lights.size())
	for light: PackedInt32Array in lights:
		for v: int in light:
			h.mix(v)
