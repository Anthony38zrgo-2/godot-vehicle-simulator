extends SceneTree

const Model := preload("res://scripts/rally/rally_endurance_model.gd")
const GRAVEL := "gravel_normal"
const ASPHALT := "asphalt_dry"


func _initialize() -> void:
	var roster: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/competition/cdi_blacklist_entries.json"))
	var checks := 0
	for entry: Dictionary in roster.entries:
		for surface in ["gravel_mud", "asphalt"]:
			var row := {"tire_state": Model.init_tire_pool(entry)}
			Model.fit_tires_for_surface(row, surface)
			var state: Dictionary = row.tire_state
			var pool: Array = state.pool
			var counts := {GRAVEL: 0, ASPHALT: 0}
			var mounted := GRAVEL if surface == "gravel_mud" else ASPHALT
			for tire: Dictionary in pool:
				if not counts.has(tire.compound) or (tire.id in state.mounted_ids and tire.compound != mounted):
					push_error("Invalid compound for " + entry.driver_id)
					quit(1)
					return
				if tire.id not in state.spare_ids:
					counts[tire.compound] += 1
			if pool.size() != 12 or state.mounted_ids.size() != 4 or state.spare_ids.size() != 2 or counts != {GRAVEL: 5, ASPHALT: 5}:
				push_error("Invalid allocation for " + entry.driver_id)
				quit(1)
				return
			checks += 1
	print("CDI_RIVAL_TIRES_OK ", checks)
	quit()
