"""Bake timing only for the rally PCM banks. Run with Python and NumPy."""
import json
import re
import wave
from pathlib import Path

import numpy as np

GAME = Path(__file__).resolve().parents[2] / "game"
# Recorded pulses per nominal revolution, measured from successive RPM layers.
# These are recording rates, not necessarily the firing order of the car.
ORDERS = {
    "civic-sir-ii": 2.04, "civic-type-r": 2.06, "fiat-131-abarth": 2.0,
    "mini-cooper": 1.96, "motor-sport-elise": 2.36, "mx-5": 2.245,
    "mx-5-18-rs": 1.70, "new-beetle-20": 1.94, "peugeot-206-s16": 1.985,
    "porsche-911-24s": 2.91, "stratos-rally-car": 1.03, "trueno-gt-apex": 2.32,
    "v8-1967": 4.11, "v8-f100-1970": 4.11, "vitz-rs": 1.575,
    "vw-golf-mk1": 1.96, "zmz-402": 1.96, "rt-porsche-356b-2000gs": 2.10,
}


def measure(voice, order, loop):
    with wave.open(str(GAME / voice["path"][6:])) as wav:
        rate = wav.getframerate()
        assert wav.getsampwidth() == 2
        data = np.frombuffer(wav.readframes(wav.getnframes()), "<i2")
        x = data.reshape(-1, wav.getnchannels()).mean(axis=1)
    start = int(loop.get("start_s", 0) * rate)
    end = min(len(x), int(loop["end_s"] * rate)) if "end_s" in loop else len(x)
    x = x[start:end]
    fade = int(512 * rate / 44100)
    nominal = order * voice["reference"] / 60
    # Search narrowly so unrelated harmonics cannot retune a sample.
    size = 1 << (len(x) * 8 - 1).bit_length()
    spectrum = abs(np.fft.rfft(x * np.hanning(len(x)), size))
    center = nominal * size / rate
    lo, hi = round(center * .98), round(center * 1.02)
    peak = lo + np.argmax(spectrum[lo:hi + 1])
    hz = peak * rate / size if spectrum[peak] > .08 * spectrum.max() else nominal
    cycles = int((len(x) - fade) * hz / rate)
    span = round(cycles * rate / hz)
    assert cycles > 0 and 4 * fade <= span <= len(x) - fade
    # Match the existing Godot wrap crossfade, then locate the positive peak.
    y = x[fade:fade + span].copy()
    y[-fade:] += (x[:fade] - y[-fade:]) * np.linspace(0, 1, fade)
    phase = np.angle(np.fft.rfft(y)[cycles])
    offset = round((-phase / (2 * np.pi) % 1) * span / cycles) % span
    return dict(rate=rate, begin=start + fade, frames=span, offset=offset, cycles=cycles)


def bake():
    manifests = set()
    for scene in (GAME / "scenes/rally").rglob("*.tscn"):
        manifests.update(re.findall(r'engine_bank_manifest_path = "res://([^"]+)"', scene.read_text("utf8")))
    result = {}
    for path in sorted(manifests):
        bank = json.loads((GAME / path).read_text("utf8"))
        order = ORDERS[Path(path).parent.name]
        loops = {s.get("key", Path(s["file"]).stem): s.get("loop", {}) for s in bank.get("samples", [])}
        for group in ("engine", "exhaust", "coast_engine", "coast_exhaust"):
            for voice in bank.get(group, []):
                key = voice["path"]
                timing = measure(voice, order, loops.get(Path(key).stem, {}))
                timing["order"] = order
                assert key not in result or result[key] == timing
                result[key] = timing
    return result


if __name__ == "__main__":
    data = bake()
    lines = [f"  {json.dumps(k)}: {json.dumps(v)}" for k, v in sorted(data.items())]
    (GAME / "data/rally/engine_phase.json").write_text("{\n" + ",\n".join(lines) + "\n}\n", encoding="utf8")
    print(f"Calibrated {len(data)} loops")
