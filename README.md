# Rust Godot Vehicle Simulator

## Voces del copiloto

Las voces de referencia en español e inglés provienen de *Colin McRae Rally 2.0* (CMR2). Se usan como **placeholders temporales** durante el desarrollo y se prevé sustituirlas por grabaciones propias antes de la distribución.

Los bancos de voz se incluyen en `game/sounds/banks/pacenotes/cmr2/`, en las carpetas `es/` y `en/`. Las 59 grabaciones inglesas proceden de `englishspeech.bfl`. Al extraerlas se respetan las posiciones del índice original, incluida la entrada vacía de `cut.wav`.

El idioma predeterminado es ENG. La voz sigue el idioma elegido en Opciones. Si el banco inglés falta o está incompleto, el copiloto usa el banco español sin cambiar el idioma de la interfaz.
