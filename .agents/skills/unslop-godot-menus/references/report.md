# Diagnosis & Report Format (Godot Menus)

## Severity

- **Critical:** Player cannot finish a menu task, cannot reach/see a primary control with keyboard/gamepad, gets false data, or text/buttons clip at 1280x720.
- **Noticeable:** Task is slower/confusing, focus state is ambiguous, or the screen clearly reads as an AI-generated generic dashboard.
- **Minor:** Polish that does not block or confuse the task (cap at top 8 items + count of remainder).
- **Ask first:** Changes to menu navigation flow, brand identity, or frequently used shortcuts/controls.

## High on Sight (Immediately Critical)

- Interactive control unreachable by keyboard/gamepad (`focus_mode = FOCUS_NONE`) or invisible `focus` style.
- Content or primary button clipped/overlapped at 1280x720.
- Body text or active labels unreadable (contrast < 4.5:1) or `< 11px` at 720p.
- Meaning carried by color alone (e.g., compound/damage/selected state with no text or shape cue).
- Destructive action without confirmation dialog or undo.
- Failed asset/data load rendered as an empty screen with no message or recovery.
- Any accidental edit or regression to in-game HUD files.

## Scoring (0 to 4 per Dimension, Total /24)

| Dimension | Asks | 0 | 4 |
|---|---|---|---|
| Task path | Can players pick car/stage, tune garage, and start fast with one clear CTA? | Blocked, buried, or cluttered | Direct, obvious primary action, zero friction |
| Truth | Are stats, telemetry, labels, and error states honest and real? | Invented numbers or silent failures | Every value and state is real and clear |
| Godot/Gamepad fit | `UIFocusNavigator` cycles, `restore_focus`, `ui_cancel`, 16:9 desktop/gamepad ergonomics | Mouse-only or broken focus | Fluent keyboard/gamepad + mouse flow |
| States & input | `normal`, `hover`, `pressed`, `focus`, `disabled`, loading/empty/error states | Happy path only | Every state distinct and responsive |
| 720p/1080p Access | Contrast (4.5:1 / 3:1), font scale, zero clipping at 1280x720 & 1920x1080 | Clipped or unreadable at 720p | Crisp and legible at both resolutions |
| Specificity | Does it feel like *this* rally simulator, not a dark SaaS template? | Generic AI dark cards | Unmistakably motorsport & product-specific |

Bands: **21–24 Discharged** · **16–20 Outpatient** · **11–15 Admitted** · **0–10 Intensive care**.
Mark dimensions estimated from code only (without screenshots) with `~` (e.g., `~3`).

## Report Template

```text
Unslop Godot Menus — Diagnosis
Verdict: <one dry, specific sentence naming the worst issue>
Scope: <menu screens reviewed; confirm HUD untouched>
Reviewed: <running probes at 720p/1080p, or code only>
Score: <total>/24 <band>  Task path <n> · Truth <n> · Gamepad fit <n> · States <n> · 720p/1080p <n> · Specificity <n>

Critical
- <file:line> <what is wrong and who it hurts> -> <specific fix>

Noticeable
- <file:line> <what is wrong> -> <specific fix>

Minor
- <file:line> <what is wrong> -> <specific fix>

Ask first
- <file:line> <what is wrong> -> <proposed fix and impact>

Waived
- <tell or rule-id> kept because <reason> (in .unslop-anything/chart.md)

Worth keeping
- <what already works well and must survive>

Not checked
- <anything skipped: e.g. live gamepad hardware, 1080p capture, runtime profiling>
```

For `treat`, append the 9-line Self-Check summary and, if any UI copy changed:

```text
Rewritten
- <file:line> "<old>" -> "<new>" (<tell or rule-id>)
```

## Saving Visits

Save each `review`, `treat`, or `follow-up` report to:
`.unslop-anything/visits/<YYYY-MM-DD-HHmm>-<scope>.md` (never overwrite; append `-2`, `-3` if needed). Skip only if `.unslop-anything/chart.md` sets `Visits: off`.
