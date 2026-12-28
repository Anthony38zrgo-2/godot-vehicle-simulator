# Fase 0 — Referencia reproducible a 120 Hz y auditoría base

**Plan asociado:** [PLAN_ORQUESTADOR_SUBPASOS_FISICA.md](PLAN_ORQUESTADOR_SUBPASOS_FISICA.md)

## 1. Metadatos de ejecución

| Campo | Valor |
|---|---|
| Commit base | `69c34838` (working tree con cambios previos en `rally_russia_stage_session.gd`, `rally_track_collision_builder.gd` y sondas underbody) |
| Motor | Godot `4.7.1.stable.official.a13da4feb` + `godot-rust` (`API v4.7.stable.official`) |
| Física | `Jolt Physics`, `--fixed-fps 120`, `Engine.physics_ticks_per_second = 120` |
| Modo de ejecución | `godot --headless --fixed-fps 120 --path game --script <script>` |
| Vehículo | `lancia_fulvia_1600_hf` (`sprung_mass_kg = 858.0`, `vehicle_mass_kg = 970.0`) |
| Terreno | [rally_proving_ground_fulvia.tscn](../../scenes/rally/rally_proving_ground_fulvia.tscn), carril despejado `x = -25.0 m` |
| Configuración base | `configured_substeps_per_tick = 0`, `configured_substep_hz = 120`, `configured_powertrain_hz = 120`, `configured_tangential_tire_hz = 120`, `contact_mode = "original"`, `native_wheels = true`, `carcass_windup_enabled = true` |
| Sondas de Fase 0 | [substep_120_60_repro_probe.gd](../../tests/rally/substep_120_60_repro_probe.gd), [substep_phase0_baseline_probe.gd](../../tests/rally/substep_phase0_baseline_probe.gd) |

## 2. Estado de contratos existentes (fallos preexistentes)

Ejecutados secuencialmente antes de modificar lógica física:

| Contrato / sonda | Resultado | Notas |
|---|---|---|
| [wheel_dynamics_contract.gd](../../tests/rally/wheel_dynamics_contract.gd) | **PASS** (exit 0) | Paridad bit a bit (`peak = 0.0`) en 4 reps × 4 velocidades. CPU: legacy (`mode=0`, n=1497) p50=715 / p95=921 / p99=1310 µs; nativo Rust (`mode=1`, n=1497) p50=685 / p95=883 / p99=1049 µs. Tras añadir la instrumentación opt-in en `vehicle_simulation.gd`, sigue con `peak = 0.0`. |
| [suspension_correction_contract.gd](../../tests/rally/suspension_correction_contract.gd) | **PASS** (exit 0) | Todas las pruebas unitarias de curva de suspensión pasan con error relativo `0.0000`. |
| [powertrain_correction_contract.gd](../../tests/rally/powertrain_correction_contract.gd) | **PASS** (exit 0) | `POWERTRAIN_CORRECTION_CONTRACT PASS`. |
| [fulvia_nose_landing_probe.gd](../../tests/rally/fulvia_nose_landing_probe.gd) | **FAIL preexistente** (exit 1) | Los 4 casos normales (`hull=true/false`, `8/16 m/s`) pasan. Falla únicamente el 5.º caso (`hull=false`, `12 m/s`, `late_contact=true`): `up_m_s = 3.0407 m/s` frente al umbral `< 3.0 m/s` (`+0.041 m/s`). Deflexión radial (`0.12344 m`), `overlap_m` (`0.490 m`) y recorrido (`0.225 m`) están dentro de rango. |

## 3. Reproducción aislada del caso mínimo 120/60 Hz e inventario de desfases

Comando:

```powershell
godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_120_60_repro_probe.gd
```

Escenario: `1200` ticks (`10,0 s`) a `120 Hz` tras `60` ticks de asentamiento, marcha inicial `2` con `automatic_transmission = true`, `v_z = -8 m/s`, `throttle = 0.18` (ticks 0–299) y `0.10` (ticks 300–1199), `steering = 0.08 * sin(tick * 0.015)`.

| Métrica (10,0 s simulados) | Control `120/120 Hz` | Caso `120/60 Hz` (actual) | Esperado tras Fase 2A/2B |
|---|---:|---:|---:|
| `ticks` / `mechanical_substeps` | 1200 / 1200 | 1200 / 1200 | 1200 / 1200 |
| `tick_time_s` / `mechanical_time_s` | `10,000 s` | `10,000 s` | `10,000 s` |
| `tire_wheel_eval_calls` (por rueda) | `1200` | **`1200`** (doble) | `600` |
| `tire_wheel_cached_calls` (por rueda) | `0` | **`0`** (bloqueada por `count > 1`) | `600` |
| `tire_wheel_integrated_s` (por rueda) | `10,000 s` | **`20,000 s`** (2,00×) | `10,000 s` |
| `powertrain_calls` / `integrated_s` | `1200` / `10,000 s` | `1200` / `10,000 s` | `1200` / `10,000 s` |
| `tire_thermal_calls` / `engine_thermal_calls` | `600` / `600` | `600` / `600` | `600` / `600` |
| `fuel_calls` / `integrated_s` | `1200` / `10,000 s` | `1200` / `10,000 s` | `1200` / `10,000 s` |
| Ruta nativa Rust (`native_substeps`) | `1200` (100 %) | **`0` (0 %)** | Rust con caché en Fase 3 |
| Motivo de salida de Rust | `{}` | `{"tire_stride_gt_1": 1200}` | — |
| Velocidad final / posición Z | `4,184 m/s` / `-62,485 m` | `4,278 m/s` / `-63,101 m` | — |

### Verificación en ejecución del inventario de desfases de un paso (control 120/120 Hz)

| Estado diferido | Máximo observado | Notas |
|---|---:|---|
| `_last_front_road_torque_nm` | `16,714 N·m` | Activo en `_step_steering_rack_1dof` |
| `chassis_reaction_torque_local_nm` | `216,052 N·m` | Activo en `T_body` (`driveshaft_roll_torque_nm = 0.0` en Fulvia FWD) |
| `compliance_toe_rad` / `compliance_camber_rad` | `0,00186` / `0,00111 rad` | Activo en cinemática del paso siguiente |
| `wheel_spins` / `|wheel_spin - tire_belt_spin|` | `31,568` / `2,248 rad/s` | Activo con `carcass_windup_enabled = true` |

## 4. Referencia a 120 Hz (3 repeticiones × 4 escenarios)

Comando:

```powershell
godot --headless --fixed-fps 120 --path game --script res://tests/rally/substep_phase0_baseline_probe.gd
```

### Controles por tick (deterministas)

- **`idle_drop`** (240 ticks = 2,0 s): soltado desde `spawn.y + 0,5 m`, `v = 0`, mandos a `0`.
- **`nose_landing`** (120 ticks = 1,0 s): soltado desde `spawn.y + 2,0 m`, cabeceo `-10°`, `v = (0, -8, -35) m/s`, chasis activo, mandos a `0`.
- **`straight_brake`** (300 ticks = 2,5 s): en suelo a `v = (0, 0, -25) m/s`, `wheel_spins = 25 / R`, `brake = 0,90` desde el tick 30 al 299.
- **`sustained_corner`** (480 ticks = 4,0 s): en suelo a `v = (0, 0, -14) m/s`, marcha 2 automática, `throttle = 0,15` (ticks 0–29), luego `throttle = 0,45` y `steering = 0,35` (ticks 30–479).

### Llamadas, tiempo integrado y ruta nativa (120/120/120 Hz)

| Escenario | Ticks | `mechanical_time_s` | `tire_eval` (FL/FR/RL/RR) | `tire_cached` | `powertrain_calls` | `tire_thermal` / `engine_thermal` | `contact_queries` (overlaps) | Ruta nativa |
|---|---:|---:|---|---:|---:|---:|---:|---:|
| `idle_drop` | 240 | `2,000 s` | `208/207/207/207` | `0` | 240 | `120` / `120` | `960` (`100`) | 240/240 (100 %) |
| `nose_landing` | 120 | `1,000 s` | `99/99/94/94` | `0` | 120 | `60` / `60` | `480` (`90`) | 120/120 (100 %) |
| `straight_brake` | 300 | `2,500 s` | `299/299/298/298` | `0` | 300 | `150` / `150` | `1200` (`0`) | 300/300 (100 %) |
| `sustained_corner` | 480 | `4,000 s` | `479/479/478/478` | `0` | 480 | `240` / `240` | `1920` (`0`) | 480/480 (100 %) |

### Métricas físicas y dispersión (3 reps instrumentadas + 3 sin instrumentar)

En las 6 ejecuciones por escenario (3 con instrumentación, 3 sin instrumentación), la **dispersión observada es exactamente `0,0`** en todas las métricas físicas (determinismo bit a bit; activar la instrumentación no altera ningún resultado numérico).

| Escenario | Métricas clave de referencia (media = min = max, `spread = 0,0`) |
|---|---|
| `idle_drop` | `peak_fz = 7499,39 N`, `peak_q = 0,14760 m`, `peak_defl = 0,06401 m`, `peak_up = 1,1208 m/s`, `first_body = tick 47`, `peak_body = 1076,54 N·s`, `total_vertical_impulse = 17995,10 N·s`, `final_y = -0,00294 m` |
| `nose_landing` | `peak_fz = 18192,78 N`, `peak_q = 0,17672 m`, `peak_defl = 0,09221 m`, `peak_up = 1,1160 m/s`, `peak_pitch = 4,1496 rad/s`, `first_body = tick 25`, `peak_body = 4626,27 N·s`, `total_vertical_impulse = 10068,75 N·s` |
| `straight_brake` | `brake_dist = 36,967 m`, `final_speed = 7,382 m/s`, `first_lockup = tick 65`, `min_wheel_spin ≈ 0,0 rad/s`, `peak_fz = 3720,36 N`, `peak_q = 0,02656 m`, `peak_defl = 0,03897 m`, `total_vertical_impulse = 23846,14 N·s` |
| `sustained_corner` | `final_speed = 16,330 m/s`, `peak_lat_accel = 6,430 m/s²`, `peak_yaw = 0,4756 rad/s`, `min_inside_rear_fz = 627,34 N`, `peak_fz = 4344,01 N`, `peak_abs_road_torque = 70,308 N·m`, `peak_abs_comp_toe = 0,00538 rad`, `total_vertical_impulse = 38102,31 N·s` |

### Coste por vehículo y tick (con y sin instrumentación)

| Escenario | Muestras `n` | Sin instrumentar p50 / p95 / p99 / max (µs) | Con instrumentación p50 / p95 / p99 / max (µs) |
|---|---:|---:|---:|
| `idle_drop` | 720 | `665 / 907 / 1039 / 1156` | `698 / 919 / 1064 / 1257` |
| `nose_landing` | 360 | `803 / 1281 / 1688 / 2230` | `781 / 1131 / 1311 / 1421` |
| `straight_brake` | 900 | `845 / 1172 / 1433 / 1780` | `821 / 1097 / 1274 / 1573` |
| `sustained_corner` | 1440 | `771 / 973 / 1085 / 1258` | `792 / 1003 / 1123 / 1431` |
| **Global (todos)** | **3420** | **`771 / 1056 / 1281 / 2230`** | **`775 / 1033 / 1215 / 1573`** |

La sobrecarga de la instrumentación en la mediana global es de `+4 µs` (`~0,5 %`), dentro del ruido de planificación del sistema operativo.

## 5. Tolerancias fijadas antes de comparar variantes

### A. Tolerancias de paridad estructural (Fases 1, 2A/2B/2C en 120/120/120 Hz y paridad Rust vs. GDScript de Fase 3)

Dado que la dispersión base es `0,0` y `wheel_dynamics_contract` exige `is_equal_approx`:

| Categoría | Tolerancia máxima permitida |
|---|---|
| Orden de fases, conteos de llamadas y selección de ruta nativa | Exacta (`0` diferencias) |
| Conservación de tiempo (`integrado + pendiente` vs. tiempo simulado) | Exacta al reloj racional (`≤ 1e-6 s` en suma flotante de `dt`) |
| Velocidades, posiciones, `q`, `s_defl`, `Fz`, `slips`, `wheel_spins`, `carcass_c`, `road_torque` (120/120/120 Hz) | `is_equal_approx` (`≤ 1e-5` relativo o `≤ 1e-6` absoluto; investigar la primera divergencia antes de relajar) |
| Coste CPU p50 / p95 en 120/120/120 Hz | No superar `+3 %` en p50 ni `+5 %` en p95 frente a la referencia sin instrumentar |

### B. Tolerancias físicas para comparación entre frecuencias (Fases 4 y 5)

Aplicables únicamente cuando se comparan frecuencias distintas (p. ej. 240 Hz o adaptativo frente a 120 Hz de referencia):

| Métrica | Tolerancia de aceptación |
|---|---|
| Impulso vertical total integrado (`∫ Fz dt`) | `≤ 1,5 %` respecto a 120 Hz |
| Recorrido máximo `peak_q` y deflexión radial `peak_defl` | `≤ 3 mm` (y sin superar `0,225 m` ni el tope de llanta `+3 mm`) |
| Pico `Fz` en ventanas comunes de `16,67 ms` | `≤ 3 %` (o mejora demostrada sin rebote adicional) |
| Distancia de frenada (`brake_dist`) y velocidad final | `≤ 2,0 %` (instante de bloqueo `≤ ±2` ticks) |
| Aceleración lateral sostenida y guiñada máxima en curva | `≤ 2,5 %`, sin pérdida de estabilidad ni descarga anómala de la rueda trasera interior |
| Presupuesto de CPU por vehículo y tick (perfil adoptado por defecto) | `p99 < 2000 µs` en cabeza headless (margen holgado dentro del presupuesto de `8333 µs` a 120 Hz) |
