"""Prepare and install ACC common.bank surfaces (gravel, dirt, sand, tarmac roll, kerb) into game/sounds/banks/surfaces/."""
import hashlib
import json
import os
import wave
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
ACC_WAVS = os.path.join(ROOT, "tools", "audio", "ac_common_extract", "wavs")
GAME_SURF = os.path.join(ROOT, "game", "sounds", "banks", "surfaces")
ACC_DST = os.path.join(GAME_SURF, "acc")

SR = 44100
ROLL_RMS_DB = -16.737
SLIP_RMS_DB = -13.295


def load_mono(path: str) -> np.ndarray:
    with wave.open(path, "rb") as w:
        sr, nf, ch = w.getframerate(), w.getnframes(), w.getnchannels()
        assert sr == SR, f"Unexpected SR {sr} in {path}"
        raw = w.readframes(nf)
    x = np.frombuffer(raw, dtype=np.int16).astype(np.float64) / 32768.0
    if ch > 1:
        x = x.reshape(-1, ch).mean(axis=1)
    x -= np.mean(x)
    return x


def bake_seamless(x: np.ndarray, fade_ms: float = 80.0) -> np.ndarray:
    fade = min(len(x) // 6, int(round(SR * fade_ms * 0.001)))
    body = len(x) - fade
    out = x[:body].copy()
    t = np.linspace(0.0, 1.0, fade)
    w_in = np.sin(0.5 * np.pi * t)
    w_tail = np.cos(0.5 * np.pi * t)
    out[:fade] = x[:fade] * w_in + x[body : body + fade] * w_tail
    return out


def finalize(x: np.ndarray, target_rms_db: float) -> np.ndarray:
    x = x - np.mean(x)
    target_rms = 10.0 ** (target_rms_db / 20.0)
    rms = np.sqrt(np.mean(x * x)) + 1e-12
    x = x * (target_rms / rms)
    # Soft-knee true-peak safety ceiling (-1.05 dBFS = 0.886)
    knee, ceil = 0.72, 0.886
    a = np.abs(x)
    m = a > knee
    x[m] = np.sign(x[m]) * (knee + (ceil - knee) * np.tanh((a[m] - knee) / (ceil - knee)))
    # Tiny zero-step seam polish if needed
    jump = x[0] - x[-1]
    if abs(jump) > 1e-4:
        fade = min(len(x) // 16, int(0.004 * SR))
        w = 0.5 * (1.0 - np.cos(np.pi * np.linspace(0.0, 1.0, fade)))
        x[-fade:] += jump * w * 0.5
        x[:fade] -= jump * (1.0 - w) * 0.5
    return x


def write_wav_mono16(path: str, x: np.ndarray) -> dict:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    rng = np.random.default_rng(0xACC2026)
    dither = (rng.random(len(x)) - rng.random(len(x))) / 32768.0
    i16 = np.clip(np.round((x + dither) * 32767.0), -32768, 32767).astype(np.int16)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(i16.tobytes())

    xf = i16.astype(np.float64) / 32768.0
    pk = float(np.max(np.abs(xf))) + 1e-12
    rms = float(np.sqrt(np.mean(xf * xf))) + 1e-12
    xm1, x0, x1, x2 = np.roll(xf, 1), xf, np.roll(xf, -1), np.roll(xf, -2)
    tp = pk
    for t in (0.25, 0.5, 0.75):
        y = (((0.5 * (x2 - xm1) + 1.5 * (x0 - x1)) * t + (xm1 - 2.5 * x0 + 2.0 * x1 - 0.5 * x2)) * t + 0.5 * (x1 - xm1)) * t + x0
        tp = max(tp, float(np.max(np.abs(y))))
    return {
        "sha256": hashlib.sha256(open(path, "rb").read()).hexdigest(),
        "frames": len(i16),
        "duration_s": round(len(i16) / float(SR), 4),
        "peak_db": round(20 * np.log10(pk), 2),
        "tp_db": round(20 * np.log10(tp), 2),
        "rms_db": round(20 * np.log10(rms), 2),
        "clipped": int(np.sum(np.abs(i16) >= 32767)),
        "seam": round(abs(float(xf[0] - xf[-1])), 4),
    }


def fft_eq(x: np.ndarray, gains_fn) -> np.ndarray:
    """Zero-phase circular FFT EQ (preserves exact loop periodicity with zero seam step)."""
    X = np.fft.rfft(x)
    freqs = np.fft.rfftfreq(len(x), 1.0 / SR)
    g = gains_fn(freqs)
    return np.fft.irfft(X * g, n=len(x))


def make_snow_from_sand(sand_x: np.ndarray, is_skid: bool) -> np.ndarray:
    """Subtle cold-snow shaping of ACC 14_sand.wav: cushioned low-mid, softened sand grit, crisp cold crunch."""
    def curve(f: np.ndarray) -> np.ndarray:
        f_safe = np.maximum(f, 1.0)
        # Smooth HPF (85 Hz roll / 115 Hz skid)
        hpf_fc = 115.0 if is_skid else 85.0
        hpf = 1.0 / np.sqrt(1.0 + (hpf_fc / f_safe) ** 4)
        # Smooth LPF (9200 Hz roll / 9800 Hz skid)
        lpf_fc = 9800.0 if is_skid else 9200.0
        lpf = 1.0 / np.sqrt(1.0 + (f_safe / lpf_fc) ** 4)
        # Gentle bell helper in dB
        def bell(fc, oct_w, db):
            return db * np.exp(-0.5 * (np.log2(f_safe / fc) / oct_w) ** 2)
        db = (
            bell(210.0, 0.70, 1.5 if is_skid else 2.4)    # soft cushioned snowpack body
            + bell(1350.0, 0.65, -3.0 if is_skid else -3.8)  # soften dry sand midrange grit
            + bell(4200.0, 0.85, 3.0 if is_skid else 2.2)    # crisp cold crystalline snow crunch
        )
        return hpf * lpf * (10.0 ** (db / 20.0))

    # Slight 0.94x pitch-down via circular resample for slightly heavier, colder snow texture
    n = len(sand_x)
    n_slow = int(round(n / 0.94))
    idx = np.linspace(0.0, n, n_slow, endpoint=False) % n
    x_slow = np.interp(idx, np.arange(n), sand_x)
    x_slow = bake_seamless(x_slow, 80.0)
    return fft_eq(x_slow, curve)


def main() -> None:
    jobs = [
        ("13_gravel.wav", "gravel_roll.wav", ROLL_RMS_DB),
        ("13_gravel.wav", "gravel_skid.wav", SLIP_RMS_DB),
        ("23_dirt3.wav",  "dirt_roll.wav",   ROLL_RMS_DB),
        ("06_dirt.wav",   "dirt_skid.wav",   SLIP_RMS_DB),
        ("14_sand.wav",   "sand_roll.wav",   ROLL_RMS_DB),
        ("25_old.wav",    "tarmac_roll.wav", ROLL_RMS_DB),
        ("19_kerb.wav",   "rumble_kerb.wav", ROLL_RMS_DB),
    ]

    for src_name, dst_name, target_rms in jobs:
        x = load_mono(os.path.join(ACC_WAVS, src_name))
        x = bake_seamless(x, 80.0)
        x = finalize(x, target_rms)
        st = write_wav_mono16(os.path.join(ACC_DST, dst_name), x)
        print(
            f"{dst_name:18s} <- {src_name:14s} | dur={st['duration_s']:5.2f}s | "
            f"pk={st['peak_db']:6.2f} dBFS | TP={st['tp_db']:6.2f} dBTP | "
            f"rms={st['rms_db']:6.2f} dB | clip={st['clipped']} | seam={st['seam']:.4f}"
        )

    # Snow roll & skid lightly modified from ACC 14_sand.wav
    sand_raw = load_mono(os.path.join(ACC_WAVS, "14_sand.wav"))
    for dst_name, is_skid, target_rms in [
        ("snow_roll.wav", False, ROLL_RMS_DB),
        ("snow_skid.wav", True,  SLIP_RMS_DB),
    ]:
        xs = make_snow_from_sand(sand_raw, is_skid)
        xs = finalize(xs, target_rms)
        st = write_wav_mono16(os.path.join(ACC_DST, dst_name), xs)
        print(
            f"{dst_name:18s} <- 14_sand(snow)  | dur={st['duration_s']:5.2f}s | "
            f"pk={st['peak_db']:6.2f} dBFS | TP={st['tp_db']:6.2f} dBTP | "
            f"rms={st['rms_db']:6.2f} dB | clip={st['clipped']} | seam={st['seam']:.4f}"
        )

    manifest_path = os.path.join(GAME_SURF, "manifest.json")
    manifest = json.load(open(manifest_path, encoding="utf-8"))

    manifest["runtime_map"]["gravel"] = {
        "roll": "acc/gravel_roll.wav",
        "skid": "acc/gravel_skid.wav",
    }
    manifest["runtime_map"]["dirt"] = {
        "roll": "acc/dirt_roll.wav",
        "skid": "acc/dirt_skid.wav",
    }
    manifest["runtime_map"]["snow"] = {
        "roll": "acc/snow_roll.wav",
        "skid": "acc/snow_skid.wav",
    }
    manifest["runtime_map"]["sand"] = {
        "roll": "acc/sand_roll.wav",
    }
    manifest["runtime_map"]["tarmac"]["roll"] = "acc/tarmac_roll.wav"
    manifest["runtime_map"]["rumble"] = {
        "roll": "acc/rumble_kerb.wav",
    }

    basis = manifest.setdefault("runtime_map_basis", {})
    basis["gravel"] = "ACC common.bank (13_gravel.wav, 44.1 kHz mono seamless loop, calibrated roll/skid)"
    basis["dirt"] = "ACC common.bank (23_dirt3.wav roll + 06_dirt.wav skid, 44.1 kHz mono seamless loops)"
    basis["snow"] = "ACC common.bank 14_sand.wav lightly shaped for cold snowpack (0.94x pitch + cushioned low-mid + crystalline crunch)"
    basis["sand"] = "ACC common.bank (14_sand.wav, 44.1 kHz mono seamless loop)"
    basis["tarmac"] = "ACC common.bank tarmac roll (25_old.wav, 44.1 kHz mono) + CMR4 tar set 2 slip (tar_s2/tar_p2/tar_l2)"
    basis["rumble"] = "ACC common.bank kerb (19_kerb.wav, 44.1 kHz mono seamless loop)"

    with open(manifest_path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(manifest, fh, indent=2, ensure_ascii=False)
        fh.write("\n")

    # Wire snow / snowdeep / ice in surface_mix.gd to use the new dedicated snow surface
    sm_path = os.path.join(ROOT, "game", "scripts", "audio", "surface_mix.gd")
    if os.path.exists(sm_path):
        txt = open(sm_path, encoding="utf-8").read()
        old = '\t"snowdeep": "dirt",'
        new = '\t"snow": "snow",\n\t"snowdeep": "snow",\n\t"ice": "snow",'
        if old in txt:
            open(sm_path, "w", encoding="utf-8", newline="\n").write(txt.replace(old, new, 1))
            print("UPDATED surface_mix.gd: snow / snowdeep / ice -> snow")

    # Verify every file referenced in runtime_map exists on disk
    missing = []
    for surf, roles in manifest["runtime_map"].items():
        for role, rel in roles.items():
            if not os.path.exists(os.path.join(GAME_SURF, rel)):
                missing.append((surf, role, rel))
    print(f"\nUpdated manifest.json | missing runtime_map files: {len(missing)}")
    if missing:
        raise RuntimeError(f"Missing files: {missing}")


if __name__ == "__main__":
    main()
