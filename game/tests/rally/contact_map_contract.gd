extends SceneTree

func _initialize() -> void:
	var grid := preload("res://scripts/physics/contact_complexity_map.gd").new()
	for stage in range(1, 5):
		if not grid.load_stage(stage):
			quit(1)
			return
		var counts := [0, 0, 0, 0]
		for i in grid._keys.size():
			var key: int = grid._keys[i]
			var p := Vector2((key >> 16) - 32768, (key & 65535) - 32768) + Vector2(0.25, 0.75)
			var sample := grid.sample(p)
			if not sample.known or sample.risk != grid._data[i * 8 + 4]:
				quit(1)
				return
			counts[sample.risk] += 1
			if i % 100 == 0:
				var end := p + Vector2(-1.2, 0.8)
				var risk := grid.corridor_risk(p, end, 0.35)
				if risk < sample.risk or risk < grid.sample(end).risk or risk != grid.corridor_risk(end, p, 0.35):
					quit(1)
					return
		print("MAP_CHECK ", stage, " ", counts)
	if grid.load_stage(5) or grid.sample(Vector2.ZERO).known or grid.corridor_risk(Vector2.ZERO, Vector2.ONE, 0.3) != 3:
		quit(1)
		return
	quit(0)
