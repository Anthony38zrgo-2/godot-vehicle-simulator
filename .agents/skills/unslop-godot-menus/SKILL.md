---
name: unslop-godot-menus
description: >-
  Audit, diagnose, and polish Godot 4 desktop/gamepad menu UI to eliminate
  AI-generated ("slop") look and UX patterns while keeping in-game HUD strictly
  off limits. Use when asked to review, unslop, polish, restyle, or audit game
  menus (main menu, car/stage/weather select, garage, tire strategy, pause,
  results/podium) or menu design tokens/components. Commands: review, treat,
  scan, chart, follow-up.
---

# Unslop Godot Menus

Adapted from `unslop-anything` (Dr. Unslopovich) for **Godot 4 desktop & gamepad menu UI**. Keep critiques dry, specific, and grounded in code + rendered screenshots. Never touch the in-game HUD.

## Strict Scope Boundary (Non-Negotiable)

- **In scope (Menus ONLY):**
  - Design tokens & presets: `game/data/ui/tokens.json`, `game/data/ui/component_presets.json`
  - UI core: `game/scripts/ui/core/` (`UITokenRegistry`, `UIThemeBuilder`, `UIComponentFactory`, `UIFocusNavigator`, `UINavigationStack`, `UIScreenView`) and `game/scripts/rally/rally_ui_theme.gd`
  - Atomic components & screens: `game/ui/atoms/`, `game/ui/molecules/`, `game/ui/organisms/`, `game/ui/screens/`
  - Menu wrapper scenes: `game/scenes/rally/rally_maniac_menu.tscn`, `game/scenes/rally/rally_garage_panel.tscn`
- **Off limits (NEVER modify or include in scope):**
  - In-game HUD and pacenotes: `game/scenes/rally/rally_f1_head_up_display.tscn`, `game/scenes/rally/cmr2_pacenote_hud.tscn`, and any HUD/cockpit/pacenote runtime scripts.

## Commands

| Command | What it does | Stops after |
|---|---|---|
| `review [screens]` | Full diagnosis with scores out of 24. Default for "review", "audit", "critique". | The report (no edits) |
| `treat [screens]` | Diagnose, agree a 5-line direction, fix from tokens -> components -> screens, verify. | Verified before/after + contract pass |
| `scan [path]` | Run the Godot menu static detector only and triage hits. Code-only, no score. | The triaged list |
| `chart` | Create or refresh `.unslop-anything/chart.md` from the codebase. | The chart |
| `follow-up [screens]` | Re-review the screens from the latest visit and compare dimension scores. | The comparison |

## Workflow

Each command runs only the steps it needs:
- `review` / `follow-up`: steps 1 to 6, then 9. No edits.
- `treat`: steps 1 to 9.
- `scan`: steps 1, 2, and 5, then output triaged hits without a Score line.
- `chart`: steps 1 and 2, then update `.unslop-anything/chart.md` and stop.

1. **Read the chart.** Read `.unslop-anything/chart.md` for top tasks, brand rules, accepted waivers, and off-limits files. Do not re-flag accepted exceptions.
2. **Confirm scope & stack.** Verify every target file is inside the menu scope above. Never edit HUD files.
3. **Inspect the running menus (720p & 1080p).** Run the relevant visual probes in `game/tests/rally/` (`menu_visual_probe.gd`, `garage_capture_probe.gd`, `pause_ui_visual_probe.gd`, `results_ui_visual_probe.gd`, `weather_menu_visual_probe.gd`, `competition_visual_probe.gd`) at **1280x720** and **1920x1080** when possible. If you cannot run Godot, state so under `Not checked` and mark visual/layout scores as estimated (`~`).
4. **Form your own read first.** Walk each top menu task as three players before reading detector output:
   - First-time player (clear hierarchy, obvious primary CTA, real rally language).
   - Returning player in a hurry using **keyboard/gamepad only** (full `UIFocusNavigator` traversal, visible focus rings, `ui_cancel`/Esc back navigation, no mouse-only dead ends).
   - Player at **1280x720** (no clipped labels, readable typography, balanced density).
5. **Run the Godot menu detector.**
   ```powershell
   python .agents/skills/unslop-godot-menus/scripts/detect_godot_menus.py --json
   ```
   Exit code `2` means findings were printed. Verify every hit in context before reporting it: a detector hit is evidence, not automatically a defect.
6. **Diagnose and score.** Check [references/godot-tells.md](./references/godot-tells.md) and write the report using [references/report.md](./references/report.md). Rank blockers (unreachable controls, broken focus, 720p clipping, false data) above visual polish.
7. **Decide scope and treat at the source (`treat` only).** Read [references/treatment.md](./references/treatment.md).
   - Classify the case as **Heavy**, **Light**, or **Healthy**.
   - For **Heavy**, write the 5-line Direction and wait for user approval before editing (unless already authorized).
   - Edit in strict layer order: **1. Tokens & presets** (`tokens.json`, `component_presets.json`) -> **2. Theme & shared atoms/molecules** (`ui_theme_builder.gd`, `game/ui/atoms/`, `game/ui/molecules/`) -> **3. Organisms & screens** (`game/ui/organisms/`, `game/ui/screens/`).
   - Fix structural bloat first by deleting redundant containers/borders before adding styles.
8. **Verify (`treat` only).**
   - Re-run `detect_godot_menus.py` on changed paths.
   - Run the project's Godot UI contract tests (`ui_architecture_contract.gd`, `rally_maniac_menu_contract.gd`, `car_select_gui_contract.gd`, `garage_function_contract.gd`, `weather_select_menu_contract.gd`, `ui_and_inventory_regression_contract.gd`) to verify no buttons, signals, or focus wiring broke.
   - Re-capture screenshots at 1280x720 and 1920x1080 and compare before/after.
   - **Fresh look:** launch a clean-context subagent with *only* the after screenshots and a one-line description of the game, asking whether the menus look like an AI-generated generic dashboard or an authentic rally simulator. Act on valid findings (1 fix batch max).
9. **Record the visit.** Save the report to `.unslop-anything/visits/<YYYY-MM-DD-HHmm>-<scope>.md` unless `Visits: off` in `.unslop-anything/chart.md`.

## Rules That Do Not Bend

- **Never touch HUD files.** Menu UI only.
- **Never break keyboard/gamepad focus.** Every interactive control must remain reachable via `UIFocusNavigator` and show a clear `focus` state.
- **Never change game physics, save formats, or catalog business logic.** Keep edits to presentation, layout, focus wiring, and copy.
- **Never trade one AI default for another.** Do not turn a dark slate SaaS card grid into another generic SaaS template; every screen must feel specific to this rally simulator.
- **Never invent stats or telemetry.** Placeholders must be labeled as such or backed by real data.
- **Never change a healthy screen just to make it look different.** Say it is healthy and move on.
- **Never report a check as passed that you did not run.** List skipped checks under `Not checked`.
- **Never rewrite copy silently.** End every `treat` report with a `Rewritten` list showing `"old" -> "new"`.
