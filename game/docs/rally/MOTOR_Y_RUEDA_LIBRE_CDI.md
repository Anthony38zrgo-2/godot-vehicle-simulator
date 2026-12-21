# Motor y rueda libre en CDI

Cada powertrain.json activa el modelo mediante mean_value_engine. Sin el bloque se mantiene el cálculo anterior. Las dimensiones son referencias de simulación por variante, pendientes de contrastar con cada preparación de competición. Todos los volúmenes efectivos de admisión son estimados.

| Perfil | Referencia adoptada | cm³ | Carrera mm | Admisión L |
|---|---|---:|---:|---:|
| Saab 96 | V4 base 1498 | 1498 | 58.86 | 1.6 |
| Fulvia | V4 1.6 HF | 1584 | 75 | 0.85 |
| Amazon | I4 B18 | 1778 | 80 | 2 |
| 356 | Bóxer 4 Carrera 1600 | 1587 | 66 | 0.85 |
| Volga | I4 ZMZ-402 | 2445 | 92 | 3 |
| Mustang | V8 289 | 4727 | 72.9 | 5.5 |
| F100 | V8 FE 360 del perfil F250 | 5899 | 88.9 | 7 |
| Escort | I4 RS2000 | 1993 | 76.95 | 1.4 |
| 911 | Bóxer 6 911/53 | 2341 | 70.4 | 1.2 |
| Alpine | I4 1600, variante asumida | 1565 | 84 | 0.85 |
| Stratos | V6 2.4 | 2418 | 60 | 1.3 |
| Vodka | V4 ficticio, geometría supuesta | 1197 | 54.5 | 1.1 |

La arquitectura es descriptiva. El modelo utiliza cilindrada, carrera y volumen. Usa una curva FMEP común en kPa de 25 + 2u + 0.12u², con u en m/s. El aceite afecta al 55 % de la fricción mediante una aproximación de viscosidad relativa a 90 °C. No modifica la curva del indicador de presión de aceite.

La presión del colector se integra mediante un balance isotermo linealizado con eficiencia volumétrica 0.82 y paso de ralentí. La altitud de current_blend determina la presión atmosférica estándar. Sin altitud se asume nivel del mar. La corrección de altura afecta al bombeo. El modelo conserva el par efectivo a fondo con aceite a 90 °C y sin derating. No simula mezcla ni reducción de potencia por densidad. Los antiguos constant_brake_ratio y variable_drag_ratio se conservan para compatibilidad, quedan sustituidos al activar el modelo.

En el Saab, L solicita o cancela el bloqueo. En parado se aplica inmediatamente. En movimiento se espera sincronía del primario con la velocidad equivalente de la marcha. El HUD indica el estado. Con rueda libre habilitada en marcha hacia delante, el solver limita el impulso acumulado de marcha a valores no positivos en la convención interna. Usa la rama rígida en esa unión, sin el amortiguador torsional del disco. La elasticidad aguas abajo sigue activa. El bit 7 de step_flags requiere recompilar la extensión nativa.

Prueba desde la raíz con Godot y la extensión actualizada

    godot --headless --path game --script res://tests/rally/cdi_engine_braking_contract.gd

Antes de dar por calibrado el modelo, medir caída de RPM y retención en tercera con aceite frío y caliente, comparar mar y altura y verificar el mando del Saab en descenso.
