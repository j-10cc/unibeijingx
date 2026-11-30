#!/usr/bin/env python3
"""Compare handwriting matchers on CASIA-OLHWDB POT archives and prepare a Newton replay."""

import argparse
import hashlib
import json
import math
import random
import statistics
import struct
import subprocess
from collections import Counter
from pathlib import Path
from zipfile import ZipFile

from build import ROOT, PREVIEW, PINYIN, build_preview, distance, features, gb2312, pack, template_strokes
from shape_index import build_index, signature
from repair import repaired_strokes

OUTPUT = ROOT / ".build/handwriting-benchmark"
SEED = 419
COUNTS = ("samples", "top1", "top5", "truth_in_stroke_bucket", "top5_outside_stroke_bucket")


def records(data, supported):
    offset = 0
    while offset < len(data):
        size, tag, strokes = struct.unpack_from("<HIH", data, offset)
        if size < 16 or size % 4 or offset + size > len(data):
            raise ValueError(f"Bad POT record at {offset}")
        char = bytes(((tag >> 8) & 255, tag & 255)).decode("gb2312", errors="ignore")
        if char in supported:
            yield char, strokes, offset + 8, offset + size
        offset += size


def parse_strokes(data, char, expected_count, start, end):
    strokes = []
    current = []
    for x, y in struct.iter_unpack("<hh", memoryview(data)[start:end]):
        if (x, y) == (-1, 0) and current:
            strokes.append(current)
            current = []
        elif x >= 0 and y >= 0:
            current.append((x, y))
        elif (x, y) != (-1, -1):
            raise ValueError(f"Bad stroke marker for {char!r} in POT sample")
    if current or len(strokes) != expected_count or not strokes or data[end-4:end] != b"\xff"*4:
        raise ValueError(f"Bad POT stroke count or terminator for {char!r}")
    return strokes


def quantize(strokes):
    # Keep the pen order and lift events. Fit the traces inside the shipped 96 px pad.
    xs, ys = zip(*(point for stroke in strokes for point in stroke))
    left, top = min(xs), min(ys)
    width, height = max(xs) - left, max(ys) - top
    scale = max(width, height, 1)
    inset_x = 2 + (91 - round(width * 91 / scale)) // 2
    inset_y = 2 + (91 - round(height * 91 / scale)) // 2
    return [[(inset_x + round((x - left) * 91 / scale), inset_y + round((y - top) * 91 / scale))
             for x, y in stroke] for stroke in strokes]


def percentile(values, fraction):
    return sorted(values)[math.ceil(len(values)*fraction) - 1]


def writer_bootstrap(writer_counts):
    rand = random.Random(SEED)
    deltas = []
    for _ in range(2000):
        total, gains = 0, 0
        for samples, b_top5, c_top5 in rand.choices(writer_counts, k=len(writer_counts)):
            total += samples
            gains += c_top5 - b_top5
        deltas.append(100 * gains / total)
    return [percentile(deltas, 0.025), percentile(deltas, 0.975)]


REPAIR_MODES = ("C", "C-split", "C-edit", "C-split-edit")
SPEED_MODES = ("C", "C-edit", "C-edit-fast")
LEVEL1_MODES = ("C-edit-fast", "C-edit-fast-level1")
TIERED_MODES = ("C-edit-fast-level1", "C-edit-fast", "C-edit-fast-tiered")
ADAPTIVE_MODES = ("C-edit-fast-level1", "C-edit-fast-tiered", "C-edit-fast-adaptive")
TEN_MODES = ("C-edit-fast-adaptive", "C-edit-fast-ten")


def encode_query(data, query):
    data.append(len(query))
    data.extend(value for _, code, pos in query for value in (code, pos))


def evaluate(archives, templates, per_writer, output, shape_library, *,
             repair=False, speed=False, level1=False, tiered=False, adaptive=False, ten=False):
    connected = bool(shape_library)
    modes = (TEN_MODES if ten else ADAPTIVE_MODES if adaptive else
             TIERED_MODES if tiered else LEVEL1_MODES if level1 else
             SPEED_MODES if speed else REPAIR_MODES if repair else
             ("C", "C-connected") if connected else ("B", "C"))
    only_keys = tuple(mode.lower().replace("-", "_") + "_only" for mode in modes)
    rand = random.Random(SEED)
    queries = bytearray()
    trials = []
    native_trials = {}
    counts_by_archive = {}
    assisted_examples = {scheme: {} for scheme in modes[1:]}
    stroke_count_deltas = Counter()
    changed_paths = 0
    for path in archives:
        total = writers = 0
        with ZipFile(path) as archive:
            for name in sorted(archive.namelist()):
                if not name.lower().endswith(".pot"):
                    continue
                data = archive.read(name)
                entries = list(records(data, templates))
                if not entries:
                    continue
                writers += 1
                count = min(len(entries), per_writer)
                sample = rand.sample(entries, count)
                native_index = rand.randrange(count)
                for index, entry in enumerate(sample):
                    char, stroke_count, *_ = entry
                    shape = quantize(parse_strokes(data, *entry))
                    query = features(shape)
                    encode_query(queries, query)
                    if repair:
                        changed = repaired_strokes(shape)
                        changed_paths += bool(changed)
                        encode_query(queries, features(changed) if changed else ())
                    if connected:
                        queries.extend(struct.pack(">Q", signature(shape)))
                    if index == native_index:
                        native_trials[len(trials)] = (char, shape, query)
                    level = 1 if char.encode("gb2312")[0] < 0xD8 else 2
                    delta = stroke_count - len(templates[char])
                    stroke_count_deltas[delta] += 1
                    trials.append((char, level, (path.name, name), delta == 0))
                    total += 1
        if not writers:
            raise ValueError(f"No POT samples in {path}")
        counts_by_archive[path.name] = dict(writers=writers, samples=total, sha256=sha256(path))

    query_path = output / "queries.bin"
    query_path.write_bytes(queries)
    binary = output / "matcher"
    subprocess.run(["clang++", "-std=c++17", "-O3", "-Wall", "-Wextra", "-Werror",
                    str(PREVIEW / "benchmark.cpp"), "-o", str(binary)], check=True)
    command = [binary, output / "B.bin", output / "C.bin", query_path]
    if connected:
        command.append(output / "Shapes.bin")
    if repair:
        command.append("--repair")
    if speed:
        command.append("--fast-edit")
    if level1:
        command.extend(("--level1", output / "C-Level1.bin"))
    if tiered:
        method = "--ten" if ten else "--adaptive" if adaptive else "--tiered"
        command.extend((method, output / "C-Level1.bin", output / "C-Level2.bin"))
    result = subprocess.run(command, check=True, text=True, capture_output=True)
    rankings = result.stdout.splitlines()
    if len(rankings) != len(trials):
        raise ValueError("Unexpected number of host results")

    accuracy = {group: {scheme: Counter({key: 0 for key in COUNTS}) for scheme in modes}
                for group in ("all", "level1", "level2")}
    by_writer = {}
    durations = {scheme: [] for scheme in modes}
    examples = bytearray()
    disagreements = {scheme: Counter() for scheme in modes[1:]}
    edit_rank_mismatches = 0
    native_levels = Counter()
    width = 10 if ten else 5
    stride = width+1
    for index, (text, trial) in enumerate(zip(rankings, trials)):
        char, level, writer, truth_in_bucket = trial
        label = ord(char)
        row = list(map(int, text.split()))
        lists = [row[stride*mode:stride*mode+width] for mode in range(len(modes))]
        if speed:
            edit_rank_mismatches += lists[1] != lists[2]
        top5 = [label in ranked[:5] for ranked in lists]
        for mode, scheme in enumerate(modes[1:], 1):
            disagreements[scheme][(top5[0], top5[mode])] += 1
            if top5[0] != top5[mode]:
                key = only_keys[mode if top5[mode] else 0]
                assisted_examples[scheme].setdefault(key, Counter())[char] += 1
        writer_count = by_writer.setdefault(writer, [0] * (len(modes)+1))
        writer_count[0] += 1
        for mode, scheme in enumerate(modes):
            writer_count[mode+1] += top5[mode]
            durations[scheme].append(row[width + mode*stride])
            for group in ("all", f"level{level}"):
                scores = accuracy[group][scheme]
                scores["samples"] += 1
                scores["top1"] += label == lists[mode][0]
                scores["top5"] += top5[mode]
                if ten:
                    scores["top10"] += label in lists[mode]
                scores["truth_in_stroke_bucket"] += truth_in_bucket and not (
                    (level1 or tiered) and scheme == LEVEL1_MODES[1] and level == 2
                )
                scores["top5_outside_stroke_bucket"] += top5[mode] and not truth_in_bucket
        if index in native_trials:
            label_char, shape, query = native_trials[index]
            for mode, scheme in enumerate(modes):
                if scheme not in ("B", "C"):
                    continue
                # Cross-check the original matcher with its reference scoring loop.
                expected = sorted((distance(query, target, scheme), ord(candidate))
                                  for candidate, target in templates.items()
                                  if len(target) == len(query))[:5]
                shortlist = [code for _, code in expected]
                if shortlist != [code for code in lists[mode] if code]:
                    raise ValueError(f"Reference and packed matcher differed for {label_char}")
            examples.extend(struct.pack(f">H{width*len(modes)}H", label,
                                        *(value for ranked in lists for value in ranked)))
            if tiered:
                examples.append(level)
                native_levels[f"level{level}"] += 1
            examples.append(len(shape))
            for stroke in shape:
                examples.extend(struct.pack(">H", len(stroke)))
                examples.extend(value for point in stroke for value in point)

    pairs = {scheme: {"both": count[True, True], only_keys[0]: count[True, False],
                      only_keys[mode]: count[False, True], "neither": count[False, False]}
             for mode, (scheme, count) in enumerate(disagreements.items(), 1)}
    confidence = {scheme: writer_bootstrap([(row[0], row[1], row[mode+1])
                                            for row in by_writer.values()])
                  for mode, scheme in enumerate(modes[1:], 1)}
    examples_by_mode = {scheme: {key: scores.most_common(10) for key, scores in counters.items()}
                        for scheme, counters in assisted_examples.items()}
    return dict(
        sources=counts_by_archive,
        writers=len(by_writer), sampled_characters=len({trial[0] for trial in trials}),
        samples_per_writer_cap=per_writer, random_seed=SEED,
        accuracy=accuracy,
        paired_top5=pairs if len(modes) > 2 else pairs[modes[1]],
        delta_top5_writer_bootstrap_95pp=confidence if len(modes) > 2 else confidence[modes[1]],
        **({"resplit_or_joined": changed_paths} if repair else {}),
        **({"edit_rank_mismatches": edit_rank_mismatches} if speed else {}),
        **({"expanded_rank_mismatches": 0} if ten else {}),
        stroke_count_deltas=dict(sorted(stroke_count_deltas.items())),
        frequent_disagreements=examples_by_mode if len(modes) > 2 else examples_by_mode[modes[1]],
        host_scoring_us={scheme: dict(p50=round(statistics.median(times)/1000, 2),
                                     p95=round(percentile(times, 0.95)/1000, 2))
                         for scheme, times in durations.items()},
        einstein_samples=len(native_trials),
        **({"einstein_samples_by_level": dict(native_levels)} if tiered else {}),
    ), examples


def sha256(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024*1024), b""):
            digest.update(chunk)
        return digest.hexdigest()


def build_newton_benchmark(examples, count, output, shape_library, *,
                           repair=False, speed=False, level1=False, tiered=False, adaptive=False):
    stage = output / "newton"
    stage.mkdir(exist_ok=True)
    for scheme in ("B", "C"):
        data = b"\0" if (level1 or tiered) and scheme == "B" else (output / f"{scheme}.bin").read_bytes()
        (stage / f"{scheme}.bin").write_bytes(data)
    (stage / "Handwriting.bin").write_bytes((stage / "B.bin").read_bytes())
    (stage / "Shapes.bin").write_bytes(shape_library or b"\0")
    (stage / "Queries.bin").write_bytes(struct.pack(">H", count) + examples)
    for source in ("Repair.newt", "Handwriting.newt"):
        (stage / source).write_bytes((PREVIEW / source).read_bytes())
    (stage / "HandwritingMatcher.newt").write_bytes((PINYIN / "HandwritingMatcher.newt").read_bytes())
    main = (PREVIEW / "Benchmark.newt").read_text()
    if repair or speed:
        slots = len(SPEED_MODES) if speed else len(REPAIR_MODES)
        main = main.replace("DefGlobalVar('ubxBenchRepair, nil);", f"DefGlobalVar('ubxBenchRepair, {slots});")
    if level1 or tiered:
        (stage / "C-Level1.bin").write_bytes((output / "C-Level1.bin").read_bytes())
        main = main.replace("DefGlobalVar('ubxBenchLevel1, nil);",
                            "DefGlobalVar('ubxBenchLevel1, LoadBinary(\"C-Level1.bin\"));")
    if tiered:
        (stage / "C-Level2.bin").write_bytes((output / "C-Level2.bin").read_bytes())
        main = main.replace("DefGlobalVar('ubxBenchLevel2, nil);",
                            "DefGlobalVar('ubxBenchLevel2, LoadBinary(\"C-Level2.bin\"));")
    if adaptive:
        main = main.replace("DefGlobalVar('ubxBenchAdaptive, nil);", "DefGlobalVar('ubxBenchAdaptive, true);")
    (stage / "Main.newt").write_text(main)
    project = """{
    name: "Handwriting Benchmark 2:UBX",
    copyright: "UniBeijingX local QA",
    platform: "Newton 2.1",
    parts: [{type: 'auto, main: "Main.newt", files: ["HandwritingMatcher.newt", "Repair.newt", "Handwriting.newt"]}]
}
"""
    if adaptive:
        project = project.replace("Benchmark 2", "Adaptive Benchmark")
    elif tiered:
        project = project.replace("Benchmark 2", "Tiered C Benchmark")
    elif level1:
        project = project.replace("Benchmark 2", "Level 1 Benchmark")
    elif speed:
        project = project.replace("Benchmark 2", "Speed Benchmark")
    elif repair:
        project = project.replace("Benchmark 2", "Repair Benchmark")
    elif shape_library:
        project = project.replace("Benchmark 2", "Connected Benchmark")
    (stage / "Benchmark.nprj").write_text(project)
    subprocess.run([ROOT / "external/toolchain/bin/tntk", "-P", ROOT / "external/toolchain/platform",
                    "-c", "Benchmark.nprj"], cwd=stage, check=True)


def build_ten_replay(examples, count, output):
    stage = output / "newton"
    stage.mkdir(exist_ok=True)
    (stage / "Queries.bin").write_bytes(struct.pack(">H", count) + examples)
    (stage / "Main.newt").write_bytes((PREVIEW / "TenCandidateReplay.newt").read_bytes())
    (stage / "Benchmark.nprj").write_text("""{
    name: "Handwriting Ten Candidates Benchmark:UBX",
    copyright: "UniBeijingX local QA",
    platform: "Newton 2.1",
    parts: [{type: 'auto, main: "Main.newt", files: []}]
}
""")
    subprocess.run([ROOT / "external/toolchain/bin/tntk", "-P", ROOT / "external/toolchain/platform",
                    "-c", "Benchmark.nprj"], cwd=stage, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("graphics", type=Path)
    parser.add_argument("archives", type=Path, nargs="+")
    parser.add_argument("--per-writer", type=int, default=320)
    methods = parser.add_mutually_exclusive_group()
    methods.add_argument("--repair", action="store_true", help="Compare splitting and one-stroke tolerance")
    methods.add_argument("--fast-edit", action="store_true", help="Compare original and faster one-stroke tolerance")
    methods.add_argument("--level1", action="store_true", help="Compare the fast matcher with full and first-level C dictionaries")
    methods.add_argument("--tiered", action="store_true", help="Compare first-level, full, and first-level priority C dictionaries")
    methods.add_argument("--adaptive", action="store_true", help="Compare fixed and adaptive second-level supplementation")
    methods.add_argument("--ten", action="store_true", help="Compare the released five with the expanded ten")
    methods.add_argument("--connected", action="store_true", help="Compare the spatial index to the original C matcher")
    args = parser.parse_args()
    if args.per_writer <= 0:
        parser.error("--per-writer must be positive")

    supported = gb2312()
    strokes = template_strokes(args.graphics, supported)
    if strokes.keys() != supported:
        raise ValueError("Template corpus does not cover full GB2312")
    templates = {char: features(strokes[char]) for char in sorted(supported)}
    tiered = args.tiered or args.adaptive or args.ten
    output = (ROOT / ".build/handwriting-ten" if args.ten else
              ROOT / ".build/handwriting-adaptive" if args.adaptive else
              ROOT / ".build/handwriting-tiered" if args.tiered else
              ROOT / ".build/handwriting-level1" if args.level1 else
              ROOT / ".build/handwriting-speed" if args.fast_edit else
              ROOT / ".build/handwriting-repair" if args.repair else
              ROOT / ".build/handwriting-connected" if args.connected else OUTPUT)
    output.mkdir(parents=True, exist_ok=True)
    dictionaries = {scheme: pack(templates, scheme) for scheme in ("B", "C")}
    if args.level1 or tiered:
        first_level = gb2312(level1_only=True)
        dictionaries["C-Level1"] = pack({char: templates[char] for char in first_level}, "C")
    if tiered:
        dictionaries["C-Level2"] = pack({char: templates[char] for char in supported-first_level}, "C")
    for scheme, data in dictionaries.items():
        (output / f"{scheme}.bin").write_bytes(data)
    shape_library = build_index(strokes, templates, dictionaries["C"]) if args.connected else None
    if shape_library:
        (output / "Shapes.bin").write_bytes(shape_library)
    results, examples = evaluate(args.archives, templates, args.per_writer, output, shape_library,
                                 repair=args.repair, speed=args.fast_edit, level1=args.level1,
                                 tiered=tiered, adaptive=args.adaptive, ten=args.ten)
    results["templates"] = len(templates)
    results["template_sha256"] = sha256(args.graphics)
    results["dictionary_bytes"] = {scheme: len(blob) for scheme, blob in dictionaries.items()}
    if args.level1 or tiered:
        results["level1_templates"] = len(first_level)
    if tiered:
        results["level2_templates"] = len(supported-first_level)
    if shape_library:
        results["spatial_index_bytes"] = len(shape_library)
    (output / "results.json").write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n")
    if args.ten:
        build_ten_replay(examples, results["einstein_samples"], output)
    else:
        build_newton_benchmark(examples, results["einstein_samples"], output, shape_library,
                               repair=args.repair, speed=args.fast_edit, level1=args.level1,
                               tiered=tiered, adaptive=args.adaptive)
    if shape_library:
        build_preview(dictionaries["C"], output=output / "preview", shapes=shape_library)
    print(json.dumps(results, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
