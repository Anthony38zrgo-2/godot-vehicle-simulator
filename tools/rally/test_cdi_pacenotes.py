#!/usr/bin/env python3
"""Suite de verificación de pacenotes CDI (SS01-SS08).

Valida:
  1. Vocabulario estricto CDI: solo curvas, cambios de rasante y peligros (care/caution).
  2. Trazabilidad de peligros: todo caution > 0 proviene de `steep_serpentin` o
     `unprotected_abyss`; todo `unprotected_abyss` usa exclusivamente `caution=1` (cuidado).
  3. Cobertura de `vertical_features` (crest/jump_brow) del manifest en ida y reversa.
  4. Monotonicidad de puertas, rango de nodos y slots de voz CMR2 válidos (0..58).
  5. Metadatos `reverse_route` correctos para SS01-SS04 (False) y SS05-SS08 (True).
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
for _p in (ROOT / "tools" / "pacenote-tooling" / "v2", ROOT / "tools" / "rally"):
    if str(_p) not in sys.path:
        sys.path.insert(0, str(_p))

from pacenote_analyzer_v2 import decode_cmr2_slots  # noqa: E402
from generate_cdi_pacenotes import ALLOWED_HAZARDS, CDI_STAGES, check_freshness  # noqa: E402


def decode_fields(word: int) -> dict:
    w = int(word) & 0xFFFFFFFF
    return {
        "kind": w & 15,
        "direction": (w >> 4) & 3,
        "distance": (w >> 6) & 15,
        "length": (w >> 10) & 3,
        "turn": (w >> 12) & 7,
        "surface": (w >> 15) & 3,
        "hazard": (w >> 17) & 15,
        "caution": (w >> 21) & 3,
        "junction": (w >> 23) & 1,
        "no_cut": (w >> 24) & 1,
        "ending": (w >> 25) & 7,
        "side": (w >> 28) & 3,
    }


def main() -> int:
    failures: list[str] = []

    def check(ok: bool, msg: str) -> None:
        print(("PASS " if ok else "FAIL ") + msg)
        if not ok:
            failures.append(msg)

    ok_fresh, stale = check_freshness([s["stage_id"] for s in CDI_STAGES])
    check(ok_fresh, f"Freshness fingerprint de 8 etapas CDI (stale={stale})")

    total_calls = 0
    total_steep = 0
    total_abyss = 0
    total_crests = 0

    for spec in CDI_STAGES:
        sid = spec["stage_id"]
        map_id = spec["map_id"]
        reverse = bool(spec["reverse"])

        pace_path = ROOT / "game" / "data" / "rally" / "pacenotes" / f"{sid}.json"
        cand_path = ROOT / "game" / "docs" / "rally" / "pacenotes" / f"{sid}_candidates.json"
        route_path = ROOT / "game" / "data" / "rally" / f"{map_id}_route.json"
        manifest_path = ROOT / "game" / "assets" / "rally" / map_id / "manifest.json"

        doc = json.loads(pace_path.read_text(encoding="utf-8"))
        cand = json.loads(cand_path.read_text(encoding="utf-8"))
        route = json.loads(route_path.read_text(encoding="utf-8"))
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

        calls = doc.get("calls", [])
        gates = doc.get("gates", [])
        check(len(calls) >= 20 and len(calls) == len(gates),
              f"{sid}: calls==gates>=20 ({len(calls)}/{len(gates)})")
        check(bool(doc.get("reverse_route", False)) == reverse,
              f"{sid}: reverse_route=={reverse}")
        check(doc.get("stage_id") == sid, f"{sid}: stage_id correcto")

        # Monotonicidad de puertas y distancias
        dists = [float(g["route_distance_m"]) for g in gates]
        check(all(a < b for a, b in zip(dists, dists[1:])),
              f"{sid}: route_distance_m estrictamente creciente")
        check(all(0.0 <= d <= float(doc["total_distance_m"]) + 0.1 for d in dists),
              f"{sid}: puertas dentro de la longitud de ruta")

        # Contrato estricto de vocabulario en cada palabra
        bad_vocab = []
        bad_slots = []
        caution_call_indices = set()
        for idx, word in enumerate(calls):
            f = decode_fields(word)
            if (
                f["hazard"] not in ALLOWED_HAZARDS
                or f["junction"] != 0
                or f["turn"] not in (0, 1, 2)
                or f["surface"] not in (0, 1)
                or f["no_cut"] != 0
                or f["side"] != 0
                or f["ending"] != 0
                or (f["kind"] == 0 and f["hazard"] == 0 and f["caution"] == 0)
            ):
                bad_vocab.append((idx, f))
            slots = decode_cmr2_slots(int(word))
            if not slots or any(not (0 <= sl <= 58) for sl in slots):
                bad_slots.append((idx, slots))
            if f["caution"] > 0:
                caution_call_indices.add(idx)
            if f["hazard"] in (1, 2, 14):
                total_crests += 1

        check(not bad_vocab, f"{sid}: vocabulario estricto CDI ({len(bad_vocab)} violaciones)")
        check(not bad_slots, f"{sid}: slots CMR2 válidos 0..58 ({len(bad_slots)} inválidos)")

        # Trazabilidad de caution: solo steep_serpentin o unprotected_abyss
        events = cand.get("events", [])
        steep_evts = [e for e in events if e.get("type") == "steep_serpentin"]
        abyss_evts = [e for e in events if e.get("type") == "unprotected_abyss"]
        total_steep += len(steep_evts)
        total_abyss += len(abyss_evts)

        check(all(int(e.get("caution_level", 0)) == 1 for e in abyss_evts),
              f"{sid}: todo unprotected_abyss usa solo caution=1 (cuidado)")

        authorized_caution_calls = set()
        for e in steep_evts + abyss_evts:
            for cid in e.get("emitted_call_ids", []):
                authorized_caution_calls.add(int(cid))
        # El caution hoisting de v3 puede subir un caution al inicio de una cadena enlazada (distance in 1..2)
        for cid in list(authorized_caution_calls):
            k = cid
            while k > 0 and decode_fields(calls[k])["distance"] in (1, 2):
                k -= 1
                authorized_caution_calls.add(k)
        unauthorized = caution_call_indices - authorized_caution_calls
        check(not unauthorized,
              f"{sid}: todo caution trazado a serpentín/abismo (no autorizados={unauthorized})")

        # Cobertura de vertical_features (crest / jump_brow) del manifest
        vfeats = [vf for vf in manifest.get("source", {}).get("vertical_features", [])
                  if vf.get("type") in ("crest", "jump_brow")]
        vrt_evts = [e for e in events if e.get("type") in ("crest", "jump")]
        check(len(vrt_evts) >= len(vfeats),
              f"{sid}: cambios de rasante cubren manifest ({len(vrt_evts)} >= {len(vfeats)})")

        total_calls += len(calls)

    check(total_steep >= 4, f"Global: serpentines con pendiente fuerte detectados ({total_steep})")
    check(total_crests >= 30, f"Global: cambios de rasante emitidos ({total_crests})")
    print(f"\nResumen CDI: {total_calls} llamadas totales, {total_crests} rasantes, "
          f"{total_steep} serpentines pendientes, {total_abyss} abismos sin guardarrail.")

    if failures:
        print(f"\nFALLARON {len(failures)} checks.", file=sys.stderr)
        return 1
    print("\nCDI_PACENOTES_PYTHON_TESTS PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
