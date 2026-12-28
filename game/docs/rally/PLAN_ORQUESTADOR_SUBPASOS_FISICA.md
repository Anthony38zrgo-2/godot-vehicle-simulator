# Plan de implementación del orquestador de subpasos de física

**Estado** — El orquestador adaptativo arranca por defecto a 120 Hz y sube a 240 Hz durante aterrizajes e impactos. Para usar el orquestador a frecuencia fija, iniciar con `--substep-fixed`. Para recuperar el planificador anterior, usar `--substep-planner=legacy`. Ver resumen de mediciones en [FASE0_REFERENCIA_ORQUESTADOR_120HZ.md](FASE0_REFERENCIA_ORQUESTADOR_120HZ.md) y [FASE3_A_6_RESULTADOS_ORQUESTADOR.md](FASE3_A_6_RESULTADOS_ORQUESTADOR.md).

## Objetivo y primera decisión

Hacer explícito qué debe ejecutarse en cada subpaso, en qué orden y con qué intervalo de tiempo. La primera entrega conserva la conducción actual a 120 Hz. Las frecuencias adicionales se habilitarán por separado si mejoran un problema medible en pista.

La prioridad física determina qué cálculos deben completarse juntos y cuándo se debe invalidar un resultado anterior. Las dependencias determinan el orden. El tiempo disponible de CPU nunca decide si el coche frena, pierde agarre o recibe un impulso.

## Punto de partida

- [Godot](../../project.godot) trabaja a 120 Hz. Los 19 vehículos revisados configuran 120 Hz de suspensión y cero subpasos explícitos, por lo que normalmente se ejecuta un paso interno cada 8,33 ms.
- [VehicleSimulation.step](../../scripts/physics/vehicle_simulation.gd) prepara contactos antes del bucle, calcula el número de pasos y coordina suspensión, neumáticos, transmisión y trabajo térmico. Ya existe un orden, pero la programación temporal está repartida entre esas operaciones y acoplada de forma implícita a 120/120/120 Hz.
- La ruta conjunta de [dinámica de ruedas en Rust](../../../rust/rally_native/src/wheel_dynamics.rs) exige hoy en GDScript un paso de 1/120 s, un solo subpaso y evaluación tangencial en cada paso, además de ausencia de fuerzas especiales. En Rust, `input[8]` (`dt_tire`) se usa para `J_tang_hub`, `spin_damping`, trabajo térmico, expulsión y tiempo de contacto, mientras `chassis[80]` (`dt_mechanical`) se usa para fuerzas/pares del cuerpo y *jacking*: mientras ambos coinciden no hay error, pero divergen al separar frecuencias.
- [El solver de suspensión](../../../rust/rally_native/src/suspension_rig.rs) agrupa la resolución normal y, en otra llamada, la aplicación tangencial, los topes y el cierre, y ya reescala el *warm-start* cuando cambia `h` (`prev_hh`). En cambio, `_prepare_wheel_chassis(h)` en [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd) solo recalcula el factor de elastocinemática `1 - exp(-h / tau)` al cambiar la versión de parámetros de suspensión (no al cambiar `h`), a diferencia de [suspension_model.gd](../../scripts/physics/suspension_model.gd), que ya rastrea `_last_comp_dt`.
- La caché tangencial (`_substep_cached_*`) solo se rellena cuando `count > 1 and tire_stride > 1`, por lo que queda bloqueada con un subpaso por tick (120/60 Hz). Además, la rama de reutilización sale antes de actualizar los buffers `thermal_*` inicializados al inicio de cada tick, lo que expondría valores por defecto al modelo térmico al extender la caché entre ticks.
- El estabilizador implícito de giro (`spin_damping`) se calcula con `h` en GDScript y con `dt_tire` en Rust, y se consume en tres rutas: `_solve_wheel_rotation` en [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd) (camino activo por defecto con `carcass_windup_enabled = true`), [powertrain_model.gd](../../scripts/physics/powertrain_model.gd) y [powertrain_solver.rs](../../../rust/rally_native/src/powertrain_solver.rs).
- El planificador geométrico existente (`fixed_60_contacts` y `contact_scheduler`) opera hoy aparte del bucle de subpasos y depende de `Engine.get_physics_frames()`, lo que obliga a sincronizar la paridad global en pruebas como [wheel_dynamics_contract.gd](../../tests/rally/wheel_dynamics_contract.gd).
- El [ensayo anterior del Fulvia a 60 Hz](FULVIA_JOLT_60HZ_SUBPASOS_180HZ.md) aporta escenarios de regresión. Su configuración histórica difiere de la actual.

### Caso mínimo que debe cubrir el diseño

Con un paso por tick a 120 Hz y neumáticos solicitados a 60 Hz, el índice local del subpaso vuelve a cero en cada tick. La condición por módulo se cumple siempre y el intervalo calculado para el neumático es de 16,67 ms, por lo que el modelo avanza dos segundos por segundo simulado; además, la guarda `count > 1 and tire_stride > 1` impide poblar la caché tangencial aunque se corrija el reloj. Reproducirlo en una prueba aislada antes de corregirlo. La configuración habitual de 120/120 Hz no presenta esa discrepancia.

## Contrato de ejecución

| Momento | Trabajo obligatorio | Resultado que habilita la fase siguiente |
|---|---|---|
| Inicio del tick | Capturar controles, estado del cuerpo, contactos, condiciones locales y frenos | Una referencia común para las cuatro ruedas |
| Inicio del subpaso | Predecir el estado del chasis y calcular fuerzas externas (*slosh*, aero, reacción de motor) | Posición, orientación y velocidades coherentes |
| Resolución normal | Resolver suspensión y apoyo de las cuatro ruedas | Carga vertical y validez del contacto por rueda |
| Dirección y neumáticos | Actualizar dirección cuando corresponda y evaluar o reutilizar fuerzas tangenciales válidas | Fuerzas tangenciales, pares de reacción y estado térmico válido |
| Cierre mecánico | Aplicar impulsos tangenciales, *jacking*, elastocinemática, topes y cerrar el estado interno | Movimiento previsto para el paso siguiente |
| Tren motriz | Integrar motor, transmisión, diferencial, frenos, torsión de carcasa y giro según el intervalo acumulado | Velocidades de rueda y trabajo de frenado |
| Final del tick | Consolidar el resultado para Godot, actualizar térmicos/combustible y publicar eventos y telemetría | Un solo resultado físico del vehículo por tick |

### Inventario de desfases de un paso

Mantener en la primera entrega la realimentación existente entre pasos y registrar explícitamente qué estados proceden del paso anterior antes de variar frecuencias:

| Estado diferido | Consumidor en el paso siguiente | Riesgo al separar frecuencias |
|---|---|---|
| `_last_front_road_torque_nm` | Cremallera de dirección (`_step_steering_rack_1dof`) | Cambio de latencia en respuesta y FFB |
| `chassis_reaction_torque_local_nm` y `driveshaft_roll_torque_nm` | Fuerzas externas `T_body` e impulsos `J_tang_hub` | Alteración temporal del balanceo por par motor/cardán |
| `compliance_toe_rad` y `compliance_camber_rad` | Cinemática de rueda en el paso siguiente | Respuesta dinámica distinta si el filtro no sigue el `h` real |
| `wheel_spins` y `tire_belt_spins` | Evaluación tangencial del neumático | Con neumáticos más rápidos que el tren motriz (perfil B), el neumático ve un giro retenido en dos subpasos consecutivos, afectando frenadas y bloqueos |

Cambiar estos desfases o introducir iteraciones entre neumático y rueda constituye un experimento independiente (fase 6).

### Reglas de prioridad y política de caché

1. **Obligatorio en cada paso mecánico.** Resolver apoyo, carga, aplicación de fuerzas y cierre del estado. Una rueda sin apoyo invalida su caché de inmediato y deja de transmitir fuerza al suelo en ese mismo paso.
2. **Obligatorio cuando vence el intervalo o cambia el contacto.** Adoptar inicialmente un **reloj común de neumáticos por vehículo** acompañado de **estados de validez individuales por rueda**: si cualquier rueda invalida su caché, se dispara la evaluación conjunta de las cuatro ruedas para conservar sincronía de ejes, diferencial y ejecución en lote en Rust (dejar cuatro relojes independientes como optimización posterior sujeta a mediciones). Si se adelanta una evaluación, integrar únicamente el tiempo real transcurrido desde la última evaluación y reiniciar el acumulador correspondiente.
   - **Invalidaciones estructurales (fase 2B):** pérdida o recuperación de contacto, cambio de superficie, pinchazo, entrada o salida de charco/nieve/barro, cambio de perfil de frecuencia y recarga de parámetros o setup.
   - **Umbrales continuos calibrados con trazas (fase 4):** variación relativa brusca de carga vertical (`Fz`), cambio relevante de la normal del terreno, variación significativa de presión e inicio de bloqueo de rueda. Fijar sus umbrales con datos de pista antes de activarlos por defecto.
3. **Acumulable.** Sumar trabajo de freno, fricción, disipación radial, expulsión y consumo durante el intervalo correspondiente, conservando en caché los campos cinemáticos/superficiales necesarios para el modelo térmico. Los daños instantáneos y los pinchazos producen efecto en el instante físico previsto aunque el modelo térmico se actualice después.
4. **Observación y presentación.** Telemetría, audio y efectos consumen resultados publicados. Reducir sus muestras no debe cambiar el estado mecánico.

## Diseño propuesto

Godot conserva las consultas al mundo y la entrega del resultado al cuerpo rígido. Empezar con una secuencia fija y un reloj local por vehículo; si se traslada el reloj a Rust, hacerlo junto con el bucle que consume sus decisiones para evitar cruces entre lenguajes por cada tarea.

- **Plan precalculado y cero asignaciones en caliente.** Preparar el orden al configurar o reconfigurar el vehículo, detectar dependencias circulares y agrupar los sistemas acoplados. Reutilizar estructuras y buffers preasignados para no asignar diccionarios ni arreglos en el bucle de subpasos.
- **División exacta del tick e intervalos separados.** Dividir el tiempo del tick entre los pasos internos de forma que la suma de sus duraciones coincida exactamente con el `dt` recibido de Godot (un paso interno adicional no equivale a otro paso de Jolt). Separar explícitamente en todo el contrato `dt_mechanical`, `dt_tire`, `dt_powertrain` y `dt_thermal`.
- **Reloj racional entero sin deriva.** Evitar acumuladores flotantes con tolerancias fijas y evitar nanosegundos redondeados (`1e9 / 120` no es entero y acumula error de una evaluación en 10 s). Usar un acumulador entero racional tipo Bresenham sobre una base común divisible exacta por todas las frecuencias del simulador (`CLOCK_BASE = 1440`, divisible por 60, 90, 120, 180, 240, 360 y 480 Hz) para preservar la fase sin saltos al cambiar de perfil en fase 5. Cada ejecución recibe el intervalo real acumulado desde la última evaluación (`elapsed_s`) y lo reinicia a cero. Rechazar configuraciones incompatibles con el integrador en vez de redondearlas silenciosamente.
- **Conservación de impulsos y energía.** Acumular impulsos como suma de fuerza por `dt_mechanical`, ponderar promedios por duración y contabilizar cada aporte de energía una sola vez.
- **Centralización de reinicios y pausas.** Centralizar en el orquestador relojes, fuerzas retenidas, estado térmico en caché y acumuladores para reiniciarlos de forma atómica en `reset_dynamics()` (incluyendo `_engine_thermal_peak_rpm`, omitido actualmente, junto con la limpieza ya cubierta por `invalidate_contact_schedule()`). Una pausa no genera deuda de tiempo simulado.
- **Coordinación con contactos geométricos.** Mantener independientes la frecuencia de consultas geométricas (`ShapeCast3D`, `tandem_cam`, `contact_scheduler`, `fixed_60_contacts`) y la de integración mecánica, pero gobernar ambas bajo el reloj local del vehículo y un detector común de eventos físicos para eliminar la dependencia de `Engine.get_physics_frames()`.
- **Diagnóstico desactivable.** Registrar el motivo de cada invalidación de caché, el porcentaje real de ejecuciones nativas y el motivo de cada salida de la ruta de Rust, con coste nulo cuando la instrumentación esté desactivada.

## Fases y criterios de avance

### 0. Medir la referencia y completar la auditoría

- [x] Guardar versión, vehículo, configuración, terreno, controles por tick y modo de ejecución.
- [x] Registrar llamadas, tiempo integrado, reutilización de fuerzas, porcentaje de ruta nativa y motivos de retorno a GDScript por subsistema. Medir coste por vehículo y tick en mediana, p95 y p99, con y sin instrumentación.
- [x] Reproducir el caso 120/60 Hz en una prueba aislada y verificar el inventario de desfases de un paso.
- [x] Repetir cada escenario al menos tres veces, documentar dispersión y fallos preexistentes, y fijar tolerancias por métrica antes de comparar variantes.

**Salida** — Completada en [FASE0_REFERENCIA_ORQUESTADOR_120HZ.md](FASE0_REFERENCIA_ORQUESTADOR_120HZ.md) con [substep_120_60_repro_probe.gd](../../tests/rally/substep_120_60_repro_probe.gd) y [substep_phase0_baseline_probe.gd](../../tests/rally/substep_phase0_baseline_probe.gd).

### 1. Extraer la planificación fija a 120 Hz sin cambiar la conducción

- [x] Generar el plan del orquestador (con estructuras preasignadas y cero asignaciones por subpaso) en paralelo al flujo actual y comparar decisiones sin ejecutar dos veces la física.
- [x] Sustituir las decisiones temporales dispersas por el plan fijo de 120 Hz detrás de una opción de desarrollo, conservando ecuaciones, calibraciones y secuencia de operaciones.
- [x] Comparar por tick cargas, fuerzas, velocidades de rueda, RPM, movimiento del chasis y eventos.

**Salida** — Completada en [vehicle_substep_orchestrator.gd](../../scripts/physics/vehicle_substep_orchestrator.gd) detrás de `substep_planner_mode` (`--substep-planner=legacy|shadow|orchestrator`) y verificada con [substep_phase1_parity_contract.gd](../../tests/rally/substep_phase1_parity_contract.gd): `0` discrepancias en modo sombra, paridad bit a bit (`peak_diff = 0.0`) y mismo conteo de llamadas y ruta nativa (`100 %` Rust) a 120/120/120 Hz.

### 2A. Reloj racional, reinicios, pausas y reconfiguración

- [x] Implementar el reloj racional entero (`CLOCK_BASE = 1440`) con acumulación exacta de `elapsed_s` real entre ticks.
- [x] Probar 120/120, 120/60, 120/90 y 240/120 Hz en pruebas aisladas, incluyendo cambio dinámico de `mechanical_hz`, pausa, reinicio (`reset_dynamics()`), actualización anticipada por evento y reconfiguración en caliente (`apply_setup_values()`, `reload_tire_catalog_runtime()`).
- [x] En diez segundos sin eventos, verificar exactamente 1200, 600, 900 y 1200 evaluaciones respectivamente y comprobar que `tiempo_integrado + tiempo_pendiente == 10 s` sin deriva.
- [x] Dejar la verificación de reloj y el caso 120/60 Hz como prueba de regresión permanente en `game/tests/rally/`.

**Salida** — Completada en [vehicle_substep_orchestrator.gd](../../scripts/physics/vehicle_substep_orchestrator.gd) y [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd), verificada por el contrato permanente [substep_clock_and_120_60_contract.gd](../../tests/rally/substep_clock_and_120_60_contract.gd) (`PASS`) y conservando paridad `0.0` a 120/120/120 Hz en [substep_phase1_parity_contract.gd](../../tests/rally/substep_phase1_parity_contract.gd).

### 2B. Caché tangencial entre ticks, invalidaciones y actualización conjunta

- [x] Eliminar la restricción `count > 1 and tire_stride > 1` y centralizar en el orquestador la decisión de evaluar o reutilizar la caché tangencial entre ticks.
- [x] Implementar la evaluación conjunta de las cuatro ruedas ante invalidación de cualquiera de ellas, junto con las invalidaciones estructurales (pérdida/recuperación de contacto, cambio de superficie, pinchazo, charco/nieve/barro, cambio de perfil y recarga de parámetros) y contadores por motivo.
- [x] Persistir en la caché los campos necesarios para telemetría y modelo térmico (`thermal_speeds`, `thermal_slip_speeds`, `thermal_surfaces`, `thermal_vx`, `thermal_fy`, `thermal_cambers`) para que la rama de reutilización nunca propague ceros ni valores por defecto.

**Salida** — Completada en [vehicle_substep_orchestrator.gd](../../scripts/physics/vehicle_substep_orchestrator.gd) y [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd): verificada por [substep_phase2b_cache_contract.gd](../../tests/rally/substep_phase2b_cache_contract.gd) (`PASS`), por [substep_120_60_repro_probe.gd](../../tests/rally/substep_120_60_repro_probe.gd) con `--substep-planner=orchestrator --expect-fixed` (`600` evals, `600` cachés, `10,0 s` exactos) y conservando paridad `0.0` a 120/120/120 Hz.

### 2C. Auditoría de `spin_damping`, impulsos, trabajo y estado térmico

- [x] Auditar la derivación del estabilizador de rigidez implícita `1 / (1 + h_pt * c_spin / I)` en sus tres rutas activas (`_solve_wheel_rotation` con `carcass_windup_enabled`, `powertrain_model.gd` y `powertrain_solver.rs`), separando la rigidez torsional `k_patch_x * R^2` del intervalo temporal y resolviendo la discrepancia actual entre `h` (GDScript) y `dt_tire` (Rust) antes de cambiar ninguna ecuación.
- [x] Validar con pruebas de convergencia (bloqueo de frenos, aceleración, diferencial, baja velocidad y freno motor) que variar `h` o `h_pt` no altera artificialmente la estabilidad ni el deslizamiento.
- [x] Comprobar que impulsos, trabajo de freno, fricción, expulsión y promedios térmicos coinciden con una entrada constante de resultado conocido sin doble contabilización.

**Salida** — Completada en [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd) y verificada por [substep_phase2c_energy_and_spin_contract.gd](../../tests/rally/substep_phase2c_energy_and_spin_contract.gd) (`PASS`), conservando paridad `0.0` en [substep_phase1_parity_contract.gd](../../tests/rally/substep_phase1_parity_contract.gd) y [wheel_dynamics_contract.gd](../../tests/rally/wheel_dynamics_contract.gd) (`--substep-planner=orchestrator`).

### 3. Extender la ruta nativa (Rust multifrecuencia y caché)

- [x] Separar explícitamente `dt_mechanical`, `dt_tire`, `dt_powertrain` y `dt_thermal` en [wheel_dynamics.rs](../../../rust/rally_native/src/wheel_dynamics.rs) para que `J_tang_hub` y el trabajo térmico usen el intervalo correcto cuando `dt_tire != dt_mechanical`.
- [x] Corregir `_prepare_wheel_chassis(h)` para recalcular el coeficiente de elastocinemática cuando cambie `h` (igual que `_last_comp_dt` en [suspension_model.gd](../../scripts/physics/suspension_model.gd)).
- [x] Añadir soporte en Rust para combinar o aplicar pasos en caché escalados por carga (necesario para medir el perfil A en igualdad de backend) y auditar `suspension_rig.rs` a `1/240 s` incluyendo el reescalado de *warm-start* (`prev_hh`).
- [x] Comparar dos pasos internos de `1/240 s` en Rust y en GDScript con los mismos contactos y controles. Distinguir entre volver a resolver un apoyo conocido y consultar terreno nuevo; probar una rueda que aterriza entre dos consultas.

**Salida** — Completada en [wheel_dynamics.rs](../../../rust/rally_native/src/wheel_dynamics.rs), [tire_solver.rs](../../../rust/rally_native/src/tire_solver.rs), [tire_model.gd](../../scripts/physics/tire_model.gd) y [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd); verificada con [substep_phase3_rust_parity_contract.gd](../../tests/rally/substep_phase3_rust_parity_contract.gd) (`PASS`, `100 %` Rust nativo y `max_rel = 0.0000000` en perfiles A, B, C y `120/60`).

### 4. Evaluar frecuencias independientes a igualdad de backend

| Perfil experimental | Godot | Suspensión | Neumáticos | Tren motriz | Ruta exigida para comparar |
|---|---:|---:|---:|---:|---|
| Referencia | 120 Hz | 120 Hz | 120 Hz | 120 Hz | Rust |
| A | 120 Hz | 240 Hz | 120 Hz | 120 Hz | Rust con caché |
| B | 120 Hz | 240 Hz | 240 Hz | 120 Hz | Rust |
| C | 120 Hz | 240 Hz | 240 Hz | 240 Hz | Rust |

- [x] Comparar perfiles consecutivos a igualdad de backend registrando siempre el porcentaje real de ejecuciones nativas y los motivos de retorno a GDScript. Reservar 480 Hz solo para investigar un error que persista a 240 Hz. Medir por separado las consultas geométricas adicionales.
- [x] Evaluar específicamente el efecto del `wheel_spins` retenido en el perfil B frente al perfil C durante frenadas límite y bloqueos.
- [x] Calibrar sobre trazas de Ticlio los umbrales continuos de invalidación de caché (variación relativa de `Fz`, cambio de normal del terreno, presión e inicio de bloqueo) midiendo tanto su impacto físico como su tasa de disparo.

**Salida** — Completada en [substep_phase4_profile_benchmark.gd](../../tests/rally/substep_phase4_profile_benchmark.gd) y [substep_phase4_cache_calibration.gd](../../tests/rally/substep_phase4_cache_calibration.gd) (`100 %` Rust en los 4 perfiles y en Ticlio SS03). Decisión: conservar `120/120/120 Hz` como predeterminado (`811 µs` p50), usar Perfil C (`240/240/240 Hz`, `956 µs` p50) como perfil elevado frente a B (`+17 µs` y sin `wheel_spins` retenido) y mantener los umbrales continuos de caché como opción configurable (`0.0` por defecto). Detalles en [FASE3_A_6_RESULTADOS_ORQUESTADOR.md](FASE3_A_6_RESULTADOS_ORQUESTADOR.md).

### 5. Integrar contactos y experimentar con resolución adaptativa

- [x] Unificar el planificador de contactos (`ShapeCast3D`, `tandem_cam`, `contact_scheduler`, `fixed_60_contacts`) bajo el reloj local del vehículo y un detector común de eventos físicos, manteniendo independientes la frecuencia geométrica y la de integración mecánica.
- [x] Gobernar la resolución adaptativa mediante una máquina de estados explícita al inicio del tick: `NORMAL (120 Hz) → VUELO → PREATERRIZAJE (240 Hz) → IMPACTO (240 Hz) → ESTABILIZACIÓN (240 Hz) → NORMAL (120 Hz)`.
- [x] Evaluar una consulta predictiva económica de mayor alcance durante `VUELO` (sin asumir que el recorrido del `ShapeCast3D` baste a velocidades altas de caída) en lugar de activar 240 Hz durante todo el vuelo. Si el impacto se detecta al recuperar apoyo, registrar qué parte del impacto ya ocurrió.
- [x] Definir histéresis de salida física (duración mínima en 240 Hz, velocidad relativa de suspensión acotada, variación de `Fz` estabilizada, sin impactos pendientes ni cambios recientes de contacto) sin exigir las cuatro ruedas apoyadas simultáneamente.
- [x] Comparar con 120 y 240 Hz fijos. Repetir los mismos controles con distintas tasas de renderizado y verificar la misma secuencia de decisiones físicas.

**Salida** — Completada en [vehicle_substep_orchestrator.gd](../../scripts/physics/vehicle_substep_orchestrator.gd), [adaptive_wheel_contacts.gd](../../scripts/physics/adaptive_wheel_contacts.gd) y [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd) con adaptación activa por defecto; verificada con [substep_phase5_adaptive_contract.gd](../../tests/rally/substep_phase5_adaptive_contract.gd) (`PASS`, `100 %` Rust, `820 µs` p50 frente a `1008 µs` a 240 Hz fijo, aterrizajes idénticos a 240 Hz, `0` falsos disparos en curva sostenida y `pos_diff = 0.0` ante paridad de frames y cambios de `max_fps`).

### 6. Investigar el acoplamiento rueda–neumático

- [x] Ensayar de forma aislada una corrección iterativa acotada del deslizamiento y par de reacción con estados provisionales y commit único de calor, desgaste, daño y combustible (`wheel_tire_iterative_coupling_enabled`, desactivada por defecto).

**Salida** — Evaluada en [substep_phase6_coupling_probe.gd](../../tests/rally/substep_phase6_coupling_probe.gd) (`PASS`, commit único confirmado con ratios de trabajo de freno `1.003` y combustible `0.996`). Descartada para producción (`wheel_tire_iterative_coupling_enabled = false`): el coste (`1490 µs` p50, +96,8 %) supera al de `240/240/240 Hz` completo en Rust (`943 µs`) y amplifica el chatter de giro frente a 240 Hz nativo. Ver [FASE3_A_6_RESULTADOS_ORQUESTADOR.md](FASE3_A_6_RESULTADOS_ORQUESTADOR.md).

## Matriz de validación

| Escenario | Qué comparar |
|---|---|
| Reloj racional y contrato 120/60 Hz | Número exacto de evaluaciones en 10 s, conservación de tiempo, reutilización de caché y ausencia de avance doble |
| Pausa, reinicio y reconfiguración en caliente | `reset_dynamics()`, pausa/reanudación, `apply_setup_values()` y `reload_tire_catalog_runtime()` sin deuda de tiempo ni cachés obsoletas |
| Fulvia en reposo y caída vertical | Rebote, penetración, recorrido, impulso vertical y tiempo de estabilización |
| Aterrizaje de morro y apoyo asimétrico | Primer contacto por rueda, cabeceo, guiñada y pico de carga |
| Frenada recta y bloqueo | Distancia, instante de bloqueo, velocidad angular, convergencia de `spin_damping` y energía de frenado |
| Aceleración con adherencia desigual | Reparto de par, patinaje y respuesta del LSD |
| Curva sostenida y derrape | Aceleración lateral, guiñada, respuesta de dirección, elastocinemática y recuperación |
| Transición asfalto–grava, charco y pinchazo | Tiempo hasta invalidar caché anterior, cambio de agarre y coherencia térmica |
| Tramo irregular de Ticlio | Pérdidas de contacto, cambios de normal, tasa de invalidación, impulsos anómalos, coste p99 y percepción al volante |

Usar como punto de partida el [contrato de dinámica de ruedas](../../tests/rally/wheel_dynamics_contract.gd), las sondas de [aterrizaje](../../tests/rally/fulvia_landing_probe.gd) y [caída de morro](../../tests/rally/fulvia_nose_landing_probe.gd), y los contratos de [suspensión](../../tests/rally/suspension_correction_contract.gd) y [tren motriz](../../tests/rally/powertrain_correction_contract.gd).

Comando de referencia desde la raíz del repositorio con Godot disponible en el PATH y la extensión nativa compilada.

```powershell
godot --headless --fixed-fps 120 --path game --script res://tests/rally/wheel_dynamics_contract.gd
```

Las pruebas sin interfaz cubren regresiones numéricas. Medir también con renderizado activo y comprobar en pista la respuesta al volante, los aterrizajes y las transiciones de agarre.

## Entrega y reversión

La primera entrega cubre las **fases 0 a 2C**, manteniendo el perfil actual de `120/120/120 Hz` como predeterminado, la ruta anterior conservada durante la comparación y el caso `120/60 Hz` corregido y cubierto por prueba permanente. Las fases `3` a `6` se integran de forma incremental detrás de bandera una vez validada la primera entrega. Seleccionar el modo al iniciar la sesión para evitar mezclar estados. Ante una regresión, restaurar la ruta de referencia, guardar la primera divergencia y repetir el escenario con los mismos controles. Evitar compensar diferencias del integrador retocando los vehículos.
