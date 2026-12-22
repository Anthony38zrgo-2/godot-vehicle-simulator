# Chart

Stack: Godot 4.7.1 (GDScript UI + Rust GDExtension vehicle/rally core)
Platforms: Desktop Windows (1280x720 and 1920x1080, 16:9), Keyboard / Gamepad / Wheel + Mouse
Visits: on

## Scope (Menus ONLY)
- Tokens & presets: `game/data/ui/tokens.json`, `game/data/ui/component_presets.json`
- i18n catalogs: `game/data/ui/i18n/es.json` (default `ESP`), `game/data/ui/i18n/en.json` (`ENG`)
- Menu catalogs: `game/data/ui/menus/*.json`
- UI core & services: `game/scripts/ui/core/`, `game/scripts/ui/services/`, `game/scripts/rally/rally_ui_theme.gd`
- UI components & screens: `game/ui/atoms/`, `game/ui/molecules/`, `game/ui/organisms/`, `game/ui/screens/`
- Menu entry scenes: `game/scenes/rally/rally_maniac_menu.tscn`, `game/scenes/rally/rally_garage_panel.tscn`

## Top tasks
1. Pick vehicle, stage, and weather and launch a rally stage (`game/ui/screens/main_menu/`).
2. Change menu language (`ESP` default / `ENG`) inside Main Menu -> Options (`options_view.tscn`), persisted in `user://ui_settings.json`.
3. Configure vehicle setup, repairs, and tire strategy (`game/ui/screens/garage/`, `game/ui/screens/strategy/`).
4. Pause mid-stage, inspect telemetry/map, or review stage results and final podium (`game/ui/screens/pause/`, `game/ui/screens/competition/`).

## Users and context
Rally simulator enthusiasts on desktop (1280x720 to 1920x1080) switching between mouse, keyboard, gamepad, and steering wheel buttons. Menus must feel fast, legible at 720p, and navigable without touching the mouse via `UIFocusNavigator`.

## Brand & Approved Direction (2026-12-22)
- Product: Historic Andean rally simulator (*Rally Inca*) for enthusiasts who value mechanics, stage reading, and real timing.
- Character: Editorial, timed, 1970s service-park. No nested SaaS cards.
- The bright spot: 3D car showroom, stage route/elevation traces, and historic archival photography. All chrome stays quiet.
- Signature: Gold hairline divider + editorial horizontal bar with vertical accent separators (`Main Menu` / `Stage Results`). Standard footer across flow screens: `◀ Volver / Back` bottom-left, single gold primary CTA bottom-right.
- Color: Warm carbon dark surfaces (`#0c0d10` / `#13151a` / `#1b1e25` / `#22262f`) with brass/rally gold accent (`#e5a93c`) from `game/data/ui/tokens.json`.
- Type: `Bungee` (logo), `Big Shoulders Display / Text` (headings, menu options, buttons), `Science Gothic` (body & telemetry data) from `game/assets/fonts/variants/`.
- Localization: 100% Data-Driven JSON (`es.json` default `ESP`, `en.json` `ENG`). Switchable live via Options combobox.
- Keep: Flat precision motorsport direction (sharp 2px technical radii, real vehicle/stage data, historic B&W photography).

## Verification Contracts & Visual Probes
- Contracts: `ui_architecture_contract.gd`, `rally_maniac_menu_contract.gd`, `car_select_gui_contract.gd`, `garage_function_contract.gd`, `weather_select_menu_contract.gd`, `pause_map_contract.gd`, `ui_and_inventory_regression_contract.gd`
- Visual probes: `menu_visual_probe.gd`, `garage_capture_probe.gd`, `pause_ui_visual_probe.gd`, `results_ui_visual_probe.gd`, `weather_menu_visual_probe.gd`, `competition_visual_probe.gd`

## Accepted
- (Record accepted waivers here as `<rule-id or tell>: <reason>, <date>`)

## Off limits
- In-game HUD and pacenotes: `game/scenes/rally/rally_f1_head_up_display.tscn`, `game/scenes/rally/cmr2_pacenote_hud.tscn`, and all HUD/cockpit/pacenote runtime scripts. NEVER modify or audit HUD files under this skill.
- Vehicle physics, Rust GDExtension (`rust/`), and stage geometry/materials.
