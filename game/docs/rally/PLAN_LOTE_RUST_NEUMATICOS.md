# Plan para evaluar las cuatro ruedas en una llamada a Rust

Reducir de hasta cuatro llamadas GDScript → Rust a una por subpaso de neumáticos, conservando el orden y la cadencia de la simulación. El lote incluye las ruedas que requieren una evaluación nueva, incluso si son menos de cuatro. Un subpaso que solo reutiliza resultados hace cero llamadas al solver. El cambio cubre la evaluación tangencial y el avance descargado que ya se ejecuta en ese punto. La preparación del rig, la transmisión y la aplicación de fuerzas conservan su secuencia actual.

Este plan desarrolla la tarea 5 del [backlog](BACKLOG_OPTIMIZACION_NEUMATICOS.md#5-agrupar-las-ruedas-en-una-llamada-a-rust-si-el-cruce-sigue-pesando). En el banco con render y audio, el neumático completo llegó a 0,160 ms por tick. Ese valor incluye el solver y el manejo de su salida. Todavía falta aislar cuánto se recuperaría agrupando las llamadas.

## 1. Medir el techo de mejora antes de tocar el rig

1. Extender la sonda existente con tres tiempos agregados por subpaso: preparar entradas, llamar a Rust y consumir la salida. Contar llamadas, evaluaciones efectivas y ruedas descargadas en reposo. Las ventanas de medida se toman fuera del registro a disco y con la misma instrumentación en ambas variantes.
2. Preparar un replay corto de entradas reales, con apoyo estable y cuatro evaluaciones, pérdidas de apoyo parciales, una rueda descargada con filtros en transición y pasos que reutilizan la evaluación anterior. Incluir una combinación de superficies y marcos distintos para detectar errores de indexación. Mantener la misma semilla de estado, traza y compilación nativa para todas las variantes.
3. Medir en dos niveles. El replay del solver compara llamadas individuales y lote con la misma entrada ya preparada. El replay del vehículo incluye el coste de la segunda pasada, los accesos al búfer y la aplicación de fuerzas. Comparar mediana y p95/p99 en varias repeticiones, junto con el tiempo total de física. El dato para decidir es el ahorro absoluto por tick al integrar el lote, frente a la variación entre corridas.

## 2. Crear el prototipo nativo y conservar la vía individual

En [`tire_solver.rs`](../../../rust/rally_native/src/tire_solver.rs), extraer el núcleo de `evaluate_wheel` para que reciba una entrada de 24 escalares y una fila mutable de 43 salidas. Tanto la función individual como el lote llaman a ese mismo núcleo. La función individual conserva su firma para GDScript y herramientas. En la salida por fila hay que conservar los ceros y valores por defecto de la rama descargada, ahora provistos por un array nuevo.

Firmas y tamaños propuestos para el primer prototipo:

```text
evaluate_all(
    inputs96: PackedFloat64Array,
    frames8: PackedVector3Array,
    flags4: PackedInt32Array,
    active_mask: int,
    frame_mask: int
) -> PackedFloat64Array
```

- Reservar siempre las posiciones por índice físico `0..3`. Para la rueda `i`, las bases son `i * 24`, `i * 2` y `i * 43`. El primer vector del par es `forward` y el segundo es `right`.
- Validar tamaños, bits de máscaras y pertenencia de `frame_mask` a `active_mask` antes de cambiar cualquier estado. Rechazar el lote completo con una salida vacía si el contrato falla. Con datos válidos, procesar índices ascendentes. Rotar el marco solo para las ruedas habilitadas en `frame_mask`, inmediatamente antes de evaluarlas. Una rueda sin marco, por ejemplo en vuelo, conserva la semántica de la llamada actual sin marco.
- Devolver una salida contigua de 172 valores en el prototipo. Las posiciones inactivas quedan sin publicar. Medir asignaciones y transferencias con la versión de godot-rust del proyecto. Tratar la escritura a un `PackedFloat64Array` recibido desde GDScript como una hipótesis que requiere una prueba de visibilidad y coste con el enlace real. Si el array de retorno pesa en la medición, evaluar un búfer nativo con acceso por bloque, incluyendo el precio de cualquier llamada adicional. Mantener el retorno contiguo si gana en coste total.

Antes de tocar el rig, comprobar la paridad nativa con dos instancias que reciban la misma secuencia de estados. Comparar las 43 salidas por rueda y el siguiente paso cargado tras descargar, saltar un paso, rotar el marco y reiniciar. Una máscara inválida debe dejar las cuatro ruedas con el mismo estado que una instancia que nunca recibió esa llamada.

## 3. Separar preparar, evaluar y aplicar dentro del subpaso

En [`vehicle_simulation.gd`](../../scripts/physics/vehicle_simulation.gd), el punto de partida es el bucle que hoy evalúa y aplica rueda por rueda después de `step_substep_normal()` y del paso de dirección. El resultado se consume enseguida para calcular fuerzas, trabajo y reacción de carcasa. El jacking, el avance del rig tangencial y la transmisión ya consumen el conjunto después del bucle de ruedas. Esa estructura habilita un prototipo en dos pasadas, previa verificación de que ninguna preparación lee estado modificado por una rueda anterior.

1. **Preparar.** Tras el paso normal y de dirección, reunir en buffers reutilizados las entradas de cada rueda. Resolver carga efectiva y tope de recuperación, validez radial y marco de contacto en el mismo punto físico. La deflexión se consume una vez por evaluación efectiva y acepta cero. Preparar flags y escalares de clima, compuesto y superficie con los mismos valores del camino rápido. Conservar las diferencias entre evaluación a `dt_tire`, reevaluación de una rueda cargada a `h` y reutilización del resultado. Registrar por rueda cuál es su rama: evaluación con apoyo, avance descargado, reposo en vuelo o reutilización.
2. **Evaluar.** Construir las máscaras con las ramas que realmente llaman al solver. Sincronizar configuración Rust una sola vez cuando esté sucia, antes del lote. Las ruedas descargadas que aún avanzan usan su entrada de descarga y las que ya están en reposo mantienen la omisión actual. Usar la vía individual si el método del lote falta o el backend está desactivado. La decisión sobre el backend se toma antes de consumir publicaciones radiales o modificar el estado nativo. Si el lote se rechaza después de preparar entradas, reutilizar las entradas ya resueltas al reintentar, sin consumir dos veces la secuencia radial.
3. **Aplicar.** En el orden actual de ruedas, leer las salidas frescas y procesar la reutilización con su escalado existente. Conservar el orden de las sumas de fuerzas y torques, las reacciones de carcasa, las memorias tangenciales y la acumulación térmica. Ejecutar después jacking, elastocinemática, impulsos y transmisión en su secuencia habitual. Auditar las lecturas de giro, `last_local_conditions`, estados térmicos y par de dirección antes de moverlas a la preparación. Si una entrada observa una mutación previa de otra rueda, mantener esa configuración en vía individual hasta resolver la dependencia con una comparación de trayectorias.

El lote entra bajo un selector de diagnóstico desactivado por defecto durante el A/B. Probar un solo vehículo primero con la misma configuración de física, catálogo y binario. El selector debe elegir la vía antes de empezar el subpaso.

## 4. Consumir la salida sin copiar cuatro filas

En [`tire_model.gd`](../../scripts/physics/tire_model.gd), centralizar la lectura de resultados con un búfer y un desplazamiento por rueda. En la vía individual el desplazamiento es cero. En el lote cada rueda activa puede retener la misma referencia de solo lectura al resultado con su desplazamiento propio. Una rueda inactiva conserva su referencia anterior. Así dejan de ser necesarias cuatro invocaciones de `slice()` y se mantiene una salida válida para consumidores fuera del subpaso.

Publicar metadatos, marcas de estado sucio, valores rápidos y reposo únicamente para filas activas y verificadas. Migrar primero la lectura de huella tándem y la sincronización de estado, después las extracciones de fuerzas, energía y temperatura del bucle. Invalidar resultados en reset y reconfiguración igual que en la vía individual. Verificar que las referencias retenidas por ruedas inactivas no convierten el retorno del lote en una copia adicional. Usar la medición de la fase 1 para detectar ese coste.

## 5. Condiciones de adopción

- **Equivalencia nativa.** Con el mismo núcleo, entradas y orden por rueda, las salidas del solver deben coincidir campo a campo. Una diferencia exige localizar primero la operación o el estado que cambió.
- **Equivalencia en vehículo.** Correr individual y lote con 120 Hz y la misma traza de caída, bache y cresta. Comparar primer tick de apoyo, Fz, Fx, Fy, Mz, deslizamiento, deflexión, energía de huella y trabajo acumulado. Añadir una pasada con distinta cadencia tangencial que fuerce máscaras parciales y reutilizaciones. Verificar el fallback sin método nativo y el reinicio entre pasadas.
- **Presupuesto y alcance del ahorro.** Exigir una reducción repetible del coste integrado en los subpasos con varias ruedas activas, sin empeorar la cola de tiempos con máscaras parciales. Confirmar que el beneficio sobrevive en una sesión con render y audio y publicar los valores absolutos. Si el ahorro queda dentro del ruido o la doble pasada absorbe la mejora de FFI, conservar la vía individual como predeterminada.

Orden de implementación: instrumentación y replay → núcleo nativo común y lote aislado → integración opcional en el rig → medición de coste total y decisión. El avance compacto de vuelo y el límite de subpasos quedan fuera de esta intervención.

## Resultado de la implementación

El lote nativo `evaluate_all` y la integración en el vehículo están disponibles bajo `use_rust_tire_batch`, apagado por defecto. La ruta individual y el lote usan el mismo núcleo Rust. La vía por lotes comparte la salida empaquetada con desplazamientos por rueda y conserva los resultados anteriores de las filas inactivas. La disponibilidad de la API se comprueba antes de preparar un lote.

El contrato comparó las 43 salidas por rueda en secuencias con cambios de marco, descarga y máscaras parciales. También comparó la materialización de estado en GDScript, la lectura de huella, el reset y la retención de resultados inactivos. El lote rechazado por máscara inválida conservó el estado observable en evaluaciones siguientes.

La microprueba con Rust optimizado y cuatro entradas ya preparadas dio **2,916 → 1,624 µs** de mediana por conjunto y **2,978 → 1,674 µs** en p95 de las medias por bloque. Se alternaron las variantes en 40 bloques medidos de 500 conjuntos por variante. El ahorro mediano de **1,292 µs (44 %)** corresponde al cruce y evaluación empaquetados en conjunto. Excluye la preparación y el consumo del vehículo.

La prueba integral alternó individual → lote → lote → individual en el Fulvia, a 120 Hz y con la misma compilación nativa optimizada. Las primeras tres maniobras usaron un subpaso efectivo, render Vulkan y audio WASAPI. Se midió el paso completo del vehículo. Cada fila compara individual → lote.

| Maniobra | Mediana por tick | p95 por tick | p99 por tick |
| --- | ---: | ---: | ---: |
| Caída | 861 → 852 µs | 1.130 → 1.132 µs | 1.184 → 1.170 µs |
| Bache | 889 → 891 µs | 1.238 → 1.178 µs | 1.295 → 1.251 µs |
| Cresta | 995 → 993 µs | 1.220 → 1.237 µs | 1.410 → 1.393 µs |
| Bache headless, dos subpasos y neumático a 120 Hz | 904 → 877 µs | 1.349 → 1.297 µs | 1.572 → 1.588 µs |

En bache y cresta coincidió el primer tick de apoyo por rueda. En caída, la primera repetición individual entró un tick antes que las otras tres, incluida la segunda individual. Todas registraron cero inversiones. La paridad estricta se comprobó con las mismas entradas al solver. En el vehículo, la sonda mide además variación entre repeticiones.

**Decisión.** Mantener la vía individual por defecto. El ahorro del cruce se confirmó en aislamiento, mientras que la ganancia integrada cambia con la maniobra y el percentil. El lote queda disponible para repetir la comparación en una etapa de rally o con frecuencias mayores.

```powershell
godot --headless --path game --script res://tests/rally/tire_rust_batch_contract.gd -- --benchmark
godot --path game --resolution 1280x720 --script res://tests/rally/suspension_drop_rescue_probe.gd -- --physics-hz=120 --profiles=fulvia --maneuvers=drop,bump,crest --sweep=none --repeats=4 --compare-tire-batch --out-dir=user://tire_batch_ab
```

Para reproducir las cifras absolutas del benchmark, usar la DLL compilada con `cargo build --release` en ambas variantes de la instalación de prueba. Añadir `--tire-batch-substeps=2` y elegir `bump` para cubrir reutilización con dos subpasos.
