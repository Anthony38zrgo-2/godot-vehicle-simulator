# Plan experimental para reducir los barridos de rueda y el límite de resultados

**Decisión pendiente** — Medir por separado la frecuencia de consulta y el límite de resultados. Mantener como referencia 480 barridos base por segundo con 16 resultados. Este documento no activa cambios.

## 1. Cuatro configuraciones comparables

| Prueba | Ruedas consultadas por paso | Barridos base/s a 120 Hz | max_results | Pregunta |
|---|---:|---:|---:|---|
| A | 4 | 480 | 16 | ¿Cuál es el coste y la variación originales? |
| B | 4 | 480 | 8 | ¿Ahorra tiempo limitar la lista de impactos? |
| C | 2 alternadas | 240 | 16 | ¿Cuánto ahorra omitir consultas descontando la predicción? |
| D | 2 alternadas | 240 | 8 | ¿El límite aporta algo adicional a C? |

Comparar B con A, C con A, D con C y D con B. Ensayar C y D con frecuencia estricta solo en laboratorio. Para conducción usar recuperación inmediata por riesgo, contarla y publicar la frecuencia real. Mantener el mismo cilindro, márgenes, máscara, frecuencia física de 120 Hz, modelo Brush, suspensión, térmicas y subpasos de impacto. Excluir el modo de rayos tandem de este experimento.

En [vehicle_simulation.gd](../../scripts/physics/vehicle_simulation.gd), create_wheel_contact_casts crea cuatro cilindros y fija max_results en 16. El bucle de contacto de step ejecuta _query_shapecast_contact por rueda. El resultado elegido es un apoyo por rueda. Los otros impactos pueden afectar a la selección, el aislamiento y el daño. El límite de 8 no equivale a ocho muestras de la huella.

## 2. Instrumentación común antes del cambio

- [ ] En cada llamada real a force_shapecast_update medir microsegundos y cantidad de impactos antes de modificar excepciones o repetir. Etiquetar el motivo y la rueda. Conservar contact_query_count como contador de trabajo real. Registrar intersect_shape aparte.
- [ ] Separar barridos programados, consultas adicionales por invalidación, repeticiones por límite, barrera, aislamiento y elevación. Asignar un único motivo primario por llamada para evitar contarla dos veces. Registrar pasos predichos y edad del último contacto medido.
- [ ] Contabilizar resultados por llamada en grupos de 0, 1, 2–7, 8, 9–15 y 16. En A registrar cuántas veces el apoyo o un impacto usado se encuentra en índices 8 a 15. Comparar luego B directamente, sin asumir que se conserva el orden.
- [ ] Medir el tiempo de preparación completo, incluida predicción, validación y recuperación, además del tiempo de barridos, paso del vehículo y fotograma. Acumular en memoria y exportar al final. Repetir A para estimar ruido e instrumentación.
- [ ] Guardar entradas y estado por paso para reproducir las mismas poses. Separar la comparación geométrica a poses idénticas de la conducción libre donde pequeñas diferencias cambian la trayectoria.

**Contabilidad** — En 120 pasos estables C programa 240 barridos. Si hay 36 consultas por invalidación y 12 reintentos, el total real es 288. Compararlo con el total real de A en la misma ventana. Las comprobaciones de solapamiento y cualquier consulta preventiva también consumen tiempo.

## 3. Experimento B — Reducir de 16 a 8 resultados

1. Parametrizar max_results al crear los cuatro cilindros. Conservar 16 por defecto. Mantener los cuatro barridos por paso.
2. Reproducir las mismas poses con 16 y 8 en ejecuciones independientes. Comparar el apoyo, collider lógico, forma, normal, punto, fracción segura, barreras conservadas, impactos de señal y reintentos. Llegar a 8 indica posible truncamiento. Por sí solo no demuestra que exista un noveno impacto.
3. Construir una escena controlada con suelo, lateral y varios cuerpos superpuestos. Forzar casos con 7, 8, 9 y más de 16 impactos potenciales y verificar cuántos se devuelven realmente. Cambiar el orden de creación. Usar 16 como referencia de comportamiento actual y una consulta de mayor capacidad solo para diagnosticar saturación de la referencia.
4. Probar una variante protegida de B. Si una consulta devuelve 8, repetirla inmediatamente con 16 **antes** de seleccionar apoyo o cambiar excepciones. Conservar transformada, exclusiones y máscara. Usar la lista ampliada para esa decisión. Aplicar la regla también a barreras, aislamiento y recuperación elevada. Verificar que la lectura posterior para daños conserva los resultados correctos al restaurar el límite.
5. Medir el coste de repeticiones y de cambiar la propiedad. Si B no supera el ruido o se pierden eventos, mantener 16 y continuar con C. No condicionar C al éxito de B.

## 4. Experimento C — Reducir de 480 a 240 barridos base

### 4.1. Calendario propuesto

| Paso | Delantera izquierda | Delantera derecha | Trasera izquierda | Trasera derecha |
|---|---|---|---|---|
| Inicialización | Medir | Medir | Medir | Medir |
| Impar estable | Medir | Predecir | Predecir | Medir |
| Par estable | Predecir | Medir | Medir | Predecir |
| Riesgo global | Medir | Medir | Medir | Medir |

Alternar diagonales distribuye el trabajo entre pasos y deja una medición nueva en cada eje. Validar también la diagonal inicial inversa para detectar sesgo de guiñada, balanceo o frenado. Usar el índice del paso físico del vehículo, independiente del renderizado. Cada rueda se mide cada 16,67 ms y el paso intermedio usa un dato de 8,33 ms de antigüedad. Nunca encadenar dos predicciones de la misma rueda.

### 4.2. Reconstrucción provisional del contacto

- [ ] Guardar por rueda únicamente el último apoyo medido válido en terreno estático, junto con paso, identificador de cuerpo y forma, plano local, superficie, orientación del cilindro, posición inicial del barrido, recorrido y distancia medida. Conservar por separado el estado publicado del paso actual.
- [ ] En el paso intermedio recalcular la pose del cilindro con la dirección y orientación actuales. Estimar la distancia al plano anterior aplicando la corrección respecto al barrido medido. Para un cilindro de radio r, semiancho b, eje unitario a y normal unitaria n, su extensión sobre n es h = r·√max(0, 1 − (a·n)²) + b·|a·n|. Con centro inicial c, punto del plano p y dirección unitaria de barrido d, la distancia teórica al plano es t = (h − n·(c − p))/(n·d). Estimar distancia actual = distancia medida anterior + t actual − t anterior. Verificar la convención de distancia de la consulta real y sus márgenes en llano y peralte antes de usarla.
- [ ] Reconstruir el punto sobre el plano a partir del desplazamiento del centro de contacto y su proyección, manteniendo continuidad del brazo de fuerza. Si la orientación cambia demasiado, el denominador se aproxima a cero, hay penetración o la distancia queda fuera del recorrido, medir inmediatamente. No recortar una estimación inválida para forzar apoyo.
- [ ] Recalcular carga, suspensión, deformación, velocidad local, deslizamiento y fuerzas en cada paso. No repetir fuerzas ni conservar la posición mundial antigua. Marcar la procedencia del contacto y evitar atribuirle índices de colisión inexistentes.

### 4.3. Cuándo volver a medir

| Condición | Respuesta |
|---|---|
| Inicio, rescate, teletransporte, reinicio, cambio de neumático o geometría | Invalidar las cuatro ruedas y medir de nuevo |
| Pérdida de apoyo, vuelo, aterrizaje, flanco, solapamiento, apoyo ambiguo o contacto de baja confianza | Medir en cada paso hasta recuperar apoyo estable |
| Cuerpo móvil, señal, barrera, colisionador eliminado o sector modificado | Invalidar la rueda y medir. Si afecta al entorno completo, medir las cuatro |
| Cambio brusco de dirección, normal, velocidad vertical o recorrido | Medir y registrar el motivo. Ajustar umbrales con las trazas |
| Transición de material, bache corto, borde de pista o zona sin información suficiente | Mantener 120 Hz por rueda |

Un plano anterior no permite anticipar un obstáculo nuevo. Para el primer ensayo protegido habilitar la predicción solo en franjas de prueba verificadas como uniformes, sin obstáculos ni cambios de material dentro del volumen que recorrerá el cilindro. Fuera de ellas mantener cuatro consultas. Si se usa un índice espacial para ampliar la cobertura, medir también su coste. No depender solo de la estabilidad del paso anterior.

A 120 km/h se recorren 27,8 cm en el paso omitido y 55,6 cm entre dos mediciones de la misma rueda. A esa velocidad introducir un bache estrecho en distintas posiciones respecto al calendario para comprobar pérdidas de contacto. Si no hay una forma económica de anticipar el riesgo, reservar C para escenarios controlados.

### 4.4. Consumidores que requieren cambios

- [ ] En [rally_escort_vehicle.gd](../../scripts/rally/rally_escort_vehicle.gd), _collect_wheel_cast_impacts consume last_barrier_hits y los resultados del cilindro. Vaciar los impactos transitorios de cada rueda predicha y omitir la lectura de su ShapeCast antiguo. Conservar los impactos físicos del chasis. Comprobar que una señal golpeada una vez no recibe dos eventos.
- [ ] En [rally_vehicle_vfx.gd](../../scripts/rally/rally_vehicle_vfx.gd), sustituir la dependencia de is_colliding() antiguo por el apoyo vigente y la carga en modo experimental. Validar humo, huellas y partículas al perder apoyo.
- [ ] Invalidar cachés en reset_dynamics, recreación de cilindros y rescates que reinician directamente la suspensión. Restaurar el modo original con una medición completa al cambiar de configuración.

## 5. Validación y decisión

1. Ejecutar en A los contratos [imported_vehicle](../../tests/rally/imported_vehicle_contract.gd), [barrier_scrape](../../tests/rally/barrier_scrape_contract.gd), [vehicle_vfx](../../tests/rally/vehicle_vfx_contract.gd) y la [prueba de caída y rescate](../../tests/rally/suspension_drop_rescue_probe.gd). Conservar las aserciones originales de cuatro consultas en el modo de referencia. Añadir pruebas independientes del calendario alternado y sus invalidaciones.
2. En una pista plana ya inicializada exigir 240 barridos base durante 120 pasos de C, 60 por rueda y cero predicciones consecutivas de la misma rueda. Ensayar impactos a ambos lados, frenada con adherencia desigual, juntas, cambio de superficie, peralte, salto y salida de pista en ambas fases del calendario.
3. Medir primero en modo de auditoría con la predicción calculada y la consulta real aplicada. Registrar error de distancia, punto, normal y estado de apoyo. Después aplicar la predicción en conducción libre y comparar carga por rueda, picos de suspensión, trayectoria, guiñada, frenado, daño y tiempos de contacto. Las pasadas con doble cálculo no sirven para estimar ahorro.
4. Repetir al menos cinco series alternando el orden A/B/C/D. Usar el Mustang en SS01, semilla 4242, 120 Hz, Vulkan Mobile a 1600 × 900 sin VSync. Separar la zona de Z aproximada 236–256 m de la siguiente. Incluir otra pasada limitada a 60 FPS. Mantener constantes entradas, clima y carga de sectores.
5. Publicar por variante los barridos reales/s, recuperación por motivo, saturaciones, p50/p95/p99 de contacto, vehículo y fotograma, pasos físicos por fotograma y errores físicos. Comparar contra la variación entre pasadas A.

**Criterios iniciales propuestos** — Exigir cero impactos perdidos o duplicados y cero apoyos falsos en las pruebas. Para B exigir paridad con A. Para C y D, en las zonas uniformes, proponer como primer límite p99 de error de distancia de 1 mm y de normal de 1°, además de revisar máximos y cualquier desviación sistemática de carga o trayectoria. Esos umbrales requieren calibración con la referencia. Como meta de rendimiento para C, buscar al menos 25 % menos tiempo de preparación del contacto y 5 % menos p99 del vehículo, sin regresión reproducible de fotograma. Mantener 16 si D no mejora C por encima del ruido.

**Decisión final** — Conservar A como opción de retorno. Si solo funciona B, mantener cuatro barridos. Si solo funciona C, usar 16 resultados. Activar D únicamente si ambas reducciones aportan ahorro independiente y pasan las pruebas físicas. Documentar la cobertura real del modo protegido y sus límites.
