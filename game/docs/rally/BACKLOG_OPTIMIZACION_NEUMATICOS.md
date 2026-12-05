# Backlog final de optimización de neumáticos

Eliminar los picos de CPU al perder y recuperar apoyo en saltos, crestas y baches, conservando el modelo de carcasa y huella, la relajación, la memoria de superficie y el acoplamiento térmico. Cada tarea queda pendiente y puede evaluarse por separado.

El chat adjunto reporta que el experimento A mejoró el tirón al evitar la inversión radial durante la descarga. Eso señala una ruta concreta que merece medirse. Una deflexión de cero publicada por el rig es válida, y al reconstruirla desde una carga que también incluye amortiguación se puede introducir un escalón en el radio efectivo justo al perder apoyo. El vuelo pleno y la descarga con carga parcial son casos distintos. El árbol local ya incorpora cambios de publicación radial, retención acotada e inversión rápida en `tire_model.gd`, `tire_radial_model.gd` y `vehicle_simulation.gd`. Su aceptación sigue pendiente.

Este backlog complementa el [plan de fidelidad y coste](PLAN_FIDELIDAD_Y_COSTE_NEUMATICOS.md). Si un pico coincide con barridos de contacto, audio, presentación o render, seguir la atribución de ese plan. Usar las frecuencias efectivas del vehículo ensayado. El proyecto fija la física a 120 Hz y el rig calcula cuántos subpasos internos ejecutar por tick. Los 480 Hz del chat sirven como referencia histórica.

## 0. Cerrar el fix radial y fijar la comparación

- [ ] Revisar el diff local y confirmar que el rig publica antes del consumo, incluido el cero. Revisar el vencimiento de la retención con tiempo simulado y la limpieza al despegar, reiniciar o reconfigurar. Mantener la bisección de referencia para la calibración estática y revisar que los llamadores sin publicación siguen teniendo inversión.
- [ ] Repetir una cresta o bache con carga parcial y un salto con aterrizaje, con el mismo coche, reglaje, clima, entradas y perfil de compilación. Registrar backend efectivo, inversiones, retenciones y readquisiciones junto con tiempos de neumático y contacto, ticks físicos por fotograma y subpasos por tick. Volcar la traza fuera del evento para evitar introducir tirones con el registro.
- [ ] Comparar p95, p99 y máximo en las ventanas del evento. En carga parcial, comprobar que una publicación fresca no provoca inversión y revisar la continuidad de deflexión, radio, fuerzas y residuo energético. Si el pico persiste, usar la traza para elegir entre solver, consultas físicas y presentación. Esta comparación deja una base para juzgar las tareas siguientes sin aceptar cifras de mejora del chat como resultados medidos.

## 1. Avance compacto de la rueda en vuelo

- [ ] Revisar en [TireModel](../../scripts/physics/tire_model.gd) qué condiciones bloquean `is_wheel_unloaded_settled()` y qué lectores observan el estado en vuelo. Hoy el reposo depende también de que converjan fricción, rigidez y rodadura, así que la rueda puede seguir pasando por la evaluación general durante un salto entero.
- [ ] Separar el estado mecánico descargado de la convergencia de filtros. Mantener el paso de salida de contacto con descarte de energía de huella una sola vez e invalidación de la envolvente. La vía compacta debe conservar las memorias que sobreviven al despegue. Dejar la evaluación general para estados cuyo avance siga acoplado a la carga o la huella.
- [ ] Implementar en el [solver Rust](../../../rust/rally_native/src/tire_solver.rs) el avance de filtros independientes con `x(t) = objetivo + (x_inicial − objetivo) · exp(−t/τ)`. Acumular el tiempo simulado que habría recibido el neumático. Con objetivo y τ constantes, la ecuación compone los subpasos de forma algebraicamente equivalente, con posibles diferencias de redondeo. Usar el τ de descarga del perfil para la rampa de contacto y aplicar el de aterrizaje al volver a cargar. Resolver el objetivo de superficie con las mismas reglas por rueda que usa la evaluación normal, incluida la grava de la rama de vuelo. Con τ nulo, seguir la asignación inmediata del filtro correspondiente.
- [ ] Cerrar el intervalo antes de cambiar objetivo o τ y materializar el estado antes de una lectura que lo necesite o del primer paso cargado. Limpiar el avance pendiente en resets y cambios de compuesto según la semántica de cada operación. Validar en la traza de aterrizaje el blend, los tres coeficientes filtrados y la memoria pospico, junto con el primer apoyo. El ahorro esperado viene de evitar evaluaciones completas repetidas mientras solo evolucionan filtros independientes.

## 2. Precalcular superficies y reducir el despacho Rust

- [ ] Resolver en `configure()` la tabla por rueda con fricción, rigidez, rodadura, relación de agarre longitudinal y asistencia lateral. Mantener la precedencia exacta entre perfiles del eje y globales, los valores por defecto y el caso virtual `SnowDeep` tal como los resuelve el código. Reconstruir lo afectado cuando un compuesto o catálogo cambie. Las llamadas `.get()` con defaults anidados hacen trabajo incluso cuando existe la clave principal.
- [ ] Asociar un id y los bits de material a cada superficie. Combinar esos bits con la capa de invierno y la recuperación de baja confianza cuando cambien, conservando la identidad del contacto para telemetría incluso si sus parámetros salen de un perfil por defecto. Reconstruir los nombres al materializar el estado. Emitir avisos de superficies desconocidas de forma acotada. Pasar el id desde el contacto solo si el mapa de nombres queda como coste relevante.
- [ ] Resolver capacidades y despacho de la extensión al preparar la instancia, e invalidar esa detección al cambiar de backend o recrearla. Reutilizar el resultado vacío de fallback si el enlace lo permite. Medir el despacho antes de dar por hecho que cachear un `Callable` reduce el coste. Comprobar con la traza de referencia que asfalto, grava, nieve y baja confianza mantienen los mismos parámetros y flags.

## 3. Quitar escrituras redundantes y leer directamente el búfer Rust

- [ ] En `_advance_unloaded()`, hacer el reset completo al entrar en descarga y avanzar después solo los campos que de verdad cambian. Quitar la asignación duplicada de ángulo efectivo si sigue presente. Invalidar el estado descargado al recuperar apoyo, reconfigurar o ejecutar `reset_patch()`. En GDScript todavía hay que conservar el decaimiento pospico y el descarte de energía una sola vez aunque Rust ya tenga su vía compacta.
- [ ] Nombrar los índices del resultado empaquetado y exponer accesos tipados para los lectores físicos que realmente los usan. Empezar por `_query_tandem_contact()` en [VehicleSimulation](../../scripts/physics/vehicle_simulation.gd), que sincroniza todo el diccionario para leer la longitud de huella. Conservar el valor base o el camino GDScript cuando falte una salida Rust válida. Mantener el búfer como solo lectura del lado GDScript.
- [ ] Auditar quién consume fuerzas, radio, carga, huella y energía antes de reducir sincronizaciones. Mantener frescas las lecturas físicas y dejar la materialización de diccionarios para los consumidores de presentación, inspección o compatibilidad a la cadencia que cada uno necesita. Esto elimina escritura y copias sin cambiar el instante físico que observa cada lector. Deja también preparada la migración a un búfer compartido.

## 4. Verificar si hace falta un techo de subpasos

- [ ] Correlacionar fotogramas lentos con ticks físicos por fotograma y con la rama que fija `target_count`. El rig actual calcula un número de subpasos por tick y usa `h = dt / count`. La receta del acumulador del chat solo sería aplicable si se encuentra un acumulador real en un llamador. En los perfiles de número fijo, más trabajo por fotograma puede venir de ejecutar más ticks del motor con el mismo número de subpasos por tick.
- [ ] Si hay recuperación excesiva de ticks del motor, evaluar el límite del motor con una traza que muestre cuántas veces se activa y cómo afecta al tiempo simulado. Si el problema es un conteo interno alto o variable, localizar primero el perfil o llamador que lo produce. Cerrar esta tarea como innecesaria si la traza descarta ambos casos. Descartar tiempo o subir `h` cambia la simulación y requiere una decisión respaldada por la comparación del primer apoyo.
- [ ] Dejar temperatura y desgaste a su cadencia efectiva durante la comparación. Si el consumo térmico aparece en el perfil, estudiarlo aparte y preservar los julios integrados por intervalo. Una muestra de potencia al final del intervalo puede perder el trabajo del impacto.

## 5. Agrupar las ruedas en una llamada a Rust si el cruce sigue pesando

El [plan del lote Rust](PLAN_LOTE_RUST_NEUMATICOS.md) detalla el prototipo, la integración por subpaso y la comparación con la vía individual.

**Estado actual.** Lote implementado como opción de diagnóstico. La comparación confirmó el ahorro en la llamada nativa, con resultados mixtos en el paso completo del vehículo. La vía individual sigue siendo la predeterminada.

- [ ] Tras la tarea 3, medir cuánto queda en empaquetado, despacho y salida por rueda. Antes de cambiar el rig, verificar si las cuatro entradas se pueden reunir con el mismo estado del subpaso y sin alterar dependencias con rueda, transmisión, reacciones de carcasa o aplicación de fuerzas. Si hay dependencias, agrupar solo las evaluaciones independientes o conservar el camino por rueda.
- [ ] Preparar entradas, flags, marcos y máscara de ruedas activas explícitos, junto con una salida contigua por rueda. Mantener la vía individual para compatibilidad y herramientas. El fallback debe detectar indisponibilidad antes de mutar el estado del lote, para evitar evaluar dos veces una rueda tras un fallo.
- [ ] Probar el contrato de memoria con el enlace real. Medir si devolver la salida empaquetada copia o asigna memoria y si mutar un `PackedFloat64Array` pasado como parámetro separa su almacenamiento. Si hace falta, estudiar un búfer con dueño nativo y una interfaz de lectura que no reintroduzca llamadas por cada escalar. Adoptar el lote solo si conserva el orden físico, las salidas por rueda y reduce el coste total medido.

## 6. Robustez de cachés y buffers

- [ ] En `_model_cache`, comprobar igualdad del contenido fuente al reutilizar una entrada por hash. Guardar fuentes con propiedad estable si pueden mutar. Acotar el tamaño con desalojo individual y conservar la caché compartida si aporta reutilización real entre vehículos. Esto corrige el riesgo de recuperar otro perfil por colisión durante la configuración.
- [ ] Separar `_fallback_radial_coeffs` por rueda si el cambio de arquitectura introduce solape, reentrada o referencias retenidas. La reutilización actual es válida mientras la preparación y el consumo sean secuenciales. Decidir la propiedad de los buffers de entrada y configuración Rust junto con el diseño del lote, para evitar migrarlos dos veces.

**Orden de trabajo.** Cerrar 0 y resolver con esa traza el diagnóstico de 4. Hacer 2 para fijar una resolución de superficies común y 3 para desacoplar lectores. Abordar 1 si aún pesa la rueda descargada. Decidir 5 sobre el coste residual del cruce con Rust. La tarea 6 puede ir aparte, salvo que la propiedad de un búfer se vuelva requisito del lote.

## Estado de la ejecución

- **0, validación parcial.** Corregida la publicación radial en el rig y los resets asociados. Sincronizar Rust ya no borra la deflexión recién publicada y una inversión no renueva su retención. El contrato cubre cero válido, vencimiento y despegue con Rust y GDScript. La diferencia máxima del inversor rápido frente a la referencia fue de 6.31 nm. La sonda de caída, bache y cresta del Fulvia a 120 Hz produjo los mismos resúmenes físicos en las dos corridas.
- **2 y 3, cambios aplicados.** La evaluación rápida usa filas de superficie precalculadas y capacidades Rust resueltas por instancia. La consulta tándem lee directamente la longitud de huella. GDScript conserva los filtros en vuelo y evita repetir el reset de los campos mecánicos.
- **1, 4 y 5, pendientes de atribución en pista.** En una serie aislada de 2.700 muestras por caso, el p99 por cuatro ruedas fue 54 µs en vuelo, 72 µs con carga parcial y publicación fresca, y 105 µs con carga parcial legacy. La publicación fresca produjo cero inversiones. Estos valores cubren evaluación y preparación de entradas, sin consultas de contacto ni presentación. No justifican por sí solos cambiar la integración en vuelo, limitar el tiempo simulado o reordenar el paso de las ruedas. Falta una traza con render y audio que atribuya picos del fotograma.
- **6, caché endurecida.** Se cotejan las fuentes al reutilizar una entrada por hash y se desaloja una a la vez. El búfer radial conserva su propiedad actual mientras el uso siga siendo secuencial.

Pasaron los contratos radial, de cierre del neumático y de clima dinámico. El contrato de handoff sigue marcando la expectativa de sensibilidad de pico neutra. La sonda de aterrizaje original llama a una API de garaje retirada y se sustituyó por la sonda de rescate para esta comparación.

## Perfil con render y audio

Fulvia en el campo de pruebas, Jolt a 120 Hz, un subpaso por tick, ventana de 1280 × 720, Vulkan Forward Mobile y audio WASAPI. Se midió de inicio a inicio de `process_frame` y se cruzó con los ticks completados en cada intervalo. Por tick, la sonda guarda el paso del vehículo, la preparación de los contactos, la evaluación del neumático y la rama descargada, además de barridos, solapamientos e inversiones. La traza se escribe al final de cada pasada. Los tiempos incluyen el entorno de la sonda y sirven para atribuir costes en este banco.

| Escenario, dos pasadas cada uno | p99 de fotograma, rango | Máx. neumático por tick | Máx. rama descargada por tick |
| --- | ---: | ---: | ---: |
| Caída en grava | 10,15–10,58 ms | 0,130 ms | 0 ms |
| Bache en grava | 10,59–10,98 ms | 0,138 ms | 0 ms |
| Cresta en grava | 10,15–10,27 ms | 0,160 ms | 0 ms |
| Caída tras retirar el apoyo de asfalto | 9,70–10,58 ms | 0,089 ms | 0,080 ms |

Las ocho pasadas registraron cero inversiones. En asfalto los filtros de superficie siguieron trabajando durante 33 ticks descargados por pasada. Se conservó su estado al retirar el apoyo 0,5 m, sin teletransportar el coche en el instante de la prueba. En grava, los ticks descargados observados pasaron por el reposo existente.

Hubo un fotograma de 268,78 ms en una pasada de cresta. En ese intervalo se registró un paso del vehículo de 1,24 ms, con 0,36 ms de preparación de contactos y 0,068 ms de neumático. El intervalo siguiente agrupó ocho ticks del motor y 7,31 ms de pasos del vehículo. El máximo de la otra pasada de cresta fue de 10,46 ms. La traza no identifica qué ocupó el resto del fotograma lento.

**Decisión.** La rama descargada y el cruce con Rust quedaron por debajo de 0,2 ms por tick en este banco. El único episodio de recuperación alcanzó el límite de ocho ticks que ya aplica el motor. Quedan aplazados el avance compacto, la llamada conjunta y otro techo de subpasos. El aumento aislado del tiempo de fotograma se debe investigar con la escena de rally que lo reproduzca.

Para repetir la prueba desde la raíz del proyecto, ejecutar Godot con ventana. Usar `--profile-road` con la maniobra `drop` y otro directorio de salida para el caso de asfalto.

```powershell
godot --path game --resolution 1280x720 --script res://tests/rally/suspension_drop_rescue_probe.gd -- --physics-hz=120 --profiles=fulvia --maneuvers=drop,bump,crest --sweep=none --repeats=2 --profile-tires --out-dir=user://tire_render_profile
```
