#!/usr/bin/env python3
"""Segmentation junk from CROHME formulas: real neighbouring symbols written too close for the app's
forced gap cut (0.15 x symbol height), plus a symbol followed by a written / (which starts a fraction).

Reads the converted crohme-{train,valid} formula records and writes crohme-merge-{train,valid}.
"""
from __future__ import annotations

from collections import Counter, defaultdict
import gzip
import json
from pathlib import Path
import random

import datasets
from train_v2 import label_maps

ROOT = Path(__file__).resolve().parents[2]
LIMITS = {"train": (10000, 3000), "valid": (1000, 300)}


def box(strokes):
    xs = [p[0] for s in strokes for p in s]
    ys = [p[1] for s in strokes for p in s]
    return min(xs), min(ys), max(xs), max(ys)


def close_pairs(symbols: list[dict], height: float) -> list[list]:
    """Time-ordered neighbours on one line (or a script step) whose gap the app would not cut on."""
    pairs = []
    for a, b in zip(symbols, symbols[1:]):
        ba, bb = box(a["strokes"]), box(b["strokes"])
        step = abs((ba[1] + ba[3]) - (bb[1] + bb[3])) / 2
        if bb[0] > ba[0] and bb[2] > ba[2] and step < 1.2 * height and bb[0] - ba[2] < .15 * height:
            pairs.append(a["strokes"] + b["strokes"])
    return pairs


def with_slash(symbol: list, slash: list, height: float, rng: random.Random) -> list:
    sb, ab = box(slash), box(symbol)
    scale = height / max(sb[3] - sb[1], 1)
    dx = ab[2] + rng.uniform(-.1, .15) * height - sb[0] * scale
    dy = ab[3] - sb[3] * scale
    clock = max(p[2] for s in symbol for p in s) + 10
    return symbol + [[[p[0] * scale + dx, p[1] * scale + dy, p[2] + clock] for p in s] for s in slash]


def main() -> None:
    _, _, label_to_class = label_maps(ROOT / "scripts/glyphs/math-vocab-g3.json")
    directory = ROOT / "build/datasets"
    rng, counts = random.Random(20261221), Counter()
    with datasets._gzip_writers(directory, "crohme-merge", tuple(LIMITS)) as writers:
        for split, (pair_limit, slash_limit) in LIMITS.items():
            formulas = defaultdict(list)
            for line in gzip.open(directory / f"crohme-{split}.jsonl.gz", "rt", encoding="utf-8"):
                row = json.loads(line)
                if row["ink_id"].startswith("crohme-formula:"):
                    formulas[row["ink_id"].rsplit(":", 1)[0]].append(row)
            pairs, singles, slashes = [], [], []
            for symbols in formulas.values():
                symbols.sort(key=lambda r: min(p[2] for s in r["strokes"] for p in s))
                heights = sorted(box(r["strokes"])[3] - box(r["strokes"])[1] for r in symbols)
                height = heights[len(heights) // 2]
                pairs += close_pairs(symbols, height)
                singles += [(r["strokes"], height) for r in symbols if r["label"] not in "/−"]
                slashes += [r["strokes"] for r in symbols if r["label"] == "/"]
            rng.shuffle(pairs)
            junk = pairs[:pair_limit]
            for _ in range(slash_limit if slashes else 0):
                symbol, height = rng.choice(singles)
                junk.append(with_slash(symbol, rng.choice(slashes), height, rng))
            for index, strokes in enumerate(junk):
                record = datasets._record("crohme-merge", split, None, "<unk>", strokes,
                                          f"crohme-merge:{split}:{index}", label_to_class)
                record["rawLabel"] = "merge"
                datasets._write_record(writers[split], record, counts)
            print(split, {"closePairs": len(pairs), "slashes": len(slashes)})
    print(dict(counts))


if __name__ == "__main__":
    pair = close_pairs([{"strokes": [[[0, 0, 0], [10, 10, 1]]]}, {"strokes": [[[11, 0, 2], [20, 10, 3]]]}], 10)
    assert len(pair) == 1 and close_pairs([{"strokes": [[[0, 0, 0], [10, 10, 1]]]},
                                           {"strokes": [[[30, 0, 2], [40, 10, 3]]]}], 10) == []
    main()
