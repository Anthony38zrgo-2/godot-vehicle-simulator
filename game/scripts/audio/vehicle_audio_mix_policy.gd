class_name VehicleAudioMixPolicy
extends RefCounted

# Reinterpretation of vehicle-audio-engine/state.rs and mixer.rs. Ford ranges
# replace the V10 bank's RPM axis; the shared gain/bed laws are preserved.
const LIFT_ARMED_THROTTLE := 0.8
const LIFT_FIRED_THROTTLE := 0.15
# Backfire RPM window, relative to the car's own rev range: from an
# intermediate regime up to maximum (the V10 lift_edge at 13500/17500 is the
# same idea: top-of-range overrun only, never low-RPM puttering).
const BACKFIRE_MIN_NORMALIZED_RPM := 0.55
var sequence: int = -1
var generation: int = -1
var previous: Dictionary = {}
var backfire_cooldown: float = 0.0
var limiter_cooldown: float = 0.0
var missgear_cooldown: float = 0.0
var lift_armed: bool = false
var mix: Dictionary = {}

func accept(packet: Dictionary) -> Dictionary:
	if packet.is_empty():
		return mix
	if generation != int(packet.generation):
		generation = int(packet.generation)
		sequence = -1
		previous = {}
		backfire_cooldown = 0.0
		limiter_cooldown = 0.0
		missgear_cooldown = 0.0
		lift_armed = false
	if int(packet.sequence) <= sequence:
		return mix
	sequence = int(packet.sequence)
	var dt := float(packet.dt_s)
	backfire_cooldown = maxf(0.0, backfire_cooldown - dt)
	limiter_cooldown = maxf(0.0, limiter_cooldown - dt)
	missgear_cooldown = maxf(0.0, missgear_cooldown - dt)
	var rpm := float(packet.rpm)
	var throttle := clampf(float(packet.throttle), 0.0, 1.0)
	var maximum := maxf(float(packet.rpm_max), 1.0)
	var slip := float(packet.get("wheel_slip", 0.0))
	for wheel in packet.get("wheels", []):
		slip = maxf(slip, maxf(absf(float(wheel.slip_ratio)), absf(float(wheel.slip_angle_rad))))
	var events: Array[String] = []
	var limiter := rpm > maximum
	# Physical cut depth, same band the powertrain model uses to ramp torque
	# to zero (max*0.025 below maximum): 0 under the band, 1 at/above max.
	# The limiter loop gain follows this instead of a binary gate.
	var rev_limit_band := maxf(maximum * 0.025, 100.0)
	var limiter_cut := 1.0 - clampf((maximum - rpm) / rev_limit_band, 0.0, 1.0)
	# Engine disconnected from the gearbox: clutch open, mid-shift, or neutral.
	# The whole gearbox group (gear clunks + transmission whine) only sounds here.
	var clutch_engagement := clampf(float(packet.get("clutch_engagement", 1.0)), 0.0, 1.0)
	var clutch_open := clutch_engagement < 0.5 or int(packet.gear) == 0 or str(packet.get("shift_phase", "idle")) != "idle"
	var load_mag := clampf(float(packet.get("load", throttle)), 0.0, 1.0)
	var torque_nm := float(packet.get("torque_nm", 0.0))
	var normalized_torque := 0.0
	if packet.has("normalized_torque"):
		normalized_torque = clampf(float(packet.get("normalized_torque", 0.0)), -1.0, 1.0)
	elif packet.has("torque_nm"):
		var peak_torque := maxf(float(packet.get("peak_torque_nm", 205.0)), 1.0)
		normalized_torque = clampf(torque_nm / peak_torque, -1.0, 1.0)
	else:
		normalized_torque = load_mag if throttle >= 0.08 else -load_mag
	# Lift latch: the packet throttle is smoothed, so a full-to-zero lift
	# never lands inside a single frame pair. Arm at high throttle, fire on
	# the release while RPM is still inside the backfire window.
	if throttle >= LIFT_ARMED_THROTTLE:
		lift_armed = true
	if not previous.is_empty():
		if (int(previous.gear) == 0 and int(packet.gear) == 1) or (int(previous.gear) == 1 and int(packet.gear) == 0):
			events.append("neutral_first")
		# Gearbox event edges mirror the Grand Prix sampler trigger events
		# (upshift_cut_entry / downshift_cut_entry): any confirmed gear step
		# fires the matching single-variant group. N<->1 additionally keeps
		# its neutral_first contact layer on top.
		if int(packet.gear) > int(previous.gear):
			events.append("upshift")
		elif int(packet.gear) < int(previous.gear):
			events.append("downshift")
		if lift_armed and throttle <= LIFT_FIRED_THROTTLE and rpm / maximum >= BACKFIRE_MIN_NORMALIZED_RPM and backfire_cooldown <= 0.0:
			events.append("backfire")
			backfire_cooldown = 1.0
			lift_armed = false
		if limiter and float(previous.rpm) <= float(previous.rpm_max) and limiter_cooldown <= 0.0:
			events.append("limiter")
			limiter_cooldown = 0.25
	var missgear := bool(packet.get("missgear", false))
	var missgear_intensity := clampf(float(packet.get("missgear_intensity", 0.0)), 0.0, 1.0)
	var missgear_edge := bool(packet.get("missgear_event", false)) or (missgear and not bool(previous.get("missgear", false)))
	if missgear_edge and missgear_cooldown <= 0.0:
		events.append("missgear")
		missgear_cooldown = 0.35
	mix = {
		"rpm": rpm,
		"throttle": throttle,
		"engine_gain": (0.45 + 0.55 * throttle) * 0.62,
		"slip": slip,
		"load": load_mag,
		"torque_nm": torque_nm,
		"normalized_torque": normalized_torque,
		"clutch_engagement": clutch_engagement,
		"limiter": limiter,
		"limiter_cut": limiter_cut,
		"missgear": missgear,
		"missgear_intensity": missgear_intensity,
		"rpm_max": maximum,
		"clutch_open": clutch_open,
		"events": events,
		"dt": dt,
	}
	previous = packet
	return mix
