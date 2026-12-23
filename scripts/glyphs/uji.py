#!/usr/bin/env python3
"""Convert UJI Pen Characters v2 (CC BY 4.0, UCI dataset 177) into glyph training records.

The source's own split is kept: its 40 "trn" writers train, its 20 "tst" writers validate.
Letters, digits and ASCII punctuation in the math vocabulary are kept; accented and other
non-vocabulary characters are skipped. UJI has no timestamps, so points get ordinal times.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from pathlib import Path
import random
import re

import datasets
from train_v2 import label_maps

ROOT = Path(__file__).resolve().parents[2]
ALIASES = {"-": "−", "'": "′"}
X_HEIGHT = set("acemnorsuvwxz")
MERGES = {"train": 8000, "valid": 800}


def merge(a: list, b: list, gap: float) -> list:
    """b's strokes placed right of a's, `gap` apart (negative overlaps): two letters read as one."""
    a_max = max(p[0] for s in a for p in s)
    shift = a_max + gap - min(p[0] for s in b for p in s)
    clock = max(p[2] for s in a for p in s) + 10
    return a + [[[p[0] + shift, p[1], p[2] + clock] for p in s] for s in b]


def merges(by_writer: dict, count: int, rng: random.Random):
    """Junk for the segmenter: neighbouring letters too close for the forced gap cut (0.15 x-height)."""
    writers = sorted(by_writer)
    for index in range(count):
        letters = by_writer[rng.choice(writers)]
        heights = sorted(max(p[1] for s in g for p in s) - min(p[1] for s in g for p in s)
                         for c in X_HEIGHT for g in letters.get(c, []))
        (left, a), (right, b) = (rng.choice(list(letters.items())) for _ in range(2))
        yield f"{left}{right}", index, merge(rng.choice(a), rng.choice(b),
                                              rng.uniform(-.12, .15) * heights[len(heights) // 2])


def parse(text: str) -> list[tuple[str, str, list[list[list[int]]]]]:
    """(label, sample id, strokes) for every WORD in ujipenchars2.txt."""
    samples = []
    for block in re.split(r"^WORD ", text, flags=re.M)[1:]:
        lines = block.splitlines()
        label, sample = lines[0].split()[:2]
        strokes, clock = [], 0
        for line in lines[1:]:
            if "POINTS" not in line:
                continue
            values = [int(v) for v in line.split("#", 1)[1].split()]
            stroke = []
            for x, y in zip(values[::2], values[1::2]):
                stroke.append([x, y, clock])
                clock += 10
            strokes.append(stroke)
        samples.append((label, sample, strokes))
    return samples


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True, help="ujipenchars2.txt")
    parser.add_argument("--build-dir", type=Path, default=ROOT / "build")
    parser.add_argument("--vocab", type=Path, default=ROOT / "Sources/CanvasKit/Resources/math-vocab.json")
    args = parser.parse_args()
    _, _, label_to_class = label_maps(args.vocab)
    counts, skipped = Counter(), Counter()
    letters = {"train": defaultdict(lambda: defaultdict(list)), "valid": defaultdict(lambda: defaultdict(list))}
    with datasets._gzip_writers(args.build_dir / "datasets", "uji", ("train", "valid")) as writers:
        for label, sample, strokes in parse(args.source.read_text(encoding="utf-8")):
            label = ALIASES.get(label, label)
            if label not in label_to_class or not strokes:
                skipped[label] += 1
                continue
            split = "train" if sample.startswith("trn_") else "valid"
            writer = sample.split("_")[2].split("-")[0]
            record = datasets._record("uji", split, writer, label, strokes, f"uji:{sample}:{label}", label_to_class)
            datasets._write_record(writers[split], record, counts)
            if label.isalnum():
                letters[split][writer][label].append(strokes)
    rng = random.Random(20261220)
    with datasets._gzip_writers(args.build_dir / "datasets", "uji-merge", ("train", "valid")) as writers:
        for split, count in MERGES.items():
            for pair, index, strokes in merges(letters[split], count, rng):
                record = datasets._record("uji-merge", split, None, "<unk>", strokes,
                                          f"uji-merge:{split}:{index}", label_to_class)
                record["rawLabel"] = f"merge:{pair}"
                datasets._write_record(writers[split], record, counts)
    print({"written": dict(counts), "skipped": dict(skipped)})


if __name__ == "__main__":
    assert parse("WORD a trn_UJI_W01-01\n  NUMSTROKES 2\n  POINTS 2 # 1 2 3 4\n  POINTS 1 # 5 6\n") == \
        [("a", "trn_UJI_W01-01", [[[1, 2, 0], [3, 4, 10]], [[5, 6, 20]]])]
    assert merge([[[0, 0, 0], [10, 0, 10]]], [[[50, 5, 0]]], -2) == [[[0, 0, 0], [10, 0, 10]], [[8, 5, 20]]]
    main()
