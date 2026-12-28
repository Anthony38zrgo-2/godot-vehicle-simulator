use super::*;

// Four Brush rows followed by four dynamics rows and net force/torque.
// Geometry: V, omega, up, right, forward, then arm, normal and hub axis per corner.
const BASE: usize = 4 * TIRE_OUTPUT_STRIDE;
const STRIDE: usize = 14;

impl RustTireSolver {
    pub(super) fn dynamics(
        &mut self,
        inputs: PackedFloat64Array,
        flags: PackedInt32Array,
        active: i32,
        loaded: i32,
        geometry: PackedVector3Array,
        params: PackedFloat64Array,
        mut rig: Gd<crate::suspension_rig::RustSuspensionRig>,
        chassis: PackedFloat64Array,
    ) -> PackedFloat64Array {
        let mut result = PackedFloat64Array::new();
        if inputs.len() != 96
            || flags.len() != 4
            || geometry.len() != 21
            || chassis.len() != 81
            || params.len() != 20
            || active & !15 != 0
            || loaded & !active != 0
        {
            return result;
        }
        let g = geometry.as_slice();
        let c = chassis.as_slice();
        let dt = c[80];
        let up = g[2];
        if !up.is_normalized() || dt <= 0.0 {
            return result;
        }
        result.resize(295);
        let rows = result.as_mut_slice();
        let mut force = Vector3::ZERO;
        let mut torque = Vector3::ZERO;
        for i in 0..4 {
            if active & (1 << i) == 0 {
                self.cached_force[i] = Vector3::ZERO;
                self.cached_sat[i] = Vector3::ZERO;
                continue;
            }
            let mut input = [0.; TIRE_INPUT_STRIDE];
            input.copy_from_slice(&inputs.as_slice()[24 * i..24 * i + 24]);
            let row = &mut rows[i * 43..i * 43 + 43];
            if loaded & (1 << i) == 0 {
                self.cached_force[i] = Vector3::ZERO;
                self.cached_sat[i] = Vector3::ZERO;
                self.evaluate_row(i, &input, flags[i], row);
                continue;
            }
            let arm = g[5 + 3 * i];
            let n = g[6 + 3 * i];
            let axis = g[7 + 3 * i];
            let p = &params.as_slice()[5 * i..5 * i + 5];
            let velocity = g[0] + g[1].cross(arm);
            let heading = g[17 + i];
            let forward = unit(heading - n * heading.dot(n)).unwrap_or(g[4]);
            let right = unit(forward.cross(n)).unwrap_or(Vector3::ZERO);
            let vx = velocity.dot(forward) as f64;
            let vy = velocity.dot(right) as f64;
            input[1] = vx;
            input[2] = vy;
            self.rotate_patch_frame(i as i32, forward, right);
            self.evaluate_row(i, &input, flags[i], row);
            let load = input[0];
            let (fx, rolling, fy, mz, power, radius) =
                (row[0], row[1], row[2], row[3], row[4], row[6]);
            let flat = -vx.clamp(-1., 1.) * load * 0.045 * p[1];
            let f = forward * ((fx + flat) as f32) + right * (fy as f32);
            let sat = n * (mz as f32);
            self.cached_force[i] = f;
            self.cached_sat[i] = sat;
            force += f;
            torque += arm.cross(f) + sat;
            let slip = input[3] * radius - vx;
            let px = ((fx + rolling) * slip).max(0.);
            let combined = px + (-fy * vy).max(0.);
            let eject = p[2].clamp(0., 1.) * slip.abs() / (slip.abs() + p[3].max(0.001));
            let loss = if combined > 0. {
                eject * ((power - (rolling * vx).abs()).max(0.) * px / combined)
            } else {
                0.
            };
            let free = 1. - row[12].clamp(0., 1.);
            // Fase 3: separar dt_mechanical (dt = chassis[80]) de dt_tire (input[8])
            // para impulsos del buje, rigidez implícita de giro y trabajo térmico.
            let damp = dt * (load / row[27].max(0.05) * free * free) * radius * radius;
            let contact = dt
                * (load / 2500. * (row[26] / p[4].max(0.001)).clamp(0.70, 1.45))
                    .sqrt()
                    .min(1.6);
            let k = BASE + i * STRIDE;
            rows[k..k + STRIDE].copy_from_slice(&[
                f.dot(axis) as f64 * dt,
                f.dot(g[3]) as f64,
                f.dot(g[4]) as f64,
                (-arm.dot(up) as f64).clamp(0.15, 1.5),
                (fx + rolling) * radius,
                damp,
                velocity.length() as f64,
                slip,
                vx,
                fy,
                power * dt,
                loss * dt,
                contact,
                mz,
            ]);
        }
        let mut hub = [0.; 4];
        for axle in 0..2 {
            let l = 2 * axle;
            let r = l + 1;
            let lat = |i: usize| rows[BASE + i * STRIDE + 1];
            let lon = |i: usize| rows[BASE + i * STRIDE + 2];
            let solid = c[20 * l + 6] != 0. || c[20 * r + 6] != 0.;
            let rc = |i: usize| {
                let a = &c[20 * i..];
                let height = if loaded & (1 << i) == 0 {
                    0.5
                } else {
                    rows[BASE + i * STRIDE + 3]
                };
                (a[0] + a[1] * (a[16] - a[2]))
                    .clamp(-0.15, (height.max(0.2) * 0.7).clamp(0.14, 0.45))
            };
            let roll = c[20 * l + 4] == 0. && c[20 * r + 4] == 0.;
            let mut outputs = [[0.; 7]; 2];
            for i in l..=r {
                let a = &c[20 * i..];
                let side = if i == l { 1. } else { -1. };
                let sign = if axle == 0 { 1. } else { -1. };
                let lateral = if !roll {
                    0.
                } else if solid {
                    -side
                        * 0.5
                        * (lat(l) + lat(r))
                        * ((rc(l) + rc(r)) / (c[20 * l + 3] + c[20 * r + 3])).clamp(-0.55, 0.55)
                } else {
                    -side * lat(i) * (rc(i) / a[3]).clamp(-0.55, 0.55)
                };
                let longitudinal = if a[5] != 0. || lon(i).abs() <= 1e-9 {
                    0.
                } else {
                    sign * lon(i) * if sign * lon(i) < 0. { a[7] } else { a[8] }
                };
                let toe = if solid {
                    sign * (0.5 * (c[20 * l + 9] + c[20 * r + 9])) * (0.5 * (lat(l) + lat(r)))
                        - (0.5 * (c[20 * l + 10] + c[20 * r + 10])) * (0.5 * (lon(l) - lon(r)))
                } else {
                    sign * a[9] * lat(i) - side * a[10] * lon(i)
                };
                let cam = side * a[11] * lat(i) + a[12] * lon(i);
                let toe = toe.clamp(-0.025, 0.025);
                let cam = cam.clamp(-0.045, 0.045);
                outputs[i - l] = [
                    lateral,
                    longitudinal,
                    rc(i),
                    toe,
                    cam,
                    a[17] + (toe - a[17]) * a[13],
                    a[18] + (cam - a[18]) * a[13],
                ];
                hub[i] = rows[BASE + i * STRIDE] + (lateral + longitudinal) * dt + a[19];
            }
            for i in l..=r {
                rows[228 + 7 * i..235 + 7 * i].copy_from_slice(&outputs[i - l]);
            }
        }
        let end = rig.bind_mut().step_substep_tangential_and_end(
            dt,
            force * (dt as f32),
            torque * (dt as f32),
            hub[0],
            hub[1],
            hub[2],
            hub[3],
        );
        rows[256..].copy_from_slice(end.as_slice());
        result
    }

    pub(super) fn dynamics_cached(
        &self,
        loaded: i32,
        dt: f64,
        arms_axes: PackedVector3Array,
        scalars: PackedFloat64Array,
        mut rig: Gd<crate::suspension_rig::RustSuspensionRig>,
    ) -> PackedFloat64Array {
        if arms_axes.len() != 8 || scalars.len() != 12 || loaded & !15 != 0 || dt <= 0.0 {
            return PackedFloat64Array::new();
        }
        let v = arms_axes.as_slice();
        let s = scalars.as_slice();
        let mut force = Vector3::ZERO;
        let mut torque = Vector3::ZERO;
        let mut hub = [0.0_f64; 4];
        for i in 0..4 {
            let scale = s[3 * i];
            let ic_hub = s[3 * i + 1];
            let cardan = s[3 * i + 2];
            let mut j_hub = (ic_hub * scale) * dt + cardan;
            if loaded & (1 << i) != 0 {
                let arm = v[2 * i];
                let axis = v[2 * i + 1];
                let f = self.cached_force[i] * (scale as f32);
                let sat = self.cached_sat[i] * (scale as f32);
                force += f;
                torque += arm.cross(f) + sat;
                j_hub += (f.dot(axis) as f64) * dt;
            }
            hub[i] = j_hub;
        }
        rig.bind_mut().step_substep_tangential_and_end(
            dt,
            force * (dt as f32),
            torque * (dt as f32),
            hub[0],
            hub[1],
            hub[2],
            hub[3],
        )
    }
}

// Match the component-wise division used by Godot's Vector3.normalized.
fn unit(v: Vector3) -> Option<Vector3> {
    let d = v.length();
    if d == 0. {
        None
    } else {
        Some(Vector3::new(v.x / d, v.y / d, v.z / d))
    }
}
