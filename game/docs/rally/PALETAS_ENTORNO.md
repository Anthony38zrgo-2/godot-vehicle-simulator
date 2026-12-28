# Paletas de entorno CDI

Editar `game/data/rally/environment_palettes.json` y volver a cargar el tramo. Los perfiles complementan los parámetros del bioma que ya se aplica al terreno. `original` deja esos parámetros intactos.

## Intensidad compartida de SS01 a SS04

Los cuatro tramos usan `andean_autumn_soft`. Cambiar únicamente `blend` en ese perfil y volver a entrar al tramo.

```json
"andean_autumn_soft": {
  "base": "original",
  "target": "andean_autumn",
  "blend": 0.40
}
```

El valor 0 conserva el bioma original, 0.40 aplica un 40 % de Andean Autumn y 1 aplica la paleta completa. Los valores fuera del intervalo se limitan al extremo correspondiente. Para ajustar un solo tramo, duplicar el perfil con otro nombre y asignarlo en `stages`.

Se interpolan los colores en OKLab al cargar el tramo. Cada extremo debe ser un perfil directo, sin mezclar otros perfiles. Los tonos de terreno omitidos heredan el bioma del tramo (incluido el invierno de Ticlio). Los tintes omitidos equivalen a blanco. La mezcla se aplica antes de la iluminación, la nieve y la cuantización PSX.

## Selección del perfil

La primera coincidencia determina el perfil completo, en este orden.

1. Variable de entorno `RALLY_ENV_PALETTE` para pruebas de proceso.
2. `stages` por carpeta de tramo, por ejemplo `cdi_stage4`.
3. `environments` por bioma, por ejemplo `terrain.biome.ticlio_winter` o `terrain.biome.andean_puna`.
4. `rallies` por `event_id`. En tramo suelto se deduce `cdi_rally` de `cdi_stageN`.
5. `original`.

Para probar todo CDI con la nueva paleta y exceptuar SS02, usar estas asignaciones y conservar el bloque profiles.

```json
{
  "stages": { "cdi_stage2": "original" },
  "environments": {},
  "rallies": { "cdi_rally": "andean_autumn" }
}
```

Para crear otra paleta, copiar el perfil andean_autumn con otro nombre. Los colores son sRGB #RRGGBB. En terrain se sustituyen los colores del pastizal y del ichu procedural. Los campos grass_tint, bush_tint y rock_tint multiplican el color de las texturas. distance_tint se aplica progresivamente entre 900 y 4500 m en la cordillera regional antes de la nieve. El blanco es neutro. Los materiales de vegetación nevada conservan su color.

La selección se conecta al cargador de terreno CDI. Los rallies con otros sistemas de materiales requieren integrar el mismo selector.

## Prueba en PowerShell desde la raíz

```powershell
godot --headless --path game --script res://tests/rally/environment_palette_contract.gd
$env:RALLY_ENV_PALETTE = "original"
godot --path game res://scenes/rally/cdi_stage4.tscn
Remove-Item Env:RALLY_ENV_PALETTE
godot --path game res://scenes/rally/cdi_stage4.tscn
```
