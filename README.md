# Rust Godot Vehicle Simulator

## Voces del copiloto

Las voces de referencia en español e inglés provienen de *Colin McRae Rally 2.0* (CMR2). Se usan como **placeholders temporales** durante el desarrollo y se prevé sustituirlas por grabaciones propias antes de la distribución.

Los bancos de voz se incluyen en `game/sounds/banks/pacenotes/cmr2/`, en las carpetas `es/` y `en/`. Las 59 grabaciones inglesas proceden de `englishspeech.bfl`. Al extraerlas se respetan las posiciones del índice original, incluida la entrada vacía de `cut.wav`.

El idioma predeterminado es ENG. La voz sigue el idioma elegido en Opciones. Si el banco inglés falta o está incompleto, el copiloto usa el banco español sin cambiar el idioma de la interfaz.

## Auditoría de procedencia y créditos de recursos

Inventario de desarrollo para preparar los créditos de publicación. Incluye recursos presentes aunque estén desactivados o sean provisionales. La inclusión en el paquete final y los permisos de distribución se revisan por separado. Las licencias de las fichas corresponden a la consulta actual. Conservar la licencia de la descarga, la versión original y cualquier autorización por escrito.

### Prioridades antes de publicar

1. **Lotus Cortina excluido del juego y de la distribución.** Se conserva su ficha como antecedente de desarrollo. Comprobar que el paquete final excluya la escena, las variantes y los recursos exclusivos del coche. Para el **Volvo Amazon** se está buscando un modelo de reemplazo con licencia libre.
2. **Audio provisional.** Los audios de Gran Turismo 3, Colin McRae Rally y Rush Rally 3 son placeholders de desarrollo. Sustituirlos antes de publicar. Revisar por separado la música, los gráficos y los demás recursos de terceros.
3. **Procedencia incompleta.** Revisar el modelo original del Porsche 911, las fotografías sin autor identificado y los permisos del vídeo de DR.Racing. Quedan pendientes también los fondos, controles, vehículos estacionados y texturas del terreno.
4. **Integridad.** Hay 19 coches y 18 manifiestos visuales. El manifiesto del Opel se recuperó para la auditoría desde Git y sus cinco hashes coinciden. Coinciden 17 de 18 chasis y las 72 ruedas comprobadas. El [911](game/assets/rally/porsche_911_24s/manifest.json) declara `5e11697644307f8af2ee12a1e2f2962b0b530391099f8193139f259fc5db4744`, pero el GLB local da `179a6ac88ea43677c8532ff7f793ee8b959341d0a7de0952a023f8d5d9858b1e` (SHA-256). El hash declarado coincide con la revisión `8b95e156`. El GLB cambió en `baa419fa` al revisar cristales, máscaras y bajos. Validar esa modificación antes de actualizar el registro.

### Coches, ruedas y pinturas

Cada nombre enlaza la evidencia local. **✓** indica que el identificador de la descarga local coincide con la ficha de Sketchfab. Los otros enlaces a modelos son atribuciones propuestas por coincidencia de título, carpeta y tipo de archivo. En los mods KN5 se transcribe el autor del `ui/ui_car.json` local. Las referencias anteriores permiten rastrear piezas reutilizadas sin atribuirles automáticamente la carrocería actual.

| Vehículo | Procedencia, autores y modificaciones |
|---|---|
| [Fiat 131 Abarth](game/assets/rally/fiat_131_abarth/manifest.json) | [1965-2002 Rally Cars](https://sketchfab.com/3d-models/1965-2002-rally-cars-2146acc1e3de409baf46d03a070d0526) de DisneyCars · [CC Attribution](https://creativecommons.org/licenses/by/4.0/), Fiat 131.fbx. Retrovisores del Saab. KN5 anterior de s3r1u5. |
| [Ford Escort RS2000](game/assets/rally/ford_escort_rs2000_1971/manifest.json) | [1973 Ford Escort RS1600](https://sketchfab.com/3d-models/1973-ford-escort-rs1600-c4704ffc903e483890fdaec4e3c603c3) de DisneyCars · [CC Attribution](https://creativecommons.org/licenses/by/4.0/) ✓. OBJ de 1973, ruedas de la versión previa. Antecedentes RS1800 del paquete de DisneyCars y KN5 de ABB Creations y BJ911. |
| [Ford F-100](game/assets/rally/ford_f100_1970/manifest.json) | El manifiesto solo identifica las ruedas compartidas. Candidato local para la carrocería `1488102682_ford_f100_1970/sadler.dff`, junto a `Ford_F100_1970_verde.glb`. Confirmar autor y conversión. |
| [Ford Mustang 1967](game/assets/rally/ford_mustang_1967_289_2v/manifest.json) | [Palomino Special '67 - Low Poly model](https://sketchfab.com/3d-models/palomino-special-67-low-poly-model-8419d645064e4b1699d970375e1c3cc7) de Daniel Zhabotinsky · [CC Attribution](https://creativecommons.org/licenses/by/4.0/) ✓. Adaptación de `PalominoSpecial67.blend`. |
| [GAZ-24 Volga](game/assets/rally/gaz_24_24_volga/manifest.json) | [1971 GAZ-24 Volga (LP)](https://sketchfab.com/3d-models/1971-gaz-24-volga-lp-784ffea507354f70adf94d7fe0fd4b2a) de KrStolorz (Krzysztof Stolorz) · [Free Standard](https://sketchfab.com/licenses) ✓. Conversión del BLEND de 1971. |
| [Lancia Fulvia](game/assets/rally/lancia_fulvia/manifest.json) | [Sanremo '70 - Low poly model](https://sketchfab.com/3d-models/sanremo-70-low-poly-model-b2261c471645417a8b7e5882d541c248) de Daniel Zhabotinsky · [CC Attribution](https://creativecommons.org/licenses/by/4.0/). `CAR_FIDA_SANREMO.fbx` y ruedas compartidas. Anteriores Rally Trophy car_13, KN5 de Velo y Matteo Costanzo y FBX de DisneyCars. |
| [Porsche 911 2.4 S](game/assets/rally/porsche_911_24s/manifest.json) | Adaptado de un mod de Re-Volt, Porsche 911 2.0 (901), paquete RVGL `90120/cars/90120/body.prm`. El readme del mod acredita a Mladen007 y menciona reutilización con crédito. **Se desconoce el origen exacto de la malla original.** |
| [Vodka V4](game/assets/rally/vodka-v4/manifest.json) | [Ukrainer '79 - Low poly model](https://sketchfab.com/3d-models/ukrainer-79-low-poly-model-7129af29b710479ca62cd5376fbc4aa4) de Daniel Zhabotinsky · [CC Attribution](https://creativecommons.org/licenses/by/4.0/). Adaptación de `zaz_968.fbx` y ruedas compartidas. |
| [VW Golf Mk1](game/assets/rally/vw_golf_mk1/manifest.json) | [1974 Volkswagen Golf Mk1 (LP)](https://sketchfab.com/3d-models/1974-volkswagen-golf-mk1-lp-2193b76ebc66474a8dac01242014c911) de KrStolorz (Krzysztof Stolorz) · [Free Standard](https://sketchfab.com/licenses). Fuente local `Volkswagen Golf Mk1 (LP).blend`. |
| [Alfa Giulia GTA](game/assets/rally/rt/rt-alfa-giulia-gta/manifest.json) | Alfa Romeo GTV 1750 1968 de ABB Creations, `alfa_gta_2000_rhd.kn5`. |
| [Alpine A110](game/assets/rally/rt/rt-alpine-a110/manifest.json) | [1963 Alpine Renault A110 (LP)](https://sketchfab.com/3d-models/1963-alpine-renault-a110-lp-3e484a40d9be49d5b6f94c259b88c9be) de KrStolorz (Krzysztof Stolorz) · [Free Standard](https://sketchfab.com/licenses) ✓. Carrocería, habitáculo y detalles del BLEND, ruedas conservadas. [Faros generados con OpenAI ImageGen](tools/assets/alpine/a110_lenses.png), [proyección UV y montaje](tools/rebuild_alpine_body.py). Rally Trophy car_19 es un antecedente. |
| [Fiat Abarth 1000](game/assets/rally/rt/rt-fiat-abarth-1000/manifest.json) | Abarth Fiabusa 2017, Legion, `fiabusa.kn5`. |
| [Lancia Stratos](game/assets/rally/rt/rt-lancia-stratos/manifest.json) | [1965-2002 Rally Cars](https://sketchfab.com/3d-models/1965-2002-rally-cars-2146acc1e3de409baf46d03a070d0526) de DisneyCars · [CC Attribution](https://creativecommons.org/licenses/by/4.0/), Lancia Stratos.fbx y textura `lancia_stratos_alta.png`. Espejos del Saab. Anteriores car_21 y KN5 de [AC Cars Reworked](https://www.facebook.com/ACCarsReworked/). |
| [Lotus Cortina](game/assets/rally/rt/rt-lotus-cortina/manifest.json) | **Excluido del juego y de la distribución.** Referencia histórica de [1965 Ford Lotus Cortina (MK1)](https://sketchfab.com/3d-models/1965-ford-lotus-cortina-mk1-9f58e86154444546a65ada197077a31b) de Ddiaz Design · [CC Attribution-NonCommercial-ShareAlike](https://creativecommons.org/licenses/by-nc-sa/4.0/). Coincidencia con `1965-ford-lotus-cortina-mk1/source/FINAL_MODEL_65/FINAL_MODEL_65.fbx`. Anterior car_3. |
| [Mini Cooper S](game/assets/rally/rt/rt-mini-cooper-s/manifest.json) | [Lasley '67 - Low poly model](https://sketchfab.com/3d-models/lasley-67-low-poly-model-1269720ec7b84c899eac77c1d325141e) de Daniel Zhabotinsky · [CC Attribution](https://creativecommons.org/licenses/by/4.0/). `lasley67.fbx`. Anterior car_1. |
| [Opel Kadett](game/assets/rally/rt/rt-opel-kadett) | Rally Trophy de Bugbear, `car_15.bzf` y `driver1.bzf`. El manifiesto retirado en `829cb31a` coincide por SHA-256 con el chasis y las cuatro ruedas actuales. Consultar con `git show 829cb31a^:game/assets/rally/rt/rt-opel-kadett/manifest.json`. |
| [Porsche 356B](game/assets/rally/rt/rt-porsche-356b-2000gs/manifest.json) | Exterior 356A de [assettodrive.net](http://www.assettodrive.net), `porsche_356_coupe.kn5`. El BLEND de referencia 356B T6 acredita a sharpo y Bugbear. Audio de KittX. |
| [Saab 96 V4](game/assets/rally/rt/rt-saab-96-v4/manifest.json) | Vulcar Swedish Pack, Zinger de [Calvin.linardi](https://gtaforums.com/topic/937295-calvinlinardis-underground-bunker/), `zinger.dff`. Ruedas de la revisión anterior. KN5 previo de Blaze. |
| [Volvo Amazon](game/assets/rally/rt/rt-volvo-amazon/manifest.json) | **En búsqueda de reemplazo con licencia libre.** Modelo actual Volvo Amazon 1968 de **Flinta**, motor acreditado a Salim. Adaptación del mod GTA SA `oceanic.dff`. El readme pide permiso para otro juego. KN5 previo de [MacedoSTI](https://patreon.com/macedosti). |

- **Ruedas de F-100, Fulvia y Vodka V4** — [Hello Neighbor Old Wheel](https://sketchfab.com/3d-models/hello-neighbor-old-wheel-835de83adf5947caa1ed9e4a02f2ccab) de VoltZps · [CC Attribution](https://creativecommons.org/licenses/by/4.0/). El propio publicador identifica el recurso como procedente de Hello Neighbor Alpha 1 y 2. Confirmar derechos del original.
- **Acabado común** — ajuste de geometría y escala, conversión a GLB, texturas PSX, máscaras de pintura y reflejos según vehículo. Las 16 pinturas comparten [catálogo](game/data/vehicles/liveries.json) y [mapas](game/assets/rally/liveries/). Revisar también las piezas y texturas de daño heredadas.
- **Datos técnicos** — [perfiles de vehículos](game/data/vehicles/), archivos HISTORICAL_PROVENANCE.json, [Open Formula para el Escort](game/data/vehicles/ford-escort-rs2000/OPEN_FORMULA_PROVENANCE.json), [recetas de Rally Trophy](tools/rally_trophy/recipes/) y [tiempos de referencia](game/docs/rally/ai_simulation/README.md). Son fuentes de parámetros e historia, independientes de la licencia de mallas y sonidos.

### Escenarios, cartografía y vegetación

| Grupo | Evidencia y créditos |
|---|---|
| Mapas de etapas | **Contains modified Copernicus Sentinel data 2026**. Escena `S2B_18LUN_20260807_0_L2A`, EPSG:32718. El [manifiesto](game/ui/assets/stage_maps/manifest.json) relaciona cuatro trazados y sus inversos. |
| Rajuntay y Ticlio | [SS01](game/assets/rally/cdi_stage1/manifest.json), [SS02](game/assets/rally/cdi_stage2/manifest.json), [SS03](game/assets/rally/cdi_stage3/manifest.json), [SS04](game/assets/rally/cdi_stage4/manifest.json). Ejes CSV, BLEND y perfiles por tramo. [Procesamiento GIS](tools/rally/stage_gis/). Documentar por separado la procedencia del modelo de elevación y los ejes. |
| Suelos y nieve | Raura gravel / Rajuntay PS1, asfalto estepa y nieve Ticlio. [Correspondencia de texturas](game/assets/rally/cdi_stage1/puna_seca/fuentes.txt) y [paleta](tools/rally/stage_gis/rajuntay_alto/preparar_paleta_estepa.py). Los nombres Kenya y Greece son pistas, falta identificar el paquete original. |
| Vegetación | [Grass pack (lowpoly, game-ready)](https://sketchfab.com/3d-models/grass-pack-lowpoly-game-ready-422f42f618d342c6958b02613dc57403) de LOLIPOP · [CC Attribution](https://creativecommons.org/licenses/by/4.0/). [Archivo y SHA-256](game/assets/rally/grass/manifest.json). Stylized Grass, © 2023 StayAtHomeDev, [MIT](game/assets/rally/cdi_stage1/vegetacion/stylized_grass/license.txt). [Conversión de vegetación](tools/rally/stage_gis/rajuntay_alto/generar_vegetacion.py). Falta completar ichu, arbustos y horizontes. |
| Público, animales y rocas | [Índice](game/assets/rally/cdi_stage1/props/index.json) y [conversor](tools/rally/stage_gis/rajuntay_alto/generar_props.py). Sprites CDI Argentina y ani_*, paquetes `low-poly-rock-pack/source/rock_pack.fbx` y `low-poly-stones/Stones.FBX`. Autores pendientes. |
| Edificaciones y utilería | [Catálogo de casas andinas](game/assets/rally/CDI/casas_andinas/catalog_manifest.json), [señalética](game/assets/rally/CDI/senaletica/), [construcciones](game/assets/rally/cdi_stage4/construcciones/), [monumentos](game/assets/rally/cdi_stage4/monumentos/) y [bus, cargo, truck, van](game/assets/rally/cdi_stage4/parked/). Confirmar autores de las fuentes. |
| Cielos | Tropospheric Boxes de Hsyenoh05, cubos adaptados a 512 px. [Procedencia](game/assets/weather/tropospheric/PROVENANCE.json) y [permiso incluido](game/assets/weather/tropospheric/LICENSE.txt). |
| Taller | [Toolbox de Jerovdl](https://sketchfab.com/3d-models/toolbox-crafted-by-jerovdl-dfef238ad2ef41ec80f97e6d5251ffd1), ficha candidata CC BY. [Registro local](game/assets/rally/service/toolbox/README.md) del ZIP sin licencia adjunta y variaciones de material. |

<details>
<summary>Descargas locales identificadas sin vínculo confirmado con los escenarios</summary>

Estos ZIP aparecen en la biblioteca de trabajo. Comprobar su uso antes de incluirlos en los créditos finales.

- [Casa Dúplex](https://sketchfab.com/3d-models/casa-duplex-b4bad95a3ac3459ca61632dfb19a49dd) de alecsvaldez · [CC Attribution](https://creativecommons.org/licenses/by/4.0/)
- [Casa Tipo Semi Residencial](https://sketchfab.com/3d-models/casa-tipo-semi-residencial-4431db9690aa4d6ea23f50b8fdfa0cd3) de alecsvaldez · [CC Attribution](https://creativecommons.org/licenses/by/4.0/)
- [Edificio multifamiliar](https://sketchfab.com/3d-models/edificio-multifamiliar-afff4fd9e05549f6b1d5668b9eb36af7) de alecsvaldez · [CC Attribution](https://creativecommons.org/licenses/by/4.0/)
- [Concrete bags and pallet](https://sketchfab.com/3d-models/concrete-bags-and-pallet-3c66c95bfbf4469186696b133e930f48) de neverfollow81 · [CC Attribution](https://creativecommons.org/licenses/by/4.0/)

</details>

### Audio, voces y música

**Uso provisional.** Todos los bancos, voces y efectos de GT3, CMR2, CMR04 y Rush Rally 3 se documentan como placeholders. Esta clasificación se refiere al audio.

| Uso | Procedencia y evidencia |
|---|---|
| Copiloto | Colin McRae Rally 2.0, 59 WAV por idioma. [Español](game/sounds/banks/pacenotes/cmr2/es/provenance.json) e [inglés](game/sounds/banks/pacenotes/cmr2/en/provenance.json). Sustitución prevista. |
| Motores y escapes | Gran Turismo 3: A-Spec. Los coches del juego y los donantes de sonido pueden diferir. Ver bancos más abajo. Porsche 356B, `Porsche356bT6CoupeFTC_v30.rtp`, KittX, [manifiesto](game/sounds/banks/engine/rt-porsche-356b-2000gs/manifest.json). |
| Efectos compartidos | [Procedencia por archivo](game/sounds/banks/commons/bank_manifest.json). Rush Rally 3, Colin McRae Rally 2, Ferrari F2002 Sound Mods Ver-D, WRC Evolved, mod Porsche 356A 1600GS Carrera GT, Formula90s v10-v2-bank y grabaciones aportadas. Fuera del manifiesto quedan `rain_ambience_loop.wav` y `watersplash_1/2.wav` (aportados y procesados en `024946ea`), además de `whinehi.wav` y `whinelo.wav` de procedencia pendiente. |
| Superficies | [Manifiesto de superficies](game/sounds/banks/surfaces/manifest.json). Colin McRae Rally 04 (surfaces.big), CMR2 (surface.bfl, grupo 29 para madera y bucles heredados), art of rally (gravel3 para grava, tierra y arena, grass2 para hierba). [Impactos de arena sintetizados](game/sounds/banks/surfaces/synthetic/manifest.json) con [generador](tools/audio/synthesize_sand_impact.py). |
| Menú | [Mekalopolis y Skylab 9000](game/sounds/music/menu/) conservan los nombres de origen 1-05 y 1-12. Posible correspondencia con [Unreal Tournament 3, Jesper Kyd y Rom Di Prisco](https://open.spotify.com/intl-ja/album/256LVulHWISPd51J9PtoYI). Confirmar las grabaciones y los créditos por pista. `the_course.mp3` indica `03. The Course.mp3`, álbum y autor pendientes. |
| Pausa y resultados | `garage_theme.mp3` lleva etiquetas DM-Tempest2, UT 2004 OST. `results_theme.ogg` sigue presente por compatibilidad, sin autor identificado. [Gestor de música](game/scripts/audio/rally_music_manager.gd). |
| Sonidos sin ficha | [Interfaz](game/sounds/ui/), [servicio](game/sounds/rally_service/) y [salida](game/sounds/rally_start/). Rastrear Beeps, Clicks, WindowOpen/Close, smallmedkit1, go_horn y ready_click. Revisar también `game/scripts/audio/audio.rar` antes de empaquetar. |
| Implementación | [Procedencia de presentación y audio](game/docs/rally/PRESENTATION_AUDIO_PROVENANCE.json), referencias de open-formula. El origen del código se documenta aparte de las muestras. |

<details>
<summary>Bancos GT3 y vehículos asociados según sus manifiestos</summary>

| Banco | Identificador declarado | Fuente declarada |
|---|---|---|
| [civic-sir-ii](game/sounds/banks/gt3-bank/civic-sir-ii/manifest.json) | `rt-fiat-abarth-1000` | Gran Turismo 3: A-Spec USA v1.10 |
| [civic-type-r](game/sounds/banks/gt3-bank/civic-type-r/manifest.json) | `rt-alfa-giulia-gta` | Gran Turismo 3: A-Spec USA v1.10 |
| [fiat-131-abarth](game/sounds/banks/gt3-bank/fiat-131-abarth/manifest.json) | `fiat_131_abarth` | Gran Turismo 3: A-Spec, 33406 |
| [mini-cooper](game/sounds/banks/gt3-bank/mini-cooper/manifest.json) | `rt-mini-cooper-s` | Gran Turismo 3: A-Spec USA v1.10 |
| [motor-sport-elise](game/sounds/banks/gt3-bank/motor-sport-elise/manifest.json) | `rt-lotus-cortina` | Gran Turismo 3: A-Spec USA v1.10 |
| [mx-5](game/sounds/banks/gt3-bank/mx-5/manifest.json) | `ford_escort_rs2000` | Gran Turismo 3: A-Spec USA v1.10 |
| [mx-5-18-rs](game/sounds/banks/gt3-bank/mx-5-18-rs/manifest.json) | `rt-opel-kadett` | Gran Turismo 3: A-Spec USA v1.10 |
| [new-beetle-20](game/sounds/banks/gt3-bank/new-beetle-20/manifest.json) | `rt-volvo-amazon` | Gran Turismo 3: A-Spec USA v1.10 |
| [peugeot-206-s16](game/sounds/banks/gt3-bank/peugeot-206-s16/manifest.json) | `rt-saab-96-v4` | Gran Turismo 3: A-Spec USA v1.10 |
| [porsche-911-24s](game/sounds/banks/gt3-bank/porsche-911-24s/manifest.json) | `porsche_911_24s` | Gran Turismo 3: A-Spec USA v1.10 (banks/22803 - 911(996) GT3 (+1): engine 6 layers 900-6000 rpm + exhaust 900 rpm idle + exhaust_normal0-3_turbo1_turbo3 1400-6928 rpm) |
| [stratos-rally-car](game/sounds/banks/gt3-bank/stratos-rally-car/manifest.json) | `rt-lancia-stratos` | Gran Turismo 3: A-Spec USA v1.10 |
| [trueno-gt-apex](game/sounds/banks/gt3-bank/trueno-gt-apex/manifest.json) | `lancia_fulvia_1600_hf` | Gran Turismo 3: A-Spec USA v1.10 |
| [v8-1967](game/sounds/banks/gt3-bank/v8-1967/manifest.json) | `ford_mustang_1967_289_2v` | Gran Turismo 3: A-Spec, 20301 |
| [v8-f100-1970](game/sounds/banks/gt3-bank/v8-f100-1970/manifest.json) | `ford_f100_1970` | F-250 FE 360 proxy |
| [v8-gaz-2424](game/sounds/banks/gt3-bank/v8-gaz-2424/manifest.json) | `gaz_24_24_volga` | Gran Turismo 3: A-Spec, 20111 - Camaro Z28 (5.7L OHV V8) — independent engine + exhaust_normal0_turbo0 layers for 5.53L ZMZ-2424 V8. |
| [vitz-rs](game/sounds/banks/gt3-bank/vitz-rs/manifest.json) | `rt-alpine-a110` | Gran Turismo 3: A-Spec USA v1.10 |
| [vw-golf-mk1](game/sounds/banks/gt3-bank/vw-golf-mk1/manifest.json) | `vw_golf_mk1_gti` | Gran Turismo 3: A-Spec USA v1.10 (banks/33801 - Mazda MX-5 Miata LS (+2): engine + exhaust_normal0_turbo0) |
| [zmz-402](game/sounds/banks/gt3-bank/zmz-402/manifest.json) | `gaz_24_24_volga` | Gran Turismo 3: A-Spec, 20601 - Mini Cooper 1.3i (L4 OHV NA), engine + exhaust_normal0_turbo0 |

</details>

### Interfaz, efectos e imágenes

| Recurso | Referencia y estado |
|---|---|
| Notas de ruta | [SVG de CMR2](game/assets/rally/visual_pacenotes/cmr2/manifest.json) reconstruidos a partir de arrows4.tga, com640.bfl y com1024.bfl. [Implementación y referencia a OpenCMR2](game/docs/rally/CMR2_PACENOTES_IMPLEMENTATION_PLAN.md). |
| Partículas y fogonazos | [CMR2, common.bfl](game/assets/vfx/cmr2/manifest.json) y [Colin McRae Rally 04, SFXNew.big](game/assets/vfx/cmr4/manifest.json). Pendiente documentar [charcos](game/assets/vfx/puddles/) y [agua](game/assets/rally/water/). |
| Paquetes de efectos | Free Retro 3D Effects de [cs5475](https://cs5475.itch.io), [CC0](game/assets/vfx/free_retro_3d_effects/LICENSE.txt). [PVFX Foundry](game/assets/vfx/pvfx_foundry/LICENSE.txt) limita CC0 a los archivos enumerados en su aviso. |
| Clima y daños | [Tabler Icons](https://github.com/tabler/tabler-icons), Paweł Kuna, [MIT](game/assets/rally/weather/LICENSE_TABLER_MIT.txt), [variantes recoloreadas](game/assets/rally/weather/README.txt). MDI, [Apache 2.0](game/assets/rally/hud_damage/LICENSE_MDI_APACHE_2_0.txt). |
| Instrumentos y controles | [Retro HUD](game/features/retro_hud/README.md), vectores y [Bck.png y NeedlePointed.png](game/features/retro_hud/assets/nfsu2/) bajo NFSU2. El nombre sugiere Need for Speed Underground 2, falta verificar la fuente. [Indicaciones de teclado y mando](game/assets/input_prompts/) sin licencia localizada. |
| [Fotografías](game/assets/photos/) | Localizadas mediante Google. Se desconocen los autores y las publicaciones originales. |
| [Vídeo del menú](game/assets/videos/cdi_menu.ogv) | Canal de YouTube **DR.Racing**, según el responsable del proyecto. Pendientes el enlace al vídeo original y la constancia del permiso de uso. |
| Fondos y comisarios | [Capas de la sala](game/ui/screens/main_menu/), [fondos de reparación](game/assets/rally/garage/) y [comisarios](game/assets/rally/stage_markers/). Autoría y permisos pendientes. |
| Ilustración del garaje | [Registro de la silueta generada con ImageGen](game/assets/rally/garage/formula-car-top-ui-silhouette-v2.md). El registro la describe como propuesta sin integrar. |

### Tipografías y complementos

| Familia o complemento | Crédito y aviso local |
|---|---|
| D-DIN | Datto Inc., [fuente](game/fonts/README.md), [OFL 1.1](game/fonts/OFL-1.1.txt) |
| Montserrat | [Proyecto Montserrat](game/fonts/montserrat/provenance.json), [OFL](game/fonts/montserrat/OFL.txt) |
| Libron | [Nico Verbruggen, v0.32](game/fonts/libron/provenance.json), [OFL](game/fonts/libron/LICENSE.txt) |
| Big Shoulders | [Big Shoulders Project Authors](https://github.com/xotypeco/big_shoulders), [OFL](game/assets/fonts/big_shoulders/OFL.txt) |
| Bungee | [Bungee Project Authors](https://github.com/djrrb/Bungee), [OFL](game/assets/fonts/bungee/OFL.txt) |
| Science Gothic | Font Detective LLC, [OFL](game/assets/fonts/science_gothic/OFL.txt) |
| Godot SQLite | Piet Bronders y Jeroen De Geeter, [MIT](game/addons/godot-sqlite/LICENSE.md) |
| TCA Weather System | [kS222](game/addons/TCA_Weather_System/plugin.cfg). Pendiente localizar la licencia de la versión incluida. |

### Cobertura y pendientes

Se contaron **2.436 archivos** de los formatos siguientes en `game/`, según Git y archivos de trabajo sin ignorar. 1177 PNG, 49 JPG, 6 WEBP, 22 SVG, 440 GLB, 21 TTF, 715 WAV, 1 OGG, 4 MP3, 1 OGV. No se cuentan importaciones generadas, código, archivos comprimidos ni recursos binarios de escena. El recuento no equivale a una revisión del ejecutable exportado. Ninguno de los 440 GLB examinados declara copyright en el campo `asset.copyright`.

<details>
<summary>Inventario por carpeta y formato</summary>

| Carpeta | Archivos | Desglose |
|---|---:|---|
| [game/assets/fonts/big_shoulders](game/assets/fonts/big_shoulders/) | 4 | 4 ttf |
| [game/assets/fonts/bungee](game/assets/fonts/bungee/) | 2 | 2 ttf |
| [game/assets/fonts/science_gothic](game/assets/fonts/science_gothic/) | 3 | 3 ttf |
| [game/assets/input_prompts](game/assets/input_prompts/) | 88 | 88 png |
| [game/assets/photos](game/assets/photos/) | 24 | 24 jpg |
| [game/assets/rally/CDI](game/assets/rally/CDI/) | 246 | 20 glb, 226 png |
| [game/assets/rally/cdi_stage1](game/assets/rally/cdi_stage1/) | 275 | 144 glb, 20 jpg, 111 png |
| [game/assets/rally/cdi_stage2](game/assets/rally/cdi_stage2/) | 43 | 37 glb, 6 png |
| [game/assets/rally/cdi_stage3](game/assets/rally/cdi_stage3/) | 76 | 67 glb, 9 png |
| [game/assets/rally/cdi_stage4](game/assets/rally/cdi_stage4/) | 77 | 60 glb, 1 jpg, 16 png |
| [game/assets/rally/fiat_131_abarth](game/assets/rally/fiat_131_abarth/) | 33 | 5 glb, 28 png |
| [game/assets/rally/ford_escort_rs2000_1971](game/assets/rally/ford_escort_rs2000_1971/) | 49 | 6 glb, 43 png |
| [game/assets/rally/ford_f100_1970](game/assets/rally/ford_f100_1970/) | 21 | 5 glb, 16 png |
| [game/assets/rally/ford_mustang_1967_289_2v](game/assets/rally/ford_mustang_1967_289_2v/) | 21 | 5 glb, 16 png |
| [game/assets/rally/garage](game/assets/rally/garage/) | 3 | 3 jpg |
| [game/assets/rally/gaz_24_24_volga](game/assets/rally/gaz_24_24_volga/) | 25 | 5 glb, 20 png |
| [game/assets/rally/grass](game/assets/rally/grass/) | 14 | 5 glb, 9 png |
| [game/assets/rally/hud_damage](game/assets/rally/hud_damage/) | 7 | 1 png, 6 svg |
| [game/assets/rally/lancia_fulvia](game/assets/rally/lancia_fulvia/) | 54 | 6 glb, 48 png |
| [game/assets/rally/liveries](game/assets/rally/liveries/) | 36 | 36 png |
| [game/assets/rally/porsche_911_24s](game/assets/rally/porsche_911_24s/) | 22 | 5 glb, 17 png |
| [game/assets/rally/rt/rt-alfa-giulia-gta](game/assets/rally/rt/rt-alfa-giulia-gta/) | 50 | 6 glb, 44 png |
| [game/assets/rally/rt/rt-alpine-a110](game/assets/rally/rt/rt-alpine-a110/) | 33 | 6 glb, 27 png |
| [game/assets/rally/rt/rt-fiat-abarth-1000](game/assets/rally/rt/rt-fiat-abarth-1000/) | 41 | 6 glb, 35 png |
| [game/assets/rally/rt/rt-lancia-stratos](game/assets/rally/rt/rt-lancia-stratos/) | 57 | 6 glb, 51 png |
| [game/assets/rally/rt/rt-lotus-cortina](game/assets/rally/rt/rt-lotus-cortina/) | 31 | 6 glb, 25 png |
| [game/assets/rally/rt/rt-mini-cooper-s](game/assets/rally/rt/rt-mini-cooper-s/) | 53 | 6 glb, 47 png |
| [game/assets/rally/rt/rt-opel-kadett](game/assets/rally/rt/rt-opel-kadett/) | 28 | 6 glb, 22 png |
| [game/assets/rally/rt/rt-porsche-356b-2000gs](game/assets/rally/rt/rt-porsche-356b-2000gs/) | 35 | 5 glb, 30 png |
| [game/assets/rally/rt/rt-saab-96-v4](game/assets/rally/rt/rt-saab-96-v4/) | 54 | 6 glb, 48 png |
| [game/assets/rally/rt/rt-volvo-amazon](game/assets/rally/rt/rt-volvo-amazon/) | 52 | 6 glb, 46 png |
| [game/assets/rally/service](game/assets/rally/service/) | 1 | 1 glb |
| [game/assets/rally/stage_markers](game/assets/rally/stage_markers/) | 2 | 2 png |
| [game/assets/rally/visual_pacenotes](game/assets/rally/visual_pacenotes/) | 8 | 8 svg |
| [game/assets/rally/vodka-v4](game/assets/rally/vodka-v4/) | 24 | 5 glb, 19 png |
| [game/assets/rally/vw_golf_mk1](game/assets/rally/vw_golf_mk1/) | 25 | 5 glb, 20 png |
| [game/assets/rally/water](game/assets/rally/water/) | 1 | 1 jpg |
| [game/assets/rally/weather](game/assets/rally/weather/) | 4 | 4 svg |
| [game/assets/vfx/cmr2](game/assets/vfx/cmr2/) | 3 | 3 png |
| [game/assets/vfx/cmr4](game/assets/vfx/cmr4/) | 22 | 22 png |
| [game/assets/vfx/free_retro_3d_effects](game/assets/vfx/free_retro_3d_effects/) | 2 | 2 png |
| [game/assets/vfx/puddles](game/assets/vfx/puddles/) | 10 | 10 png |
| [game/assets/vfx/pvfx_foundry](game/assets/vfx/pvfx_foundry/) | 5 | 5 png |
| [game/assets/videos](game/assets/videos/) | 1 | 1 ogv |
| [game/assets/weather/tropospheric](game/assets/weather/tropospheric/) | 25 | 25 png |
| [game/features/retro_hud](game/features/retro_hud/) | 6 | 2 png, 4 svg |
| [game/fonts](game/fonts/) | 6 | 6 ttf |
| [game/fonts/libron](game/fonts/libron/) | 4 | 4 ttf |
| [game/fonts/montserrat](game/fonts/montserrat/) | 2 | 2 ttf |
| [game/sounds/banks/commons](game/sounds/banks/commons/) | 29 | 29 wav |
| [game/sounds/banks/engine](game/sounds/banks/engine/) | 8 | 8 wav |
| [game/sounds/banks/gt3-bank](game/sounds/banks/gt3-bank/) | 526 | 526 wav |
| [game/sounds/banks/pacenotes](game/sounds/banks/pacenotes/) | 118 | 118 wav |
| [game/sounds/banks/surfaces](game/sounds/banks/surfaces/) | 25 | 25 wav |
| [game/sounds/music](game/sounds/music/) | 5 | 4 mp3, 1 ogg |
| [game/sounds/rally_service](game/sounds/rally_service/) | 4 | 4 wav |
| [game/sounds/rally_start](game/sounds/rally_start/) | 2 | 2 wav |
| [game/sounds/ui](game/sounds/ui/) | 3 | 3 wav |
| [game/ui/assets/stage_maps](game/ui/assets/stage_maps/) | 6 | 6 webp |
| [game/ui/screens/main_menu](game/ui/screens/main_menu/) | 2 | 2 png |

</details>

Para completar cada crédito pendiente, registrar el archivo final y su SHA-256, el original y su URL, autor y titular, fecha y licencia de obtención, modificaciones realizadas, prueba de permiso y presencia en la exportación. Conservar una copia de los avisos exigidos junto al material de publicación.
