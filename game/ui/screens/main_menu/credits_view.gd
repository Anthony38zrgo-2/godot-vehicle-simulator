extends VBoxContainer

const I18n := preload("res://scripts/ui/services/ui_localization_service.gd")
const Tokens := preload("res://scripts/ui/core/ui_token_registry.gd")

var back := Button.new()
var body := RichTextLabel.new()
var heading := Label.new()


func _ready() -> void:
	size_flags_vertical = SIZE_EXPAND_FILL
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 14)
	heading.add_theme_font_override("font", Tokens.get_font("title"))
	heading.add_theme_font_size_override("font_size", 34)
	add_child(heading)
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.bbcode_enabled = true
	body.add_theme_font_override("normal_font", Tokens.get_font("regular"))
	body.add_theme_font_size_override("normal_font_size", 21)
	body.add_theme_constant_override("line_separation", 6)
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.025, 0.035, 0.05, 0.93)
	background.set_content_margin_all(22)
	body.add_theme_stylebox_override("normal", background)
	body.meta_clicked.connect(func(url: Variant) -> void:
		if str(url).begins_with("https://"):
			OS.shell_open(str(url))
	)
	add_child(body)
	back.size_flags_horizontal = SIZE_SHRINK_BEGIN
	RallyUITheme.style_chrome_button(back, 20)
	add_child(back)


func open() -> void:
	heading.text = I18n.t("main_menu.credits")
	back.text = I18n.t("common.back")
	body.text = _content(I18n.get_locale() == "es")
	show()
	body.get_v_scroll_bar().value = 0
	back.grab_focus()


func _process(delta: float) -> void:
	if is_visible_in_tree():
		body.get_v_scroll_bar().value += Input.get_axis("ui_up", "ui_down") * 440.0 * delta


func _section(title: String) -> String:
	return "[color=#ffcb66][font_size=26]%s[/font_size][/color]\n" % title


func _content(es: bool) -> String:
	var content := _section("Vehículos y ruedas" if es else "Cars and wheels")
	content += ("Adaptaciones de geometría, escala, pintura y texturas.\n" if es else "Adapted geometry, scale, paint and textures.\n")
	content += """Fiat 131 Abarth   ·   DisneyCars — [url=https://sketchfab.com/3d-models/1965-2002-rally-cars-2146acc1e3de409baf46d03a070d0526]1965-2002 Rally Cars[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Lancia Stratos   ·   DisneyCars — [url=https://sketchfab.com/3d-models/1965-2002-rally-cars-2146acc1e3de409baf46d03a070d0526]1965-2002 Rally Cars[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Ford Escort RS2000   ·   DisneyCars — [url=https://sketchfab.com/3d-models/1973-ford-escort-rs1600-c4704ffc903e483890fdaec4e3c603c3]1973 Ford Escort RS1600[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Ford Mustang 1967   ·   Daniel Zhabotinsky — [url=https://sketchfab.com/3d-models/palomino-special-67-low-poly-model-8419d645064e4b1699d970375e1c3cc7]Palomino Special '67 - Low Poly model[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Lancia Fulvia   ·   Daniel Zhabotinsky — [url=https://sketchfab.com/3d-models/sanremo-70-low-poly-model-b2261c471645417a8b7e5882d541c248]Sanremo '70 - Low poly model[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Vodka V4   ·   Daniel Zhabotinsky — [url=https://sketchfab.com/3d-models/ukrainer-79-low-poly-model-7129af29b710479ca62cd5376fbc4aa4]Ukrainer '79 - Low poly model[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Mini Cooper S   ·   Daniel Zhabotinsky — [url=https://sketchfab.com/3d-models/lasley-67-low-poly-model-1269720ec7b84c899eac77c1d325141e]Lasley '67 - Low poly model[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
GAZ-24 Volga   ·   KrStolorz (Krzysztof Stolorz) — [url=https://sketchfab.com/3d-models/1971-gaz-24-volga-lp-784ffea507354f70adf94d7fe0fd4b2a]1971 GAZ-24 Volga (LP)[/url]   [url=https://sketchfab.com/licenses]Free Standard[/url]
VW Golf Mk1   ·   KrStolorz (Krzysztof Stolorz) — [url=https://sketchfab.com/3d-models/1974-volkswagen-golf-mk1-lp-2193b76ebc66474a8dac01242014c911]1974 Volkswagen Golf Mk1 (LP)[/url]   [url=https://sketchfab.com/licenses]Free Standard[/url]
Alpine A110   ·   KrStolorz (Krzysztof Stolorz) — [url=https://sketchfab.com/3d-models/1963-alpine-renault-a110-lp-3e484a40d9be49d5b6f94c259b88c9be]1963 Alpine Renault A110 (LP)[/url]   [url=https://sketchfab.com/licenses]Free Standard[/url]
Alfa Giulia GTA   ·   ABB Creations — Alfa Romeo GTV 1750
Fiat Abarth 1000   ·   Legion — Abarth Fiabusa 2017
Opel Kadett   ·   Bugbear — Rally Trophy
Saab 96 V4   ·   Calvin.linardi — Vulcar Swedish Pack, Zinger
Porsche 356B   ·   assettodrive.net — 356A   /   Audio — KittX
Alpine A110   ·   OpenAI ImageGen — %s
Escort   ·   Open Formula   /   Rally Trophy — %s

""" % ["faros" if es else "headlights", "datos técnicos" if es else "technical data"]
	content += _section("Escenarios y mapas" if es else "Scenery and maps")
	content += """Rajuntay / Ticlio   ·   Contains modified Copernicus Sentinel data 2026
LOLIPOP — [url=https://sketchfab.com/3d-models/grass-pack-lowpoly-game-ready-422f42f618d342c6958b02613dc57403]Grass pack (lowpoly, game-ready)[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Stylized Grass   ·   © 2023 StayAtHomeDev — MIT
Tropospheric Boxes   ·   Hsyenoh05 — 512 px

"""
	content += _section("Interfaz y efectos" if es else "Interface and effects")
	content += """Tabler Icons   ·   Paweł Kuna — MIT   /   MDI — Apache 2.0
Free Retro 3D Effects   ·   cs5475 — CC0
PVFX Foundry   ·   CC0 (%s)

""" % ("solo archivos enumerados" if es else "listed files only")
	content += _section("Tipografías y complementos" if es else "Fonts and plugins")
	content += """D-DIN   ·   Datto Inc. — OFL 1.1
Montserrat   ·   Proyecto Montserrat — OFL
Libron   ·   Nico Verbruggen — OFL
Big Shoulders   ·   Big Shoulders Project Authors — OFL
Bungee   ·   Bungee Project Authors — OFL
Science Gothic   ·   Font Detective LLC — OFL
Godot SQLite   ·   Piet Bronders & Jeroen De Geeter — MIT
TCA Weather System   ·   kS222

"""
	content += _section("Música de menús" if es else "Menu music")
	content += """Doom-Bals   ·   DoomerDoge
B18   ·   DoomerDoge
Funeral-Death   ·   DoomerDoge
Hard Funk   ·   DoomerDoge
Post Punk 3   ·   DoomerDoge
%s   ·   Ambient 1   ·   DoomerDoge

""" % ("Pausa" if es else "Pause")
	content += _section("Audio y efectos provisionales" if es else "Temporary audio and effects")
	content += """%s   ·   Colin McRae Rally 2.0
%s   ·   Gran Turismo 3: A-Spec
%s   ·   Colin McRae Rally 04 / Colin McRae Rally 2 / art of rally
%s   ·   Rush Rally 3 / WRC Evolved / Colin McRae Rally 2
Ferrari F2002 Sound Mods Ver-D / Porsche 356A 1600GS Carrera GT / Formula90s v10-v2-bank
%s   ·   Colin McRae Rally 2 / Colin McRae Rally 04

""" % (["Copiloto", "Motores y escapes", "Superficies", "Efectos", "Notas de ruta y partículas"] if es else ["Co-driver", "Engines and exhausts", "Surfaces", "Effects", "Pace notes and particles"])
	content += _section("Atribuciones por confirmar" if es else "Credits under review")
	content += """Volvo Amazon   ·   Flinta / Salim
Porsche 911   ·   Mladen007 — Re-Volt
F-100 / Fulvia / Vodka V4   ·   VoltZps — [url=https://sketchfab.com/3d-models/hello-neighbor-old-wheel-835de83adf5947caa1ed9e4a02f2ccab]Hello Neighbor Old Wheel[/url]   [url=https://creativecommons.org/licenses/by/4.0/]CC BY 4.0[/url]
Toolbox   ·   Jerovdl
%s   ·   DR.Racing
%s   ·   Ford F-100 / %s
""" % (["Vídeo del menú", "Autoría pendiente", "fotografías y elementos de escenario"] if es else ["Menu video", "Authors unknown", "photos and scenery props"])
	return content
