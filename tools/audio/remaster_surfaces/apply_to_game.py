"""Apply staged remastered surface WAVs to game/sounds/banks/surfaces/ and update manifest.json + surface_mix.gd."""
import json
import os
import shutil

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
OUT_ROOT = os.path.join(ROOT, "tools", "audio", "remaster_surfaces", "out")
OUT_BANK = os.path.join(OUT_ROOT, "bank")
GAME_SURF = os.path.join(ROOT, "game", "sounds", "banks", "surfaces")


def main() -> None:
    meta = json.load(open(os.path.join(OUT_ROOT, "remaster_meta.json"), encoding="utf-8"))
    files_meta = meta["files"]
    sr = meta["rate_hz"]

    for rel, info in files_meta.items():
        src = os.path.join(OUT_BANK, rel)
        dst = os.path.join(GAME_SURF, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)

    manifest_path = os.path.join(GAME_SURF, "manifest.json")
    manifest = json.load(open(manifest_path, encoding="utf-8"))
    manifest["format"]["sample_rate"] = sr
    manifest["format"]["source"] = f"PCM16 mono {sr} Hz (remastered via tools/audio/remaster_surfaces)"

    # Update runtime_map with dedicated roll/skid + dirt/sand/snow!
    manifest["runtime_map"] = {
        "gravel": {
            "roll": "artofrally/gravel.wav",
            "skid": "remastered/gravel_skid.wav",
        },
        "grass": {
            "roll": "artofrally/grass.wav",
            "skid": "remastered/grass_skid.wav",
        },
        "dirt": {
            "roll": "remastered/dirt_roll.wav",
            "skid": "remastered/dirt_skid.wav",
        },
        "snow": {
            "roll": "remastered/snow_roll.wav",
            "skid": "remastered/snow_skid.wav",
        },
        "tarmac": {
            "roll": "cmr4/tarmac/tar_er21.wav",
            "skid": "cmr4/tarmac/tar_s2.wav",
            "peel": "cmr4/tarmac/tar_p2.wav",
            "lock": "cmr4/tarmac/tar_l2.wav",
        },
        "sand": {
            "roll": "remastered/sand_roll.wav",
        },
        "rumble": {
            "roll": "legacy/surf_rumble.wav",
        },
    }

    # Update matching entries in samples[] if present
    for s in manifest.get("samples", []):
        f = s.get("file", "")
        if f in files_meta and isinstance(s.get("prepared"), dict):
            info = files_meta[f]
            s["prepared"]["sha256"] = info["sha256"]
            s["prepared"]["sample_rate"] = sr
            s["prepared"]["frames"] = info["frames"]
            s["prepared"]["duration_s"] = round(info["frames"] / float(sr), 6)
            s["prepared"]["rms_dbfs"] = info["rms_dbfs"]
            s["prepared"]["peak_dbfs"] = info["peak_dbfs"]

    with open(manifest_path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(manifest, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print(f"APPLIED {len(files_meta)} remastered surface WAVs + updated manifest.json")

    # Wire snow / snowdeep in surface_mix.gd to use the new dedicated snow surface!
    sm_path = os.path.join(ROOT, "game", "scripts", "audio", "surface_mix.gd")
    if os.path.exists(sm_path):
        txt = open(sm_path, encoding="utf-8").read()
        old = '\t"snowdeep": "dirt",'
        new = '\t"snow": "snow",\n\t"snowdeep": "snow",\n\t"ice": "snow",'
        if old in txt:
            open(sm_path, "w", encoding="utf-8", newline="\n").write(txt.replace(old, new, 1))
            print("UPDATED surface_mix.gd: snow / snowdeep / ice -> snow")


if __name__ == "__main__":
    main()
