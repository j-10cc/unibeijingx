#!/usr/bin/env python3
"""Build an isolated Pinyin preview and benchmark compact stroke encodings."""

import argparse
import hashlib
import json
import random
import shutil
import struct
import subprocess
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PREVIEW = Path(__file__).resolve().parent
PINYIN = ROOT / "source/main/PinyinIME"
OUTPUT = ROOT / ".build/handwriting-preview"
REQUIRED = "一二三十中日曰土士未末人入大小上下国木本口田川小永你我他北京上海重庆凹凸"
SCHEMES = ("A", "B", "C")


def gb2312(level1_only=False):
    chars = set()
    for row in range(0xB0, 0xD8 if level1_only else 0xF8):
        for col in range(0xA1, 0xFF):
            chars.update(bytes((row, col)).decode("gb2312", errors="ignore"))
    return chars


def template_strokes(path, supported):
    strokes = {}
    with path.open(encoding="utf-8") as stream:
        for line in stream:
            row = json.loads(line)
            char, medians = row["character"], row["medians"]
            if char in supported and medians and all(medians):
                strokes[char] = [[(round(x), -round(y)) for x, y in stroke] for stroke in medians]
    return strokes


def direction(dx, dy):
    if abs(dx) > 2 * abs(dy) or dy == 0:
        return 0 if dx >= 0 else 4
    if abs(dy) > 2 * abs(dx):
        return 2 if dy > 0 else 6
    return (1 if dx >= 0 else 3) if dy > 0 else (7 if dx >= 0 else 5)


def features(strokes):
    points = [point for stroke in strokes for point in stroke]
    xs, ys = zip(*points)
    width, height = max(xs) - min(xs), max(ys) - min(ys)
    scale = max(width, height, 1)
    result = []
    for stroke in strokes:
        distances = [0]
        for (x1, y1), (x2, y2) in zip(stroke, stroke[1:]):
            distances.append(distances[-1] + max(abs(x2 - x1), abs(y2 - y1)))
        length = distances[-1]
        start_x, start_y = stroke[0]
        end_x, end_y = stroke[-1]
        middle_x, middle_y = stroke[next(i for i, d in enumerate(distances) if 3*d >= length)]
        late_x, late_y = stroke[next(i for i in range(len(stroke)-1, -1, -1)
                                     if 3*distances[i] <= 2*length)]
        first = direction(middle_x - start_x, middle_y - start_y)
        last = direction(end_x - late_x, end_y - late_y)
        length_code = 0 if 24*length < scale else 1 if 5*length < scale else 2 if 2*length < scale else 3
        code = first + 8*last + 64*length_code if length_code else 0
        sx, sy = zip(*stroke)
        gx = min(3, 2*(min(sx) + max(sx) - 2*min(xs) + scale - width)//scale)
        gy = min(3, 2*(min(sy) + max(sy) - 2*min(ys) + scale - height)//scale)
        result.append((direction(end_x - start_x, end_y - start_y), code, gx+4*gy))
    return result


def glyph_record(char, feature, scheme):
    record = ord(char).to_bytes(2, "big")
    if scheme == "A":
        packed = sum(ident << (3*i) for i, (ident, _, _) in enumerate(feature))
        return record + packed.to_bytes((3*len(feature)+7)//8, "little")
    record += bytes(value for _, value, _ in feature)
    if scheme == "C":
        layout = [pos for _, _, pos in feature]
        layout += [0] * (len(layout) % 2)
        record += bytes(lo + 16*hi for lo, hi in zip(layout[::2], layout[1::2]))
    return record


def pack(templates, scheme):
    last = max(map(len, templates.values()))
    buckets = [bytearray() for _ in range(last + 1)]
    for char, feature in sorted(templates.items()):
        buckets[len(feature)] += glyph_record(char, feature, scheme)
    offset = 8 + 4*(last + 2)
    indexes = [offset]
    for bucket in buckets:
        offset += len(bucket)
        indexes.append(offset)
    return (b"HWR1" + bytes((SCHEMES.index(scheme)+1, last, 0, 0))
            + struct.pack(f">{len(indexes)}I", *indexes) + b"".join(buckets))


def angle_distance(left, right):
    delta = abs(left-right)
    return min(delta, 8-delta)


def distance(query, template, scheme):
    score = 0
    for (a, b, p), (target_a, target_b, target_p) in zip(query, template):
        if scheme == "A":
            score += angle_distance(a, target_a)
            continue
        length, target_length = b//64, target_b//64
        if length and target_length:
            score += (angle_distance(b % 8, target_b % 8)
                      + angle_distance(b//8 % 8, target_b//8 % 8))
        score += 2*abs(length-target_length)
        if scheme == "C":
            score += abs(p % 4 - target_p % 4) + abs(p//4 - target_p//4)
    return score


def perturb(strokes, rand):
    # Synthetic pen noise and stroke placement variation for repeatable comparisons.
    stroke_samples = []
    for stroke in strokes:
        dx, dy = (rand.randint(-34, 34) for _ in range(2))
        stroke_samples.append([(x + dx + rand.randint(-10, 10),
                                y + dy + rand.randint(-10, 10)) for x, y in stroke])
    return stroke_samples


def benchmark(strokes, templates):
    by_count = {}
    for char, feature in sorted(templates.items()):
        by_count.setdefault(len(feature), []).append((char, feature))
    rand = random.Random(419)
    samples = [(char, features(perturb(strokes[char], rand)))
               for char in sorted(templates) for _ in range(3)]
    scores = {}
    for scheme in SCHEMES:
        top_one = top_five = 0
        for char, query in samples:
            rank = sorted((distance(query, template, scheme), candidate)
                          for candidate, template in by_count[len(query)])
            top_one += rank[0][1] == char
            top_five += any(candidate == char for _, candidate in rank[:5])
        groups = Counter((len(feature), glyph_record(char, feature, scheme)[2:])
                         for char, feature in templates.items())
        scores[scheme] = dict(top1=top_one, top5=top_five, samples=len(samples),
                              ambiguous=sum(size for size in groups.values() if size > 1))
    return scores


def build_preview(blob, *, output=OUTPUT, shapes=None, repair_mode=None, secondary=None, adaptive=False):
    output.mkdir(parents=True, exist_ok=True)
    staging = output / "src"
    staging.mkdir(exist_ok=True)
    for name in ("Dictionary.newt", "Icon.newt", "Main.newt", "HandwritingMatcher.newt"):
        shutil.copyfile(PINYIN / name, staging / name)
    # Historical prototypes provide their own pad and matcher.
    main = staging / "Main.newt"
    main.write_text(main.read_text().replace("handwritingPad: ubxHandwritingPhrasePad,",
                                             "handwritingPad: ubxHandwritingPad,"))
    for name in ("Handwriting.newt", "Repair.newt", "Preview.nprj"):
        shutil.copyfile(PREVIEW / name, staging / name)
    if repair_mode is not None:
        if repair_mode not in (1, 2, 3, 4) or shapes or blob[4] != 3:
            raise ValueError("Stroke repair requires a C dictionary and its own preview")
        implementation = staging / "Handwriting.newt"
        implementation.write_text(implementation.read_text().replace("repairMode: nil,", f"repairMode: {repair_mode},"))
    if secondary is not None:
        if repair_mode != 4 or secondary[4] != 3:
            raise ValueError("Tiered recognition requires the fast matcher and two C dictionaries")
        (staging / "Secondary.bin").write_bytes(secondary)
        source = implementation.read_text().replace(
            "DefGlobalVar('ubxHandwritingSecondary, nil);",
            "DefGlobalVar('ubxHandwritingSecondary, LoadBinary(\"Secondary.bin\"));",
        )
        if adaptive:
            source = source.replace("adaptiveSecondary: nil,", "adaptiveSecondary: true,")
        implementation.write_text(source)
    (staging / "Handwriting.bin").write_bytes(blob)
    (staging / "Shapes.bin").write_bytes(shapes or b"\0")
    subprocess.run([ROOT / "external/toolchain/bin/tntk", "-P",
                    ROOT / "external/toolchain/platform", "-c", "Preview.nprj"],
                   check=True, cwd=staging)
    package = (staging / "Preview.pkg").read_bytes()
    if any(asset not in package for asset in (blob, shapes, secondary) if asset):
        raise ValueError("The package does not include the binary handwriting data")
    (output / "Pinyin-Handwriting-Preview.pkg").write_bytes(package)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("graphics", type=Path)
    parser.add_argument("--frequency", type=Path,
                        default=ROOT / "external/python/site-packages/jieba/dict.txt")
    parser.add_argument("--limit", type=int, default=400)
    parser.add_argument("--scheme", choices=("B", "C"), default="C")
    options = parser.add_mutually_exclusive_group()
    options.add_argument("--repair-preview", choices=("split", "edit", "both", "edit-fast"))
    options.add_argument("--level1-preview", action="store_true",
                         help="Build the fast one-stroke tolerance candidate with all 3,755 first-level Hanzi")
    options.add_argument("--tiered-preview", action="store_true",
                         help="Build the fast candidate with first-level priority and second-level fallback")
    options.add_argument("--adaptive-preview", action="store_true",
                         help="Allow one more secondary candidate for weak first-level matches")
    options.add_argument("--full-connected", action="store_true",
                        help="Build the full C preview with cross-stroke-count shape matching")
    args = parser.parse_args()
    supported = gb2312(level1_only=args.level1_preview)
    strokes = template_strokes(args.graphics, supported)
    if args.tiered_preview or args.adaptive_preview:
        if args.scheme != "C" or strokes.keys() != supported:
            parser.error("Tiered recognition needs C and templates for all GB2312 Hanzi")
        first = gb2312(level1_only=True)
        templates = {char: features(shape) for char, shape in strokes.items()}
        primary = pack({char: templates[char] for char in first}, "C")
        secondary = pack({char: templates[char] for char in supported-first}, "C")
        artifact = "handwriting-adaptive" if args.adaptive_preview else "handwriting-tiered"
        output = ROOT / ".build" / artifact / "preview"
        build_preview(primary, output=output, repair_mode=4, secondary=secondary, adaptive=args.adaptive_preview)
        print(json.dumps(dict(level1_characters=len(first), level2_characters=len(supported-first),
                              dictionary_bytes=len(primary)+len(secondary), output=str(output)), indent=2))
        return
    repair = "edit-fast" if args.level1_preview else args.repair_preview
    if repair:
        if args.scheme != "C" or strokes.keys() != supported:
            parser.error("The repair preview needs C and templates for every requested Hanzi")
        mode = ("split", "edit", "both", "edit-fast").index(repair)+1
        artifact = ("handwriting-level1" if args.level1_preview else
                    "handwriting-speed" if mode == 4 else "handwriting-repair")
        output = ROOT / ".build" / artifact / "preview"
        data = pack({char: features(shape) for char, shape in strokes.items()}, "C")
        build_preview(data, output=output, repair_mode=mode)
        print(json.dumps(dict(characters=len(supported), dictionary_bytes=len(data),
                              repair=repair, output=str(output)), indent=2))
        return

    if args.full_connected:
        if args.scheme != "C" or strokes.keys() != supported:
            parser.error("--full-connected needs C and templates for every GB2312 Hanzi")
        from shape_index import build_index

        templates = {char: features(shape) for char, shape in strokes.items()}
        dictionary = pack(templates, "C")
        shapes = build_index(strokes, templates, dictionary)
        output = ROOT / ".build/handwriting-connected/preview"
        build_preview(dictionary, output=output, shapes=shapes)
        print(json.dumps(dict(characters=len(templates), dictionary_bytes=len(dictionary),
                              spatial_index_bytes=len(shapes), output=str(output)), indent=2))
        return

    frequencies = {}
    for line in args.frequency.read_text().splitlines():
        word, count, *_ = line.split()
        if word in strokes:
            frequencies[word] = int(count)
    necessary = set(REQUIRED).intersection(strokes)
    if args.limit < len(necessary):
        parser.error(f"--limit must be at least {len(necessary)}")
    ordered = sorted(strokes.keys() - necessary, key=lambda char: (-frequencies.get(char, 0), char))
    selected = necessary.union(ordered[:args.limit-len(necessary)])
    all_templates = {char: features(shape) for char, shape in strokes.items()}
    templates = {char: all_templates[char] for char in sorted(selected)}
    preview_blobs = {scheme: pack(templates, scheme) for scheme in SCHEMES}
    results = {
        "source_sha256": hashlib.sha256(args.graphics.read_bytes()).hexdigest(),
        "gb2312_covered": len(strokes),
        "gb2312_missing": "".join(sorted(supported - strokes.keys())),
        "preview_characters": len(templates),
        "preview_scheme": args.scheme,
        "preview_bytes": {scheme: len(data) for scheme, data in preview_blobs.items()},
        "all_covered_bytes": {scheme: len(pack(all_templates, scheme)) for scheme in SCHEMES},
        "synthetic": benchmark(strokes, templates),
    }
    build_preview(preview_blobs[args.scheme])
    payload = json.dumps(results, ensure_ascii=False, indent=2)
    (OUTPUT / "results.json").write_text(payload + "\n")
    print(payload)


if __name__ == "__main__":
    main()
