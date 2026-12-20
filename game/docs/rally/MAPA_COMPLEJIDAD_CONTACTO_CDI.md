# Fase 3 — Mapa estático de complejidad de contacto CDI

El [lector](../../scripts/physics/contact_complexity_map.gd) funciona en diagnóstico mediante --map. El juego normal mantiene los cuatro barridos a 120 Hz y max_results 16. Este mapa todavía no decide qué consultas omitir.

## Reconstrucción

Desde la raíz del proyecto, con Godot 4.7.1, los GLB de colisión y contexto importados, Python y NumPy.

~~~powershell
New-Item -ItemType Directory -Force scratch | Out-Null
foreach ($i in 1..4) {
    godot --headless --path game --script res://tests/rally/export_contact_geometry.gd -- cdi_stage$i
    if ($LASTEXITCODE -ne 0) { throw "Falló la extracción" }
    python tools/rally/bake_contact_map.py scratch/cdi_stage$i.faces
    if ($LASTEXITCODE -ne 0) { throw "Falló la generación" }
}
godot --headless --path game --script res://tests/rally/contact_map_contract.gd
godot --headless --path game --fixed-fps 60 --script res://tests/rally/contact_prediction_probe.gd -- --control --out=res://../scratch/control.json
godot --headless --path game --fixed-fps 60 --script res://tests/rally/contact_prediction_probe.gd -- --map --out=res://../scratch/predict_map.json
python tools/rally/analyze_contact_prediction.py scratch/predict_map.json scratch/control.json > scratch/contact_map_report.json
~~~

El [exportador](../../tests/rally/export_contact_geometry.gd) emplea RallyTrackCollisionBuilder con las mallas de colisión y continuaciones transitables en coordenadas mundiales. Los datos extraídos directamente coincidieron byte a byte con las sesiones completas SS01 y SS02. En SS03 y SS04 se importaron los GLB en un proyecto temporal y se copiaron los recursos de caché ausentes. Las sesiones completas quedaron sin verificar por texturas de pastizal sin importar.

El [generador](../../../tools/rally/bake_contact_map.py) toma celdas de 1 m en XZ por rectángulo proyectado de cada triángulo, con ocho pasos de expansión ortogonal desde la carretera. Solo almacena celdas con geometría. Compara la altura extrapolada de los planos al centro de cada celda para descontar pendientes constantes. La dispersión angular es una cota superior calculada con los extremos por componente de normales orientadas hacia arriba. Ambos indicadores pueden sobreestimar el riesgo. El mapa no prueba que la superficie sea continua.

| Nivel | Dispersión de planos hasta | Dispersión angular hasta |
|---|---:|---:|
| 0 | 2 mm | 0,5° |
| 1 | 8 mm | 2° |
| 2 | 25 mm | 5° |
| 3 | Superior | Superior |

Se toma el peor nivel. Los indicadores de cara escarpada (bit 1), obstáculo de malla (2) y superposición de cuerpos (4) fuerzan nivel 3. Las zonas desconocidas también se tratan como 3. Umbrales experimentales. El mapa no incluye señales, rivales, vegetación física ni otros objetos creados aparte del constructor. No sustituye la comprobación de obstáculos dinámicos, cambios de material o de clima ni detecta todos los huecos. Regenerar al modificar geometría o transformaciones. La suma SHA-256 comprueba la integridad de los registros, no la vigencia de la fuente.

Los cuatro binarios en game/data/contact_maps usan cabecera CCM1, identificador y número de celdas u32, SHA-256 y registros de 8 bytes en orden ascendente. Cada registro contiene clave XZ u32 con sesgo 32768 por eje, nivel, décimas de mm y de grado saturadas en 255 e indicadores. El contrato comprueba lectura de las 501095 celdas, consultas hacia delante y atrás por muestreo y retorno conservador si falta el mapa.

## Validación SS01

La sonda añade al final de cada rueda el nivel central y el máximo del rectángulo hasta la posición extrapolada un paso, ampliado por la diagonal de radio y semiancho. Se calcula antes de la medición real. Sin historial se usa el centro actual como destino. Los 2760 registros de control coincidieron. En 8160 consultas de conducción del Mustang se obtuvieron las siguientes proporciones por debajo de 1 mm y 1°.

| Nivel | Centro | Corredor |
|---|---:|---:|
| 0 | Sin muestras | Sin muestras |
| 1 | 1100 / 1262 | 819 / 915 |
| 2 | 1529 / 1877 | 885 / 1036 |
| 3 | 3515 / 5021 | 4440 / 6209 |

Las 475 consultas entre Z 240 y 260 m quedaron en nivel 3. El corredor clasificó como 3 el 76,1 % del recorrido medido por consultas. Incluso en nivel 1 hubo 96 consultas sin acierto. Antes de usar el mapa para programar barridos hacen falta validación en otros tramos y velocidades e indicadores dinámicos por rueda. Esta prueba no mide ganancias de FPS.
