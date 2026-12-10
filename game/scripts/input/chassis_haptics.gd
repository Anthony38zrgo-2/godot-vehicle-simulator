class_name ChassisHaptics
extends RefCounted

var _collision_left := 0.0
var _collision_right := 0.0
var _landing_left := 0.0
var _landing_right := 0.0
var _touchdown_left := 0.0
var _touchdown_right := 0.0
var _splash_left := 0.0
var _splash_right := 0.0
var _prev_puddle_left := false
var _prev_puddle_right := false
var _water_phase := 0.0
var _mud_entry_left := 0.0
var _mud_entry_right := 0.0
var _prev_mud_left := false
var _prev_mud_right := false
var _mud_phase := 0.0
var _snow_entry_left := 0.0
var _snow_entry_right := 0.0
var _prev_snow_left := false
var _prev_snow_right := false
var _snow_phase := 0.0
var _pending_touchdown_left := 0.0
var _pending_touchdown_right := 0.0

var _puddle_depths_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _puddle_drags_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _mud_factors_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _mud_drags_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _snow_depths_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _snow_drags_scratch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])


func reset() -> void:
	_collision_left = 0.0
	_collision_right = 0.0
	_landing_left = 0.0
	_landing_right = 0.0
	_touchdown_left = 0.0
	_touchdown_right = 0.0
	_splash_left = 0.0
	_splash_right = 0.0
	_prev_puddle_left = false
	_prev_puddle_right = false
	_water_phase = 0.0
	_mud_entry_left = 0.0
	_mud_entry_right = 0.0
	_prev_mud_left = false
	_prev_mud_right = false
	_mud_phase = 0.0
	_snow_entry_left = 0.0
	_snow_entry_right = 0.0
	_prev_snow_left = false
	_prev_snow_right = false
	_snow_phase = 0.0
	_pending_touchdown_left = 0.0
	_pending_touchdown_right = 0.0


func notify_wheel_touchdown(wheel_index: int, strength: float) -> void:
	var s := clampf(strength, 0.0, 1.0)
	if s <= 0.0:
		return
	# Wheels 0 (FL) and 2 (RL) are left; 1 (FR) and 3 (RR) are right.
	if wheel_index == 0 or wheel_index == 2:
		_pending_touchdown_left = maxf(_pending_touchdown_left, s)
	elif wheel_index == 1 or wheel_index == 3:
		_pending_touchdown_right = maxf(_pending_touchdown_right, s)
	else:
		_pending_touchdown_left = maxf(_pending_touchdown_left, s)
		_pending_touchdown_right = maxf(_pending_touchdown_right, s)


func update_from_vehicle(delta: float, profile: InputProfile, vehicle: RallyEscortVehicle) -> Vector2:
	if profile == null or profile.chassis_haptics.is_empty() or vehicle == null or vehicle.simulation == null:
		reset()
		return Vector2.ZERO
	var conds: Array = vehicle.simulation.last_local_conditions
	var contacts: Array = vehicle.simulation.last_contacts
	for i in 4:
		if i < conds.size() and typeof(conds[i]) == TYPE_DICTIONARY:
			var c: Dictionary = conds[i]
			var pud_d := float(c.get("puddle_depth_mm", 0.0))
			var total_drag := float(c.get("puddle_drag_n", 0.0))
			var mud_f := float(c.get("mud_factor", 0.0))
			var mud_drag := float(c.get("mud_drag_n", 0.0))
			var snow_patch_d := float(c.get("snow_patch_depth_mm", 0.0))
			var snow_d := maxf(snow_patch_d, float(c.get("snow_mm", 0.0)))
			if i < contacts.size() and typeof(contacts[i]) == TYPE_DICTIONARY:
				var w_layer := String((contacts[i] as Dictionary).get("winter_layer_id", ""))
				if w_layer == "snow_deep":
					snow_d = maxf(snow_d, 35.0)
				elif w_layer == "snow_loose":
					snow_d = maxf(snow_d, 18.0)
				elif w_layer == "snow_packed":
					snow_d = maxf(snow_d, 8.0)
			var rem_drag := maxf(total_drag - mud_drag, 0.0)
			_puddle_depths_scratch[i] = pud_d
			_puddle_drags_scratch[i] = rem_drag if pud_d > 0.001 else 0.0
			_mud_factors_scratch[i] = mud_f
			_mud_drags_scratch[i] = mud_drag
			_snow_depths_scratch[i] = snow_d
			_snow_drags_scratch[i] = rem_drag if (pud_d <= 0.001 and snow_patch_d > 0.001) else 0.0
		else:
			_puddle_depths_scratch[i] = 0.0
			_puddle_drags_scratch[i] = 0.0
			_mud_factors_scratch[i] = 0.0
			_mud_drags_scratch[i] = 0.0
			_snow_depths_scratch[i] = 0.0
			_snow_drags_scratch[i] = 0.0
	var bca: Dictionary = vehicle.body_contact_audio
	var impact_speed_kph := float(bca.get("impact_speed_kph", 0.0))
	var impact_pos: Vector3 = bca.get("impact_position", Vector3.ZERO) as Vector3
	var landing_speed_ms := float(bca.get("landing_speed_ms", 0.0))
	var scrape_power_w := float(bca.get("scrape_power_w", 0.0))
	return evaluate(
		delta,
		profile.chassis_haptics,
		vehicle.is_airborne(),
		absf(vehicle.speed) * 3.6,
		_puddle_depths_scratch,
		_puddle_drags_scratch,
		impact_speed_kph,
		impact_pos.x,
		landing_speed_ms,
		scrape_power_w,
		_mud_factors_scratch,
		_mud_drags_scratch,
		_snow_depths_scratch,
		_snow_drags_scratch,
	)


## Evaluates chassis grip motors: returns Vector2(left_motor, right_motor) in [0, 1].
## Never drives LT/RT impulse triggers.
func evaluate(
	delta: float,
	cfg: Dictionary,
	is_airborne: bool,
	speed_kmh: float,
	puddle_depths_mm: PackedFloat64Array,
	puddle_drags_n: PackedFloat64Array,
	impact_speed_kph: float,
	impact_local_x: float,
	landing_speed_ms: float,
	scrape_power_w: float,
	mud_factors: PackedFloat64Array = PackedFloat64Array(),
	mud_drags_n: PackedFloat64Array = PackedFloat64Array(),
	snow_depths_mm: PackedFloat64Array = PackedFloat64Array(),
	snow_drags_n: PackedFloat64Array = PackedFloat64Array(),
) -> Vector2:
	if cfg.is_empty() or not bool(cfg.get("enabled", false)):
		reset()
		return Vector2.ZERO

	var dt := maxf(delta, 0.0)
	if is_airborne:
		# Total silence while airborne so landing compression feels unmistakable.
		reset()
		return Vector2.ZERO

	# --- 1. Collisions (one-shot directional thump + sharp crunch + scrape) ---
	var col_cfg: Dictionary = cfg.get("collision", {})
	var col_min_kph := float(col_cfg.get("min_speed_kph", 10.0))
	var col_full_kph := maxf(float(col_cfg.get("full_speed_kph", 75.0)), col_min_kph + 1.0)
	var col_max_l := float(col_cfg.get("max_left_motor", 1.0))
	var col_max_r := float(col_cfg.get("max_right_motor", 0.85))
	var col_decay_l := maxf(float(col_cfg.get("left_decay_s", 0.22)), 0.01)
	var col_decay_r := maxf(float(col_cfg.get("right_decay_s", 0.09)), 0.01)

	_collision_left *= exp(-dt / col_decay_l)
	_collision_right *= exp(-dt / col_decay_r)
	if _collision_left < 0.005:
		_collision_left = 0.0
	if _collision_right < 0.005:
		_collision_right = 0.0

	if impact_speed_kph >= col_min_kph:
		var sev := pow(clampf((impact_speed_kph - col_min_kph) / (col_full_kph - col_min_kph), 0.0, 1.0), 0.85)
		var bias := clampf(impact_local_x / 0.85, -1.0, 1.0) # -1 left, +1 right
		var left_scale := lerpf(1.0, 0.65, maxf(bias, 0.0))
		var right_scale := lerpf(1.0, 0.65, maxf(-bias, 0.0))
		_collision_left = maxf(_collision_left, sev * col_max_l * left_scale)
		_collision_right = maxf(_collision_right, sev * col_max_r * right_scale)

	var scrape_full_w := maxf(float(col_cfg.get("scrape_full_power_w", 65000.0)), 1.0)
	var scrape_max_r := float(col_cfg.get("scrape_max_right_motor", 0.35))
	var scrape_r := clampf(scrape_power_w / scrape_full_w, 0.0, 1.0) * scrape_max_r

	# --- 2. Jump Landings & Wheel Touchdowns (heavy low-frequency thump) ---
	var land_cfg: Dictionary = cfg.get("jump_landing", {})
	var land_min_ms := float(land_cfg.get("min_landing_speed_ms", 2.5))
	var land_full_ms := maxf(float(land_cfg.get("full_landing_speed_ms", 9.5)), land_min_ms + 0.5)
	var land_max_l := float(land_cfg.get("max_left_motor", 0.95))
	var land_max_r := float(land_cfg.get("max_right_motor", 0.45))
	var land_decay := maxf(float(land_cfg.get("landing_decay_s", 0.20)), 0.01)
	var td_gain := float(land_cfg.get("wheel_touchdown_gain", 0.45))
	var td_decay := maxf(float(land_cfg.get("wheel_touchdown_decay_s", 0.08)), 0.01)

	_landing_left *= exp(-dt / land_decay)
	_landing_right *= exp(-dt / land_decay)
	if _landing_left < 0.005:
		_landing_left = 0.0
	if _landing_right < 0.005:
		_landing_right = 0.0

	if landing_speed_ms >= land_min_ms:
		var land_sev := clampf((landing_speed_ms - land_min_ms) / (land_full_ms - land_min_ms), 0.0, 1.0)
		_landing_left = maxf(_landing_left, land_sev * land_max_l)
		_landing_right = maxf(_landing_right, land_sev * land_max_r)

	_touchdown_left *= exp(-dt / td_decay)
	_touchdown_right *= exp(-dt / td_decay)
	if _pending_touchdown_left > 0.0:
		_touchdown_left = maxf(_touchdown_left, _pending_touchdown_left * td_gain)
		_pending_touchdown_left = 0.0
	if _pending_touchdown_right > 0.0:
		_touchdown_right = maxf(_touchdown_right, _pending_touchdown_right * td_gain)
		_pending_touchdown_right = 0.0
	if _touchdown_left < 0.005:
		_touchdown_left = 0.0
	if _touchdown_right < 0.005:
		_touchdown_right = 0.0

	# --- 3. Puddles & Rivers (continuous hydraulic drag + L/R stereo + entry splash) ---
	var pud_cfg: Dictionary = cfg.get("puddle", {})
	var min_depth := float(pud_cfg.get("min_depth_mm", 4.0))
	var full_drag := maxf(float(pud_cfg.get("full_drag_n", 1800.0)), 1.0)
	var pud_max_l := float(pud_cfg.get("max_left_motor", 0.52))
	var pud_max_r := float(pud_cfg.get("max_right_motor", 0.42))
	var splash_boost := float(pud_cfg.get("splash_boost", 0.25))
	var splash_decay := maxf(float(pud_cfg.get("splash_decay_s", 0.08)), 0.01)

	_splash_left *= exp(-dt / splash_decay)
	_splash_right *= exp(-dt / splash_decay)
	if _splash_left < 0.005:
		_splash_left = 0.0
	if _splash_right < 0.005:
		_splash_right = 0.0

	var left_depth := 0.0
	var right_depth := 0.0
	var left_drag := 0.0
	var right_drag := 0.0
	var n_wheels := mini(puddle_depths_mm.size(), puddle_drags_n.size())
	for i in n_wheels:
		var d := puddle_depths_mm[i]
		var drag := maxf(puddle_drags_n[i], 0.0)
		if i == 0 or i == 2:
			left_depth = maxf(left_depth, d)
			left_drag += drag
		else:
			right_depth = maxf(right_depth, d)
			right_drag += drag

	var speed_gate := clampf((speed_kmh - 5.0) / 25.0, 0.0, 1.0)
	var in_left := left_depth >= min_depth and speed_gate > 0.0
	var in_right := right_depth >= min_depth and speed_gate > 0.0
	if in_left and not _prev_puddle_left:
		_splash_left = maxf(_splash_left, splash_boost * speed_gate)
	if in_right and not _prev_puddle_right:
		_splash_right = maxf(_splash_right, splash_boost * speed_gate)
	_prev_puddle_left = in_left
	_prev_puddle_right = in_right

	var puddle_l := 0.0
	var puddle_r := 0.0
	if in_left or in_right:
		_water_phase = fposmod(_water_phase + dt * 20.0, TAU)
		var wave := 0.88 + 0.12 * sin(_water_phase)
		var raw_l := clampf(left_drag / full_drag, 0.0, 1.0) if in_left else 0.0
		var raw_r := clampf(right_drag / full_drag, 0.0, 1.0) if in_right else 0.0
		if in_left and raw_l < 0.15:
			raw_l = maxf(raw_l, clampf(left_depth / 45.0, 0.0, 0.35) * speed_gate)
		if in_right and raw_r < 0.15:
			raw_r = maxf(raw_r, clampf(right_depth / 45.0, 0.0, 0.35) * speed_gate)
		# Stereo L/R balance with slight cross-chassis coupling (22%)
		puddle_l = clampf((raw_l + 0.22 * raw_r) * pud_max_l * wave + _splash_left, 0.0, 1.0)
		puddle_r = clampf((raw_r + 0.22 * raw_l) * pud_max_r * wave + _splash_right, 0.0, 1.0)
	else:
		puddle_l = _splash_left
		puddle_r = _splash_right

	# --- 4. Mud (heavier, slower viscous low-end drag + stereo L/R) ---
	var mud_l := 0.0
	var mud_r := 0.0
	var mud_cfg: Dictionary = cfg.get("mud", {})
	if not mud_cfg.is_empty():
		var mud_min := float(mud_cfg.get("min_factor", 0.15))
		var mud_full_drag := maxf(float(mud_cfg.get("full_drag_n", 1400.0)), 1.0)
		var mud_max_l := float(mud_cfg.get("max_left_motor", 0.30))
		var mud_max_r := float(mud_cfg.get("max_right_motor", 0.16))
		var mud_boost := float(mud_cfg.get("entry_boost", 0.10))
		var mud_decay := maxf(float(mud_cfg.get("entry_decay_s", 0.09)), 0.01)

		_mud_entry_left *= exp(-dt / mud_decay)
		_mud_entry_right *= exp(-dt / mud_decay)
		if _mud_entry_left < 0.005:
			_mud_entry_left = 0.0
		if _mud_entry_right < 0.005:
			_mud_entry_right = 0.0

		var left_mf := 0.0
		var right_mf := 0.0
		var left_md := 0.0
		var right_md := 0.0
		var n_mud := mini(mud_factors.size(), mud_drags_n.size())
		for i in n_mud:
			var mf := clampf(mud_factors[i], 0.0, 1.0)
			var md := maxf(mud_drags_n[i], 0.0)
			if i == 0 or i == 2:
				left_mf = maxf(left_mf, mf)
				left_md += md
			else:
				right_mf = maxf(right_mf, mf)
				right_md += md

		var in_mud_l := left_mf >= mud_min and speed_gate > 0.0
		var in_mud_r := right_mf >= mud_min and speed_gate > 0.0
		if in_mud_l and not _prev_mud_left:
			_mud_entry_left = maxf(_mud_entry_left, mud_boost * speed_gate)
		if in_mud_r and not _prev_mud_right:
			_mud_entry_right = maxf(_mud_entry_right, mud_boost * speed_gate)
		_prev_mud_left = in_mud_l
		_prev_mud_right = in_mud_r

		if in_mud_l or in_mud_r:
			_mud_phase = fposmod(_mud_phase + dt * 11.0, TAU)
			var mud_wave := 0.86 + 0.14 * sin(_mud_phase)
			var raw_ml := maxf(clampf(left_md / mud_full_drag, 0.0, 1.0), left_mf * 0.55 * speed_gate) if in_mud_l else 0.0
			var raw_mr := maxf(clampf(right_md / mud_full_drag, 0.0, 1.0), right_mf * 0.55 * speed_gate) if in_mud_r else 0.0
			mud_l = clampf((raw_ml + 0.22 * raw_mr) * mud_max_l * mud_wave + _mud_entry_left, 0.0, 1.0)
			mud_r = clampf((raw_mr + 0.22 * raw_ml) * mud_max_r * mud_wave + _mud_entry_right, 0.0, 1.0)
		else:
			mud_l = _mud_entry_left
			mud_r = _mud_entry_right

	# --- 5. Snow (crisper granular crunch + snowbank plowing + stereo L/R) ---
	var snow_l := 0.0
	var snow_r := 0.0
	var snow_cfg: Dictionary = cfg.get("snow", {})
	if not snow_cfg.is_empty():
		var snow_min_d := float(snow_cfg.get("min_depth_mm", 2.0))
		var snow_full_d := maxf(float(snow_cfg.get("full_depth_mm", 40.0)), snow_min_d + 1.0)
		var snow_full_drag := maxf(float(snow_cfg.get("full_drag_n", 1200.0)), 1.0)
		var snow_max_l := float(snow_cfg.get("max_left_motor", 0.20))
		var snow_max_r := float(snow_cfg.get("max_right_motor", 0.24))
		var snow_boost := float(snow_cfg.get("entry_boost", 0.09))
		var snow_decay := maxf(float(snow_cfg.get("entry_decay_s", 0.07)), 0.01)

		_snow_entry_left *= exp(-dt / snow_decay)
		_snow_entry_right *= exp(-dt / snow_decay)
		if _snow_entry_left < 0.005:
			_snow_entry_left = 0.0
		if _snow_entry_right < 0.005:
			_snow_entry_right = 0.0

		var left_sd := 0.0
		var right_sd := 0.0
		var left_sdrag := 0.0
		var right_sdrag := 0.0
		var n_snow := mini(snow_depths_mm.size(), snow_drags_n.size())
		for i in n_snow:
			var sd := maxf(snow_depths_mm[i], 0.0)
			var sdrag := maxf(snow_drags_n[i], 0.0)
			if i == 0 or i == 2:
				left_sd = maxf(left_sd, sd)
				left_sdrag += sdrag
			else:
				right_sd = maxf(right_sd, sd)
				right_sdrag += sdrag

		var in_snow_l := left_sd >= snow_min_d and speed_gate > 0.0
		var in_snow_r := right_sd >= snow_min_d and speed_gate > 0.0
		if in_snow_l and not _prev_snow_left:
			_snow_entry_left = maxf(_snow_entry_left, snow_boost * speed_gate)
		if in_snow_r and not _prev_snow_right:
			_snow_entry_right = maxf(_snow_entry_right, snow_boost * speed_gate)
		_prev_snow_left = in_snow_l
		_prev_snow_right = in_snow_r

		if in_snow_l or in_snow_r:
			_snow_phase = fposmod(_snow_phase + dt * 28.0, TAU)
			var snow_wave := 0.85 + 0.15 * sin(_snow_phase)
			var depth_norm_l := clampf((left_sd - snow_min_d) / (snow_full_d - snow_min_d), 0.0, 1.0) * speed_gate
			var depth_norm_r := clampf((right_sd - snow_min_d) / (snow_full_d - snow_min_d), 0.0, 1.0) * speed_gate
			var raw_sl := maxf(depth_norm_l, clampf(left_sdrag / snow_full_drag, 0.0, 1.0)) if in_snow_l else 0.0
			var raw_sr := maxf(depth_norm_r, clampf(right_sdrag / snow_full_drag, 0.0, 1.0)) if in_snow_r else 0.0
			snow_l = clampf((raw_sl + 0.22 * raw_sr) * snow_max_l * snow_wave + _snow_entry_left, 0.0, 1.0)
			snow_r = clampf((raw_sr + 0.22 * raw_sl) * snow_max_r * snow_wave + _snow_entry_right, 0.0, 1.0)
		else:
			snow_l = _snow_entry_left
			snow_r = _snow_entry_right

	# --- 6. Combine chassis channels (non-clipping priority blend) ---
	var td_l := maxf(_touchdown_left, _touchdown_right * 0.35)
	var td_r := maxf(_touchdown_right, _touchdown_left * 0.35)
	var surf_l := maxf(puddle_l, maxf(mud_l, snow_l))
	var surf_r := maxf(puddle_r, maxf(mud_r, snow_r))
	var left_motor := clampf(maxf(maxf(_collision_left, _landing_left), maxf(td_l, surf_l)), 0.0, 1.0)
	var right_motor := clampf(maxf(maxf(_collision_right, _landing_right), maxf(maxf(td_r, surf_r), scrape_r)), 0.0, 1.0)
	return Vector2(left_motor, right_motor)
