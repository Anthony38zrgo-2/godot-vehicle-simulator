# Plan de optimización de vegetación y rocas del CDI

Estado propuesto · Godot 4.7 · Vulkan Mobile · SS01–SS04 y sus recorridos de regreso

## 1. Objetivo y condiciones de aceptación

Mantener la población, distribución y apariencia del escenario mientras se reducen los picos de tiempo de cuadro al cruzar sectores y el coste sostenido de dibujar vegetación y rocas. Medir por separado ambos problemas. La meta inicial en la RTX 3050 es 60 FPS a la resolución habitual de juego, que se registrará antes de la primera captura.

| Indicador | Objetivo inicial de validación |
|---|---|
| Tiempo de cuadro en conducción | P95 ≤ 16,67 ms y P99 ≤ 20 ms, con VSync desactivado para la medición |
| Tirones de streaming | Cero cuadros de más de 33,33 ms atribuibles a carga, activación o retirada de objetos en tres pasadas calientes |
| Trabajo de streaming en el hilo principal | P99 ≤ 1 ms por cuadro, incluyendo las retiradas |
| Carga de GPU | P95 ≤ 14 ms como objetivo de margen para 60 FPS |
| Memoria | El número de recursos retenidos se estabiliza después de recorrer las mismas zonas dos veces. Registrar RAM y VRAM máximas |
| Integridad | Mismos identificadores, posiciones, tamaños, variantes y obstáculos físicos para la misma semilla, clima y estado de colisión |

Estos valores son metas de trabajo. La primera medición debe determinar qué parte del tiempo corresponde al escenario, al resto del render y a la simulación. Si el resto del cuadro ya consume el presupuesto, documentar el límite medido y mantener las mejoras verificadas.

### Referencia que se debe congelar antes de editar

- SS01 de referencia tiene 3.316 matas, con 995 billboards originales y 2.321 mallas del addon. Son 2.653 matas de la pasada principal y 663 de relleno. Hay 182 arbustos y cactus, y 250 rocas, 150 de ellas grandes.
- Conservar la mezcla global 30/70, las alturas restauradas y el orden de las dos pasadas. El relleno reserva 1,5 m alrededor de las posiciones originales. Conservar la reducción por nieve en SS04 y las exclusiones de carretera, casas, estacionamientos y demás objetos.
- El radio de vegetación se mide en XZ desde el vehículo. Densidad completa hasta 60 m, transición determinista entre 60 y 70 m y corte a 70 m, también para contornos. Las rocas mantienen su alcance visual y sus colisiones actuales.
- Mantener la simulación del vehículo y Jolt a 120 Hz. Las pruebas usan el mismo vehículo, cámara, clima, resolución y ajustes gráficos en cada comparación.
- Las cifras de SS01 sirven para esa escena y esa configuración. Capturar una referencia propia para cada tramo y sentido. Comparar cada backend con su propia ejecución de referencia.

## 2. Dónde intervenir

| Archivo relativo a la raíz | Responsabilidad actual y punto de intervención |
|---|---|
| `game/scripts/rally/rally_russia_stage_session.gd` | `_build_stage_grass()` configura las densidades, la mezcla, los objetos reservados y el orden de construcción. Hoy corre antes de `place_vehicle_on_stage()`, lo que dispara un alta/baja en el primer cuadro; coordinar aquí la posición inicial, el calentamiento y el fin de cada generación de tramo |
| `game/scripts/rally/rally_stage_grass.gd` | `_scatter()`, `_cache_ichu_buffer()` y `_mix_addon_grass()` preparan los datos. `_process()` crea y libera celdas. `_create_batch_from_buffer()` genera MultiMesh y calcula límites |
| `rust/rally_native/src/stage_grass.rs` | Planificador nativo. Mantener la misma secuencia aleatoria, filtros y formato de transformaciones de 12 floats. Cambiarlo solo si se mide una ventaja |
| `game/scripts/rally/rally_visual_sector_stream.gd` | `_tick()` prioriza recursos y `_attach_sector()` instancia, crea un `RallyStageVisualMaterialAdjuster` nuevo por sector, ajusta terreno y ejecuta todas sus fábricas. Reutilizar el adjuster y medir por separado cada operación |
| `game/scripts/rally/cdi_stage_props.gd` | `_spawn_placement()`, `_add_prop()` y `_add_rock_collision()` crean 20 modelos de roca compartiendo solo 2 materiales (`roca_suelta` y `roca_suelta_02`). Combinar geometría por `(sector, material)` manteniendo los cuerpos físicos ligados a `SectorObjects` |
| `game/shaders/lib/props/psx_object_base.gdshaderinc` | Tinte espacial (`: source_color`), lluvia, proyección PSX y recorte. Limitar las nuevas ramas (`INSTANCE_CUSTOM`) con `#define`/uniform a la vegetación que aporte esos datos y evitar trabajo en vértices fuera de rango |
| `game/shaders/lib/props/vegetation_range.gdshaderinc` | Regla compartida de visibilidad. Mantener el mismo origen, semilla espacial y umbrales |
| `game/shaders/props/psx_ichu_cutout.gdshader`, `stylized_ichu.gdshader` y `foliage_card_outline.gdshader` | Materiales de tarjetas, mallas (ruido por fragmento) y contornos (25 muestras por fragmento en `next_pass`). Validar las tres rutas en GPU |

El terreno ya usa 150 m al inicio, carga a 450 m, libera a 690 m y anticipa 3 s de velocidad con dos solicitudes simultáneas. En ejecución gráfica consulta la carga en segundo plano y limita la incorporación a un sector por cuadro. El coste de todas las fábricas de ese sector todavía puede coincidir en el mismo cuadro. El modo headless utiliza otra ruta de carga.

El ichu ya conserva las transformaciones de todo el tramo en RAM, divididas en celdas de 24 m. Revisa la vecindad cada 4 m de desplazamiento, prepara a 82 m y retira a 90 m. Actualmente vuelve a construir nodos, MultiMesh y límites al reingresar. Los arbustos, cactus, rocas, casas (`cdi_stage_houses.gd`) y vehículos/edificios/monumentos aparcados (`ticlio_parked_vehicles.gd`) pertenecen a `SectorObjects` junto con sus cuerpos físicos, mientras que carretera, guardarraíles y señales mantienen colisión residente.

## 3. Fase 0 — Línea base reproducible

1. Registrar revisión de Git, cambios locales relevantes, versión de Godot, DLL nativa, backend de colocación, GPU, controlador, resolución interna, VSync, límite de FPS, semilla y clima. La revisión de Git por sí sola puede omitir cambios locales.
2. Crear una prueba de recorrido en `game/tests/rally/cdi_render_stream_benchmark.gd`. Usar la sesión real y mover el vehículo de prueba por las estaciones de la ruta a velocidad controlada. Como `_vehicle.linear_velocity` queda en cero si `vehicle.freeze = true`, añadir una velocidad de predicción inyectable opcional en `RallyVisualSectorStream` (y en `StageGrass` en la fase 2) y comprobar que coincide con el movimiento. Complementar con conducción normal para incluir el coste físico.
3. Registrar marca temporal, cuadro, estación, velocidad, CPU de streaming por operación, tiempo GPU disponible (habilitando previamente `RenderingServer.viewport_set_measure_render_time(viewport_rid, true)` para leer `viewport_get_measured_render_time_gpu`), draw calls, triángulos, instancias activas, celdas preparadas, objetos creados o liberados, bytes subidos, longitud de cola y edad de la tarea más antigua. Marcar cada alta o baja de sector y cada cambio de LOD.
4. Usar un búfer de muestras en memoria. Volcar los resultados al terminar, fuera del recorrido medido. Evitar imprimir por cuadro. Medir el coste del propio registro con una pasada de control.
5. Ejecutar una pasada desde proceso nuevo y tres repeticiones calientes de al menos 90 s por escenario. Separar carga inicial, salida, conducción, teletransporte y cambio de tramo. Conservar los picos de la primera aparición de cada material en el informe de arranque.
6. Calcular P50, P95, P99, máximo y cantidad de cuadros por encima de 16,67, 25 y 33,33 ms. Comparar también los cuadros que coinciden con cruces de sector y los cinco siguientes. Correlacionar con el perfilador de GPU para detectar esperas o subidas diferidas.

| Escenario | Qué debe revelar |
|---|---|
| SS01, salida y zona de alta densidad | Coste de dibujar las dos clases de ichu, rocas y contornos |
| SS01, recta rápida a 180 km/h en el banco | Margen de anticipación y tareas que llegan tarde |
| Curva cerrada, frenada y marcha atrás | Recargas repetidas y predicción equivocada |
| SS04, suelo seco, transición y nieve | Color, exclusiones, cambios de material y carga gráfica |
| Cámara exterior fija con el auto alejándose | Radio centrado en el auto y desaparición conjunta del contorno |
| Inicio → meta → inicio, reinicio y regreso | Recursos obsoletos, duplicados, colisiones y estabilidad de memoria |

Para aislar costes, ejecutar variantes temporales de diagnóstico con el dibujo de cada familia oculto por separado (incluyendo el pase `next_pass` de contornos de arbustos), conservando la simulación. Comparar también una cámara congelada con y sin activación de sectores. Si los picos coinciden con altas de nodos, priorizar fases 1–3. Si la GPU domina incluso con la cámara quieta, adelantar la fase 4. Conservar una sola variable experimental por comparación.

## 4. Fase 1 — Preparar y reutilizar lotes de ichu

**Resultado esperado:** las celdas reutilizadas vuelven a mostrarse sin reconstruir sus transformaciones ni recalcular los límites.

- [ ] Al terminar la mezcla, guardar por celda y variante la malla, el material compartido, el número de instancias, el buffer definitivo y el AABB local. Calcular el límite de los billboards para cualquier rotación y el de las mallas considerando el desplazamiento de la base aplicado en el shader.
- [ ] Mantener identificadores estables por tramo, celda y variante. Evitar referencias a nodos del tramo anterior. Conservar los buffers originales como fuente de verdad para reentrada y validación.
- [ ] Probar primero la preparación de todos los recursos MultiMesh del ichu durante la pantalla de carga. Para SS01, las matrices solas ocupan 3.316 × 12 × 4 = 159.168 bytes. Medir por separado el coste de recursos, nodos, materiales y memoria del controlador.
- [ ] Crear un conjunto reutilizable de `MultiMeshInstance3D` para las celdas visibles y precargadas. Enlazar el recurso preparado, el material y el límite mientras el nodo está oculto. Mostrarlo una vez completo. Al retirar el lote, ocultar el nodo y devolverlo al conjunto.
- [ ] Dimensionar el conjunto recorriendo la ruta durante la preparación y midiendo la máxima coexistencia de lotes con histéresis. Registrar cada ampliación durante carrera. Si la residencia de todos los MultiMesh excede la memoria disponible, usar una caché acotada con prioridad para celdas cercanas y reutilizar capacidad por tamaño.
- [ ] Evitar modificar un MultiMesh que otra celda todavía esté dibujando. Si se reutilizan buffers con capacidad sobrante, fijar el número visible al conteo válido y limpiar materiales, límites y referencias al devolver el nodo.
- [ ] Sincronizar la activación inicial de `StageGrass` en `rally_russia_stage_session.gd` después de `place_vehicle_on_stage()` (o pasando `start_position`) y antes de ocultar la pantalla de carga, evitando que el primer cuadro descargue celdas de la posición previa y recargue la salida.
- [ ] Calentar los materiales y variantes de pipeline con una vista de carga que realmente los dibuje. Verificar en el perfilador que el primer cuadro de carrera no dispara compilaciones de esas variantes.

**Prueba de salida.** Repetir tres veces el mismo circuito de celdas. En la segunda y tercera pasada, contar creaciones, liberaciones, reconstrucciones y subidas. Exigir cero reconstrucciones de AABB y cero altas o bajas de nodos de ichu en la ruta caliente. Comparar los buffers por clave, independientemente del identificador del nodo reutilizado.

## 5. Fase 2 — Anticipación por ruta y prioridades

1. Mantener el disco de precarga de 82 m y la liberación a 90 m como protección alrededor del vehículo. Añadir un corredor de preparación siguiendo la ruta en el sentido real de marcha. No depender de `course.route_progress_m` (es monótono creciente, no retrocede en marcha atrás ni en recuperación y no avanza con reloj parado o teletransporte); proyectar directamente sobre `course.points` (sentido activo del tramo, incluidos los regresos SS05–SS08) con búsqueda local más respaldo global en saltos, y validar el signo con la velocidad (o la velocidad inyectada del banco) proyectada sobre la tangente.
2. Estimar la distancia adelantada como `70 m + velocidad_m_s × margen_s`. Probar inicialmente 1,4 s y un máximo de 140 m. A 180 km/h se recorren 50 m/s, de modo que hay 70 m adicionales antes del límite visible. Ajustar el margen al P99 de preparación medido.
3. Muestrear el corredor a intervalos de hasta 12 m. Usar la distancia entre el vehículo y el rectángulo de cada celda para la zona inmediata. En curvas, unir los tramos muestreados y evitar precargar grandes áreas fuera de la vía.
4. Ordenar tareas por tiempo estimado hasta entrar en el radio visible. Primero las celdas ya necesarias, luego las inmediatas, después el corredor futuro y finalmente las retiradas. Conservar las celdas adelantadas mientras sigan en el corredor aunque estén más allá de 90 m.
5. Cancelar solicitudes obsoletas por clave y generación. En una recuperación o salto de posición, recomponer la zona inmediata antes de mostrar la nueva cámara. Al cambiar de tramo, invalidar resultados pendientes, soltar referencias y limpiar los conjuntos de reutilización.

**Prueba de salida.** En la prueba de alta velocidad contar celdas visibles sin preparar y calcular el margen de llegada mínimo. Exigir cero huecos en conducción continua. Comprobar también marcha atrás, horquillas, detenciones y cámara desacoplada.

## 6. Fase 3 — Repartir el coste de los sectores entre cuadros

Usar una cola de trabajo coordinada por el gestor de sectores. Medir con reloj monotónico de microsegundos al inicio y al final de cada tarea. Descontar el coste efectivo del presupuesto común.

| Trabajo en el hilo principal | Presupuesto inicial por cuadro |
|---|---:|
| Activar y retirar lotes de vegetación | 0,20 ms |
| Activar geometría de rocas | 0,15 ms |
| Incorporar terreno y contenido visual | 0,40 ms |
| Preparar y activar colisiones de objetos | 0,25 ms |
| Total | 1,00 ms |

- [ ] Dividir `_attach_sector()` en pasos observables. Separar la obtención de la escena cargada, su instanciación, los ajustes de materiales y la ejecución incremental de fábricas de `SectorObjects`. Reutilizar una instancia persistente de `RallyStageVisualMaterialAdjuster` en `RallyVisualSectorStream` (limpiada al cambiar de tramo) para conservar sus cachés de materiales y texturas entre sectores.
- [ ] Utilizar los estados pendiente, cargado, preparando, listo, activo y retirando. Guardar un cursor de fábricas por sector. Deduplicar por generación, ruta de recurso y tarea. Incluir las fábricas registradas mientras se prepara el sector y asegurar que un sector en estado `retirando` salga de `_active` y no colisione con una reentrada rápida del mismo `path`.
- [ ] Conservar en el hilo principal las operaciones sobre el árbol activo, la activación de cuerpos y los recursos compartidos que se modifican. Reservar el trabajo en segundo plano para datos independientes, como clasificar buffers y calcular límites.
- [ ] Si una operación indivisible excede el presupuesto, medirla y dejar de iniciar más trabajo ese cuadro. Para escenas costosas, evaluar dividir el recurso de origen o prepararlo antes de la salida. Una cola por sí sola no limita el tiempo de una llamada indivisible.
- [ ] Dar prioridad a las colisiones próximas. Garantizar que cada obstáculo de `SectorObjects` (arbustos, rocas, casas y vehículos/edificios/monumentos de SS03–SS04) esté preparado antes de que el vehículo pueda alcanzarlo, incluso a máxima velocidad. En una recuperación o teletransporte, resolver o priorizar de inmediato las colisiones del sector destino antes de liberar el vehículo (o desacoplar fábricas físicas de las visuales). El radio gráfico de 70 m no gobierna la vida de los cuerpos físicos.
- [ ] Repartir también las liberaciones. Medir el tiempo real al final de cuadro, ya que `queue_free()` difiere la destrucción. Mantener la ruta headless determinista para las pruebas funcionales.

**Prueba de salida.** Comparar P99 y los diez peores cuadros con la fase 0. Confirmar que no crece la cola durante una pasada completa, que ningún sector se adjunta dos veces y que la carretera y obstáculos siguen siendo sólidos al cruzar límites.

## 7. Fase 4 — Reducir el coste del shader de vegetación

1. Medir por separado pasto del addon, billboards y contornos con la cámara fija. Identificar coste por vértice, fragmento y solapamiento de tarjetas. Atacar tres focos ya presentes en el código actual:
   - En `psx_object_base.gdshaderinc`, salida temprana en `vertex()` cuando `v_vegetation_visible < 0.5` (`POSITION = vec4(2.0, 2.0, 2.0, 1.0); return;`) para evitar evaluar los 7 `simplex_noise2`, el billboard y la proyección PSX en matas fuera de 70 m.
   - En `stylized_ichu.gdshader` (`psx_object_base.gdshaderinc`), evaluar mover `simplex_noise2(v_vegetation_world_xz / 20.0)` de `fragment()` a `vertex()` (o precalcularlo), dado que varía a escala de 20 m.
   - En `foliage_card_outline.gdshader`, medir y reducir el coste del bucle de 25 muestras de textura por fragmento (1 central + 8×3 `textureGrad`) en el `next_pass` de arbustos sobre tarjetas ampliadas 1,6×.
2. Prototipar el cálculo del tinte de cada mata una sola vez con la posición mundial de su raíz y la semilla del tramo. Reproducir la deformación, mezclas, variación de luminosidad y la conversión sRGB → lineal exacta que Godot aplica a los uniforms `: source_color` (`world_tint_golden`, `world_tint_olive`, `world_tint_scorched`, incluyendo componentes > 1 como `1,06`) en `psx_object_base.gdshaderinc`. Comparar el resultado contra el shader actual en puntos fijos antes de adoptarlo.
3. Evaluar `INSTANCE_CUSTOM.rgb` para guardar el multiplicador de tinte lineal y `INSTANCE_CUSTOM.a` para guardar `palette_row` en el pasto del addon. Conservar valores superiores a 1, verificar precisión en Mobile y proteger la lectura de `INSTANCE_CUSTOM` con un `#define` o uniform exclusivo del ichu para no alterar arbustos, rocas ni otros objetos que comparten `psx_object_base.gdshaderinc`. Al llevar `palette_row` por instancia, colapsar los 4 materiales/lotes del addon por celda en 2 (uno por `grass.glb` y otro por `grass2.glb`), reduciendo a la mitad sus draw calls. Configurar `use_custom_data = true` antes de reservar instancias y empaquetar 12 floats de transformación + 4 de datos por instancia en la etapa final de render.
4. Mantener intactos los buffers de colocación de 12 floats usados por Rust, reservas, selección de variantes y AABB. Centralizar la conversión del formato de render y añadir una prueba que detecte lecturas con paso equivocado.
5. Mantener dinámicos la lluvia, la iluminación, el corte por distancia y el ruido que depende del punto de la hoja. Conservar la paleta del ichu y la proyección PSX. Si el cálculo CPU altera el color o encarece demasiado la carga, evaluar una textura de tintes calculada una vez en GPU.
6. Medir si conviene enviar la posición del auto una sola vez mediante un parámetro global para los materiales del CDI. Verificar el comportamiento de vistas múltiples, reinicios y sesiones simultáneas antes de compartir estado.

**Prueba de salida.** Capturar el mismo encuadre en seco, lluvia y nieve. Comparar primero albedo lineal con iluminación controlada, después imagen final. Registrar diferencia de color y tiempo GPU. Activar la optimización solo si mantiene el aspecto y mejora el coste medido.

## 8. Fase 5 — Agrupar rocas y conservar colisiones

- [ ] Conservar la colocación de las 200 rocas base y la pasada que añade un 50 % de rocas grandes. Tomar los datos de `_placements` después de completar ambas pasadas.
- [ ] Como existen 20 modelos distintos de roca repartidos en ~250 instancias entre 34–64 sectores (~0,5–1 roca por par sector/malla), `MultiMesh` por `(sector, malla)` apenas reduce draw calls. Dado que todas las rocas comparten solo 2 materiales (`roca_suelta.png` y `roca_suelta_02.png`), combinar su geometría estática por `(sector, material)` en un `ArrayMesh` (máximo 2 draw calls por sector, con `cast_shadow = OFF`). Separar en subgrupos espaciales si el AABB conjunto impide descartar geometría fuera de cámara.
- [ ] Reproducir la transformación visual exacta de `_add_prop()` en el espacio local de `SectorObjects`, incluyendo pivote, escala, orientación, desplazamiento vertical (`-0,025 m`) y hundimiento de talud. Guardar por instancia el índice estable, estación, posición lateral y categoría en metadatos del lote o registro de `StageProps` para herramientas y telemetría.
- [ ] Separar la creación del cuerpo de `_add_rock_collision()` de la existencia de un nodo visual individual, manteniendo los `StaticBody3D` (o su nodo contenedor) como hijos de `SectorObjects` para garantizar su liberación automática al descargar el sector. Mantener la geometría convexa, escala aplicada una sola vez, capas, máscara y metadato de obstáculo. Verificar consumidores que consulten el padre del cuerpo o cuenten nodos.
- [ ] Comparar draw calls, memoria, tiempo de incorporación (incluido el coste de construir el `ArrayMesh`) y número de cuerpos. Conservar la ruta individual si una configuración o sector aislado no aporta una reducción medible.

**Prueba de salida.** Comparar una muestra de rocas pequeñas, grandes y de talud con sus cuerpos superpuestos. Verificar contactos y conteos antes y después de recargar el sector. Comprobar que cada roca tenga una sola representación visual y un solo cuerpo.

## 9. Fase 6 — LOD opcional según el perfil de GPU

Aplicar esta fase si las mediciones muestran coste sostenido de geometría o sombreado después de las fases anteriores. Conservar la especie y posición lógica de cada mata.

| Distancia propuesta | Mallas del addon | Billboards originales |
|---|---|---|
| 0–20 m | Malla completa | Tarjeta original |
| 20–40 m | Variante simplificada con silueta y altura equivalentes | Tarjeta original |
| 40–60 m | Representación lejana precalculada si mejora el tiempo GPU | Tarjeta original |
| 60–70 m | Transición de densidad existente | Misma transición |
| Más de 70 m | Fuera de la imagen, con precarga por delante | Igual |

Probar primero una malla simplificada para cada una de las dos variantes. Evaluar los cambios por grupos pequeños con histéresis de 2–4 m. Conservar el mismo identificador de instancia al cambiar de nivel y evitar duplicar la mata en la transición. Comparar el coste de la tarjeta lejana, incluido el descarte de píxeles transparentes, con el de la malla. Mantener el método más rápido que supere la revisión visual.

Para las rocas, elegir el nivel por tamaño proyectado y conservar los cuerpos originales. Validar especialmente las rocas próximas a curvas y las siluetas contra el cielo. No aplicar el corte de vegetación a las rocas.

## 10. Pruebas, entrega y reversión

Ejecutar desde la raíz del repositorio. Los primeros comandos corresponden a pruebas existentes. El banco de rendimiento se incorporará en la fase 0.

```powershell
godot --headless --path game --script res://tests/rally/cdi_visual_sector_contract.gd
godot --headless --path game --script res://tests/rally/cdi_return_contract.gd
godot --headless --path game --script res://tests/rally/ss04_delivery_d_acceptance_contract.gd
godot --path game --rendering-method mobile --script res://tests/rally/cdi_visual_sector_contract.gd
git diff --check
```

Actualizar `cdi_visual_sector_contract.gd` junto con la fase 1 y revisarlo en la fase 4. Hoy comprueba la desaparición de nodos y compara el primer buffer recargado asumiendo stride de 12 floats en `_ichu_cells` y en `first_batch.multimesh.buffer`. Con reutilización debe comprobar que la clave anterior deja de estar activa, que su lote deja de dibujarse y que la misma clave recupera los mismos datos; con `INSTANCE_CUSTOM` en fase 4 debe validar los buffers fuente de 12 floats y el empaquetado de 16 floats en render. Verificar los conteos sobre la población completa y distinguir recursos residentes de instancias visibles.

### Secuencia de entrega

1. Guardar línea base, captura de referencia y método de reproducción.
2. Entregar por separado reutilización, predicción y cola de sectores. Repetir el recorrido de control después de cada cambio.
3. Entregar el tinte precalculado y las rocas agrupadas en cambios independientes. Evaluar LOD con los resultados acumulados.
4. Por fase, anotar variante, escenario, tiempos CPU/GPU, P95, P99, máximo, cuadros lentos, draw calls, memoria, conteos, huecos y errores. Comparar contra la línea base y contra la fase inmediatamente anterior.
5. Mantener cada experimento reversible durante la comparación. Si una fase introduce objetos ausentes, cambios de colisión, diferencias de color inaceptables o empeora el P99 de forma repetible, desactivarla y repetir la misma captura. Retirar banderas temporales al consolidar la solución.
6. Cerrar con una pasada real en ambos sentidos, cámara de capó y externa, curvas rápidas, frenada, recuperación y cambio de especial. Registrar por separado aprobación visual, pruebas funcionales y rendimiento. Una ejecución headless solo valida lógica.
