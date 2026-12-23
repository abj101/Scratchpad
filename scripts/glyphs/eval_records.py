#!/usr/bin/env python3
"""Per-label top-1 accuracy of checkpoints on a held-out record file (e.g. uji-valid)."""
from __future__ import annotations

import argparse
from collections import Counter
import gzip
import json
from pathlib import Path

import numpy as np

import train_v2
import harvest


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("records", type=Path)
    parser.add_argument("checkpoints", type=Path, nargs="+")
    parser.add_argument("--vocab", type=Path, required=True)
    parser.add_argument("--temperature", type=float, default=.71)
    args = parser.parse_args()
    rows = [json.loads(line) for line in gzip.open(args.records, "rt", encoding="utf-8")]
    labels = {c["id"]: c["labels"] for c in json.loads(args.vocab.read_text())["classes"]}
    results = {}
    for checkpoint in args.checkpoints:
        model, _, ids = train_v2._checkpoint(argparse.Namespace(output=checkpoint.parent, checkpoint=checkpoint, vocab=args.vocab))
        model.eval()
        right, total, wrong = Counter(), Counter(), Counter()
        for row in rows:
            strokes = row["strokes"]
            probabilities = harvest._group_probabilities(model, strokes, len(strokes), args.temperature).get((0, len(strokes)))
            if probabilities is None:
                continue
            predicted = ids[int(np.argmax(probabilities))]
            total[row["label"]] += 1
            if predicted == row["class"]:
                right[row["label"]] += 1
            else:
                wrong[(row["label"], labels[predicted][0])] += 1
        results[checkpoint.parent.name] = {"overall": sum(right.values()) / sum(total.values()),
                                           "perLabel": {k: right[k] / total[k] for k in total},
                                           "topErrors": [[a, b, n] for (a, b), n in wrong.most_common(15)]}
    print(json.dumps(results, ensure_ascii=False))


if __name__ == "__main__":
    main()
