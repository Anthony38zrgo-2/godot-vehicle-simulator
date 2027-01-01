# Cambios automáticos en rally

Propuesta de diseño e implementación. El modo inicial es **Manual**. El jugador que elija **Automático** podrá salir, acelerar, frenar hasta detenerse y volver a arrancar sin tocar la caja. La selección del sentido de marcha seguirá siendo explícita.

## Opciones → Controles

Una fila fija encima de los encabezados de asignaciones, con un solo punto de foco. Vista inicial propuesta

```text
Transmisión                        [ ● Manual     ○ Automático ]
Acción                                  Teclado         Mando
…
```

- Izquierda y derecha eligen el modo. Aceptar alterna. El ratón selecciona directamente cada segmento. Mostrar la selección mediante texto y marca además del color. Atrás conserva la navegación actual.
- Al entrar, enfocar el selector. Abajo lleva a la primera asignación y arriba desde ambas columnas vuelve al selector. Mantener el desplazamiento por filas completas y excluir el selector del contador de acciones. Bloquearlo durante una reasignación o confirmación.
- Al enfocar Automático, usar el espacio de aviso para explicar «En parado, bajar marcha selecciona R y subir vuelve a 1.ª». Priorizar errores y confirmaciones. Traducir también al inglés en los catálogos de interfaz.
- Guardar al cambiar. La preferencia es global para todos los coches y dispositivos. Conservar las asignaciones de subir y bajar marcha en ambos modos. Restaurar las asignaciones conserva el modo elegido.
- Mantener el atajo existente `Toggle Transmission`. Propuesta para evitar cambios accidentales permanentes — el atajo solo afecta al tramo en curso. Al reiniciar o cargar otro tramo se aplica de nuevo el modo guardado. Identificar la acción como «Alternar transmisión (tramo)».

## Comportamiento en pista

| Situación en automático | Respuesta |
| --- | --- |
| Parrilla o reinicio en N | Preparar 1.ª al habilitar la conducción, respetando la retención de salida y el embrague. Permitir arrancar solo con gas. |
| Aceleración | Subir una marcha por vez hasta la última disponible. |
| Frenada o pérdida de velocidad | Reducir progresivamente hasta 1.ª. Al detenerse, conservar 1.ª y desacoplar el embrague cuando corresponda. Frenar nunca selecciona R. |
| Bajar marcha desde 1.ª o N | Pedir R solo por pulsación nueva, con velocidad horizontal inferior a 3 km/h y acelerador suelto. Ignorar la petición fuera de esas condiciones, sin dejarla pendiente. |
| En R | El acelerador mueve el coche hacia atrás. Mantener R aunque el motor suba de vueltas. Subir marcha vuelve a 1.ª con las mismas restricciones de velocidad y gas. |
| Pulsar subir o bajar circulando hacia delante | Ignorar la petición manual en automático. No introducir un tercer modo semiautomático. |
| Alternar el modo en movimiento | Conservar la marcha y terminar cualquier cambio en curso. Cancelar peticiones de reversa pendientes. Al activar automático en N a velocidad, elegir una relación compatible con la velocidad de avance y el límite de RPM. Si retrocede, esperar a que se detenga. |

El embrague automático sigue siendo una ayuda independiente. Respetar el pedal de embrague y el freno de mano del jugador. Al derrapar, saltar o bloquear ruedas, evitar cambios provocados por un pico aislado de RPM. Mantener intactas las relaciones, los tiempos de caja, los daños y las particularidades de cada coche.

## Implementación por etapas

1. **Preferencia y menú.** En `scripts/input/input_bindings.gd`, añadir el booleano opcional `automatic_transmission` junto a `actions` en el archivo de usuario de versión 1. Ausencia o tipo inválido equivale a manual. Conservarlo en todas las escrituras, incluidas reasignaciones. Reutilizar el guardado temporal y confirmar el cambio solo si tiene éxito. Ante error, mostrar aviso y mantener la selección anterior. En `ui/screens/main_menu/controls_view.gd` crear la fila con los estilos existentes. Adaptar el foco inicial y los enlaces de `options_view.gd`. Añadir textos en `data/ui/i18n/{es,en}.json`.
2. **Aplicación al jugador.** En `scripts/rally/rally_escort_vehicle.gd` extraer un setter idempotente que sincronice vehículo, `powertrain_model` y `driving_assistance_state`. Usarlo desde el atajo y desde la inicialización del jugador después de cargar la configuración del coche. Reaplicarlo al reiniciar el tramo, sin sobrescribir el atajo cada fotograma ni afectar a rivales. Verificar la telemetría existente.
3. **Salida y sentido.** En `scripts/rally/rally_vehicle_input_controller.gd` mantener intacto el recorrido manual. En automático, resolver las órdenes explícitas de sentido antes del arranque en N. Reutilizar `_can_select_reverse()` y la zona muerta del gas. El método `vehicle.shift()` bloquea las órdenes automáticas, por lo que hace falta una petición específica validada que use `powertrain_model.set_gear()`. Comprobar la retención de salida durante el acople en pendiente.
4. **Cambios hacia delante.** En `scripts/physics/vehicle_simulation.gd` acotar `_update_automatic_shift()` a marchas positivas y fase `idle`. Retirar la selección de primera basada en el giro de una sola rueda. Evitar que el neutro transitorio se interprete como arranque. Usar `request_shift()` y una sola decisión por ciclo, con tiempo de simulación independiente de los subpasos.
5. **Calibración.** Partir de los umbrales existentes de subida al 70 % o 90 % del régimen máximo según demanda de gas y reducción al 34 %. Medir por coche. Antes de reducir, proyectar las RPM con la relación destino y rechazar el exceso de régimen. Probar una espera inicial de 0,4 s tras completar un cambio y exigir demanda sostenida para evitar oscilaciones. Permitir reducciones necesarias al frenar fuerte. Ajustar con registros de marcha, RPM, gas, velocidad, contacto y patinaje.

Las rutas son relativas a `game/`. Quedan fuera de esta entrega el rediseño del HUD, las modificaciones de cajas individuales y los cambios de clasificación por ayudas.

## Criterios de aceptación

- **Persistencia.** Perfil nuevo, antiguo o con valor inválido abre en Manual. Elegir Automático, reasignar una tecla, restaurar asignaciones, cerrar y abrir el juego conserva Automático. Simular fallo de escritura y verificar que el selector revierte.
- **Menú.** Recorrer selector, ambas columnas, restaurar y volver con teclado y mando. Comprobar clic, cambio de idioma, captura de teclas y textos completos a 1280×720 y 1920×1080.
- **Integración.** Probar salida desde N, parada y nueva salida, última marcha, frenada fuerte, cambio de coche, reinicio y atajo durante un cambio. Verificar que en R nunca sube automáticamente y que a 3 km/h o más no invierte el sentido. Comprobar que una orden rechazada no se ejecuta después.
- **Regresión.** Añadir contratos para la preferencia y la conducción automática en `tests/rally/`. Ejecutar también `manual_reverse_contract.gd`, `reverse_controls_contract.gd`, `auto_clutch_progression_contract.gd` y `saab_freewheel_clutch_contract.gd`. Comparar decisiones a 120 y 240 Hz.
- **En pista.** Validar en asfalto y tierra con tracción delantera, trasera e integral, incluyendo el Saab con rueda libre. Ensayar pendiente, horquilla, salto y derrape. Comprobar que a gas y carga estables no alterna repetidamente entre dos marchas y que no se queda al corte con una marcha superior disponible.
