# Fases 4 y 5 — prioridad y reducción adaptativa por rueda

Estado experimental. Mantener original como valor predeterminado. La prueba de SS01 detectó deriva de trayectoria y ningún ahorro concluyente de tiempo. No se han reducido max_results ni las frecuencias del modelo físico.

## Activación

Pasar una opción al juego después de -- en una sesión CDI. Sin argumento se conserva el comportamiento original.

| Opción | Comportamiento |
|---|---|
| --wheel-contacts=original | Barrido real de las cuatro ruedas |
| --wheel-contacts=shadow | Decide y compara en la sonda, aplica siempre el barrido real |
| --wheel-contacts=adaptive | Permite sustituir hasta dos barridos por paso |

La sesión configura el [planificador](../../scripts/physics/adaptive_wheel_contacts.gd) al cambiar de mapa. Si falta la tabla o el mapa no es compatible, vuelve al modo original. Para probar en una exportación incluir data/contact_maps/*.bin como archivos adicionales. La validación se realizó desde el proyecto en Godot.

## Reglas experimentales

1. Fuera del intervalo de 1 a 15 m/s, con golpes de chasis, rotación rápida, movimiento vertical elevado, modo tandem o paso diferente de 120 Hz se exigen mediciones. Se invalida el historial con cambios de escena, rescate, reinicio y discontinuidad temporal.
2. Alternar diagonales para distribuir las oportunidades y exigir apoyo simple en carretera estática, al menos 300 N de carga previa, estabilidad de carga, eje y velocidad del buje. Conservar barridos ante flanco, barrera, solapamiento o recuperación. La prioridad 3 exige medir. Niveles 0 y 1 permiten omitir como máximo una vez cada dos pasos. El nivel 2 permite una de cada cuatro si el desplazamiento es menor o igual a 7 cm. El riesgo del corredor, la carga y la velocidad de suspensión pueden aumentar la prioridad.
3. Exigir dos distancias anteriores iguales y una variación prevista por el plano de hasta 0,20 mm. En esa meseta conservar la distancia y la normal anteriores, trasladar el punto en el plano y recalcular las fuerzas con el modelo habitual. La estimación geométrica decide si la sustitución es admisible. No se encadenan predicciones.
4. Consultar una caja que contiene el recorrido completo del cilindro antes de omitirlo. Excluir solo el chasis y el cuerpo de carretera anterior. Cualquier cuerpo adicional obliga a medir. Este control cuesta una consulta por candidato y no detecta discontinuidades internas del mismo cuerpo de carretera.
5. Contrastar con el siguiente apoyo real. Un cambio de cuerpo, pérdida de apoyo, diferencia mayor de 1 mm o de aproximadamente 0,5° impone 60 pasos de espera en esa rueda. Es una comprobación posterior, sin corrección retroactiva.
6. Omitir impactos antiguos del cilindro en pasos predichos. Los efectos visuales consumen el contacto vigente. El estado publicado incluye predicted_wheels como máscara de bits, contact_queries para barridos reales y contact_guard_queries para comprobaciones adicionales.

## Prueba reproducible

Desde la raíz con PowerShell y Godot 4.7.1. La opción --control en esta sonda desactiva el observador de las fases 1 y 2. El modo shadow registra el error de las decisiones seleccionadas.

~~~powershell
New-Item -ItemType Directory -Force scratch | Out-Null
foreach ($mode in "original","shadow","adaptive") {
    godot --headless --path game --fixed-fps 60 --script res://tests/rally/contact_prediction_probe.gd -- --control --wheel-contacts=$mode --out=res://../scratch/$mode.json
    if ($LASTEXITCODE -ne 0) { throw "Falló la sonda" }
}
python tools/rally/analyze_contact_schedule.py scratch/original.json scratch/shadow.json scratch/adaptive.json
godot --headless --path game --script res://tests/rally/contact_schedule_contract.gd
~~~

El analizador verifica igualdad de las trazas original y shadow, 2040 pasos de conducción, máximo de dos omisiones y ausencia de predicciones consecutivas en una rueda. El contrato de obstáculos verifica un cuerpo añadido en Jolt y el retorno a modo original ante un mapa desconocido.

## Resultado de la última serie

Mustang, SS01, semilla 4242, 17 s con acelerador fijo sin corregir dirección. Una serie por modo. Los tiempos son de CPU de la rutina instrumentada, sin gráficos.

| Durante conducción | Original | Adaptativo |
|---|---:|---:|
| Barridos base | 8160 | 8065 |
| Barridos con reintentos | 8223 | 8132 |
| Comprobaciones adicionales de obstáculos | 0 | 95 |
| Contacto medio en µs | 645,46 | 646,31 |
| Contacto p99 en µs | 1298 | 1332 |
| Vehículo medio en µs | 1370,48 | 1394,19 |
| Vehículo p99 en µs | 2213 | 2208 |

En shadow se seleccionaron 88 oportunidades y 80 cumplieron 1 mm y 1°. Las 2760 muestras físicas de referencia y shadow coincidieron. El modo adaptativo modificó la trayectoria y por tanto las oportunidades posteriores. Omitió 12, 31, 28 y 24 barridos respectivamente en las cuatro ruedas. La separación media de trayectoria fue de 0,296 m, con máximo de 2,89 m y 148 pasos con diferencias de superficie. Se incumple la paridad física.

Pasaron los contratos de mapa, obstáculo y raspado. El contrato general de VFX se detuvo en vehicle_vfx_contract.gd:275 por falta de inicialización del shader de lluvia del parabrisas. Quedan sin validar la conducción manual, otros vehículos y tramos. No activar este modo de serie con estas mediciones.
