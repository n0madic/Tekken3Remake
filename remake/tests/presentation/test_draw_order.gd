extends TestSuite
## The drawing order of the translucent effects against the fighters.
##
## The fighters' shader antialiases its cut edges, so Godot draws them in its alpha pass, sorted
## by distance together with the effects. The effects write no depth: one sorted as farther than a
## fighter was painted over by it, however near its depth (a guard flash under the guarding
## fighter's arms, issue n0madic/Tekken3Remake#39). The fighters have a lower draw priority than
## every effect, so they are drawn first and the depth test alone orders the two. Shaders cannot
## run in the headless test runner: this pins the priorities, the pictures are checked by eye.

const DISC_DATA := [
	"test_the_fighters_are_drawn_before_every_translucent_effect",
]
const STRIDE := 28
const TEXTURE_DIR := "res://imported"
const TEXTURE := "icon.png"


func _fighter() -> FighterView:
	var surface := CharacterModel.Surface.new()
	surface.vertices.resize(3 * STRIDE)
	var model := CharacterModel.new()
	model.vertex_floats = STRIDE
	model.directory = TEXTURE_DIR
	model.texture = TEXTURE
	model.surfaces.append(surface)
	var view := FighterView.new()
	view.setup(model)
	return view


func test_the_fighters_are_drawn_before_every_translucent_effect() -> void:
	if not require(TEXTURE_DIR.path_join(TEXTURE)):
		return
	var fighter := _fighter()
	var objects := EffectObjectsView.new()
	objects.setup(EffectData.new())
	var glow := SwordGlowView.new()
	var effects: Dictionary[String, Material] = {
		"additive flipbook": EffectsView._new_material(EffectsView.ADD_SHADER),
		"half flipbook": EffectsView._new_material(EffectsView.HALF_SHADER),
		"additive objects": objects.additive.material_override,
		"half objects": objects.half.material_override,
		"ball glow": objects.ball_glow.material_override,
		"sword glow": (glow.get_child(0) as MeshInstance3D).material_override,
	}
	expect_equal(fighter.materials.size(), 2, "single- and double-sided")
	for material in fighter.materials:
		for effect: String in effects:
			expect(material.render_priority < effects[effect].render_priority,
					"%s: drawn after the fighters" % effect)
	fighter.free()
	objects.free()
	glow.free()
