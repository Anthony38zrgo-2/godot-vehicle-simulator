"""Apply staged remaster_cdi banks into game/sounds/banks/ and update manifests + 911 Flat-6 wiring."""
import json
import os
import shutil
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
OUT_BANKS = os.path.join(ROOT, "tools", "audio", "remaster_cdi", "out", "banks")
GAME_BANKS = os.path.join(ROOT, "game", "sounds", "banks")


def apply_bank(slug: str) -> None:
    src_dir = os.path.join(OUT_BANKS, slug)
    meta_path = os.path.join(src_dir, "remaster_meta.json")
    if not os.path.exists(meta_path):
        print(f"SKIP {slug}: no remaster_meta.json")
        return
    meta = json.load(open(meta_path, encoding="utf-8"))
    bank_rel = meta["bank"]
    dst_dir = os.path.join(GAME_BANKS, bank_rel)
    manifest_path = os.path.join(dst_dir, "manifest.json")
    manifest = json.load(open(manifest_path, encoding="utf-8"))

    files_meta = meta["files"]
    for rel_file, info in files_meta.items():
        src_wav = os.path.join(src_dir, rel_file)
        dst_wav = os.path.join(dst_dir, rel_file)
        os.makedirs(os.path.dirname(dst_wav), exist_ok=True)
        shutil.copy2(src_wav, dst_wav)

    # Update samples[] entries
    for s in manifest.get("samples", []):
        f = s.get("file", "")
        if f in files_meta:
            info = files_meta[f]
            s["sha256"] = info["sha256"]
            s["rate_hz"] = info["rate_hz"]
            if "seconds" in s:
                s["seconds"] = info["seconds"]
            if "rms" in s:
                s["rms"] = info["rms"]
            if "gain" in s:
                s["gain"] = round(info["gain"], 4)
            if "loop" in s and isinstance(s["loop"], dict):
                s["loop"]["start_s"] = 0.0
                s["loop"]["end_s"] = info["seconds"]

    # Update engine / exhaust / coast_* voice gains
    prefix = f"res://sounds/banks/{bank_rel}/"
    for sec in ("engine", "exhaust", "coast_engine", "coast_exhaust"):
        for v in manifest.get(sec, []):
            p = v.get("path", "")
            rel = p[len(prefix):] if p.startswith(prefix) else os.path.basename(p)
            if rel in files_meta:
                v["gain"] = round(files_meta[rel]["gain"], 6)

    with open(manifest_path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(manifest, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print(f"APPLIED {bank_rel} ({len(files_meta)} WAVs + manifest.json)")


def wire_porsche_911_flat6() -> None:
    # 1. Update registry.json
    reg_path = os.path.join(ROOT, "game", "data", "vehicles", "registry.json")
    reg = json.load(open(reg_path, encoding="utf-8"))
    if "porsche911" in reg.get("vehicles", {}):
        reg["vehicles"]["porsche911"]["SoundBank"] = "gt3-bank/porsche-911-24s"
        with open(reg_path, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(reg, fh, indent=2, ensure_ascii=False)
            fh.write("\n")
        print("UPDATED registry.json: porsche911 -> gt3-bank/porsche-911-24s")

    # 2. Update porsche_911_24s.tscn
    tscn_path = os.path.join(ROOT, "game", "scenes", "rally", "porsche_911_24s.tscn")
    if os.path.exists(tscn_path):
        txt = open(tscn_path, encoding="utf-8").read()
        old = 'engine_bank_manifest_path = "res://sounds/banks/engine/rt-porsche-356b-2000gs/manifest.json"'
        new = 'engine_bank_manifest_path = "res://sounds/banks/gt3-bank/porsche-911-24s/manifest.json"'
        if old in txt:
            open(tscn_path, "w", encoding="utf-8", newline="\n").write(txt.replace(old, new))
            print("UPDATED porsche_911_24s.tscn -> gt3-bank/porsche-911-24s/manifest.json")


def main() -> None:
    only = sys.argv[1:] if len(sys.argv) > 1 else None
    slugs = sorted(os.listdir(OUT_BANKS))
    for slug in slugs:
        if only and not any(f in slug for f in only):
            continue
        if os.path.isdir(os.path.join(OUT_BANKS, slug)):
            apply_bank(slug)
    if not only or any("911" in f for f in only):
        wire_porsche_911_flat6()


if __name__ == "__main__":
    main()
