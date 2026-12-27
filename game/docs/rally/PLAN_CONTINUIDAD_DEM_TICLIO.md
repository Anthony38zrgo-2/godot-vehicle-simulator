# Continuidad del terreno y la cordillera en Ticlio

**Estado** · Propuesta pendiente de implementación y validación en SS04.

**Objetivo** · Eliminar el salto de color entre las laderas próximas a la carretera (DSM), el DEM intermedio y la cordillera regional. Mantener el terreno visible bajo las carreteras superiores durante toda la subida. La referencia visual será el DEM intermedio original.

## 1. Punto de partida

El piloto parte de los materiales y las mallas originales de `7851cb93`, con las mejoras posteriores de carga de sectores y carretera permanente. Antes de intervenir, registrar el commit y el diff local de la versión realmente probada.

Conservar la precarga inicial de 450 m, el alcance de laderas de 1.300 m, la retención hasta 1.500 m y el máximo de ocho celdas elevadas adicionales. Mantener la separación entre geometría visual y objetos interactivos. No modificar carretera, colisiones, físicas ni posprocesado PSX global.

Los recursos reconstruidos `ss01_dem.res` a `ss04_dem.res` y sus generadores permanecerán disponibles e inactivos. La solución propuesta usa una unión fija, sin reactivar el geomorphing anterior.

## 2. Diagnóstico y mediciones

El DSM y el DEM intermedio comparten la cobertura de ichu y la iluminación de Godot. El shader regional usa colores minerales de vértice, exposición de roca, iluminación manual y saturación de 1,16. La misma textura puede producir tonos distintos según la superficie que la dibuje.

El generador regional baja el terreno para dejar espacio al corte de la carretera. El descenso en metros sigue la expresión `0,7 + 30 × clamp(1 − distancia / 165, 0, 1)`. A 58 m del eje, cerca del borde exterior del DSM, equivale a unos 20,2 m antes de interpolar la cuadrícula.

| Tramo | Vértices coincidentes DSM–intermedio | Desnivel mediano hasta el regional | Máximo |
| --- | ---: | ---: | ---: |
| SS01 | 3.272 | 20,41 m | 30,78 m |
| SS02 | 2.098 | 19,15 m | 27,88 m |
| SS03 | 3.784 | 19,46 m | 27,42 m |
| SS04 | 2.799 | 19,41 m | 35,46 m |

En las mediciones previas se emparejaron vértices a menos de 1 cm en XZ y se interpoló la altura del triángulo regional correspondiente. Los pares DSM–intermedio coincidieron en altura. Los desniveles de la tabla miden la separación vertical con el regional, no el tamaño de un hueco visible.

**Hipótesis a comprobar** · El descarte Bayer del intermedio puede revelar el regional hundido cuando la cámara ve una carretera superior desde lejos. La transición empieza entre 95 y 260 m según la pendiente y termina alrededor de 360 m, con variación por ruido. En las vistas estudiadas desactivar la niebla no eliminó el defecto.

## 3. Preparar una referencia reproducible

- [ ] Capturar la salida, una vista lateral del primer sector hacia el segundo, una horquilla con carreteras superpuestas y una cresta nevada. Guardar posición, orientación, FOV, resolución, hora, clima y semilla.
- [ ] Repetir con cámara fija, en movimiento y en sentido inverso. Incluir una pasada lenta y otra rápida por los límites de carga y descarga.
- [ ] Generar vistas de diagnóstico por superficie, color base sin iluminación, normales, profundidad y máscara Bayer. Aislar el efecto de desactivar el descarte manteniendo iguales la geometría y la cámara.
- [ ] Registrar tiempos de fotograma p50, p95 y p99, tiempo de carga, memoria, triángulos y llamadas de dibujo. Separar el primer arranque de las repeticiones en caliente.

## 4. Implementación por fases

### A. Paleta común basada en el DEM intermedio

- [ ] Extraer la mezcla de ichu, suelo, variación de tono y cobertura GIS a una función compartida en [terrain_palette_gis.gdshaderinc](../../shaders/lib/surface/terrain_palette_gis.gdshaderinc). Aplicarla en los tres materiales con coordenadas mundiales coherentes.
- [ ] Ampliar la máscara de distancia al trazado. La actual mide 192 × 192 y codifica hasta 255 m. Crear un canal independiente de mayor alcance o adaptar todos sus consumidores sin cambiar la escala del ichu cercano. Cubrir también las zonas fuera de los límites GIS originales.
- [ ] Mezclar la contribución mineral por distancia horizontal a la carretera más próxima, con interpolación suave. Aplicar la nieve después de mezclar el color base. Evitar que el tono cambie al mover la cámara.

Valores iniciales para calibrar en SS04.

| Distancia al eje | Paleta intermedia | Paleta mineral |
| --- | ---: | ---: |
| 0–100 m | 100 % | 0 % |
| 150 m | 85 % | 15 % |
| 250 m | 65 % | 35 % |
| 400 m | 35 % | 65 % |
| 600 m | 15 % | 85 % |
| 900 m o más | 0 % | 100 % |

**Aceptación** · En la vista de color base, las fronteras de las mallas no dibujan franjas. Las vetas y la nieve conservan su posición durante el desplazamiento.

### B. Iluminación compatible entre superficies

- [ ] Probar en SS04 una variante del [shader regional](../../shaders/terrain/terrain_far_regional.gdshader) con iluminación de Godot, siguiendo el [intermedio](../../shaders/terrain/terrain_mid_backdrop.gdshader). Retirar la iluminación manual y la saturación adicional de esa variante para evitar aplicarlas dos veces.
- [ ] Mantener estratos, roca triplanar y relieve. Transformar las normales al espacio que espera Godot y comprobar su orientación en ambos lados de la unión.
- [ ] Comparar A sola y A+B con sol frontal, contraluz y cielo cubierto. Verificar que no se duplique la niebla.

**Aceptación** · Una misma pendiente responde de forma continua a los cambios de luz y conserva detalle mineral sin oscurecer la franja próxima al trazado.

### C. Franja permanente de unión en Ticlio

- [ ] Extraer los bordes reales del DSM y sus correspondencias en el DEM intermedio. Usar la geometría exportada como referencia, aunque el ancho local difiera de 58 m.
- [ ] Generar fuera del juego una franja visual independiente. Conservar el perfil intermedio junto al DSM y llevarlo gradualmente a la altura regional interpolada sobre los triángulos reales.
- [ ] Resolver las horquillas con un único contorno para las zonas solapadas. Conservar las cotas de cada borde y evitar puentes artificiales entre dos niveles de carretera.
- [ ] Recortar únicamente las porciones redundantes en copias visuales derivadas. Compartir vértices o subdivisiones compatibles en los bordes, coordinar las normales y comprobar que la proyección PSX no separe las costuras.
- [ ] Mantener la franja cargada junto a la carretera permanente, sin colisiones ni objetos. Comprobarla con las variantes lejana, elevada y detallada de cada celda.

| Distancia orientativa al eje | Tratamiento |
| --- | --- |
| 0–58 m | DSM existente |
| 58–100 m | Continuación del perfil intermedio |
| 100–165 m | Transición gradual de altura |
| 165–220 m | Empalme con la triangulación regional |
| Más de 220 m | Cordillera original |

**Aceptación** · Comprobar continuidad de bordes con tolerancia propuesta de 1 cm, ausencia de triángulos invertidos, uniones en T y caras coincidentes. Verificar visualmente que la carretera superior tiene terreno debajo durante los cambios de detalle.

### D. Proteger la unión frente al descarte

- [ ] Excluir la franja permanente del descarte Bayer por distancia a cámara. Aplicar el desvanecimiento únicamente donde haya una superficie de respaldo continua y comprobada.
- [ ] Mantener el tramado artístico del posprocesado global. No introducir un corte rígido a 350 m ni dos superficies coplanares.
- [ ] Recorrer las mismas vistas con la cámara a ambos lados del límite de transición. Forzar una demora en la carga de sectores detallados y comprobar que la versión permanente sigue visible.

**Aceptación** · Sin huecos, carreteras flotantes, destellos de profundidad ni apariciones repentinas al subir, bajar o girar la cámara.

## 5. Verificación y despliegue

Ejecutar desde la raíz del repositorio en PowerShell.

```powershell
godot --path game --script res://tests/rally/cdi_corridor_contract.gd
godot --path game --script res://tests/rally/ss04_dem_contract.gd
godot --path game --script res://tests/rally/ss04_ridge_stream_contract.gd
godot --path game --script res://tests/rally/cdi_render_stream_benchmark.gd -- --stage=cdi_stage4 --scenario=fast_180 --duration=60 --warm-runs=3
```

- [ ] Extender las pruebas para comprobar el nuevo empalme y su visibilidad durante la carga. Mantener las comprobaciones de las otras etapas y adaptar las de identidad de malla de SS04 si se usan copias recortadas.
- [ ] Comparar referencia, A, A+B, C y C+D en las mismas cámaras. Documentar qué cambio elimina cada defecto y revisar los resultados de rendimiento en el mismo equipo.
- [ ] Habilitar cada variante únicamente en SS04 y conservar una ruta de retorno al sistema original. Si falla una fase, desactivarla sin retirar la carretera permanente ni modificar la carga de sectores.
- [ ] Validar conduciendo el tramo completo antes de extender la solución a SS01–SS03. Generar cada unión con los datos de su propia etapa y repetir la validación.

### Archivos principales

- [Generador de sectores y alturas regionales](../../../tools/rally/stage_gis/rajuntay_alto/generar_sectores.py)
- [Generador de la carretera permanente](../../../tools/rally/stage_gis/rajuntay_alto/build_cdi_corridor.py)
- [Carga de sectores y asignación de materiales](../../scripts/rally/rally_visual_sector_stream.gd)
- [Material de laderas y taludes](../../shaders/terrain/terrain_near_blend.gdshader)
