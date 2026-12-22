# Godot Desktop & Gamepad Menu Tells

Adapted from `unslop-anything/reference/tells.md` for Godot 4 desktop/gamepad menus. Check in priority order: functional and navigation friction first, visual slop second. Detector rule IDs appear in brackets `[rule-id]`.

## 1. Navigation, Focus & Gamepad/Keyboard Friction

- Interactive controls (`Button`, `OptionButton`, `CheckBox`, `HSlider`, `TabBar`) with `focus_mode = FOCUS_NONE` (`0`) so keyboard/gamepad cannot reach them `[focus-none-on-button]`
- Broken or missing cyclic navigation in strips/lists/tabs that should use `UIFocusNavigator.wire_horizontal_cycle()` or `wire_vertical_cycle()`
- Entering or returning to a screen without calling `UIFocusNavigator.restore_focus()` or `focus_safe()`, leaving focus lost on nothing
- Pressing `ui_cancel` (Esc / B / Circle) does not close modals or pop `UINavigationStack`
- Hover-only affordances: tooltips, extra actions, or state cues that only appear on mouse hover and are invisible/unreachable on gamepad or keyboard
- Primary action buried, duplicated, or placed next to a destructive action (e.g., "Reset Setup" right next to "Start Stage" with the same visual weight)
- Controls that look clickable (card styling, hover tint) but have no pressed handler or do nothing

## 2. Truthfulness & Data Integrity

- Invented or hardcoded telemetry/stat numbers in menu cards instead of real vehicle/stage manifest data
- Failed catalog/image/map loads shown as blank boxes or "No items" with no explanation or fallback
- Button labels that contradict what happens (e.g., "Continue" when it actually launches the 3D stage, or "Back" when it discards unsaved setup changes without warning)
- Destructive actions (resetting garage setup, abandoning rally, deleting profile) without `ui_confirm_dialog` or undo

## 3. 720p / 1080p Legibility & Godot Layout

- Text clipped, ellipsized unexpectedly, or overflowing its container at **1280x720**
- Hardcoded `custom_minimum_size` widths/heights that exceed 1280x720 safe bounds or force horizontal scrolling on standard 16:9 screens
- Font sizes too small to read comfortably at 720p (`< 11px` anywhere, `< 12px` for body/labels) `[tiny-font-size]`
- Low contrast: body text below 4.5:1, headings/icons/focus rings below 3:1 against their actual panel background (watch out for `text_dim` `#536071` on `#11161f` or `#18202c`!)
- `ScrollContainer` hiding critical actions below the fold at 720p with no visible scroll cue or focus auto-scroll
- Modals (`ui_modal_shell`) that clip off-screen or trap focus outside the modal

## 4. States & Input Feedback

- Missing state overrides: setting `normal` stylebox without distinct `hover`, `pressed`, `focus`, and `disabled` states `[missing-focus-state]`
- Indistinguishable `focus` vs `hover` vs `selected` states (a gamepad player must immediately see which control has focus, distinct from which item is currently selected)
- Meaning conveyed by color alone (e.g., tire compound or damage severity shown only as a colored dot with no text/code label)
- Animations that block input (long fade-ins before buttons respond) or animate container sizes/margins every frame (layout thrashing)
- Every element sliding/fading in on every tab switch by habit instead of purposeful transitions

## 5. Container Sprawl & "The Tasteful AI Default"

Modern LLMs rarely generate purple gradients anymore; instead they generate a **dark SaaS dashboard** look. Watch for:

- **Cards inside cards inside cards:** more than 2 nested `PanelContainer` nodes in a scene `[nested-panel-containers]`. Use spacing, alignment, typographic hierarchy, and thin dividers (`ui_divider`) instead of wrapping every sub-group in another bordered box.
- **Uniform 1px border syndrome:** every section, stat, badge, and row boxed in identical 1px translucent white borders (`border_subtle` / `border_card`), making the screen look like a wireframe grid.
- **Generic SaaS/Tailwind dark palette:** cool slate backgrounds + default Tailwind status colors (`#ef4444`, `#22c55e`, `#38bdf8`, `#f59e0b`) with zero motorsport materiality, surface contrast, or lighting character.
- **Bypassing the token system:** raw `Color("#...")` / `Color(r,g,b)` `[hardcoded-color]` or `StyleBoxFlat.new()` `[inline-stylebox-new]` scattered across screens instead of `UITokenRegistry` / `UIThemeBuilder` / `tokens.json` / `component_presets.json`.
- **Tracked ALL-CAPS eyebrows everywhere:** tiny spaced-out uppercase labels above every single heading and value, flattening visual hierarchy.
- **Decorative badges and status dots:** colored dots, pills, or `ui_badge` chips repeated on every row when the state is already obvious or uninformative.
- **Emoji pretending to be icons:** Unicode emojis (`🔥`, `⚙️`, `🏁`, `⚠️`) used instead of clean typography, vector/SVG icons, or motorsport codes `[emoji-as-icon]`.
- **Symmetrical filler grids:** 3-column or 4-column stat card grids padded with low-value metrics just to fill horizontal space.

**The Cover-the-Logo Test:** Cover the game title and the 3D car. Could this menu screen belong to a crypto tracker, a cloud console, or any generic racing template? If yes, it is still the default.

## 6. Copy & Motorsport Voice

- Generic AI/marketing buzzwords ("seamless", "ultimate", "precision experience", "unlock", "master the") `[slop-copy]`
- "Oops! Something went wrong" or vague errors without cause/recovery `[slop-copy]`
- Vague CTA labels ("OK", "Submit", "Confirm", "Continue") where a specific rally verb works better ("Iniciar Tramo", "Aplicar Setup", "Volver al Parque de Asistencia") `[slop-copy]`
- Subtitles that merely repeat the heading in longer words
- UI narration ("Select a vehicle below to begin", "Use the sliders to adjust settings")
- Em-dashes (`—`) joining short UI labels where a separator, period, or layout break belongs `[slop-copy]`
- Exclamation marks used as fake enthusiasm
