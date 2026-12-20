# Fase 6 — Límite de resultados del barrido cilíndrico

Se conservan cuatro barridos base por paso a 120 Hz. Las variantes de ocho fuerzan el calendario original al configurar la sesión. La capacidad afecta a la lista de impactos que devuelve cada consulta. No cambia el tamaño del cilindro ni el modelo Brush.

| Argumento después de -- | Comportamiento |
|---|---|
| --wheel-results=16 | Valor original y predeterminado |
| --wheel-results=8 | Límite experimental estricto. Puede perder apoyos |
| --wheel-results=8-safe | Si aparecen ocho resultados, repetir con 16 antes de procesar la lista |

El reintento protegido usa la misma transformación y excepciones, mantiene los resultados ampliados para el daño y restablece el límite de ocho para la llamada siguiente. Aplica al primer barrido, a la búsqueda detrás de barreras, al aislamiento de apoyo y a los barridos elevados. Una lista de ocho puede ser completa y aun así obliga a repetir en el modo protegido.

## Reproducir en PowerShell

~~~powershell
New-Item -ItemType Directory -Force scratch | Out-Null
godot --headless --path game --script res://tests/rally/wheel_result_limit_contract.gd
$files = @()
foreach ($case in "16_a","8_a","8_b","16_b","8-safe_a","8-safe_b") {
    $limit = $case.Split("_")[0]
    godot --headless --path game --fixed-fps 60 --script res://tests/rally/contact_prediction_probe.gd -- --control --measure-results --wheel-results=$limit --out=res://../scratch/results_$case.json
    if ($LASTEXITCODE -ne 0) { throw "Error en la prueba $case" }
    $files += "scratch/results_$case.json"
}
python tools/rally/analyze_wheel_results.py @files
~~~

La [prueba de saturación](../../tests/rally/wheel_result_limit_contract.gd) coloca 7, 8, 9 y 18 cuerpos independientes superpuestos en ambos órdenes de creación. Uno permite apoyo y el resto usa el rol de señal. La referencia de 32 comprueba cuántos se pueden detectar. El objetivo de la variante protegida es recuperar el comportamiento de 16, que también puede truncar.

- Con 9 cuerpos, en un orden se omitió el suelo en la primera consulta con 8. El reintento por barreras recuperó el apoyo pero dejó ocho registros laterales adicionales.
- Con 18 cuerpos, en un orden el límite estricto perdió el apoyo final. La variante protegida igualó la lista de impactos y el resultado final de 16 en las ocho combinaciones, descontando el número de consultas adicionales.
- Las pruebas de geometría de contacto y raspado de barreras pasaron con la configuración normal.

## SS01, Mustang y semilla 4242

Cada pasada incluye 2760 muestras de control y 2040 pasos de conducción con acelerador fijo. En los 17 segundos de conducción se registraron 8160 barridos base y 63 repeticiones. De 8223 consultas, 6 devolvieron cero impactos, 8154 uno y 63 dos. No se alcanzó el límite de ocho. Las mediciones son tiempos de CPU con instrumentación en Godot 4.7.1 sin gráficos. No miden FPS.

El [analizador](../../../tools/rally/analyze_wheel_results.py) compara la trayectoria, las cargas, las superficies, los apoyos, el resumen de los impactos y otros datos registrados. Reporta diferencias exactas y tolera únicamente un paso de representación flotante en ground_drag_power_w. El contador de barridos se analiza por separado.

| Serie | Media barridos µs/paso | p99 barridos µs/paso | Media contacto µs/paso | Muestras con redondeo |
|---|---:|---:|---:|---:|
| 16_a | 478.12 | 1188 | 677.03 | 0 |
| 8_a | 471.03 | 1147 | 650.32 | 0 |
| 8_b | 471.67 | 1132 | 657.04 | 1 |
| 16_b | 476.42 | 1149 | 668.84 | 0 |
| 8-safe_a | 576.18 | 1934 | 855.62 | 1 |
| 8-safe_b | 490.97 | 1196 | 695.51 | 0 |

La variación entre repeticiones, especialmente en la variante protegida, impide atribuir una mejora estable al límite. En 8_b Godot informó al cerrar de 64 instancias ObjectDB sin liberar. Se desconoce la causa. Conservar 16 para conducción normal.
