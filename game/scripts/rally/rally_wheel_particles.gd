extends Node3D
## Partículas de ruedas / escape / cristales con estética de rally retro de los 90.
##
## El "look" se elige con `look`:
##   MODERN  -> comportamiento original (sin estilización).
##   CMR2    -> Colin McRae Rally 2.0: polvo grueso y opaco, color de 15 bits,
##              bandas de color por vida, sombreado plano, jitter de vértices sutil.
##   VRALLY2 -> V-Rally 2: más saturado y contrastado, sprites más "chunky",
##              actualización a 25 Hz sin interpolación, bandas más marcadas.
##
## Son aproximaciones estilísticas, no réplicas exactas de cada motor.

const CAPACITY := 400
# The original race loop advances particles on the player car's 25 Hz step.
const STEP := 1.0 / 25.0
const GRAVEL_DUST_PATH := "res://assets/vfx/cmr4/dust_01.png"
const SPARK_SHADER := preload("res://shaders/vfx/particle_additive.gdshader")
const SHADER := preload("res://shaders/vfx/particle_alpha.gdshader")

enum Kind {
	DUST,
	DIRT_DUST,
	SAND_DUST,
	SLIP_DUST,
	SMOKE,
	SPLASH,
	WATER,
	SNOW,
	LEAF,
	GRASS,
	GRASS_SHORT,
	ROCK,
	MUD,
	EXHAUST,
	BACKFIRE,
	GLASS,
	RAIN_SPLAT,
	GRAVEL_CHIP,
	GRAVEL_SPRAY,
	BEAD_YELLOW,
	BEAD_ORANGE,
}

enum Look {
	MODERN,
	CMR2,
	VRALLY2,
}

# ---------------------------------------------------------------------------
# Presets de estilo retro
# ---------------------------------------------------------------------------
# snap             Rejilla (m) a la que se ajusta la posición: jitter tipo PS1. 0 = off.
# fraction_steps   Subpasos de interpolación entre ticks de 25 Hz. 0 = continuo,
#                  1 = sin interpolación (movimiento a saltos de 25 Hz).
# size_steps       Niveles discretos de crecimiento del sprite. 0 = continuo.
# alpha_steps      Niveles discretos de desvanecimiento. 0 = continuo.
# color_bits       Bits por canal (5 = color de 15 bits PS1). 8 = sin cuantizar.
# angle_steps      Ángulos de rotación permitidos (8 = múltiplos de 45°). 0 = libre.
# ramps            Usa rampas de color escalonadas según la edad de la partícula.
# shade_var        Cuánto varía el brillo plano por partícula (0..1).
# cloud_scale      Escala de polvo/humo. debris_scale: escala de piedras/barro/etc.
# alpha_boost      Multiplicador de opacidad (el polvo retro es más "sólido").
# saturation / contrast  Gradación de color.
# soft_particles   Intersección suave con el suelo (los juegos retro cortan duro).
# dither           Intensidad del dither, solo si el shader declara `dither_strength`.
const LOOKS := {
	Look.MODERN: {
		"snap": 0.0,
		"fraction_steps": 0,
		"size_steps": 0,
		"alpha_steps": 0,
		"color_bits": 8,
		"angle_steps": 0,
		"ramps": false,
		"shade_var": 0.0,
		"cloud_scale": 1.0,
		"debris_scale": 1.0,
		"alpha_boost": 1.0,
		"saturation": 1.0,
		"contrast": 1.0,
		"soft_particles": true,
		"dither": 0.0,
	},
	Look.CMR2: {
		"snap": 1.0 / 32.0,
		"fraction_steps": 2,
		"size_steps": 6,
		"alpha_steps": 5,
		"color_bits": 5,
		"angle_steps": 8,
		"ramps": true,
		"shade_var": 0.6,
		"cloud_scale": 1.2,
		"debris_scale": 1.5,
		"alpha_boost": 1.25,
		"saturation": 1.15,
		"contrast": 1.10,
		"soft_particles": false,
		"dither": 0.5,
	},
	Look.VRALLY2: {
		"snap": 1.0 / 16.0,
		"fraction_steps": 1,
		"size_steps": 4,
		"alpha_steps": 4,
		"color_bits": 5,
		"angle_steps": 8,
		"ramps": true,
		"shade_var": 1.0,
		"cloud_scale": 1.1,
		"debris_scale": 1.8,
		"alpha_boost": 1.4,
		"saturation": 1.35,
		"contrast": 1.20,
		"soft_particles": false,
		"dither": 1.0,
	},
}

# Rampas de color escalonadas (sin interpolar) de "recién emitida" a "vieja".
# Dan las bandas de paleta típicas de los sprites de 16/32 bits.
const RAMPS := {
	Kind.DUST: [
		Color8(214, 184, 142),
		Color8(178, 146, 112),
		Color8(152, 126, 102),
		Color8(128, 108, 92),
	],
	Kind.DIRT_DUST: [Color8(176, 120, 76), Color8(150, 98, 62), Color8(120, 84, 60)],
	Kind.SAND_DUST: [Color8(240, 214, 150), Color8(220, 186, 124), Color8(196, 166, 120)],
	Kind.SLIP_DUST: [Color8(226, 208, 178), Color8(190, 170, 142), Color8(160, 142, 120)],
	Kind.SMOKE: [Color8(236, 236, 240), Color8(190, 194, 204), Color8(140, 146, 158)],
	Kind.EXHAUST: [Color8(255, 255, 255), Color8(220, 224, 232), Color8(170, 176, 188)],
	Kind.BACKFIRE: [
		Color8(255, 255, 224),
		Color8(255, 206, 72),
		Color8(255, 120, 24),
		Color8(200, 48, 16),
	],
	Kind.SPLASH: [Color8(232, 238, 242), Color8(200, 212, 222), Color8(168, 184, 198)],
}

# Lifetimes are visual ticks. Dust follows the 8/10 templates and gravel
# follows the 0x1D/0x1E floor-bounce path in CMR2's StageTiming.cpp.
# StageTiming.cpp:6316–6365. The leaf/grass size ranges have an inverted
# upper bound. ParticleEdit_SetSizeRange keeps the first value in that case.
const FOLIAGE_TICKS := 0xC8
const LEAF_SIZE := 1.0 * (0xCCCC / 65536.0) * (0x1999 / 65536.0)
const GRASS_SIZE := 1.0 * (0x18000 / 65536.0) * (0x1999 / 65536.0)
const SHORT_GRASS_SIZE := 1.0 * (0x18000 / 65536.0) * (0x147A / 65536.0)
const FOLIAGE_SPIN := TAU * 0x71 / 4096.0 / STEP
const TYPES := {
	Kind.DUST: {
		"color": Color8(152, 126, 102),
		"ticks": 50,
		"size": Vector2(0.42, 2.10),
		"alpha": 100.0 / 255.0,
		"gravity": -0.32,
		"drag": 1.2,
	},
	Kind.DIRT_DUST: {
		"color": Color(0.60, 0.39, 0.24),
		"ticks": 46,
		"size": Vector2(0.38, 1.80),
		"alpha": 0.43,
		"gravity": -0.26,
		"drag": 1.4,
	},
	Kind.SAND_DUST: {
		"color": Color(0.86, 0.72, 0.47),
		"ticks": 54,
		"size": Vector2(0.44, 2.20),
		"alpha": 0.40,
		"gravity": -0.36,
		"drag": 1.1,
	},
	Kind.SLIP_DUST: {
		"color": Color(0.74, 0.66, 0.56),
		"ticks": 33,
		"size": Vector2(0.22, 0.83),
		"alpha": 100.0 / 255.0,
		"gravity": -0.32,
		"drag": 0.0,
	},
	Kind.SMOKE: {
		"color": Color(0.71, 0.74, 0.78),
		"ticks": 34,
		"size": Vector2(0.16, 0.68),
		"alpha": 0.32,
		"gravity": -0.15,
		"drag": 1.0,
	},
	Kind.SPLASH: {
		"color": Color(0.82, 0.90, 0.96),
		"ticks": 17,
		"size": Vector2(0.20, 0.83),
		"alpha": 0.65, # antes 1.0
		"gravity": 2.5, # antes 0.0: ahora el spray cae
		"drag": 0.6, # antes 0.0: se frena al avanzar
	},
	Kind.WATER: {
		"color": Color(0.76, 0.87, 0.96),
		"ticks": 25,
		"size": Vector2(0.16, 0.36),
		"alpha": 0.75,
		"gravity": 7.0,
		"drag": 0.0,
	},
	Kind.SNOW: {
		"color": Color(0.90, 0.95, 1.0),
		"ticks": 35,
		"size": Vector2(0.18, 0.52),
		"alpha": 0.82,
		"gravity": 2.0,
		"drag": 0.8,
	},
	Kind.GRAVEL_SPRAY: {"color": Color(0.78, 0.68, 0.52), "ticks": 35, "size": Vector2(0.198, 0.572), "alpha": 0.82, "gravity": 10.0, "drag": 0.8},
	Kind.BEAD_YELLOW: {"color": Color(1.0, 0.94, 0.10), "ticks": 18, "size": Vector2(0.15, 0.09), "alpha": 0.95, "gravity": 1.8, "drag": 1.6},
	Kind.BEAD_ORANGE: {"color": Color(1.0, 0.12, 0.01), "ticks": 18, "size": Vector2(0.15, 0.09), "alpha": 0.95, "gravity": 1.8, "drag": 1.6},
	Kind.LEAF: {
		"cmr2_ids": [0x10, 0x11],
		"frames": 5,
		"frame_delay": 2,
		"frame_ticks": 1,
		"color": Color(0.48, 0.53, 0.14),
		"ticks": FOLIAGE_TICKS,
		"size": Vector2(LEAF_SIZE, LEAF_SIZE),
		"alpha": 1.0,
		"gravity": 4.0,
		"drag": 0.7,
		"cutout": true,
	},
	Kind.GRASS: {
		"cmr2_ids": [0x12, 0x13, 0x14, 0x15],
		"frames": 2,
		"frame_delay": 4,
		"frame_ticks": 4,
		"color": Color(0.24, 0.43, 0.08),
		"ticks": FOLIAGE_TICKS,
		"size": Vector2(GRASS_SIZE, GRASS_SIZE),
		"alpha": 1.0,
		"gravity": 4.0,
		"drag": 0.7,
		"cutout": true,
	},
	Kind.GRASS_SHORT: {
		"cmr2_ids": [0x16, 0x17],
		"frames": 2,
		"frame_delay": 4,
		"frame_ticks": 4,
		"color": Color(0.37, 0.47, 0.10),
		"ticks": FOLIAGE_TICKS,
		"size": Vector2(SHORT_GRASS_SIZE, SHORT_GRASS_SIZE),
		"alpha": 1.0,
		"gravity": 4.0,
		"drag": 0.7,
		"cutout": true,
	},
	Kind.ROCK: {
		"cutout": true,
		"color": Color(0.78, 0.68, 0.52),
		"ticks": 12,
		"size": Vector2(0.022, 0.038),
		"alpha": 1.0,
		"gravity": 9.5,
		"drag": 2.0,
	},
	Kind.GRAVEL_CHIP: {
		"cutout": true,
		"color": Color(0.78, 0.68, 0.52),
		"ticks": 18,
		"size": Vector2(0.025, 0.045),
		"alpha": 1.0,
		"gravity": 10.0,
		"drag": 0.8,
	},
	Kind.MUD: {
		"cutout": true,
		"color": Color(0.44, 0.31, 0.19),
		"ticks": 25,
		"size": Vector2(0.14, 0.14),
		"alpha": 1.0,
		"gravity": 13.0,
		"drag": 0.0,
	},
	Kind.EXHAUST: {
		"color": Color.WHITE,
		"ticks": 27,
		"size": Vector2(0.04, 0.42),
		"alpha": 80.0 / 255.0,
		"gravity": -0.18,
		"drag": 1.0,
	},
	Kind.BACKFIRE: {
		"color": Color(1.0, 0.85, 0.58),
		"ticks": 4,
		"size": Vector2(0.16, 0.28),
		"alpha": 1.0,
		"gravity": 0.0,
		"drag": 0.0,
	},
	Kind.GLASS: {
		"color": Color(0.78, 0.88, 0.95),
		"ticks": 26,
		"size": Vector2(0.11, 0.11),
		"alpha": 1.0,
		"gravity": 9.8,
		"drag": 0.0,
	},
	Kind.RAIN_SPLAT: {
		"color": Color(0.84, 0.91, 1.0),
		"ticks": 8,
		"size": Vector2(0.14, 0.42),
		"alpha": 0.82,
		"gravity": 0.0,
		"drag": 0.0,
	},
}
const DUST_KINDS := [Kind.DUST, Kind.DIRT_DUST, Kind.SAND_DUST, Kind.SLIP_DUST]
const CLOUD_KINDS := [
	Kind.DUST,
	Kind.DIRT_DUST,
	Kind.SAND_DUST,
	Kind.SLIP_DUST,
	Kind.SMOKE,
	Kind.EXHAUST,
	Kind.SPLASH,
]
const DEBRIS_KINDS := [Kind.ROCK, Kind.MUD, Kind.GLASS, Kind.WATER, Kind.SNOW, Kind.GRAVEL_CHIP]
# Variaciones de brillo plano por partícula (sombreado "cel" barato).
const SHADES := [0.88, 1.0, 1.12]


class Particle:
	var kind: Kind
	var texture: Texture2D
	var previous: Vector3
	var position: Vector3
	var velocity: Vector3
	var floor_point: Vector3
	var floor_normal: Vector3
	var ticks := 0
	var max_ticks := 0
	var frame_offset := 0
	var size_factor := 1.0
	var spin := 0.0
	var angle := 0.0
	var shade := 1.0
	var bounced := false
	var intensity := 1.0
	var visual_dirty := true
	var visual_basis := Basis.IDENTITY
	var visual_color := Color.WHITE
	var visual_data := Color()


@export var use_rust_backend: bool = true
@export var look: Look = Look.VRALLY2:
	set(value):
		look = value
		_cfg = LOOKS[value]
		if _rust_core != null:
			_rust_core.call("set_look", int(value))
		_restyle_batches()
		for particle in particles:
			particle.visual_dirty = true

var particles: Array[Particle] = []
var backfire_anchor: Node3D
var batches: Dictionary = { }
var batch_kinds: Dictionary = { }
var active_slots: Array[int] = []
var free_slots: Array[int] = []
var rng := RandomNumberGenerator.new()
# RNG aparte para el estilo: no altera la secuencia determinista original.
var style_rng := RandomNumberGenerator.new()
var _cfg: Dictionary = LOOKS[Look.CMR2]
var _shader_uniforms: Dictionary = { }
var _rust_core: RefCounted = null
var _batch_ids: Dictionary = { }
var _batch_list: Array[MultiMesh] = []
var _batch_kinds_list: Array[Kind] = []
var _batch_materials: Array[ShaderMaterial] = []
var _batch_last_soft: Array[float] = []
var _slot_active_pos: PackedInt32Array = PackedInt32Array()


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	rng.seed = 0x434d5232
	style_rng.seed = 0x56524c32
	_cfg = LOOKS[look]
	for u in SHADER.get_shader_uniform_list():
		_shader_uniforms[u.name] = true
	for i in CAPACITY:
		particles.append(Particle.new())
	_reset_slots()
	if use_rust_backend and ClassDB.class_exists(&"RustWheelParticles"):
		_rust_core = ClassDB.instantiate(&"RustWheelParticles")
		_rust_core.call("set_look", int(look))
	_restyle_batches()


func emit_particle(
	kind: Kind,
	texture: Texture2D,
	point: Vector3,
	velocity: Vector3,
	floor_point: Vector3,
	floor_normal: Vector3,
	intensity: float = 1.0,
) -> void:
	if _rust_core != null:
		if not batches.has(texture):
			_make_batch(texture, kind)
		var bid: int = _batch_ids[texture]
		var res: PackedInt32Array = _rust_core.call(
			"emit_particle",
			int(kind),
			bid,
			texture.resource_path == GRAVEL_DUST_PATH,
			point,
			velocity,
			floor_point,
			floor_normal,
			intensity,
		)
		var slot_r: int = res[0]
		if _slot_active_pos[slot_r] < 0:
			_slot_active_pos[slot_r] = active_slots.size()
			active_slots.append(slot_r)
		var pr := particles[slot_r]
		pr.kind = kind
		pr.texture = texture
		pr.max_ticks = res[2]
		pr.ticks = res[2]
		pr.frame_offset = res[3]
		return
	var slot: int
	if free_slots.is_empty():
		slot = active_slots[0]
		var oldest_age := -1
		for candidate in active_slots:
			var existing := particles[candidate]
			var age := existing.max_ticks - existing.ticks
			if age > oldest_age:
				oldest_age = age
				slot = candidate
	else:
		slot = free_slots.pop_back()
		active_slots.insert(active_slots.bsearch(slot), slot)
	var p := particles[slot]
	p.visual_dirty = true
	p.kind = kind
	p.texture = texture
	p.previous = point
	p.position = point
	p.velocity = velocity
	p.floor_point = floor_point
	p.floor_normal = floor_normal
	p.intensity = intensity
	var profile: Dictionary = TYPES[kind]
	var foliage := profile.has("frame_delay")
	p.max_ticks = roundi(float(profile.ticks) * 0.65) if texture.resource_path == GRAVEL_DUST_PATH else int(profile.ticks)
	p.ticks = p.max_ticks
	p.frame_offset = 0
	if foliage:
		p.frame_offset = rng.randi_range(0, int(profile.frames) - 1)
	elif kind in DUST_KINDS and kind != Kind.SLIP_DUST:
		p.frame_offset = rng.randi_range(0, 7)
	p.size_factor = 1.0 if foliage else rng.randf_range(0.82, 1.18)
	p.spin = (
		FOLIAGE_SPIN
		if foliage
		else (rng.randf_range(-5.0, 5.0) if kind == Kind.GLASS else 0.0)
	)
	p.angle = rng.randf_range(-PI, PI) if foliage or kind in [Kind.ROCK, Kind.MUD, Kind.GLASS, Kind.GRAVEL_CHIP] else 0.0
	p.shade = SHADES[style_rng.randi_range(0, SHADES.size() - 1)]
	p.bounced = false
	if not batches.has(texture):
		_make_batch(texture, kind)


func step(wind: Vector3) -> void:
	if _rust_core != null:
		if active_slots.is_empty():
			return
		var expired: PackedInt32Array = _rust_core.call("step", wind)
		for s in active_slots:
			particles[s].ticks -= 1
		for s in expired:
			particles[s].ticks = 0
			var pos: int = _slot_active_pos[s]
			if pos >= 0:
				var last_idx: int = active_slots.size() - 1
				if pos != last_idx:
					var moved: int = active_slots[last_idx]
					active_slots[pos] = moved
					_slot_active_pos[moved] = pos
				active_slots.remove_at(last_idx)
				_slot_active_pos[s] = -1
		return
	for index in active_slots:
		var p := particles[index]
		p.ticks -= 1
		p.visual_dirty = true
		p.previous = p.position
		var profile: Dictionary = TYPES[p.kind]
		p.velocity = p.velocity.lerp(wind, float(profile.drag) * STEP)
		p.velocity.y -= float(profile.gravity) * STEP
		p.position += p.velocity * STEP
		p.angle += p.spin * STEP
		var height := (p.position - p.floor_point).dot(p.floor_normal)
		if height >= 0.0:
			continue
		if p.kind in [Kind.ROCK, Kind.MUD, Kind.GRAVEL_CHIP, Kind.GRAVEL_SPRAY]:
			p.position -= p.floor_normal * height
			var vertical := p.velocity.dot(p.floor_normal)
			if vertical < 0.0:
				var rebound := -vertical * 0.7
				p.velocity -= p.floor_normal * vertical
				if rebound > 0.20:
					p.velocity += p.floor_normal * rebound
				p.bounced = true
		elif p.kind in [Kind.BEAD_YELLOW, Kind.BEAD_ORANGE]:
			p.position -= p.floor_normal * height
			p.velocity = p.velocity.slide(p.floor_normal)
		elif bool(profile.get("cutout", false)) or p.kind in [Kind.WATER, Kind.SNOW, Kind.GLASS]:
			p.ticks = 0

	for index in range(active_slots.size() - 1, -1, -1):
		var slot := active_slots[index]
		if particles[slot].ticks == 0:
			active_slots.remove_at(index)
			free_slots.append(slot)


func dust_frame(p: Particle) -> int:
	var age := p.max_ticks - p.ticks
	var frame := p.frame_offset + (age >> 1)
	return mini(frame, 7) if p.kind == Kind.SLIP_DUST else frame % 8


func draw_particles(fraction: float, world_to_vehicle: Transform3D, soften: bool) -> void:
	if _rust_core != null:
		var mask_info: int = int(_rust_core.call("draw_to_rendering_server", fraction))
		if (mask_info & (1 << 31)) != 0:
			for bid in _batch_list.size():
				var count: int = int(_rust_core.call("get_batch_visible_count", bid))
				var batch_r: MultiMesh = _batch_list[bid]
				if batch_r.visible_instance_count != count:
					batch_r.visible_instance_count = count
		var active_mask: int = mask_info & 0x7FFFFFFF
		if active_mask == 0:
			return
		var soft_allowed: bool = soften and bool(_cfg.soft_particles)
		for bid in _batch_list.size():
			if (active_mask & (1 << bid)) == 0:
				continue
			var material_r: ShaderMaterial = _batch_materials[bid]
			material_r.set_shader_parameter("world_to_vehicle", world_to_vehicle)
			var soft_val: float = 0.15 if (soft_allowed or (soften and _batch_kinds_list[bid] == Kind.SPLASH)) else 0.0
			if _batch_last_soft[bid] != soft_val:
				_batch_last_soft[bid] = soft_val
				material_r.set_shader_parameter("soft_intersection_metres", soft_val)
		return
	var snap: float = _cfg.snap
	var fraction_steps: int = _cfg.fraction_steps

	# Interpolación recortada a subpasos: el movimiento "salta" como en los 90.
	if fraction_steps > 0:
		fraction = ceilf(fraction * fraction_steps) / float(fraction_steps)

	var draw_counts: Dictionary = { }
	for texture in batches:
		draw_counts[texture] = 0

	for index in active_slots:
		var p := particles[index]
		var batch: MultiMesh = batches[p.texture]
		var slot: int = draw_counts[p.texture]
		if p.visual_dirty:
			_update_particle_visual(p)
		var position := p.previous.lerp(p.position, fraction)
		if snap > 0.0:
			position = position.snapped(Vector3.ONE * snap)
		batch.set_instance_transform(slot, Transform3D(p.visual_basis, position))
		batch.set_instance_color(slot, p.visual_color)
		batch.set_instance_custom_data(slot, p.visual_data)
		draw_counts[p.texture] = slot + 1
	for texture in batches:
		var batch: MultiMesh = batches[texture]
		var count: int = draw_counts[texture]
		if batch.visible_instance_count != count:
			batch.visible_instance_count = count
		if count == 0:
			continue
		var kind: Kind = batch_kinds[texture]
		var soft_here := soften and (bool(_cfg.soft_particles) or kind == Kind.SPLASH)
		var material := batch.mesh.surface_get_material(0) as ShaderMaterial
		material.set_shader_parameter("world_to_vehicle", world_to_vehicle)
		material.set_shader_parameter("soft_intersection_metres", 0.15 if soft_here else 0.0)



func _update_particle_visual(p: Particle) -> void:
	var size_steps: int = _cfg.size_steps
	var alpha_steps: int = _cfg.alpha_steps
	var angle_steps: int = _cfg.angle_steps
	var alpha_boost: float = _cfg.alpha_boost
	var cloud_scale: float = _cfg.cloud_scale
	var debris_scale: float = _cfg.debris_scale
	var retro := look != Look.MODERN

	var profile: Dictionary = TYPES[p.kind]
	var progress := 1.0 - float(p.ticks) / float(p.max_ticks)

	# --- Frame de sprite ---
	var frame := dust_frame(p) if p.kind in DUST_KINDS else 0
	if profile.has("frame_delay"):
		var age := p.max_ticks - p.ticks
		var delay := int(profile.frame_delay)
		if age > delay:
			frame = (p.frame_offset + int(float(age - delay) / float(profile.frame_ticks))) % int(
				profile.frames
			)
	elif p.kind == Kind.BACKFIRE:
		frame = p.max_ticks - p.ticks

	# --- Tamaño: crecimiento en escalones + escala retro ---
	var sizes: Vector2 = profile.size
	var size := lerpf(sizes.x, sizes.y, _stepped(progress, size_steps)) * p.size_factor
	size *= lerpf(0.6, 1.0, p.intensity)
	if p.kind in CLOUD_KINDS:
		size *= cloud_scale
	elif p.kind in DEBRIS_KINDS:
		size *= debris_scale
	if retro and p.kind == Kind.BACKFIRE and frame % 2 == 1:
		size *= 0.75 # parpadeo del fogonazo

	var bead_spark := p.kind in [Kind.BEAD_YELLOW, Kind.BEAD_ORANGE]
	# --- Opacidad: desvanecimiento en bandas ---
	var constant_alpha := (
		bool(profile.get("cutout", false)) or p.kind == Kind.SLIP_DUST
		or (retro and p.kind == Kind.BACKFIRE)
	)
	var fade := 1.0
	if bead_spark:
		fade = 1.0 - smoothstep(0.65, 1.0, progress)
	elif not constant_alpha:
		fade = (
			1.0 - progress
			if alpha_steps <= 0
			else 1.0 - floorf(progress * alpha_steps) / float(alpha_steps)
		)
	var opacity := float(profile.alpha) * (1.6 if p.texture.resource_path == GRAVEL_DUST_PATH else 1.0)
	var alpha := clampf(opacity * alpha_boost * fade * lerpf(0.5, 1.0, p.intensity), 0.0, 1.0)

	# --- Rotación: ángulos discretos ---
	var angle := p.angle
	if angle_steps > 0:
		angle = snappedf(angle, TAU / float(angle_steps))

	var basis := Basis.IDENTITY
	if bead_spark and p.velocity.length_squared() > 0.001:
		var direction := p.velocity.normalized()
		var up := Vector3.RIGHT if absf(direction.y) > 0.95 else Vector3.UP
		basis = Basis.looking_at(direction, up) * Basis(Vector3.RIGHT, -PI * 0.5)
	var mesh_scale := Vector3(size * 0.285, size * 1.2375, size * 0.75) if bead_spark else Vector3.ONE * size
	p.visual_basis = basis.scaled(mesh_scale)
	p.visual_color = _particle_color(p, profile, progress, alpha)
	p.visual_data = Color(angle, float(frame), 0.0, 0.0)
	p.visual_dirty = false


func clear() -> void:
	if _rust_core != null:
		_rust_core.call("clear")
	for p in particles:
		p.ticks = 0
	for batch in batches.values():
		batch.visible_instance_count = 0
	_reset_slots()
	rng.seed = 0x434d5232
	style_rng.seed = 0x56524c32


func _reset_slots() -> void:
	active_slots.clear()
	free_slots.clear()
	if _slot_active_pos.size() != CAPACITY:
		_slot_active_pos.resize(CAPACITY)
	_slot_active_pos.fill(-1)
	for slot in range(particles.size() - 1, -1, -1):
		free_slots.append(slot)


# ---------------------------------------------------------------------------
# Estilo
# ---------------------------------------------------------------------------
## Cuantiza t (0..1) en `steps` niveles; el último nivel se alcanza en el último tramo.
func _stepped(t: float, steps: int) -> float:
	if steps <= 1:
		return t
	return minf(floorf(t * steps) / float(steps - 1), 1.0)


func _particle_color(p: Particle, profile: Dictionary, progress: float, alpha: float) -> Color:
	var base: Color = profile.color
	if p.kind in [Kind.BEAD_YELLOW, Kind.BEAD_ORANGE]:
		return Color(base, alpha)
	if bool(_cfg.ramps) and RAMPS.has(p.kind):
		var ramp: Array = RAMPS[p.kind]
		base = ramp[mini(int(progress * ramp.size()), ramp.size() - 1)]
	return Color(_grade(base, p.shade), alpha)


## Gradación retro: saturación, contraste, brillo plano por partícula y paleta reducida.
func _grade(c: Color, shade: float) -> Color:
	if look == Look.MODERN:
		return c
	var saturation: float = _cfg.saturation
	var contrast: float = _cfg.contrast
	var brightness := lerpf(1.0, shade, float(_cfg.shade_var))
	var gray := c.get_luminance()
	var rgb := Vector3(c.r, c.g, c.b)
	rgb = Vector3.ONE * gray + (rgb - Vector3.ONE * gray) * saturation
	rgb = ((rgb - Vector3.ONE * 0.5) * contrast + Vector3.ONE * 0.5) * brightness
	var bits: int = _cfg.color_bits
	var out := Color(clampf(rgb.x, 0.0, 1.0), clampf(rgb.y, 0.0, 1.0), clampf(rgb.z, 0.0, 1.0))
	if bits < 8:
		var levels := float((1 << bits) - 1)
		out = Color(
			roundf(out.r * levels) / levels,
			roundf(out.g * levels) / levels,
			roundf(out.b * levels) / levels,
		)
	return out


func _restyle_batches() -> void:
	for texture in batches:
		var batch: MultiMesh = batches[texture]
		_apply_material_style(
			batch.mesh.surface_get_material(0) as ShaderMaterial,
			batch_kinds[texture],
		)


func _apply_material_style(material: ShaderMaterial, kind: Kind) -> void:
	# Parámetros opcionales: solo se aplican si el shader los declara.
	var bits: int = _cfg.color_bits
	_set_optional(material, "dither_strength", float(_cfg.dither))
	_set_optional(material, "color_levels", float((1 << bits) - 1))
	_set_optional(material, "nearest_filter", look != Look.MODERN)


func _set_optional(material: ShaderMaterial, uniform_name: String, value: Variant) -> void:
	if _shader_uniforms.has(uniform_name):
		material.set_shader_parameter(uniform_name, value)


static var _proc_cache: Dictionary = {}
static var _rust_proc_helper: RefCounted = null
static var _rust_proc_checked: bool = false


## Sprites procedurales blancos: el tinte por Kind (TYPES/RAMPS) pone el
## color, igual que con los PNG en escala de grises. Sustituyen a los PNG
## fotograficos de polvo (`dust_01`), gravilla/barro (`mud_rd1`) y hojas
## (`leaf_01..03`); la nieve ya usaba sprites minimos. Deterministas
## (RNG local con semilla fija) y sin tocar las secuencias compartidas.
static func proc_sprite(kind: String, variant: int = 0) -> Texture2D:
	var key := "%s:%d" % [kind, variant]
	if _proc_cache.has(key):
		return _proc_cache[key] as Texture2D
	if not _rust_proc_checked:
		_rust_proc_checked = true
		if ClassDB.class_exists(&"RustWheelParticles"):
			_rust_proc_helper = ClassDB.instantiate(&"RustWheelParticles")
	var img: Image
	if _rust_proc_helper != null:
		var size := 128 if kind == "dot" else (32 if kind == "leaf" else (16 if kind in ["speck", "square", "disc"] else 64))
		var bytes: PackedByteArray = _rust_proc_helper.call("generate_proc_sprite_rgba8", kind, variant)
		img = Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, bytes)
	else:
		match kind:
			"dot":
				img = _proc_soft_dot(128, 1000 + variant)
			"speck":
				img = _proc_speck(16, 2000 + variant)
			"square":
				img = _proc_square(16, 2100 + variant)
			"disc":
				img = _proc_disc(16, 2200 + variant)
			"leaf":
				img = _proc_leaf(32, 3000 + variant)
			_:
				img = _proc_soft_dot(64, 4000 + variant)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	tex.set_meta("proc_sprite", true)
	_proc_cache[key] = tex
	return tex


## Mancha radial suave con grano sutil (polvo en suspension).
static func _proc_soft_dot(size: int, seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var r := float(size) * 0.5
	for y in size:
		for x in size:
			var dx := (float(x) + 0.5) / r - 1.0
			var dy := (float(y) + 0.5) / r - 1.0
			var d := sqrt(dx * dx + dy * dy)
			var a := clampf(pow(1.0 - d, 1.6), 0.0, 1.0) * rng.randf_range(0.92, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return img


## Grano duro e irregular (gravilla, terrones) para sprites con recorte.
static func _proc_speck(size: int, seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var cx := (float(size) - 1.0) * 0.5
	var cy := (float(size) - 1.0) * 0.5
	var px := cx
	var py := cy
	for i in 72:
		px = clampf(px + rng.randf_range(-1.6, 1.6), 0.0, float(size) - 1.0)
		py = clampf(py + rng.randf_range(-1.6, 1.6), 0.0, float(size) - 1.0)
		var hard := rng.randf() < 0.72
		var col := Color(1.0, 1.0, 1.0, 1.0 if hard else 0.55)
		img.set_pixel(int(px), int(py), col)
		if int(px) + 1 < size:
			img.set_pixel(int(px) + 1, int(py), col)
	return img


## Cuadrado duro y macizo (gravilla cuadrada) para sprites con recorte.
## Relleno opaco total: el QuadMesh ya es cuadrado, la textura solo da borde
## duro sin suavizado. Variante 1 deja 1 px transparente perimetral.
static func _proc_square(size: int, seed_value: int) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(1.0, 1.0, 1.0, 1.0))
	if seed_value % 2 == 1:
		for x in size:
			img.set_pixel(x, 0, Color(1.0, 1.0, 1.0, 0.0))
			img.set_pixel(x, size - 1, Color(1.0, 1.0, 1.0, 0.0))
		for y in size:
			img.set_pixel(0, y, Color(1.0, 1.0, 1.0, 0.0))
			img.set_pixel(size - 1, y, Color(1.0, 1.0, 1.0, 0.0))
	return img


## Disco duro y macizo (gravilla redonda) para sprites con recorte.
## Borde nítido sin suavizado: con cutout da un círculo definido que alterna
## con el cuadrado 50/50. La variante 1 es 1 px más chica para variedad.
static func _proc_disc(size: int, seed_value: int) -> Image:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var r := float(size) * 0.5 - (1.0 if seed_value % 2 == 1 else 0.0)
	var c := (float(size) - 1.0) * 0.5
	for y in size:
		for x in size:
			var dx := float(x) - c
			var dy := float(y) - c
			if sqrt(dx * dx + dy * dy) <= r:
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, 1.0))
	return img


## Hojas pixeladas: trazos cortos diagonales mas motas sueltas.
## La variante 0 es densa; 1 y 2, dispersas (como leaf_01..03).
static func _proc_leaf(size: int, seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var strokes := 9 if seed_value % 3 == 0 else 4
	for s in strokes:
		var x := rng.randf_range(3.0, float(size) - 3.0)
		var y := rng.randf_range(3.0, float(size) - 3.0)
		var dx := rng.randf_range(-1.0, 1.0)
		var dy := rng.randf_range(-1.0, 1.0)
		var length := rng.randi_range(3, 7)
		for i in length:
			var ix := clampi(int(x + dx * float(i)), 0, size - 1)
			var iy := clampi(int(y + dy * float(i)), 0, size - 1)
			img.set_pixel(ix, iy, Color(1.0, 1.0, 1.0, 1.0))
	for m in 12:
		img.set_pixel(rng.randi_range(0, size - 1), rng.randi_range(0, size - 1), Color(1.0, 1.0, 1.0, 0.85))
	return img


func _make_batch(texture: Texture2D, kind: Kind) -> void:
	var material := ShaderMaterial.new()
	material.shader = SPARK_SHADER if kind in [Kind.BEAD_YELLOW, Kind.BEAD_ORANGE] else SHADER
	material.set_shader_parameter("particle_texture", texture)
	if material.shader == SHADER:
		material.set_shader_parameter("manual_particle_state", true)
		material.set_shader_parameter("opaque_sprite_mask", bool(TYPES[kind].get("cutout", false)))
		var frames := float(TYPES[kind].get("frames", 1))
		if kind in DUST_KINDS:
			frames = 8.0
		elif kind == Kind.BACKFIRE:
			frames = 4.0
		if texture.resource_path.begins_with("res://assets/vfx/cmr4/") or bool(texture.get_meta("proc_sprite", false)):
			frames = 1.0
		material.set_shader_parameter("sprite_frames", frames)
		if kind in [Kind.RAIN_SPLAT, Kind.BACKFIRE] or texture.resource_path.ends_with("splat.png"):
			material.set_shader_parameter("body_exclusion_strength", 0.0)
		_apply_material_style(material, kind)
	else:
		material.render_priority = 20
		material.set_shader_parameter("spark_emission", 4.0)
		material.set_shader_parameter("wheel_spark", true)
	var mesh := QuadMesh.new()
	mesh.material = material
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.use_custom_data = true
	batch.mesh = mesh
	batch.instance_count = CAPACITY
	batch.visible_instance_count = 0
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = batch
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if kind == Kind.BACKFIRE and backfire_anchor != null:
		backfire_anchor.add_child(instance)
	else:
		add_child(instance)
	batches[texture] = batch
	batch_kinds[texture] = kind
	if _rust_core != null:
		var bid: int = int(_rust_core.call("register_batch_rid", batch.get_rid()))
		_batch_ids[texture] = bid
		_batch_list.append(batch)
		_batch_kinds_list.append(kind)
		_batch_materials.append(material)
		_batch_last_soft.append(-1.0)
