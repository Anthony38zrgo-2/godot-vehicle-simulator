#!/usr/bin/env python3
"""Static slop & usability detector for Godot 4 menu UI (menus only, HUD excluded).

Exit codes:
  0 - No findings
  1 - Runtime / path error
  2 - Findings detected (matches unslop-anything convention)
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

DEFAULT_MENU_PATHS = [
    "game/data/ui",
    "game/scripts/ui",
    "game/ui",
    "game/scenes/rally/rally_maniac_menu.tscn",
    "game/scenes/rally/rally_garage_panel.tscn",
]

OFF_LIMITS_PATTERNS = re.compile(
    r"(?:head_up_display|pacenote_hud|\bhud\b|_hud[._/\\]|cockpit)",
    re.IGNORECASE,
)

CORE_THEME_FILES = {
    "ui_token_registry.gd",
    "ui_theme_builder.gd",
    "rally_ui_theme.gd",
}

INTERACTIVE_NODE_TYPES = {
    "Button",
    "OptionButton",
    "CheckBox",
    "CheckButton",
    "TextureButton",
    "LinkButton",
    "HSlider",
    "VSlider",
    "SpinBox",
    "TabBar",
    "LineEdit",
}

EMOJI_RE = re.compile(
    "["
    "\U0001F300-\U0001F6FF"
    "\U0001F900-\U0001FAFF"
    "\u2600-\u26FF"
    "\u2700-\u27BF"
    "]"
)

SLOP_COPY_RE = re.compile(
    r"(?:\b(?:seamless|effortless|supercharge|unlock your|ultimate experience)\b"
    r"|\boops!"
    r"|\bwelcome back!)",
    re.IGNORECASE,
)

VAGUE_BUTTON_RE = re.compile(
    r'^\s*text\s*=\s*"(?:OK|Ok|Submit|Continue)"\s*$'
)

RULES = {
    "focus-none-on-interactive": (
        "critical",
        "Interactive control sets focus_mode = FOCUS_NONE (0), breaking keyboard/gamepad navigation.",
    ),
    "missing-focus-state": (
        "critical",
        "Custom normal StyleBox override without a matching focus StyleBox override in the same script.",
    ),
    "nested-panel-containers": (
        "noticeable",
        "More than 2 nested PanelContainer nodes in a scene (cards inside cards).",
    ),
    "tiny-font-size": (
        "noticeable",
        "Font size under 11px (or body/label under 12px), risking illegibility at 1280x720.",
    ),
    "hardcoded-color": (
        "noticeable",
        "Hardcoded Color(...) literal in a menu component/screen instead of UITokenRegistry / tokens.json.",
    ),
    "inline-stylebox-new": (
        "noticeable",
        "Direct StyleBoxFlat.new() in a menu component/screen instead of UITokenRegistry / UIThemeBuilder presets.",
    ),
    "emoji-as-icon": (
        "noticeable",
        "Unicode emoji used in menu UI instead of typography or proper vector/SVG icon.",
    ),
    "slop-copy": (
        "minor",
        "Generic AI copy, vague CTA label, or em-dash in a short UI label.",
    ),
}


@dataclass
class Finding:
    rule: str
    severity: str
    file: str
    line: int
    message: str
    snippet: str


def is_ignored(line: str, rule_id: str) -> bool:
    m = re.search(r"unslop-ignore\s+([a-z0-9_,-]+)", line, re.IGNORECASE)
    if not m:
        return False
    ignored = {item.strip().lower() for item in m.group(1).split(",")}
    return rule_id in ignored or "all" in ignored


def collect_files(root: Path, targets: list[str]) -> list[Path]:
    files: list[Path] = []
    seen: set[Path] = set()
    for t in targets:
        p = (root / t).resolve() if not Path(t).is_absolute() else Path(t).resolve()
        if not p.exists():
            continue
        candidates = [p] if p.is_file() else sorted(p.rglob("*"))
        for c in candidates:
            if not c.is_file():
                continue
            if c.suffix.lower() not in {".gd", ".tscn", ".json"}:
                continue
            rel = c.relative_to(root).as_posix() if c.is_relative_to(root) else c.as_posix()
            if OFF_LIMITS_PATTERNS.search(rel):
                continue
            if c not in seen:
                seen.add(c)
                files.append(c)
    return files


def scan_gd(path: Path, rel: str, findings: list[Finding]) -> None:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    is_core_theme = path.name in CORE_THEME_FILES
    in_game_ui = rel.startswith("game/ui/")

    normal_override_lines: list[tuple[int, str]] = []
    has_focus_override = False

    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        if stripped.startswith("#"):
            continue

        if re.search(r"focus_mode\s*=\s*(?:Control\.)?FOCUS_NONE\b", line):
            if not is_ignored(line, "focus-none-on-interactive"):
                findings.append(
                    Finding(
                        "focus-none-on-interactive",
                        "critical",
                        rel,
                        idx,
                        "Control disables focus (FOCUS_NONE); verify keyboard/gamepad reachability.",
                        stripped[:120],
                    )
                )

        if re.search(r'add_theme_stylebox_override\(\s*"normal"', line):
            normal_override_lines.append((idx, stripped))
        if re.search(r'add_theme_stylebox_override\(\s*"focus"', line):
            has_focus_override = True

        m_font = re.search(r"add_theme_font_size_override\([^,]+,\s*(\d+)\s*\)", line)
        if m_font and int(m_font.group(1)) < 11:
            if not is_ignored(line, "tiny-font-size"):
                findings.append(
                    Finding(
                        "tiny-font-size",
                        "noticeable",
                        rel,
                        idx,
                        f"Font size override {m_font.group(1)}px is below 11px minimum for 720p readability.",
                        stripped[:120],
                    )
                )

        if in_game_ui and not is_core_theme:
            if re.search(r"\bStyleBoxFlat\.new\s*\(", line):
                if not is_ignored(line, "inline-stylebox-new"):
                    findings.append(
                        Finding(
                            "inline-stylebox-new",
                            "noticeable",
                            rel,
                            idx,
                            "Inline StyleBoxFlat.new() bypasses UITokenRegistry/UIThemeBuilder cache.",
                            stripped[:120],
                        )
                    )
            if (
                re.search(r'\bColor\(\s*(?:"#[0-9a-fA-F]{3,8}"|[0-9.]+\s*,)', line)
                and not re.search(r"\b(?:ambient_light_color|light_color|background_color|albedo_color|emission)\b", line)
            ):
                if not is_ignored(line, "hardcoded-color"):
                    findings.append(
                        Finding(
                            "hardcoded-color",
                            "noticeable",
                            rel,
                            idx,
                            "Hardcoded Color literal in menu UI; move to game/data/ui/tokens.json.",
                            stripped[:120],
                        )
                    )

        if EMOJI_RE.search(line) and ('"' in line or "'" in line):
            if not is_ignored(line, "emoji-as-icon"):
                findings.append(
                    Finding(
                        "emoji-as-icon",
                        "noticeable",
                        rel,
                        idx,
                        "Unicode emoji found in menu script string.",
                        stripped[:120],
                    )
                )

        if SLOP_COPY_RE.search(line) and ('"' in line or "'" in line):
            if not is_ignored(line, "slop-copy"):
                findings.append(
                    Finding(
                        "slop-copy",
                        "minor",
                        rel,
                        idx,
                        "Generic AI/template copy phrase detected.",
                        stripped[:120],
                    )
                )

    if normal_override_lines and not has_focus_override:
        for idx, snippet in normal_override_lines:
            if not is_ignored(lines[idx - 1], "missing-focus-state"):
                findings.append(
                    Finding(
                        "missing-focus-state",
                        "critical",
                        rel,
                        idx,
                        'Overrides "normal" stylebox without a "focus" stylebox override in this script.',
                        snippet[:120],
                    )
                )


def scan_tscn(path: Path, rel: str, findings: list[Finding]) -> None:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    node_types: dict[str, str] = {}
    current_node_path = ""
    current_node_type = ""
    root_name = ""

    node_re = re.compile(r'^\[node\s+name="([^"]+)"(?:\s+type="([^"]+)")?(?:.*?\bparent="([^"]+)")?')

    for idx, line in enumerate(lines, start=1):
        stripped = line.strip()
        m_node = node_re.match(stripped)
        if m_node:
            name, ntype, parent = m_node.group(1), m_node.group(2) or "", m_node.group(3)
            if parent is None:
                root_name = name
                current_node_path = "."
            elif parent == ".":
                current_node_path = name
            else:
                current_node_path = f"{parent}/{name}"
            current_node_type = ntype
            node_types[current_node_path] = ntype

            if ntype == "PanelContainer":
                # Count PanelContainer ancestors (including self)
                depth = 1
                p = parent
                while p is not None:
                    if node_types.get(p) == "PanelContainer":
                        depth += 1
                    if p == ".":
                        break
                    p = "." if "/" not in p else p.rsplit("/", 1)[0]
                if depth > 2 and not is_ignored(line, "nested-panel-containers"):
                    findings.append(
                        Finding(
                            "nested-panel-containers",
                            "noticeable",
                            rel,
                            idx,
                            f"PanelContainer '{current_node_path}' is nested {depth} levels deep (max 2).",
                            stripped[:120],
                        )
                    )
            continue

        if current_node_type in INTERACTIVE_NODE_TYPES and re.match(r"^focus_mode\s*=\s*0\s*$", stripped):
            if not is_ignored(line, "focus-none-on-interactive"):
                findings.append(
                    Finding(
                        "focus-none-on-interactive",
                        "critical",
                        rel,
                        idx,
                        f"{current_node_type} '{current_node_path or root_name}' has focus_mode = 0 (FOCUS_NONE).",
                        stripped,
                    )
                )

        m_fs = re.match(r"^theme_override_font_sizes/font_size\s*=\s*(\d+)\s*$", stripped)
        if m_fs and int(m_fs.group(1)) < 11:
            if not is_ignored(line, "tiny-font-size"):
                findings.append(
                    Finding(
                        "tiny-font-size",
                        "noticeable",
                        rel,
                        idx,
                        f"Node '{current_node_path}' uses font_size {m_fs.group(1)}px (< 11px).",
                        stripped,
                    )
                )

        if EMOJI_RE.search(line):
            if not is_ignored(line, "emoji-as-icon"):
                findings.append(
                    Finding(
                        "emoji-as-icon",
                        "noticeable",
                        rel,
                        idx,
                        f"Unicode emoji found in scene node '{current_node_path}'.",
                        stripped[:120],
                    )
                )

        if VAGUE_BUTTON_RE.match(stripped) or (SLOP_COPY_RE.search(line) and stripped.startswith("text =")):
            if not is_ignored(line, "slop-copy"):
                findings.append(
                    Finding(
                        "slop-copy",
                        "minor",
                        rel,
                        idx,
                        f"Generic/vague UI copy in '{current_node_path}'.",
                        stripped[:120],
                    )
                )


def scan_json(path: Path, rel: str, findings: list[Finding]) -> None:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return
    if not isinstance(data, dict):
        return

    if path.name == "tokens.json":
        font_sizes = data.get("font_sizes", {})
        if isinstance(font_sizes, dict):
            for key, val in font_sizes.items():
                if isinstance(val, (int, float)):
                    min_allowed = 12 if key in {"body", "label", "button"} else 11
                    if val < min_allowed:
                        findings.append(
                            Finding(
                                "tiny-font-size",
                                "noticeable",
                                rel,
                                1,
                                f"Token font_sizes.{key} is {val}px (recommended >= {min_allowed}px for 720p).",
                                f'"{key}": {val}',
                            )
                        )
    elif path.name == "component_presets.json":
        presets = data.get("presets", {})
        if isinstance(presets, dict):
            for preset_id, spec in presets.items():
                if not isinstance(spec, dict):
                    continue
                for key, val in spec.items():
                    if key.endswith("_size") and isinstance(val, (int, float)) and val < 11:
                        findings.append(
                            Finding(
                                "tiny-font-size",
                                "noticeable",
                                rel,
                                1,
                                f"Preset '{preset_id}.{key}' is {val}px (< 11px for 720p legibility).",
                                f'"{preset_id}": {{ "{key}": {val} }}',
                            )
                        )


def main() -> int:
    parser = argparse.ArgumentParser(description="Static UI slop detector for Godot 4 menus (HUD excluded).")
    parser.add_argument("paths", nargs="*", help="Optional paths to scan (defaults to menu UI paths).")
    parser.add_argument("--json", action="store_true", help="Output findings as JSON.")
    parser.add_argument("--list-rules", action="store_true", help="List all detector rules and exit.")
    args = parser.parse_args()

    if args.list_rules:
        for rule_id, (sev, desc) in RULES.items():
            print(f"[{sev:10s}] {rule_id}: {desc}")
        return 0

    root = Path.cwd().resolve()
    targets = args.paths if args.paths else DEFAULT_MENU_PATHS
    files = collect_files(root, targets)
    if not files:
        print("No supported Godot menu files found in scope.", file=sys.stderr)
        return 1

    findings: list[Finding] = []
    for f in files:
        rel = f.relative_to(root).as_posix() if f.is_relative_to(root) else f.as_posix()
        ext = f.suffix.lower()
        if ext == ".gd":
            scan_gd(f, rel, findings)
        elif ext == ".tscn":
            scan_tscn(f, rel, findings)
        elif ext == ".json":
            scan_json(f, rel, findings)

    severity_order = {"critical": 0, "noticeable": 1, "minor": 2}
    findings.sort(key=lambda x: (severity_order.get(x.severity, 9), x.file, x.line))

    if args.json:
        payload = {
            "files_scanned": len(files),
            "total_findings": len(findings),
            "counts": {
                sev: sum(1 for item in findings if item.severity == sev)
                for sev in ("critical", "noticeable", "minor")
            },
            "findings": [asdict(item) for item in findings],
        }
        print(json.dumps(payload, indent=2, ensure_ascii=False))
    else:
        print(f"Scanned {len(files)} menu files (HUD excluded). Findings: {len(findings)}")
        for item in findings:
            print(f"[{item.severity.upper():10s}] {item.file}:{item.line} ({item.rule}) {item.message}")
            if item.snippet:
                print(f"             {item.snippet}")

    return 2 if findings else 0


if __name__ == "__main__":
    sys.exit(main())
