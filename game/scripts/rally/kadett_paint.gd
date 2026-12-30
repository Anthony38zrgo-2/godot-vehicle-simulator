extends Node3D

const Surface := preload("res://scripts/rally/rally_toon_surface.gd")

func _ready() -> void:
	for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
		if mesh.name not in ["body", "hood", "trunk"]:
			continue
		for i in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(i) as StandardMaterial3D
			if source == null or source.resource_name not in ["#E1 body", "#E1 body dust"]:
				continue
			var coat := ShaderMaterial.new()
			coat.shader = preload("res://shaders/vehicle/kadett_paint.gdshader")
			coat.set_shader_parameter("paint_env_map", Surface._gt2_env_map())
			coat.set_shader_parameter("atlas", source.albedo_texture)
			var base := source.duplicate() as StandardMaterial3D
			base.next_pass = coat
			mesh.set_surface_override_material(i, base)
