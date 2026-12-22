# Treatment Guide (Godot Menus)

Read this before the first edit in `treat`. The diagnosis names what is wrong; this defines how to fix it cleanly without breaking contracts or trading one generic template for another.

## 1. Triage: How Much to Change

- **Heavy:** Generated tells across palette, container nesting, typography, and layout, OR Task Path / Godot Fit score <= 2. Run the full treatment: write the 5-line Direction, get approval, then run all passes from tokens outward.
- **Light:** The menu already has clear identity and structure, with a few specific tells (e.g., contrast, focus ring, redundant borders, copy). Fix only the findings; keep palette, layout, and typography intact.
- **Healthy:** Say so plainly. Offer 2-3 optional micro-refinements with exact token values and stop unless the user asks to apply them.

## 2. The 5-Line Direction (Required for Heavy Cases)

Write five concise lines derived from *this* rally simulator—never from trends. Forbidden words: *clean, modern, sleek, minimal, premium*.

- **Product:** What the game is and who plays it, in one plain sentence.
- **Use:** Desktop at 1280x720 and 1920x1080 with keyboard/gamepad/wheel + mouse.
- **Character:** 2-3 concrete words (e.g., *"technical, printed, analog timing"* or *"utilitarian, service-park, high-contrast"*).
- **The bright spot:** The 1-2 elements that carry color and visual richness (e.g., the 3D car showroom, the stage map/elevation profile, tire compound visuals). Everything else stays quiet.
- **Signature:** One consistent detail unique to this simulator across all menus (one, not five).

## 3. Do Not Swap One Default for Another

Replacing a cluttered dark UI with a cleaner dark slate card grid is still AI slop. Build specificity from the game itself:
- **Content first:** The car, the stage, the setup numbers, and the standings own the space. Chrome, headers, and footers shrink to support them.
- **Hierarchy from type and space before boxes:** Use size, weight (`Big Shoulders` display vs `Science Gothic` tabular data), alignment, and thin rules (`ui_divider`) instead of wrapping every group in a bordered `PanelContainer`.
- **Color with a job:** Reserve `accent_rally` for the primary CTA, active selection, or key motorsport highlight. Do not sprinkle accent borders on passive containers.
- **Quiet chrome, clear focus:** Gamepad/keyboard focus must be unmistakable at a glance without turning the whole screen noisy.

## 4. The Godot Menu Floor (Non-Negotiable)

Every modified menu screen must meet all of these before calling it done:
- **Zero HUD edits:** Only menu files touched.
- **720p & 1080p clean:** Zero clipped text, zero unintended overlap, readable typography (>=12px body/labels, >=11px captions) at both 1280x720 and 1920x1080.
- **Contrast:** >= 4.5:1 for body/label text, >= 3:1 for large headings, key icons, and focus borders against their real background surface.
- **Full keyboard/gamepad navigation:** Every interactive control has `focus_mode != FOCUS_NONE`, cyclic lists/tabs wired via `UIFocusNavigator`, `restore_focus()` on screen entry, and `ui_cancel` working consistently.
- **Complete control states:** Distinct `normal`, `hover`, `pressed`, `focus`, and `disabled` styles via `UIThemeBuilder` / `UITokenRegistry`.
- **One primary CTA per screen:** Visually dominant and unambiguous.
- **Container discipline:** Max 2 nested `PanelContainer` levels per visual block.
- **Token single source of truth:** Colors, spacing, radii, and fonts come from `game/data/ui/tokens.json` and `game/data/ui/component_presets.json`—no ad-hoc `Color(...)` or `StyleBoxFlat.new()` in screens.
- **Color never the only signal:** Status, tire compounds, damage, and selection states include text, symbol, or geometry cues.

## 5. Pass Order (Treat at the Source)

1. **Pass 1 — Tokens & Presets:** Calibrate `game/data/ui/tokens.json`, `game/data/ui/component_presets.json`, and `game/scripts/ui/core/ui_theme_builder.gd` (plus keep `rally_ui_theme.gd` facade in sync if needed).
2. **Pass 2 — Atoms & Molecules:** Simplify `game/ui/atoms/` and `game/ui/molecules/` (remove redundant borders/nesting, tighten spacing scale, ensure all 5 control states).
3. **Pass 3 — Organisms & Screens:** Apply layout hierarchy, 720p/1080p fit, `UIFocusNavigator` wiring, and single primary CTA per screen in `game/ui/organisms/` and `game/ui/screens/`.
4. **Pass 4 — Copy & Polish:** Replace vague/generic labels with specific motorsport verbs, verify contract tests, re-capture screenshots, and run the fresh-look review.

## 6. Self-Check Before Hand-Off

Answer each in one line in the treatment summary:
1. **Cover the logo:** Could the screen belong to a generic SaaS app or unrelated racing template?
2. **The neighbor test:** Would a fresh LLM prompt for a racing menu produce this exact layout? If yes, name the decision you changed to break out of it.
3. **Count the containers:** Did the number of nested panels, borders, and card boxes go down?
4. **Count the colors:** Does every non-neutral color carry a clear job?
5. **Gamepad/keyboard pass:** Can every control be reached and activated without a mouse, with an unmistakable focus ring?
6. **720p check:** Does everything fit cleanly at 1280x720 with zero clipping?
7. **Detector & contracts:** Did `detect_godot_menus.py` drop to 0 (or waived) and did Godot UI contract tests pass?
8. **Fresh look:** What did the fresh-context visual reviewer catch, and what changed because of it?
9. **Not checked:** State plainly anything that was not run or profiled.
