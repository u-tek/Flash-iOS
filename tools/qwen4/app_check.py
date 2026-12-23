#!/usr/bin/env python3
"""Replay an app-engine session (app_engine_harness.m) through the numpy reference.

The trace holds, in order:
  R        a sequence reset (engine state cleared)
  <id>     a token that entered the model
  M / B    the app remembered this place / went back to it
  S <id>   a token the app sampled (greedy) from the logits after the last fed token

Every sampled token must be the reference argmax at that point (near-ties, where the
top two reference logits are closer than --tie, are reported but not failed). This
checks the app's own prompt handling and state reuse across turns, not just the layer
math: a token fed twice, skipped, or fed at the wrong position changes later argmaxes.

  python app_check.py --model tiny_fm --trace app_trace.txt
"""

from __future__ import annotations

import argparse
import copy
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from qwen4_ref import Qwen4Ref  # noqa: E402

STATE = ("pos", "kv", "conv", "S", "prev_tokens", "ple_hist", "idx")  # what reset() sets


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--trace", required=True)
    ap.add_argument("--tie", type=float, default=1e-3)
    a = ap.parse_args()

    events = [ln.split() for ln in Path(a.trace).read_text().splitlines() if ln.strip()]
    ref = None
    logits = None
    fed = sampled = ok = ties = 0
    seg = 0
    bad = []
    mark = {}
    for ev in events:
        if ev[0] == "R":
            ref = Qwen4Ref(a.model)
            logits = None
            seg += 1
        elif ev[0] == "M":
            mark = {k: copy.deepcopy(getattr(ref, k)) for k in STATE if hasattr(ref, k)}
        elif ev[0] == "B":
            for k, v in mark.items():
                setattr(ref, k, v)
            logits = None
        elif ev[0] == "S":
            tok = int(ev[1])
            sampled += 1
            if logits is None:
                bad.append(f"segment {seg}: sampled {tok} before any token was fed")
                continue
            order = np.argsort(-logits)
            want = int(order[0])
            if tok == want:
                ok += 1
            elif logits[order[0]] - logits[tok] < a.tie:
                ties += 1
                print(f"segment {seg}: near-tie, app {tok} vs reference {want} "
                      f"(gap {logits[order[0]] - logits[tok]:.2e})")
            else:
                bad.append(f"segment {seg}, after {fed} fed tokens: app sampled {tok}, reference argmax {want} "
                           f"(logits {logits[tok]:.4f} vs {logits[want]:.4f})")
        else:
            if ref is None:
                ref = Qwen4Ref(a.model)
                seg += 1
            logits, _ = ref.step(int(ev[0]))
            fed += 1
    print(f"{seg} sequences, {fed} tokens fed, {sampled} sampled: {ok} match the reference, "
          f"{ties} near-ties, {len(bad)} mismatches")
    for b in bad[:20]:
        print("  " + b)
    if sampled == 0:
        print("FAIL: no sampled tokens in the trace")
        sys.exit(1)
    print("PASS" if not bad else "FAIL")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
