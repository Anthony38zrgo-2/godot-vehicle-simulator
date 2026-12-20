# Plan de filtrado de colisionadores para neumáticos CDI

**Estado** — Propuesta para validar en Godot y Jolt. Sin cambios en la simulación.

**Objetivo** — Reducir el tiempo de los barridos cilíndricos y sus picos conservando los resultados físicos, los impactos y el comportamiento del escenario. La primera entrega debe determinar si existen cuerpos prescindibles con un coste medible. Si no los hay, cerrar esta vía y estudiar la malla del terreno.

## 1. Evidencia y alcance

En SS01 con el Mustang, dos pasadas de 2040 pasos cada una dieron 0,468–0,469 ms de media en force_shapecast_update y 1,091–1,095 ms en p99 por paso, sumando las cuatro ruedas y sus reintentos. En cada pasada hubo 1960 pasos con cuatro barridos, 76 con cinco y 4 con seis. La variación persiste a cuatro barridos. Esto justifica medir el coste por zona, pero todavía no atribuye ese coste a objetos laterales.

Inventario de la sesión SS01 en la revisión e61234aa, semilla 4242, modo single_stage, sin gráficos, 60 fotogramas de proceso después de session_ready. Se contaron nodos CollisionObject3D descendientes de la sesión. Un cuerpo puede tener varias formas. La cantidad de nodos no indica cuántos evalúa Jolt en un barrido.

| Rol observado | Cuerpos | Valor de capa | Decisión inicial |
|---|---:|---:|---|
| terrain | 3 | 1 | Conservar carretera, terreno, cunetas y cualquier apoyo fuera de pista |
| obstacle | 29 | 1 | Separar por constructor y forma. Conservar hasta demostrar irrelevancia |
| road_sign | 37 | 1 | Conservar el golpe de rueda que puede derribar la señal |
| barrier | 7 | 1 | Conservar flanco, raspado, daño y recuperación de suelo |
| waiting_car | 3 | 1 | Conservar contacto con vehículos de la cola y comprobar su ciclo de vida |
| Vehículo del jugador | 1 | 2 | Mantener su exclusión actual |
| oob_trigger | 1 | 32768 | Área ya excluida del barrido. Mantener rescate y salida de pista |

De los 79 cuerpos de capa 1 **ninguno queda aprobado para exclusión por su rol**. Repetir el inventario al cargar y descargar sectores, en sentido inverso y con rivales. El recuento inicial no cubre el tramo completo.

## 2. Qué información debe sobrevivir al filtro

| Punto del código | Comportamiento que hay que preservar |
|---|---|
| [Vehículo](../../scripts/rally/rally_escort_vehicle.gd), configuración y _collect_wheel_cast_impacts | El chasis usa capa 2 y máscara 1. El daño consume tanto last_barrier_hits como los resultados que permanecen en el ShapeCast3D. |
| [Simulación](../../scripts/physics/vehicle_simulation.gd), create_wheel_contact_casts y _query_shapecast_contact | Cuatro cilindros, consultas explícitas, hasta 16 resultados por cilindro, cuerpos habilitados y áreas excluidas. Actualmente cada barrido vuelve a copiar la máscara del chasis. |
| select_shapecast_support y shapecast_coherent_result | Las señales en pie o caídas se omiten como apoyo. Los demás cuerpos se evalúan según la normal. Se puede aislar un cuerpo o repetir el barrido para encontrar suelo detrás de una barrera. |
| _sweep_shapecast_with_elevation y comprobación de solapamiento inicial | Mantener coherentes el barrido, la consulta intersect_shape, las excepciones temporales y la recuperación elevada. Conservar la fracción segura asociada al cuerpo correcto. |
| _query_tandem_contact y sondas de diagnóstico | Mantener el modo alternativo y sus exclusiones. Si todavía no hay prueba de paridad, usar la ruta original completa en ese modo. |
| [Señales](../../scripts/rally/ticlio_road_signs.gd), _release | Al caer cambia el rol, se elimina sign_impact y se modifica la máscara. Comprobar también el impacto posterior del chasis con la señal caída. |
| [Sesión](../../scripts/rally/rally_russia_stage_session.gd) y [constructor de pista](../../scripts/rally/rally_track_collision_builder.gd) | La capa de pista se comparte con constructores de objetos, consultas de ubicación y rescate. Evitar cambiar ese parámetro global. |

**Regla de decisión.** Excluir un cuerpo completo solo si ninguna de sus formas puede cambiar el apoyo, la fracción segura, la selección entre contactos, el solapamiento inicial, los impactos laterales, la interacción con señales ni otros efectos derivados. Si una forma del mismo cuerpo sigue siendo necesaria, conservar el cuerpo completo. Cualquier división de formas requiere un experimento separado.

## 3. Fase A — Medir antes de cambiar las capas

- [ ] Añadir una opción de diagnóstico desactivada por defecto. Registrar por sesión el coche, tramo, sentido, semilla, clima, configuración de física, resolución y versión del motor.
- [ ] Registrar cada cuerpo al crearlo o activar su sector. Guardar identificador estable de origen, sector, rol, tipo de cuerpo, capa, máscara, superficie, tipo y número de formas activas. Usar el RID solo dentro de la misma ejecución. Retirar entradas al descargar el sector.
- [ ] Distinguir las dos rutas de creación de arbustos en [rally_stage_grass.gd](../../scripts/rally/rally_stage_grass.gd), los objetos de [cdi_stage_props.gd](../../scripts/rally/cdi_stage_props.gd), casas, guardarraíles, señales, vehículos estacionados, cola y rivales. La vegetación sin cuerpo físico ya queda fuera de esta optimización.
- [ ] Por rueda y paso, guardar tiempo de cada force_shapecast_update, número de resultados devueltos, rol y forma de cada impacto, apoyo elegido, fracción segura, reintentos por barrera, aislamiento, solapamiento y elevación. Contar los casos que llegan al límite de 16 resultados.
- [ ] Registrar los usos posteriores del impacto, incluidos daño, evento de señal y selección de superficie. Separar los tiempos de la consulta y del procesamiento en GDScript.
- [ ] Guardar muestras en un búfer preasignado y exportar tras la pasada. No imprimir por rueda ni escribir archivos dentro de la integración. Medir la sobrecarga con una pasada de control.
- [ ] Agrupar por tramos de 20 m, velocidad, número de ruedas apoyadas y número de barridos. Repetir en SS01 entre XZ aproximadas (6,54, 235,74) y (9,01, 256,09), y en los 20 m siguientes. Usar coordenadas físicas para sincronizar pasadas.

**Límite de la medición.** get_collision_count informa impactos devueltos. No permite contar los candidatos internos de Jolt ni los triángulos descartados. Para atribuir coste a una familia hay que cambiar solo su participación en la consulta y repetir las mismas poses.

**Salida** — Tabla por familia con cuerpos activos, impactos, apoyos, eventos laterales, reintentos y coste A/B. Cero impactos observados solo permite investigar la familia.

## 4. Fase B — Seleccionar candidatos y comprobar causalidad

1. Buscar primero cuerpos auxiliares de colocación o depuración que permanezcan activos durante la carrera y duplicados físicos accidentales. Verificar su existencia en ejecución. No asumir que los hay.
2. Para cada candidato, documentar constructor, formas, estados posibles, consumidores y motivo geométrico o funcional por el que nunca debe afectar a la rueda. Comprobar salida de carretera, vuelco, suspensión comprimida y extendida, rescate, objetos móviles y carga tardía.
3. Generar una repetición aislada con transformaciones de chasis, dirección, orientación de cilindros y estado del sector capturados. Comparar por pares la consulta completa y la consulta sin una sola familia. Usar excepciones por RID únicamente como herramienta de diagnóstico, restaurándolas también durante reintentos. No alimentar el vehículo con el resultado experimental.
4. Separar las pasadas para medir rendimiento. La doble consulta sirve para comparar resultados y puede calentar las cachés. Una exclusión por RID tampoco predice el ahorro de una máscara de capas.
5. Si cambian la identidad del apoyo, una fracción segura, una barrera retenida o un evento, rechazar esa familia. Si la única diferencia son resultados sin uso, comprobar igualmente saturación, orden y selección de contactos.
6. Si no hay candidatos seguros o las diferencias de tiempo quedan dentro del ruido, detener la implementación. Priorizar medir la geometría de los cuerpos terrain en las zonas caras.

**Casos especialmente sensibles**

- Una señal en pie puede recibir el primer golpe de una rueda antes de tocar el chasis. Mantenerla visible al barrido. Una señal caída también puede cambiar la selección o producir un reintento.
- Un obstáculo puede proporcionar apoyo sobre su cara superior y daño en un lateral. No eliminar la categoría obstacle ni aplicar un filtro global por inclinación.
- Un coche en espera puede estar cerca del jugador en la salida o tras un rescate. La distancia inicial no demuestra irrelevancia.
- Un cuerpo lejano puede tener coste despreciable. Evitar actualizar listas de exclusión por distancia para cada rueda y paso sin evidencia de mejora.

## 5. Fase C — Prototipo reversible con máscara propia de ruedas

Aplicar esta fase únicamente tras aprobar al menos una familia. La opción propuesta conserva la capa de mundo en todos los cuerpos y añade un bit de consulta a los cuerpos relevantes. Evita migrar las máscaras de chasis, cámara, marcas de neumáticos, colocación y rescate.

| Elemento | Configuración propuesta |
|---|---|
| Mundo físico relevante para la rueda | Capa original OR BIT_RUEDA |
| Cuerpo certificado como prescindible | Capa original intacta |
| Chasis y consultas generales | Capas y máscaras originales |
| Barrido y solapamiento de rueda en sesión validada | Solo BIT_RUEDA para el caso CDI actual de máscara 1 |
| Sesión sin cobertura completa, modo alternativo no validado o máscara personalizada | Ruta original con body.collision_mask |

- [ ] Auditar bits utilizados en escenas, scripts, extensión y consultas con máscaras amplias. Reservar un bit libre solo después de la auditoría. Mantener intactos los valores 1, 2 y 32768. Una máscara de rueda que combine 1 con BIT_RUEDA volvería a incluir todos los cuerpos del mundo.
- [ ] Centralizar la clasificación en un módulo pequeño de rally. Asignar el bit al cuerpo final, antes de activarlo, sin modificar el parámetro compartido que reciben los generadores. Clasificar por origen explícito y estado. Tratar cuerpos desconocidos como relevantes.
- [ ] Cubrir construcción inicial, altas de sectores, objetos creados durante carrera, cambios de rol, sustituciones y reinicios. Si un cuerpo de mundo entra sin clasificar, desactivar el filtro antes de la próxima consulta. Si no se puede garantizar esa cobertura en un modo, dejarlo desactivado allí.
- [ ] Evitar que el nuevo bit se propague a máscaras derivadas de collision_layer. Auditar especialmente la liberación de señales y las comparaciones de igualdad exacta con 1. Comprobar que no cambian colisiones entre cuerpos ajenos a las ruedas.
- [ ] Resolver la máscara efectiva una vez por paso en la simulación. Usarla en el barrido principal, aislamiento, recuperación elevada, comprobación de origen y sondas equivalentes. Conservar la exclusión del vehículo y las excepciones temporales por barrera. No añadir otro barrido permanente.
- [ ] Ofrecer modos original, auditoría y filtrado. En original no añadir bits. Si la sesión pierde cobertura, restaurar la máscara original en los cuatro cilindros y la consulta de solapamiento, registrar una sola incidencia y continuar sin filtro. Al reiniciar, reconstruir el registro desde cero.

**Alternativa si el bit adicional altera otros consumidores** — Descartar el prototipo y comparar en laboratorio una lista pequeña de excepciones estables por cuerpo. Integrarla en la restauración de excepciones, solapamientos y descarga de sectores. Rechazarla si añade más coste que el que evita.

## 6. Fase D — Pruebas de paridad

| Escenario | Comprobación indispensable |
|---|---|
| Recta, curva peraltada, cresta y cambio de superficie | Mismo apoyo, punto, normal, fracción segura, superficie y carga por rueda |
| Cuneta, roca, terreno exterior y rueda sobre un borde | Misma selección entre cuerpos, contacto de flanco y recuperación de suelo |
| Guardarraíl con asfalto debajo y contacto simultáneo | Mismo daño, lateralidad, raspado, velocidad de cierre y contacto conservado |
| Señal golpeada solo por rueda, por chasis y ya caída | Mismo evento, instante, impulso y transición de estado, sin duplicados |
| Salto, caída de 1,8 m, vuelco, rescate con solapamiento | Mismos apoyos, subpasos, topes, recorridos y recuperación |
| Arbustos físicos, casas, coches de salida y rivales | Probar contacto desde los dos lados y con una rueda antes que el chasis |
| Alta y baja de sectores, marcha atrás y reinicio | Ningún cuerpo invisible por falta de registro ni excepción obsoleta |
| Cuerpo nuevo de capa 1 sin metadatos y cuerpo con formas mixtas | Mantener interacción o activar automáticamente la ruta original |
| Fuera de pista, cámara, huellas y colocación de objetos | Sin cambios en disparadores, rescate y consultas ajenas al vehículo |

- [ ] Ejecutar primero en la versión original y después en la candidata las pruebas existentes de [geometría](../../tests/rally/contact_geometry_probe.gd), [raspado](../../tests/rally/barrier_scrape_contract.gd), [contacto estático](../../tests/rally/tire_static_contact_contract.gd), [caída y rescate](../../tests/rally/suspension_drop_rescue_probe.gd) y [daño de neumáticos](../../tests/rally/tire_damage_contract.gd). Registrar cualquier fallo previo.
- [ ] Añadir una prueba específica de filtro que recorra ambos modos y fuerce un cuerpo desconocido durante la simulación. Verificar que se activó la máscara experimental en las pruebas positivas. Una prueba que siempre usa la ruta original no valida el filtro.
- [ ] En poses idénticas exigir coincidencia de eventos, rol, superficie, forma y cuerpo lógico. Comparar vectores, cargas, recorrido, velocidad de suspensión, deslizamientos, fuerzas y temperatura contra la variación medida entre repeticiones originales. Investigar la primera divergencia antes de comparar el final de la trayectoria.

## 7. Fase E — Decisión de rendimiento y despliegue

**Protocolo propuesto** — Calentar una vez, alternar A/B y B/A con al menos cinco pares por escenario. A usa la versión original y B el filtro sin auditoría detallada. Repetir primero en SS01 con el Mustang, semilla 4242, 120 Hz, Vulkan Mobile a 1600 × 900 sin VSync. Incluir una prueba sin gráficos, otra a 60 FPS y conducción con dirección a velocidad alta. Ampliar a SS02–SS04, ida y regreso, un coche ligero y otro de mayor recorrido antes de habilitar por defecto.

**Métricas** — Mediana, p95, p99 y máximo por paso de los barridos, preparación de contactos y simulación completa. Por fotograma registrar tiempo total, pasos físicos, picos consecutivos y casos con tres o más pasos. Separar la carga inicial de la conducción y los cruces de sector. Comparar contra la dispersión de A/A.

**Umbrales de decisión propuestos, pendientes de validar**

- [ ] Cero pérdidas de apoyo, impactos, eventos de daño o cambios de comportamiento fuera del margen de repetibilidad original.
- [ ] Reducir al menos un 10 % el p99 de los barridos en las zonas objetivo, superando la variación A/A y con mejora en al menos cuatro de cinco pares. Con la referencia histórica de 1,09 ms equivaldría a unos 0,98 ms si se reproduce esa base.
- [ ] Confirmar una reducción medible del p99 del paso completo del vehículo. No aceptar regresiones reproducibles en p95, p99 de fotograma ni carga de sectores.
- [ ] Si mejora el barrido pero no se reduce el coste total, mantener la opción apagada. Si mejora la física sin cambiar los picos de fotograma, comunicar el ahorro de CPU sin atribuirle una mejora de fluidez.
- [ ] Habilitar solo en las sesiones validadas, conservar la opción de reversión y guardar resultados por revisión. No reducir Hz, resolución de contacto, número de resultados ni subpasos de impacto para cumplir la meta.

## Entregables en orden

1. Inventario completo y clasificación por constructor con trazas de las zonas caras.
2. Comparación por familia en poses idénticas y decisión documentada de continuar o cerrar esta vía.
3. Solo si procede, prototipo de máscara independiente con retorno automático a la original.
4. Pruebas de paridad, informe de rendimiento por tramo y decisión de activación.
