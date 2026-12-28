# Resultados de las Fases 3 a 6 — Orquestador de subpasos de física

**Fecha:** 2026-12-28  
**Entorno:** Godot `4.7.1.stable.official.a13da4feb` (`Jolt Physics`, 120 Hz), `rally_native.dll` compilado en `--release`, vehículo `lancia_fulvia_1600_hf`.

---

## Fase 3 — Extensión nativa Rust multifrecuencia y caché

### Cambios aplicados

- [wheel_dynamics.rs](../../../rust/rally_native/src/wheel_dynamics.rs) y [tire_solver.rs](../../../rust/rally_native/src/tire_solver.rs):
  - Separación explícita entre `dt_mechanical` (`chassis[80]`) y `dt_tire` (`input[8]`): `J_tang_hub`, `spin_damping` (`k_tors * dt`), trabajo de fricción/expulsión y tiempo de contacto usan `dt_mechanical`, mientras la relajación interna del modelo Brush usa `dt_tire`.
  - Caché nativa de fuerza tangencial (`cached_force[4]`, `cached_sat[4]`) y nuevo punto de entrada `step_wheels_4_cached` para ejecutar pasos con reutilización escalada por carga (`clamp(Fz / cached_fz, 0, 2)`) sin salir a GDScript ni volver a invocar el solver Brush.
  - Compilación en `--release` y despliegue en `game/addons/rally_native/bin/` (`template_debug` y `template_release`).
- [tire_model.gd](../../scripts/physics/tire_model.gd): nuevo puente `finish_wheel_dynamics_cached(...)`.
- [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd):
  - Corrección de `_prepare_wheel_chassis(h, dt_elasto)` para recalcular `_wheel_chassis[20*i + 13] = 1 - exp(-dt_elasto / tau)` cada vez que cambia `dt_elasto` (`_wheel_chassis_elasto_dt`), igualando `_last_comp_dt` de `suspension_model.gd`.
  - Habilitación de la ruta nativa Rust multifrecuencia (`120/60`, `240/120`, `240/240`) y caché nativa en modo `SUBSTEP_PLANNER_ORCHESTRATOR`.

### Verificación ([substep_phase3_rust_parity_contract.gd](../../tests/rally/substep_phase3_rust_parity_contract.gd))

| Escenario | Perfil (Susp/Neum/PT) | Ruta nativa Rust | Paridad Rust vs GDScript (`max_rel` / `max_abs`) |
|---|---|---:|---:|
| `_prepare_wheel_chassis` (120/240/480/120 Hz) | Elastocinemática | — | Exacta (`0.340759 / 0.188064 / 0.098925`) |
| `A_corner` | 240 / 120 / 120 (caché) | `100.0 %` (`360/360`, `cached_FL=177`) | `0.0000000` / `0.0000000` |
| `B_brake` | 240 / 240 / 120 | `100.0 %` (`360/360`) | `0.0000000` / `0.0000000` |
| `C_landing_between_queries` | 240 / 240 / 240 | `100.0 %` (`240/240`) | `0.0000000` / `0.0000000` |
| `C_corner` | 240 / 240 / 240 | `100.0 %` (`360/360`) | `0.0000000` / `0.0000000` |
| `120_60_cached` | 120 / 60 / 120 (caché) | `100.0 %` (`180/180`, `cached_FL=89`) | `0.0000000` / `0.0000000` |

---

## Fase 4 — Comparativa de perfiles a igualdad de backend Rust y calibración de caché

### Comparativa de perfiles ([substep_phase4_profile_benchmark.gd](../../tests/rally/substep_phase4_profile_benchmark.gd))

3 repeticiones sin instrumentación (`n = 3420` ticks por perfil) + 1 pasada instrumentada. Todos los perfiles ejecutaron **100.0 % en Rust nativo (`0` retornos a GDScript)**.

| Perfil | Susp / Neum / PT | Nativo Rust | CPU global p50 / p95 / p99 (µs) | `idle_drop` `peak_body` (N·s) / `peak_up` (m/s) | `nose_landing` `peak_up` (m/s) / `peak_q` (m) | `straight_brake` dist (m) / lockup tick / trabajo (J) | `sustained_corner` lat (m/s²) / yaw (rad/s) / par dir. (N·m) |
|---|---|---:|---|---|---|---|---|
| **Ref** | 120 / 120 / 120 | `100.0 %` | `811 / 1101 / 1356` | `1076.5 / 1.121` | `1.116 / 0.1767` | `36.967 / 65 / 35526` | `6.430 / 0.4756 / 70.31` |
| **A** | 240 / 120 / 120 | `100.0 %` | `891 / 1188 / 1463` (+9.9 % p50) | `611.8 / 1.045` (-43.2 %) | `1.040 / 0.1636` | `37.004 / 64 / 33197` | `6.023 / 0.4514 / 60.51` |
| **B** | 240 / 240 / 120 | `100.0 %` | `939 / 1234 / 1449` (+15.8 % p50) | `614.9 / 1.044` (-42.9 %) | `1.032 / 0.1636` | `36.951 / 65 / 34797` | `6.076 / 0.4664 / 70.81` |
| **C** | 240 / 240 / 240 | `100.0 %` | `956 / 1217 / 1416` (+17.9 % p50) | `613.6 / 1.044` (-43.0 %) | `1.034 / 0.1636` | `36.973 / 65 / 34253` | `6.098 / 0.4671 / 71.13` |

### Calibración de umbrales continuos en Ticlio SS03 ([substep_phase4_cache_calibration.gd](../../tests/rally/substep_phase4_cache_calibration.gd))

Evaluación sobre la malla real de colisión de **Ticlio SS03** (km 5.72, 1,11 M triángulos, `100.0 %` Rust nativo) más `straight_brake` y `sustained_corner`:

| Variante | SS03 `final_v` (m/s) | SS03 `peak_body` (N·s) | SS03 `cache_hit` | SS03 invalidaciones | `sustained_corner` `peak_yaw` / invalidaciones |
|---|---:|---:|---:|---|---|
| `C_ref_240` | `8.899` | `1813.4` | `0.0 %` | `{}` | `0.487` / `{}` |
| `A_off` (solo estructural) | `8.862` | `2864.2` | `49.8 %` | `contact_recovered: 2, surface_changed: 1` | `0.529` / `contact_lost: 1, contact_recovered: 5` |
| `A_strict` (35 % Fz, 5° normal, 5 % P, lock 2.5) | `8.871` | `2877.3` | `49.8 %` | `contact_recovered: 1, load_jump: 2` | `0.511` / `contact_lost: 1, contact_recovered: 5, load_jump: 6` |
| `A_mod` (50 % Fz, 10° normal, 5 % P, lock 2.5) | `8.880` | `2877.3` | `49.8 %` | `contact_recovered: 1, load_jump: 2` | `0.518` / `contact_lost: 1, contact_recovered: 4, load_jump: 5` |

### Decisión de Fase 4

1. **Conservar `120/120/120 Hz` como perfil base de la adaptación** (`811 µs` p50).
2. **Perfil B vs C:** la diferencia de CPU entre B (`939 µs`) y C (`956 µs`) es de solo `17 µs` (+1,8 %), y C presenta mejor p95/p99 (`1217 / 1416 µs` vs `1234 / 1449 µs`) eliminando por completo el `wheel_spins` retenido. **C domina a B** como perfil elevado.
3. **Perfil A vs C:** A ahorra ~65 µs sobre C en steady-state, pero en aterrizajes sobre grava irregular de Ticlio SS03 eleva `peak_body` (`2864` vs `1813 N·s`) y suaviza ligeramente el par de dirección en curva (`60.5` vs `71.1 N·m`). Los umbrales continuos opcionales (`cache_fz_rel_threshold`, `cache_normal_cos_threshold`, `cache_pressure_rel_threshold`, `cache_lockup_spin_threshold`) quedan implementados y desactivados (`0.0`) por defecto; `50 % Fz / 10° normal` es el punto moderado recomendado si se habilita caché en algún perfil experimental.

---

## Fase 5 — Unificación de contactos y resolución adaptativa

### Cambios aplicados

- **Reloj local de contactos:** [vehicle_substep_orchestrator.gd](../../scripts/physics/vehicle_substep_orchestrator.gd) mantiene `vehicle_tick_index` (reiniciado en `reset()` / `invalidate_contact_schedule()`) y gobierna tanto `fixed_60_contacts` (`resolve_fixed_60_held_mask`) como [adaptive_wheel_contacts.gd](../../scripts/physics/adaptive_wheel_contacts.gd) (`begin(state, tandem, local_tick)`), eliminando la dependencia de `Engine.get_physics_frames()` en modo orquestador.
- **FSM adaptativa explícita (activa por defecto, desactivable con `--substep-fixed`):**
  - Estados: `NORMAL (120 Hz) → VUELO (120 Hz + rayo predictivo) → PREATERRIZAJE (240 Hz) → IMPACTO (240 Hz) → ESTABILIZACION (240 Hz) → NORMAL (120 Hz)`.
  - Rayo predictivo ligero único durante `VUELO` desde el buje más bajo considerando `wheel_radius + droop_m` (pre-armado ~`60 ms` antes del contacto, cero asignaciones con `PhysicsRayQueryParameters3D` y `exclude` preasignados).
  - Histéresis física de salida (`min_hold = 18` ticks, `|v_rel| <= 0.25 m/s`, `|dFz/dt| <= 12000 N/s`, `8` ticks estables consecutivos sin transiciones de contacto ni impacto de chasis) **sin exigir las 4 ruedas apoyadas simultáneamente**.

### Resultados ([substep_phase5_adaptive_contract.gd](../../tests/rally/substep_phase5_adaptive_contract.gd))

| Modo | CPU global p50 / p95 / p99 (µs) | `idle_drop` `peak_body` (N·s) / `pre_armed` / `120:240` | `nose_landing` `peak_up` (m/s) / `peak_q` (m) / `pre_armed` | `sustained_corner` ticks a 240 Hz | Nativo Rust |
|---|---:|---|---|---:|---:|
| **Fijo 120 Hz** | `779 / 1062 / 1461` | `2246.4` / — / `240:0` | `1.1160 / 0.1767` / — | `0` | `100.0 %` |
| **Adaptativo (120↔240)** | **`820 / 1110 / 1256`** (+5.3 % p50, **-18.7 % vs 240 fijo**) | **`1463.6`** / `1` (`late=0`) / `135:105` → `NORMAL` | **`1.0339 / 0.1635`** / `1` (`late=0`) | **`0`** (`480:0`) | **`100.0 %`** |
| **Fijo 240 Hz (Perfil C)** | `1008 / 1338 / 1545` (+29.4 % p50) | `1464.1` / — / `0:240` | `1.0337 / 0.1636` / — | `480` | `100.0 %` |

- **Independencia de paridad global (`fixed60` par vs impar):** `held = 119`, `mask_diff = 0`, `pos_diff = 0.000000000`.
- **Determinismo bajo tasas de renderizado (`max_fps = 60` vs `144`):** secuencia de estados idéntica, `pos_diff = 0.000000000`, `vel_diff = 0.000000000`.
- **Histéresis con 3 ruedas apoyadas:** salida verificada a `NORMAL (120 Hz)` con `grounded_mask = 0b0111`.

---

## Fase 6 — Investigación de acoplamiento iterativo rueda–neumático

Prototipo aislado del planificador en [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd) (`wheel_tire_iterative_coupling_enabled = false`, `wheel_tire_coupling_iterations = 2`): ejecuta iteraciones provisionales sobre instantánea de `tire_model.states` (sin mutar Rust, tren motriz, térmico, daño ni combustible) y realiza un **único commit**.

### Resultados ([substep_phase6_coupling_probe.gd](../../tests/rally/substep_phase6_coupling_probe.gd))

| Variante | CPU p50 / p95 / p99 (µs) | `hard_brake` dist (m) / reversals / chatter TV / trabajo freno (J) | `hard_launch` `v_final` / reversals / chatter TV / combustible (L) | `low_speed_settle` `v_final` / reversals / chatter TV |
|---|---:|---|---|---|
| **`base_120_rust`** | `757 / 938 / 1130` | `32.95 m` / `12` / `38.1` / `35451 J` | `6.601 m/s` / `33` / `243.5` / `0.017138 L` | `0.0795 m/s` / `129` / `117.0` |
| **`coupled_120`** (2 iter prov + 1 commit) | `1490 / 1791 / 1914` (**+96.8 %**) | `32.95 m` / `13` / `71.6` / `35549 J` (ratio `1.003`) | `6.615 m/s` / `36` / `384.7` / `0.017066 L` (ratio `0.996`) | `0.2421 m/s` / `141` / `1341.8` |
| **`ref_240_rust`** | `943 / 1134 / 1257` (+24.6 %) | `32.99 m` / **`0`** / **`18.4`** / `34020 J` | `6.604 m/s` / **`1`** / **`9.5`** / `0.017148 L` | **`0.0098 m/s`** / **`22`** / `162.6` |

### Decisión de Fase 6

- El commit único queda verificado (mismo conteo `eval_fl = 239`, `pt_calls = 240`, ratio de trabajo de freno `1.003` y combustible `0.996`).
- **No activar el acoplamiento iterativo externo por defecto (`wheel_tire_iterative_coupling_enabled = false`)**: dado que `_solve_wheel_rotation` ya integra la eliminación implícita de carcasa y `spin_damping`, el lazo predictor-corrector externo cuesta **+96.8 % de CPU** (`1490 µs`, un 58 % más caro que `240/240/240 Hz` completo en Rust) y además incrementa el chatter de giro en lugar de reducirlo. Cuando se requiera mayor resolución rueda–neumático, elevar el paso en Rust a `240 Hz` (fijo o adaptativo de Fase 5) resulta simultáneamente más rápido y más limpio físicamente.
