# Auditoría de contactos de rueda — fases 1 y 2

La sonda mide redundancia geométrica y predice un solo paso sin sustituir consultas. En el juego normal contact_audit queda a null. El modo de rayos tandem se excluye del análisis. No se ha cambiado max_results, la frecuencia, la malla, la máscara ni la física.

## Reproducción desde la raíz del proyecto

Ejecutar en PowerShell con Godot 4.7.1 y Python 3. Usar nombres de salida distintos si se quieren conservar pasadas previas.

~~~powershell
New-Item -ItemType Directory -Force scratch | Out-Null
godot --headless --path game --fixed-fps 60 --script res://tests/rally/contact_prediction_probe.gd -- --control --out=res://../scratch/control.json
godot --headless --path game --fixed-fps 60 --script res://tests/rally/contact_prediction_probe.gd -- --out=res://../scratch/predict.json
python tools/rally/analyze_contact_prediction.py scratch/predict.json scratch/control.json > scratch/contact_report.json
~~~

La [sonda](../../tests/rally/contact_prediction_probe.gd) corre SS01, semilla 4242, con física a 120 Hz. Tres segundos iniciales, 17 segundos en primera con acelerador al 85 % sin correcciones de dirección, después una caída desde 1,8 m y asentamiento. El modo sin gráficos y la cadencia fija sirven para repetir entradas. No se mide rendimiento de fotogramas.

El [observador](../../tests/rally/contact_prediction_audit.gd) calcula antes de cada barrido la distancia que tendría el cilindro actual al plano del paso anterior. Parte de la distancia medida, corrige el desplazamiento del centro neutro, el cambio de orientación del eje de suspensión y la extensión del cilindro sobre la normal. Mantiene la normal anterior como estimación. Solo el contacto real alimenta el siguiente paso. Descarta el historial en reinicios, saltos de paso, apoyos ambiguos, barreras y recuperaciones. La predicción se descarta si sale del recorrido. Después del barrido se exige continuidad de cuerpo, superficie y capa invernal. Esta última comprobación es retrospectiva.

El [analizador](../../../tools/rally/analyze_contact_prediction.py) compara ambas trazas y falla si difieren. En rows cada fila contiene fase, km/h, barridos totales, solapamientos y cuatro registros de rueda. Cada registro contiene clase observada, resultado de predicción, error absoluto en mm, error angular en grados, error de mantener la distancia anterior en mm, X y Z del centro neutro, superficie y cantidad de impactos publicada para el apoyo. Los errores ausentes son null. Esa cantidad de impactos no describe las consultas intermedias. Los grupos espaciales utilizan Z mundial en este recorrido, no distancia recorrida sobre la ruta.

## Primera medición

Mustang 1967, SS01, hasta 74,28 km/h. En los 2760 instantes registrados coincidieron pose, velocidades, cargas, giros, superficies, consultas, conteos de barreras y resumen de impactos de chasis serializados. Se observaron 2759 integraciones, una menos que los instantes de lectura. El contrato de raspado de barrera pasó por separado.

En movimiento hubo 2040 pasos, 8160 barridos base, 63 barridos adicionales y 6 consultas de solapamiento. De las 8160 oportunidades, 8069 fueron comparables. Las 91 restantes incluyen 69 sin historial, 17 contactos múltiples, 4 transiciones y una predicción fuera de rango. Se cuentan como oportunidades no aprovechables.

| Medida | Distancia anterior | Plano anterior |
|---|---:|---:|
| Error menor de 1 mm y normal a menos de 1° | 4060 / 8160 | 6144 / 8160 |
| Porcentaje sobre todos los barridos base | 49,8 % | 75,3 % |
| Error mediano en comparables | 0,00 mm | 0,40 mm |
| p95 | 7,19 mm | 1,87 mm |
| p99 | 16,17 mm | 5,02 mm |
| Máximo | 44,92 mm | 39,68 mm |

La normal previa tuvo p99 de error de 4,36° y máximo de 21,83°. La proyección reduce los errores grandes aunque repetir la distancia gana en la mediana. Ninguna de las dos alternativas alcanza los objetivos de 1 mm y 1° en p99 sobre el recorrido completo.

| Velocidad | Dentro de ambos límites | Porcentaje |
|---|---:|---:|
| 0 a menos de 20 km/h | 985 / 1076 | 91,5 % |
| 20 a menos de 40 km/h | 655 / 752 | 87,1 % |
| 40 a menos de 60 km/h | 703 / 844 | 83,3 % |
| 60 a 74,28 km/h | 3801 / 5488 | 69,3 % |

Entre Z 240 y 260 m solo acertó 119 de 475 veces (25,1 %), con p95 de 6,73 mm. Entre Z 260 y 280 m acertó 340 de 474 (71,7 %). La velocidad y la zona cambian juntas en esta prueba. Evitar deducir una regla de frecuencia solo a partir de la velocidad.

## Límite de reducción

El análisis retrospectivo elige por rueda el primer acierto disponible y obliga a medir el paso siguiente. Así obtiene el máximo de aciertos no consecutivos en la traza de referencia. Incluso conociendo el resultado antes de decidir, se podrían omitir 3426 de 8160 consultas (42,0 %). Quedarían 4734 en 17 segundos, unas 278,5 consultas base por segundo, antes de reintentos. Esta cota solo vale para esta traza, este predictor y estos umbrales. No mide el efecto de realimentar predicciones en la dinámica ni garantiza seguridad frente a obstáculos nuevos.

Mantener 480 barridos base por segundo y 16 resultados. Antes de activar reducciones, comprobar si se pueden anticipar las zonas de error alto con información disponible antes del barrido. Faltan curvas con conducción controlada, velocidades altas, otros vehículos, tramos y condiciones.
