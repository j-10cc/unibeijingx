#!/usr/bin/env python3
"""Evaluate the production handwriting matcher and build an installed-package replay."""
import argparse
import hashlib
import json
import math
import random
import statistics
import struct
import subprocess
import sys
from collections import Counter
from pathlib import Path
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
PINYIN = ROOT / "source/main/PinyinIME"
sys.path.insert(0, str(PINYIN / "tools"))
from handwriting_data import features, gb2312, pack, template_strokes

SEED = 419
MODES = ("five_prefix", "ten_candidates")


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


def sha256(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024*1024), b""):
            digest.update(chunk)
        return digest.hexdigest()


def build_ten_replay(examples, count, output):
    stage = output / "newton"
    stage.mkdir(exist_ok=True)
    (stage / "Queries.bin").write_bytes(struct.pack(">H", count) + examples)
    (stage / "Main.newt").write_bytes((HERE / "Replay.newt").read_bytes())
    (stage / "Benchmark.nprj").write_text("""{
    name: "Handwriting Ten Candidates Benchmark:UBX",
    copyright: "UniBeijingX local QA",
    platform: "Newton 2.1",
    parts: [{type: 'auto, main: "Main.newt", files: []}]
}
""")
    subprocess.run([ROOT / "external/toolchain/bin/tntk", "-P", ROOT / "external/toolchain/platform",
                    "-c", "Benchmark.nprj"], cwd=stage, check=True)


def evaluate(archives, templates, per_writer, output):
    rand = random.Random(SEED)
    queries = bytearray()
    trials = []
    native_trials = {}
    sources = {}
    for path in archives:
        total = writers = 0
        with ZipFile(path) as archive:
            for name in sorted(archive.namelist()):
                if not name.lower().endswith('.pot'):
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
                    queries.append(len(query))
                    queries.extend(value for _, code, pos in query for value in (code, pos))
                    if index == native_index:
                        native_trials[len(trials)] = shape
                    level = 1 if char.encode('gb2312')[0] < 0xD8 else 2
                    trials.append((char, level, stroke_count == len(templates[char])))
                    total += 1
        if not writers:
            raise ValueError(f'No POT samples in {path}')
        sources[str(path)] = dict(writers=writers, samples=total, sha256=sha256(path))

    query_path = output / 'queries.bin'
    query_path.write_bytes(queries)
    binary = output / 'matcher'
    subprocess.run(['clang++', '-std=c++17', '-O3', '-Wall', '-Wextra', '-Werror',
                    str(HERE / 'matcher.cpp'), '-o', str(binary)], check=True)
    result = subprocess.run([binary, output / 'C.bin', output / 'C-Level1.bin',
                             output / 'C-Level2.bin', query_path],
                            check=True, text=True, capture_output=True)
    rankings = result.stdout.splitlines()
    if len(rankings) != len(trials):
        raise ValueError('Unexpected number of host results')
    counts = ('samples', 'top1', 'top5', 'top10', 'truth_in_stroke_bucket', 'top5_outside_stroke_bucket')
    accuracy = {group: {mode: Counter({key: 0 for key in counts}) for mode in MODES}
                for group in ('all', 'level1', 'level2')}
    durations = {mode: [] for mode in MODES}
    examples = bytearray()
    native_levels = Counter()
    # Preserve rankings without clock-dependent columns for exact regression comparisons.
    ranking_digest = hashlib.sha256()
    for index, (text, (char, level, truth_in_bucket)) in enumerate(zip(rankings, trials)):
        row = list(map(int, text.split()))
        if len(row) != 22:
            raise ValueError('Expected two ten-slot rankings and two durations')
        lists = [row[:10], row[11:21]]
        if lists[0][:5] != lists[1][:5]:
            raise ValueError(f'Five-candidate prefix changed at sample {index}')
        packed = struct.pack('>20H', *(code for ranked in lists for code in ranked))
        ranking_digest.update(packed)
        for position, mode in enumerate(MODES):
            ranks = lists[position]
            durations[mode].append(row[10 + 11*position])
            for group in ('all', f'level{level}'):
                scores = accuracy[group][mode]
                scores['samples'] += 1
                scores['top1'] += ord(char) == ranks[0]
                scores['top5'] += ord(char) in ranks[:5]
                scores['top10'] += ord(char) in ranks
                scores['truth_in_stroke_bucket'] += truth_in_bucket
                scores['top5_outside_stroke_bucket'] += ord(char) in ranks[:5] and not truth_in_bucket
        if index in native_trials:
            shape = native_trials[index]
            examples.extend(struct.pack('>H', ord(char)) + packed)
            examples.extend((level, len(shape)))
            native_levels[f'level{level}'] += 1
            for stroke in shape:
                examples.extend(struct.pack('>H', len(stroke)))
                examples.extend(value for point in stroke for value in point)
    return dict(sources=sources, samples=len(trials),
                writers=sum(source['writers'] for source in sources.values()),
                sampled_characters=len({trial[0] for trial in trials}),
                random_seed=SEED, samples_per_writer_cap=per_writer,
                accuracy=accuracy, ranking_sha256=ranking_digest.hexdigest(),
                host_scoring_us={mode: dict(p50=round(statistics.median(times)/1000, 2),
                                           p95=round(percentile(times, 0.95)/1000, 2))
                                 for mode, times in durations.items()},
                einstein_samples=len(native_trials),
                einstein_samples_by_level=dict(native_levels)), examples


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('graphics', type=Path)
    parser.add_argument('archives', type=Path, nargs='+')
    parser.add_argument('--per-writer', type=int, default=320)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/handwriting-tests')
    args = parser.parse_args()
    if args.per_writer <= 0:
        parser.error('--per-writer must be positive')
    supported = gb2312()
    strokes = template_strokes(args.graphics, supported)
    if strokes.keys() != supported:
        parser.error('Template corpus does not cover full GB2312')
    templates = {char: features(strokes[char]) for char in sorted(supported)}
    first = gb2312(level1_only=True)
    dictionaries = {'C': pack(templates),
                    'C-Level1': pack({char: templates[char] for char in first}),
                    'C-Level2': pack({char: templates[char] for char in supported-first})}
    for name, asset in (('C-Level1', 'Handwriting.bin'), ('C-Level2', 'Secondary.bin')):
        if dictionaries[name] != (PINYIN / asset).read_bytes():
            parser.error(f'{asset} differs from the supplied template corpus')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    for name, data in dictionaries.items():
        (output / f'{name}.bin').write_bytes(data)
    results, examples = evaluate(args.archives, templates, args.per_writer, output)
    results.update(templates=len(templates), template_sha256=sha256(args.graphics),
                   dictionary_bytes={name: len(data) for name, data in dictionaries.items()})
    build_ten_replay(examples, results['einstein_samples'], output)
    (output / 'results.json').write_text(json.dumps(results, ensure_ascii=False, indent=2)+'\n')
    print(json.dumps(results, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
