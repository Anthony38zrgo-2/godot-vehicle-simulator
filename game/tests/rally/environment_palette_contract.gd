extends SceneTree

const Stream := preload("res://scripts/rally/rally_visual_sector_stream.gd")
const Palette := preload("res://scripts/rally/environment_palette.gd")
const Grass := preload("res://scripts/rally/rally_stage_grass.gd")
const Props := preload("res://scripts/rally/cdi_stage_props.gd")

func _initialize() -> void:
	var previous := OS.get_environment(Palette.OVERRIDE)
	OS.unset_environment(Palette.OVERRIDE)
	var full := {"grass_tint": "#FFF2D4"}
	var failed := Palette.blend_profiles({}, full, 0.0, "") != {} or Palette.blend_profiles({}, full, 1.0, "") != full
	for mode: String in ["", "original", "andean_autumn"]:
		var original := mode == "original"
		var soft := mode == ""
		if not soft:
			OS.set_environment(Palette.OVERRIDE, mode)
		for stage in ["cdi_stage1", "cdi_stage2", "cdi_stage3", "cdi_stage4"]:
			var base_tone := "#9E9378" if stage == "cdi_stage4" else "#A59773"
			var stream := Stream.new()
			if not stream.load_cdi_palette("res://assets/rally/" + stage):
				push_error(stage + " palette load failed")
				failed = true
			for mesh in ["Ladera DSM", "Terrain_Dirt_left", "Rajuntay DEM fondo", "Rajuntay Regional DEM"]:
				var mat := stream._terrain_blend_for(mesh)
				var tone: Variant = mat.get_shader_parameter("ichu_var_golden")
				print(mesh, " ", tone)
				var expected_hex := base_tone if original else "#C99E50"
				if soft:
					expected_hex = "#AF986A" if stage == "cdi_stage4" else "#B39A67"
				if not tone is Color or tone.to_html(false) != Color.html(expected_hex).to_html(false):
					failed = true
			var rock_hex := "fffaf7" if soft else ("ffffff" if original else "fff3eb")
			if stream.environment_tint("rock_tint").to_html(false) != rock_hex:
				failed = true
			if stream._terrain_blend_for("RoadContextGravel").get_shader_parameter("ichu_var_golden") != null:
				failed = true
			var grass := Grass.new()
			grass.sector_stream = stream
			var card := MeshInstance3D.new()
			card.mesh = QuadMesh.new()
			for bush in [false, true]:
				grass.outline_bush_cards = bush
				var expected := Color.WHITE if original else Color.html("#FFF7DF" if bush else "#FFF2D4")
				if soft:
					expected = Color.html("#FFFCF2" if bush else "#FFFAEE")
				var surface := grass._make_material(card) as ShaderMaterial
				if surface.get_shader_parameter("tint").to_html(false) != expected.to_html(false):
					failed = true
			var snow := grass._make_material(card, true) as ShaderMaterial
			if snow.get_shader_parameter("tint") != Color.WHITE:
				failed = true
			card.free()
			grass.free()
			var props := Props.new()
			props.sector_stream = stream
			if not props._load_models():
				failed = true
			else:
				var stone: ShaderMaterial = props._variants[Props.STONE][0].material
				if stone.get_shader_parameter("tint") != stream.environment_tint("rock_tint"):
					failed = true
			props.free()
			stream.free()
	OS.set_environment(Palette.OVERRIDE, previous)
	print("PALETTE_CONTRACT ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)
