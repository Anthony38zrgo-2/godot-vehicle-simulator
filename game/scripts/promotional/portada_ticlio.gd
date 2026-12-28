extends Node3D

@export var low_angle := true

func _ready():
	var args = OS.get_cmdline_user_args()
	var width = int(args[0]) if args.size() else 3840
	var win = get_window()
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	win.content_scale_size = Vector2i(width, width * 9 / 16)
	win.msaa_3d = Viewport.MSAA_4X
	var stage = load("res://scenes/rally/russia_stage1_ford_f100_1970.tscn").instantiate()
	stage.track_id = "cdi_stage4"
	stage.practice_mode = true
	stage.single_stage_weather = "rain"
	stage.selected_vehicle_key = "f10070"
	stage.selected_livery_id = "verde_oliva"
	stage.sky_start_hour = 16.5
	stage.event_seed = 4242
	add_child(stage)
	while not stage.session_ready:
		await get_tree().process_frame
	if stage.garage_panel.visible:
		stage.garage_panel.close_garage(true)
	for i in 15:
		await get_tree().process_frame
	var ford = stage.vehicle
	var porsche = load("res://scenes/rally/porsche_911_24s.tscn").instantiate()
	add_child(porsche)
	for car in [ford,porsche]:
		car.freeze = true
		car.process_mode = Node.PROCESS_MODE_DISABLED
		car.sync_wheel_visuals()
	ford.position = Vector3(1362.73,233.59,-1317.88)
	ford.rotation_degrees = Vector3(3.1, -96, 2.6)
	porsche.position = Vector3(1349.8,233.12,-1321.6)
	porsche.rotation_degrees.y = 22
	if low_angle:
		ford.position = Vector3(1364.4, 233.69, -1321.92)
		ford.rotation_degrees = Vector3(-2, 158, -4)
		porsche.position = Vector3(1353.25, 236.26, -1336.4)
		porsche.rotation_degrees = Vector3(5, 72, 174)
		var rock = preload("res://assets/rally/cdi_stage1/props/cascajo_rock_3.glb").instantiate()
		rock.position = Vector3(1350.45, 234.4, -1337.8)
		rock.scale = Vector3(3.9, 4.7, 3.7)
		add_child(rock)
		_contact_shadow(ford)
	RallyVehicleLivery.apply_to_vehicle(ford,"f10070","verde_oliva")
	RallyVehicleLivery.apply_to_vehicle(porsche,"porsche911","plateado")
	ford.set_stage_headlights(20)
	stage.camera_rig.process_mode = Node.PROCESS_MODE_DISABLED
	var cam = Camera3D.new()
	add_child(cam)
	cam.far = 18000
	cam.fov = 36
	cam.global_position = Vector3(1370.5,236.35,-1309)
	cam.look_at(porsche.position + Vector3.UP * 0.65)
	if low_angle:
		cam.global_position = Vector3(1365.54, 234.22, -1313.23)
		cam.look_at(porsche.position - Vector3.UP * 0.66)
		cam.rotate_object_local(Vector3.BACK, deg_to_rad(11))
		cam.fov = 38.5
	cam.make_current()
	for layer in stage.find_children("*","CanvasLayer",true,false):
		layer.hide()
	for ui in stage.find_children("*","Control",true,false):
		ui.hide()
	for side in ["Left","Right"]:
		ford.get_node("WheelFront"+side).rotation_degrees.y = 28
	_smoke(porsche.to_global(Vector3(0,0.24 if low_angle else 0.95,1.55)))
	var pose = ford.transform
	for i in 75:
		ford.transform = pose
		cam.make_current()
		await get_tree().process_frame
	# Keep the foreground barrier out of the cover camera only.
	for rail in stage.find_children("Guardarrail*","MeshInstance3D",true,false):
		if "4695" in rail.name:
			rail.hide()
	for emitter in stage.find_children("RainParticles*","GPUParticles3D",true,false):
		if emitter.emitting:
			emitter.amount_ratio = 0.94
			emitter.amount = 1750 if low_angle else emitter.amount
			emitter.preprocess = 1.0
	_spray(ford)
	for i in 28:
		await get_tree().process_frame
	print("SHOT ",ford.position,cam.global_position,cam.fov,cam.unproject_position(ford.position),win.get_visible_rect())
	await RenderingServer.frame_post_draw
	var img = win.get_texture().get_image()
	print("SAVE ",img.get_size(),img.save_png(ProjectSettings.globalize_path("res://../Ticlio-A2.png" if low_angle else "res://../Ticlio-A.png")))
	await get_tree().process_frame
	stage.queue_free()
	porsche.queue_free()
	for i in 6:
		await get_tree().process_frame
	get_tree().quit()

func _smoke(origin: Vector3):
	var rng = RandomNumberGenerator.new()
	rng.seed = 411
	for i in 100:
		var t = i / 100.0
		var puff = Sprite3D.new()
		puff.texture = preload("res://assets/vfx/cmr4/smoke_01.png")
		puff.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		puff.pixel_size = (0.6 + 4.0*t) / puff.texture.get_width()
		puff.modulate = Color(0.44,0.46,0.49,0.32*(1.0-t))
		var spread = 0.09 + 0.53*t
		puff.position = origin + Vector3(rng.randfn(0,spread),t*5.0,rng.randfn(0,spread)+5*t*t)
		add_child(puff)

func _spray(ford: Node3D):
	var rng = RandomNumberGenerator.new()
	rng.seed = 100
	for side in ["Left","Right"]:
		var hub = ford.get_node("WheelRear"+side).position
		for i in 65:
			var t = rng.randf()
			var mist = Sprite3D.new()
			mist.texture = preload("res://assets/vfx/cmr4/smoke_01.png")
			mist.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			mist.pixel_size = (0.22 + t) / mist.texture.get_width()
			mist.modulate = Color(0.7,0.8,0.9,0.16*(1.0-t))
			mist.position = ford.to_global(hub + Vector3(rng.randfn(0,0.2), -0.21 + t*rng.randf(), 0.38+2.7*t))
			add_child(mist)

func _contact_shadow(car: Node3D):
	var ramp = Gradient.new()
	ramp.colors = PackedColorArray([Color.BLACK, Color(0,0,0,0.85), Color(0,0,0,0)])
	ramp.offsets = PackedFloat32Array([0.0, 0.62, 1.0])
	var tex = GradientTexture2D.new()
	tex.gradient = ramp
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1, 0.5)
	var patch = Sprite3D.new()
	patch.texture = tex
	patch.axis = Vector3.AXIS_Y
	patch.pixel_size = 1.0 / tex.width
	patch.scale = Vector3(3.2, 1, 6.1)
	patch.position.y = 0.048
	car.add_child(patch)
