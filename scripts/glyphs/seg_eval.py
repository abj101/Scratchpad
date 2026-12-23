#!/usr/bin/env python3
"""Segmentation accuracy on fast-written words built from held-out UJI writers.

Letters by one writer are placed side by side with tight gaps (some overlapping), then split by a port
of MathStrokeSegmenter.swift scored with the text reading (best ASCII class, junk excluded).
"""
from __future__ import annotations

import argparse
from collections import defaultdict
import gzip
import json
import math
from pathlib import Path
import random

import numpy as np

import train_v2
import harvest

TEXT = set('abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,!\'-()/?:;"@#&%$*~|°·′−')
X_HEIGHT = set('acemnorsuvwxz')
OVERLAP_TOLERANCE, SPLIT_PENALTY, SCORED_LIMIT = .10, .223, 6


def box(strokes):
    xs = [p[0] for s in strokes for p in s]
    ys = [p[1] for s in strokes for p in s]
    return min(xs), min(ys), max(xs), max(ys)


def segment(strokes, normal_height, score, penalty=SPLIT_PENALTY):
    """Port of MathStrokeSegmenter.segment; returns cut indices."""
    n = len(strokes)
    if n < 2:
        return [0, n]
    boxes = [box([s]) for s in strokes]
    gap = .15 * normal_height
    suffix = boxes[:]
    for k in range(n - 2, -1, -1):
        suffix[k] = (min(boxes[k][0], suffix[k + 1][0]), 0, max(boxes[k][2], suffix[k + 1][2]), 0)
    forced, cur_max = [0], boxes[0][2]
    for k in range(1, n):
        if suffix[k][0] > cur_max + gap:
            forced.append(k)
            cur_max = boxes[k][2]
        else:
            cur_max = max(cur_max, boxes[k][2])
    if len(forced) > 1:
        forced.append(n)
        cuts = [0]
        for a, b in zip(forced, forced[1:]):
            cuts += [a + c for c in segment(strokes[a:b], normal_height, lambda g, o, a=a: score(g, a + o), penalty)[1:]]
        return cuts
    full = box(strokes)
    tolerance = OVERLAP_TOLERANCE * (full[3] - full[1])
    bounds = [k for k in range(1, n)
              if min(b[0] for b in boxes[k:]) - max(b[2] for b in boxes[:k]) > -tolerance]
    if not bounds:
        return [0, n]
    cuts = [0] + bounds + [n]
    if len(bounds) > SCORED_LIMIT:
        return cuts
    best, prev = [-math.inf] * len(cuts), [0] * len(cuts)
    best[0] = 0
    for i in range(1, len(cuts)):
        for j in range(i):
            total = best[j] + math.log(max(score((cuts[j], cuts[i]), 0), 1e-6)) - (penalty if j else 0)
            if total > best[i]:
                best[i], prev[i] = total, j
    chosen = [len(cuts) - 1]
    while chosen[-1] > 0:
        chosen.append(prev[chosen[-1]])
    return [cuts[c] for c in reversed(chosen)]


def make_words(rows, count, rng, words):
    by_writer = defaultdict(lambda: defaultdict(list))
    for row in rows:
        by_writer[row['writer']][row['label']].append(row['strokes'])
    out = []
    writers = sorted(by_writer)
    while len(out) < count:
        writer = by_writer[rng.choice(writers)]
        word = rng.choice(words)
        if not all(c in writer for c in word):
            continue
        heights = [box(s)[3] - box(s)[1] for c in X_HEIGHT if c in writer for s in writer[c]]
        xh = float(np.median(heights))
        strokes, cuts, x = [], [0], 0.0
        for c in word:
            glyph = rng.choice(writer[c])
            x0 = box(glyph)[0]
            shift = x - x0
            strokes += [[[p[0] + shift, p[1], p[2]] for p in s] for s in glyph]
            cuts.append(len(strokes))
            x = box(strokes[-len(glyph):])[2] + rng.uniform(-.12, .25) * xh
        out.append((word, strokes, cuts, xh))
    return out


def math_runs(rows, count, rng):
    """Left-to-right runs of 2-6 symbols cut from held-out CROHME formulas, by kind: `line` (one
    baseline), `script` (an exponent or subscript step), `slash` (a line run then a written /,
    which starts a fraction in the app; the numerator and denominator get rows of their own)."""
    formulas = defaultdict(list)
    for row in rows:
        formulas[row['ink_id'].rsplit(':', 1)[0]].append(row)
    slashes = [r['strokes'] for r in rows if r['label'] == '/']
    runs = defaultdict(list)
    for symbols in formulas.values():
        symbols.sort(key=lambda r: min(p[2] for s in r['strokes'] for p in s))
        height = float(np.median([box(r['strokes'])[3] - box(r['strokes'])[1] for r in symbols]))
        start, scripted = 0, False
        for k in range(1, len(symbols) + 1):
            if k < len(symbols):
                a, b = box(symbols[k - 1]['strokes']), box(symbols[k]['strokes'])
                step = abs((a[1] + a[3]) - (b[1] + b[3])) / 2
                if step < 1.2 * height and b[0] > a[0] and b[2] > a[2] and k - start < 6:
                    scripted |= step >= .4 * height
                    continue
            if k - start >= 2:
                run = symbols[start:k]
                strokes, cuts = [], [0]
                for r in run:
                    strokes += r['strokes']
                    cuts.append(len(strokes))
                label = [r['label'] for r in run]
                runs['script' if scripted else 'line'].append((label, strokes, cuts, height))
                if not scripted and slashes:
                    slash = rng.choice(slashes)
                    sb, rb = box(slash), box(strokes)
                    scale = height / max(sb[3] - sb[1], 1)
                    dx = rb[2] + rng.uniform(-.1, .15) * height - sb[0] * scale
                    dy = rb[3] - sb[3] * scale
                    clock = max(p[2] for st in strokes for p in st) + 10
                    placed = [[[p[0] * scale + dx, p[1] * scale + dy, p[2] + clock] for p in st] for st in slash]
                    runs['slash'].append((label + ['/'], strokes + placed, cuts + [len(strokes) + len(placed)], height))
            start, scripted = k, False
    for kind in runs:
        rng.shuffle(runs[kind])
    return {kind: value[:count] for kind, value in runs.items()}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument('records', type=Path)
    parser.add_argument('checkpoints', type=Path, nargs='+')
    parser.add_argument('--vocab', type=Path, required=True)
    parser.add_argument('--temperature', type=float, default=.73)
    parser.add_argument('--words', type=int, default=400)
    parser.add_argument('--split-penalty', type=float, nargs='+', default=[SPLIT_PENALTY])
    parser.add_argument('--math', action='store_true', help='records are CROHME formulas; score every non-junk class')
    args = parser.parse_args()
    rows = [json.loads(line) for line in gzip.open(args.records, 'rt', encoding='utf-8')]
    vocab = json.loads(args.vocab.read_text())['classes']
    dictionary = [w.strip() for w in open('/usr/share/dict/words') if 3 <= len(w.strip()) <= 7 and w.strip().islower()]
    sets = (math_runs(rows, args.words, random.Random(7)) if args.math
            else {'words': make_words(rows, args.words, random.Random(7), dictionary)})
    results = {}
    for checkpoint in args.checkpoints:
        model, _, ids = train_v2._checkpoint(argparse.Namespace(output=checkpoint.parent, checkpoint=checkpoint,
                                                                vocab=args.vocab))
        model.eval()
        labels = {c['id']: c['labels'] for c in vocab}
        text = np.array([i != 'junk' and (args.math or any(l in TEXT for l in labels[i])) for i in ids])
        for kind, samples in sorted(sets.items()):
            probs_by_sample = [harvest._group_probabilities(model, strokes, len(strokes), args.temperature)
                               for _, strokes, _, _ in samples]
            for penalty in args.split_penalty:
                exact = letters_right = letters = merges = splits = 0
                for (word, strokes, truth, xh), probs in zip(samples, probs_by_sample):
                    def score(group, offset, probs=probs):
                        p = probs.get((group[0] + offset, group[1] - group[0]))
                        return float(p[text].max()) if p is not None else 0.0

                    cuts = segment(strokes, xh, score, penalty)
                    exact += cuts == truth
                    merges += len(set(truth) - set(cuts))
                    splits += len(set(cuts) - set(truth))
                    got = {(a, b) for a, b in zip(cuts, cuts[1:])}
                    for (a, b), c in zip(zip(truth, truth[1:]), word):
                        letters += 1
                        p = probs.get((a, b - a))
                        if (a, b) in got and p is not None:
                            best = ids[int(np.argmax(np.where(text, p, -1)))]
                            letters_right += c in labels[best] or c.upper() in labels[best] or c.lower() in labels[best]
                results[f'{checkpoint.parent.name} {kind} n={len(samples)} penalty={penalty}'] = {
                    'exact': round(exact / len(samples), 3), 'symbols': round(letters_right / letters, 3),
                    'missedCuts': merges, 'extraCuts': splits}
    for key, value in results.items():
        print(key, json.dumps(value))


if __name__ == '__main__':
    main()
