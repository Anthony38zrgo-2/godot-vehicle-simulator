# Desgaste, temperatura y pinchazos de los neumáticos

**Plan preliminar · 24 de diciembre de 2026 · Pendiente de implementación y calibración**

## Objetivo de conducción

Una goma muy gastada debería perder temperatura más rápido al terminar una serie de curvas y ofrecer menos protección frente a piedras y baches. El conductor tendría que poder prolongar su vida eligiendo una trazada limpia, moderando la deriva y reduciendo la velocidad en zonas rotas. Alcanzar un porcentaje de desgaste nunca bastaría por sí solo para provocar un pinchazo.

El primer caso de estudio será el compuesto `gravel_normal` en Caminos del Inca. Todos los valores propuestos son hipótesis de calibración. Se probará cada fase por separado antes de combinar sus efectos.

## Punto de partida

- [Modelo térmico](../../scripts/physics/thermal_model.gd). Cada rueda tiene tres zonas de banda, una carcasa y un volumen de gas. El trabajo de fricción aumenta `wear_fraction`. El desgaste ya penaliza el agarre, pero las propiedades térmicas permanecen fijas.
- [Compuestos](../../data/tires/rally_compounds.json). En gravilla seca la banda tiene 4.500 J/K en total, repartidos entre tres zonas. La carcasa tiene 18.000 J/K y el gas 2.200 J/K. La pérdida directa de agarre por desgaste alcanza el 25 % con exponente 1,6.
- [Impactos de rueda](../../scripts/rally/rally_escort_vehicle.gd). Los golpes directos pueden iniciar una fuga. Los 19 perfiles base usan 7,5 m/s para pinchazo y 13,5 m/s para corte. Son velocidades efectivas del impacto, independientes de la velocidad indicada en el velocímetro.
- [Inventario](../../scripts/rally/rally_tire_inventory.gd). El estado individual permite conservar desgaste y fugas. El modelo térmico ya deteriora la carcasa al circular con una pérdida de presión del 85 % o superior.

## Fase 1. Retención y generación de calor

Usar `w = clamp(wear_fraction, 0, 1)` por neumático como aproximación a la fracción de dibujo consumida. El proyecto no mide directamente el espesor restante en milímetros. Mantener la configuración base inmutable y calcular los valores efectivos en cada actualización térmica.

| Magnitud | Ley inicial | Nueva | 50 % de desgaste | 100 % de desgaste |
|---|---|---:|---:|---:|
| Capacidad de la banda | `C₀ × (1 − 0,45w)` | 4.500 J/K | 3.488 J/K | 2.475 J/K |
| Potencia de referencia de flexión de los tacos | `P₀ × (1 − 0,75w)` | 800 W | 500 W | 200 W |
| Conductancia entre banda y carcasa | `G₀ × (1 + 0,30w)` | 60 W/K | 69 W/K | 78 W/K |

1. Dividir la capacidad efectiva entre las tres zonas. La reducción de masa térmica acelera tanto el calentamiento superficial durante una derrapada como el enfriamiento posterior. Por sí sola no modifica la temperatura de equilibrio con flujos constantes.
2. Aplicar el factor de flexión a `p_block` antes de repartir la potencia entre banda y carcasa. Así se reduce la generación de calor cuando queda menos dibujo.
3. Usar la misma conductancia efectiva en ambos lados del intercambio. El calor que pierde la banda debe llegar a la carcasa y viceversa. Una carcasa caliente puede sostener la temperatura de una banda fría.
4. Conservar inicialmente las capacidades de carcasa y gas, el calor por deslizamiento, la amortiguación radial, la convección y la curva de agarre por desgaste. Evitar saltos de temperatura al actualizar el desgaste.

**Validación.** Comparar ruedas con 0, 25, 50, 75, 90 y 100 % de desgaste desde el mismo estado térmico. Repetir una recta sin deslizamiento, curvas enlazadas, una derrapada seguida de enfriamiento y una pasada con agua. Registrar temperaturas por zona, carcasa, gas, presión y tiempo de retorno a la ventana óptima. Con la banda más caliente que el entorno y la carcasa, comprobar que el enfriamiento inicial se acelera con el desgaste. Verificar el balance energético con intercambio exclusivamente interno.

## Fase 2. Vulnerabilidad proporcional ante golpes

Conservar los umbrales de cada vehículo en `damage.json`. En `_apply_wheel_impacts`, ajustar únicamente los límites de pinchazo y corte al evaluar un impacto directo. Mantener la detección de picos para evitar contabilizar varias veces el mismo golpe.

| Desgaste | Pinchazo de banda con límite base de 7,5 m/s | Corte de banda con límite base de 13,5 m/s |
|---|---:|---:|
| 0 % | 7,50 m/s | 13,50 m/s |
| 50 % | 6,75 m/s | 12,83 m/s |
| 90 % | 6,15 m/s | 12,29 m/s |
| 100 % | 6,00 m/s | 12,15 m/s |

La reducción máxima propuesta es del 20 % para pinchazos y del 10 % para cortes, proporcional a `w`. Atenuarla en golpes de flanco. Antes de emplear `lateral_fraction`, verificar que la dirección del golpe distingue adecuadamente la zona afectada. Conservar el tratamiento de parachoques, llantas, alineación y frenos.

**Validación.** Repetir impactos justo por debajo y por encima de cada umbral. Un golpe efectivo de banda de 6,5 m/s debería dejar intacta una goma nueva y abrir una fuga lenta en otra al 90 %. Comprobar que un golpe transmitido solo por la carrocería no produce una fuga y que un nuevo daño nunca reduce una fuga existente.

## Fase 3. Deterioro acumulado y microperforaciones

Añadir `tread_integrity_loss` por neumático físico, entre 0 y 1. Separar el daño acumulado de la fuga activa y del fallo de carcasa. La exposición adicional comienza progresivamente al final de la vida útil.

```text
activación = smoothstep(0,70; 1,00; w)²
incremento = activación × (daño abrasivo + daño por impacto)
```

La activación alcanza aproximadamente el 6,7 % al 80 % de desgaste, el 54,9 % al 90 % y el 100 % al agotarse el dibujo. Es un multiplicador del daño, no una probabilidad de pinchazo.

- **Abrasión.** Integrar la energía disipada por deslizamiento en contacto con el terreno. Calibrar el daño por julio según superficie. Revisar el riesgo de penalizar dos veces la misma energía, que ya alimenta el desgaste ordinario.
- **Impactos.** Aprovechar los impulsos del [solver de suspensión](../../scripts/physics/unsprung_suspension_rig.gd), la velocidad de cierre y la deformación radial. Descontar el apoyo sostenido y consolidar cada golpe en un solo evento. Una curva larga con gran transferencia lateral debe poder recorrerse sin daño de impacto.
- **Agravantes por estudiar.** Presión insuficiente, daño térmico y aplastamiento contra la llanta. Añadirlos de uno en uno tras medir el modelo básico. Evitar duplicar golpes ya procesados en la fase 2.
- **Fugas.** Al agotarse la integridad, ensayar una microfuga de 0,0025 por segundo y hasta 0,0075 por segundo si el daño se agrava. Reutilizar `leak_per_second` y `pressure_loss_fraction`. Mantener las fugas actuales de 0,045 y 2,0 por segundo para impactos severos.

El daño continuo se integrará por energía y los golpes por evento. Evitar sorteos por fotograma y nuevas consultas de colisión. Quedan por determinar la tasa de daño por julio, el umbral de severidad de un golpe y la exposición necesaria para agravar una fuga.

### Persistencia y asistencia

Guardar la integridad con la identidad del neumático en `TIRE_STATE_KEYS`, inventario, repuestos y restauración entre etapas. Leer partidas anteriores con daño de integridad inicial cero. Una rotación de ruedas conserva el estado. Una goma nueva comienza sin daño.

Una reparación debe sellar la fuga sin devolver dibujo. Definir una referencia de daño al reparar o un umbral de nueva perforación que exija exposición adicional. Evitar que el mismo daño abra de nuevo la fuga en el siguiente paso. Revisar por separado la coherencia con el [modelo de resistencia de los rivales](../../scripts/rally/rally_endurance_model.gd).

**Validación.** Comparar dos recorridos con la misma goma al 92 %, uno conservador y otro con derrapes y golpes. Medir kilómetros hasta la primera fuga, causa y presión restante. Verificar que detenerse no acumula daño adicional, que una fuga activa continúa perdiendo presión y que guardar, rotar, reparar y volver a montar conserva el estado correcto.

## Criterios para decidir la calibración

- Reproducir el comportamiento de referencia con neumáticos nuevos y con los efectos desactivados. Usar valores neutros en compuestos que aún no declaren estos parámetros.
- Registrar por rueda desgaste, energía disipada, temperatura, agarre térmico y por desgaste, impulsos, daño acumulado y origen de la fuga. Comparar la penalización conjunta antes de cambiar la curva de agarre existente.
- Repetir los mismos perfiles de energía e impactos con distintos pasos de integración para detectar dependencias de la frecuencia. Mantener la cadencia de física y contactos del proyecto.
- Validar primero en gravilla seca y después en asfalto, tierra, arena y mojado. Incluir un coche de tracción delantera y uno de motor trasero para distinguir desgaste por eje de daño por impacto.
- Aceptar la calibración cuando cuidar la goma permita prolongar su uso y los fallos se puedan explicar mediante la telemetría. No fijar una distancia obligatoria de pinchazo.

## Referencias térmicas

La relación entre espesor de goma, masa térmica y generación de calor se describe en [Izze Racing, Influence of Temperature on Tire Grip](https://izzeracing.com/products/ewExternalFiles/Izze_Racing_White_Paper_Tire_Temperature.pdf). La separación térmica entre banda y carcasa también aparece en [Tire Model with Temperature Effects for Formula SAE Vehicle](https://www.mdpi.com/2076-3417/9/24/5328). Los coeficientes y umbrales propuestos en este plan requieren validación propia para los neumáticos del simulador.
