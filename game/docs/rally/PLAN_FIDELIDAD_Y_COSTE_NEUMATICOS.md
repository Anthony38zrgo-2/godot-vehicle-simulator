# Plan de recuperación de fidelidad y reducción de picos en neumáticos

**Referencia física:** commit `fb96c3b3`, que ya incluye el solver Rust. **Referencia de coste:** árbol local con las optimizaciones revisadas el 4 de diciembre de 2026. El objetivo es recuperar el primer apoyo y el estado de cada rueda que habría calculado la referencia, manteniendo las entradas empaquetadas, la reutilización de consultas y la sincronización diferida donde sean equivalentes.

La primera intervención propuesta es corregir la clasificación del contacto y recuperar el margen de búsqueda para penetraciones reales. La segunda es sacar la presentación completa del camino de los eventos de audio a 120 Hz. La inversión radial y las partículas quedan sujetas a medición. El análisis de código identifica trabajo evitable, pero todavía falta atribuir el tiempo de un fotograma lento a una rama concreta.

## 1. Preparar una comparación reproducible

Comparar tres versiones en copias independientes: referencia física, optimización local actual y candidata. Usar los mismos reglajes, neumáticos, estado térmico, clima, malla de carretera, entradas, paso físico y backend. Compilar cada extensión nativa con sus fuentes y el mismo perfil. El Fulvia y el Mini tienen cambios locales de suspensión y reparto de masas que deben igualarse en las tres corridas. Conservar intacto el árbol de trabajo que contiene esos cambios.

Reutilizar las sondas de [geometría de contacto](../../tests/rally/contact_geometry_probe.gd) y [caída y recuperación](../../tests/rally/suspension_drop_rescue_probe.gd). Para los costes de presentación y render, reproducir además el aterrizaje en una sesión con imagen y audio. Registrar en un búfer acotado y volcarlo después del evento para evitar que la escritura por tick distorsione el pico.

| Qué registrar | Para qué sirve |
| --- | --- |
| Por rueda y tick: apoyo, posición, normal, superficie, fracción segura y proyectada, validez de la proyección, número de resultados, solapamiento confirmado y altura de recuperación | Distinguir el roce al final de la extensión de un origen enterrado y localizar el primer tick donde divergen las versiones. |
| Consultas reales: barrido base, repeticiones por barreras o aislamiento de RID, barridos elevados e `intersect_shape` | El contador de barridos existente no incluye toda la comprobación de solapamiento. Contar invocaciones y medir también su duración. |
| Fuerza normal, impulso normal integrado durante el impacto, deflexión, Fx, Fy, par autoalineante, deslizamiento y coeficientes filtrados | Detectar tanto un tick perdido como una recuperación que introduce un pico de fuerza artificial. |
| Tiempo de tick y de fotograma, ticks físicos por fotograma, construcciones de snapshot, inversiones radiales y emisiones de residuos | Separar coste físico, presentación y render. Registrar p50, p95, p99 y máximo sobre repeticiones, además del peor tick en la ventana de impacto. |

## 2. Recuperar el apoyo gastando consultas donde cambian el resultado

Trabajar en [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd), principalmente en `_shapecast_is_initial_overlap`, `shapecast_coherent_result` y `_query_shapecast_contact`.

| Resultado del barrido base | Decisión propuesta |
| --- | --- |
| Apoyo válido con fracción segura ordinaria | Devolverlo inmediatamente. |
| `safe >= 0.999`, proyección válida sobre el recorrido y claramente distal | Tratarlo como candidato a apoyo al final de la extensión. Impedir que la incoherencia por sí sola active elevaciones. Comprobar que el punto y la normal corresponden a una banda de rodadura admisible. Usar `proj_safe > 0.5` como umbral inicial de ensayo y distinguir las proyecciones fuera de recorrido. |
| `safe <= 0.001`, o `safe >= 0.999` con proyección válida próxima al origen (`<= 0.05`) | Conservar la recuperación de solapamiento. |
| Proyección inválida, intermedia o contradictoria y apoyo incierto | Resolver la ambigüedad en el origen con la consulta reutilizable. Mantener la selección de soporte y las exclusiones de obstáculos. Si un RID contiene también geometría transitable, verificar que excluirlo entero no oculta la carretera. |
| Sin apoyo | Comprobar el origen en la geometría actual. Origen libre permite terminar. Un solapamiento confirmado habilita recuperación aunque el tick anterior estuviera en el aire. |

**Recuperación profunda.** Guardar por separado «origen solapado» y «se encontró un punto de apoyo». Tras confirmar solapamiento, conservar esa evidencia durante los intentos siguientes. Si el primer elevado viene vacío, mantener disponible el segundo y, si continúa sin aparecer un apoyo fiable, el tercero de la referencia. Salir al primer apoyo válido. Utilizar `phys_comp` para orientar la primera altura, mantener fijo el extremo inferior de cada barrido y conservar las barreras para daño. Cuando solo haya una solución solapada, propagar la marca de baja confianza y el límite de Fz existente. Un intento vacío por sí solo nunca debe fabricar carga.

**Selección en malla compleja.** Empezar con los 16 resultados de la referencia y medir el coste del barrido normal. Si el límite de seis aporta una mejora medible, ensayar seis como primera consulta y repetir con 16 **antes de seleccionar o descartar** cuando se llene el cupo. Aplicar la regla también a barridos elevados o con excepciones, restaurar el límite y las excepciones al salir y contar la repetición. Comparar candidato elegido y coste total con 16 fijos en juntas, cunetas y cruces con barreras. Adoptar el camino adaptativo únicamente si conserva el apoyo y mejora el tiempo incluyendo esos reintentos.

**Inclinación.** Mantener la protección contra elevar un chasis invertido (`up · UP <= 0`). Entre 0 y 0.35, recuperar la posibilidad de búsqueda de la referencia cuando haya evidencia de solapamiento. Validar banda, normal de apoyo respecto al mundo, flanco y barreras antes de aplicar carga. Cubrir con una prueba a cada lado de ambos umbrales, incluida una caída lateral en la que el único contacto sea una pared.

## 3. Restaurar la memoria de superficie y la coherencia del compuesto

**Rueda en vuelo.** En [tire_model.gd](../../scripts/physics/tire_model.gd) y [tire_solver.rs](../../../rust/rally_native/src/tire_solver.rs), empezar por mantener las evaluaciones descargadas hasta que, además de la huella, la rampa de contacto y la memoria pospico, converjan la fricción, la rigidez y la rodadura filtradas al objetivo de grava resuelto para esa rueda. Obtener el objetivo de la misma resolución de superficie que usa Rust. Invalidar el reposo en un cambio de perfil, compuesto o reinicio. Así se evita duplicar el modelo en GDScript.

Si esa evaluación adicional pesa en vuelos largos, ensayar un avance descargado compacto en Rust. Para un objetivo y una constante de tiempo fijos, cada coeficiente sigue `x(t) = objetivo + (x₀ − objetivo) · exp(−t/τ)`. Con `τ = 0`, aplicar el objetivo directamente. Un avance diferido debe cerrar el intervalo con el objetivo antiguo antes de un cambio de perfil y materializar el estado antes del primer apoyo o de cualquier lector físico. Conservar la descarga de energía al despegar una sola vez y verificar las tres memorias de superficie justo antes del contacto y en el primer tick cargado.

**Repuesto por rueda.** En [el montaje de inventario](../../scripts/rally/rally_escort_vehicle.gd) aplicar el compuesto y restaurar el estado de la rueda antes de refrescar sus escalares térmicos. Como primera implementación, reutilizar `invalidate_radial_templates()` una sola vez al finalizar un lote que haya cambiado la configuración radial. Reconstruir las cuatro plantillas una vez en el siguiente `begin_tick` es un coste de taller. Solo merece la pena añadir invalidación por índice si ese coste resulta relevante. Cubrir montaje inicial, intercambio individual, compuestos mixtos, recarga de catálogo y reinicio de etapa. Contrastar la plantilla con `prepare_packed_into` a igual presión y temperatura. [Plantilla radial](../../scripts/physics/tire_radial_model.gd) · [Uso en suspensión](../../scripts/physics/unsprung_suspension_rig.gd)

## 4. Liberar margen del tick de física

**Audio y HUD.** Separar la detección de eventos por tick de la mezcla continua en [rally_vehicle_audio.gd](../../scripts/rally/rally_vehicle_audio.gd) y [vehicle_audio_mix_policy.gd](../../scripts/audio/vehicle_audio_mix_policy.gd). Conservar generación, secuencia, tiempo de paso, marcha anterior y actual, RPM y límites, acelerador y su historial, y los estados y pulsos de cambio fallido que lee la política. Mantener a resolución física el aterrizaje, los golpes de rueda y la entrada al agua. Definir un único propietario para consumir cada pulso y comprobar que el HUD y el orden de lectura no duplican ni pierden eventos.

Compartir entre mezcla continua y [HUD](../../scripts/rally/rally_f1_head_up_display.gd) la última presentación completa, publicada como máximo a 60 Hz de tiempo simulado en juego normal. Una lectura de render debe reutilizar el último paquete, incluso a 144 FPS. Separar las consultas de diagnóstico que precisan un tick exacto. Antes de reducir la publicación, hacer que `_query_tandem_contact` lea la última longitud física de huella de la rueda (salida nativa 26 o equivalente GDScript). La separación entre los dos rayos debe ser idéntica con HUD visible, oculto y en ejecución sin presentación.

**Inversión de deflexión, condicionada al perfil.** Contar y cronometrar la rama `Fz > 1e-4 && s_defl <= 0`. Si contribuye al pico, conservar la inversión de fuerza elástica y su saturación, usando coeficientes empaquetados equivalentes o una rutina Rust. Igualar presión, temperatura, óptimo, límite de deflexión y tolerancia respecto a la bisección anterior. Mantener la alternativa GDScript cuando el backend nativo esté ausente. Entregar cero directamente cambiaría la entrada del solver tangencial. [Uso de la deflexión](../../scripts/physics/tire_model.gd) · [Impulso del tope de llanta](../../../rust/rally_native/src/suspension_rig.rs)

**Partículas, condicionadas al render.** Comparar aterrizaje sobre neumáticos, golpe de carrocería que emite residuos y golpe que emite chispas. Si el pico coincide con `emit_impact_effect`, ensayar capacidad fija del emisor y calcular `amount_ratio` a partir de la cantidad anterior por severidad y del factor de intensidad. Preconfigurar la curva según el tipo de residuo cuando haga falta. Verificar densidad, vida y reutilización del pool. [Selección y emisión del efecto](../../scripts/rally/rally_vehicle_vfx.gd)

## 5. Criterios de aceptación y orden de entrega

| Escenario | Evidencia para aceptar |
| --- | --- |
| Cresta con roce distal, incluida junta de dos sectores | Mismo primer tick de apoyo que la referencia en contacto válido. Cero elevaciones causadas únicamente por incoherencia cuando la proyección distal es fiable. |
| Aterrizaje profundo, bache de una rueda y caída simétrica | Recuperar en el mismo tick los apoyos válidos de la referencia, incluido el caso con primer elevado vacío. Comparar Fz máxima e impulso integrado por rueda. Cero carga en la prueba de aire libre o pared sin banda. |
| Cruce de pista, cuneta y barrera con más de seis candidatos | Selección compatible con el barrido de 16, incluidas superficie, normal y barreras relevantes para daño. |
| Despegue desde asfalto o barro y aterrizaje tras vuelos de distinta duración | Comparar los tres coeficientes filtrados y Fx/Fy/Mz del primer apoyo contra evaluación descargada continua. Ensayar también cambio de perfil durante el vuelo. |
| Repuesto con otro óptimo térmico | Coeficientes radiales equivalentes a preparación completa desde el primer tick posterior al montaje. Las otras tres ruedas deben conservar sus valores bajo entradas idénticas. |
| Audio y HUD a distintas tasas de render | Misma secuencia y número de eventos a 120 Hz, hasta 60 construcciones completas por segundo simulado en régimen estable y misma traza física con y sin presentación. |
| Tramo liso y secuencia repetida de saltos | Comparar distribución y peores fotogramas contra el árbol optimizado actual. Registrar cuántos ticks superan 8,33 ms a 120 Hz y si baja el coste del fotograma visible. Un promedio global puede ocultar el impacto. |

Para cálculos puros, fijar tolerancias según la precisión de los datos empaquetados y el error de la inversión original. Para trazas de conducción, medir primero la dispersión entre repeticiones de la referencia; contrastar el primer punto de divergencia con entradas idénticas antes de interpretar diferencias acumuladas. El falso positivo distal es una corrección deliberada y debe juzgarse por su geometría.

Entregar en incrementos medibles: **(1)** referencia e instrumentación, **(2)** clasificación y recuperación de apoyo, **(3)** memoria en vuelo e inventario, **(4)** independencia de presentación y audio, **(5)** inversión radial y partículas solo donde el perfil las justifique. Comparar cada incremento con ambas referencias. Así se puede conservar una corrección física aunque una optimización concreta resulte más cara de lo previsto.

## Estado de la primera implementación

- Se restauraron 16 resultados y hasta tres alturas de recuperación, conservando la salida temprana al primer apoyo fiable. La proyección distal válida evita elevar por incoherencia y la query de origen resuelve los casos ambiguos.
- El reposo en vuelo espera también la convergencia de los tres coeficientes de superficie. El montaje de inventario refresca los escalares y descarta las plantillas radiales anteriores. El contacto tándem sincroniza su longitud de huella antes de usarla.
- El audio recibe los datos del tick por separado. La mezcla continua y el HUD comparten la última presentación completa. Quedaron disponibles contadores de consultas de solapamiento, construcciones de presentación y entradas al fallback radial.
- La sonda de geometría y el contrato de daño pasaron. En el campo de pruebas, 120 secuencias simuladas con dos lecturas de presentación por secuencia produjeron 60 snapshots y un solo evento para el cambio ascendente. La campaña de reposo, caída, bache y cresta del Escort corrió a 60 Hz con una copia temporal de la sonda ajustada a la API actual del garaje.
## Implementación final y comprobaciones a 120 Hz

Al aceptar un barrido elevado fiable se limpia la marca de solapamiento. Esto evita aplicar el límite de baja confianza a la carga tangencial de un contacto recuperado correctamente. La ruta rápida invierte la misma fuerza elástica con coeficientes empaquetados y conserva la saturación y las 24 iteraciones. En el contrato de inversión, las 224 combinaciones dieron la misma deflexión que la función anterior. Los emisores de residuos usan seis partículas de capacidad fija y dos materiales preparados por emisor. Una prueba con render verificó la reutilización alternando hojas, tierra y hojas con la proporción de emisión esperada.

La sonda de suspensión admite `--physics-hz=120`. Se compararon el Escort de referencia y el candidato con Jolt, el mismo perfil, 25 kg de combustible y las maniobras de fábrica. En las 3720 observaciones emparejadas por rueda y tick coincidió el estado de apoyo con carga. Las fuerzas son máximos individuales de rueda en newtons.

| Maniobra | Referencia | Candidato |
| --- | ---: | ---: |
| Reposo | 3049,8 | 3049,8 |
| Caída | 8268,8 | 8268,8 |
| Bache | 14558,4 | 14476,7 |
| Cresta | 3041,0 | 3060,6 |

En una prueba independiente con render se soltó el Escort desde 0,50 m tres veces por sesión en el campo de pruebas, con RTX 3050, ventana de 640 × 360, VSync desactivado, límite de 120 FPS y salida de audio Dummy. El primer apoyo apareció en el índice 30 tanto en la referencia como en la implementación local anterior a esta última corrección y en la final. Los tiempos entre fotogramas incluyen espera del limitador. En tres sesiones por versión, el p99 del candidato estuvo entre 9,89 y 9,95 ms y el de la referencia entre 9,97 y 21,59 ms. El peor fotograma del candidato fue de 24,72 ms. El escenario y la dispersión de las medidas limitan la extrapolación a una especial CDI completa. La optimización local original anterior a la primera implementación carece de una revisión Git independiente para reproducir exactamente esa tercera base histórica.
