#!/usr/bin/env python3
"""Rebuild the shared 12-ppem bitmap strike from the bundled Noto outlines."""

import argparse
from collections import Counter
from io import BytesIO
from pathlib import Path
import struct
import unicodedata

from fontTools.ttLib import TTFont
from fontTools.ttLib.sfnt import SFNTReader, SFNTWriter
from PIL import ImageFont

from font_format import glyph_record, sfnt_tables, unicode_cmap


SIZE = 12
FONT_ROOT = Path(__file__).resolve().parents[4] / 'external/fonts'
SOURCE_NAMES = ('NotoSansCJKsc-Regular.otf', 'NotoSans-Regular.ttf')
# These have custom bearings, advance or drawings in the existing font.
CUSTOM_GLYPHS = frozenset('®◇／＼＿｜')


def pixels(record):
    height, width, left, bearing, _ = struct.unpack_from('>BBbbB', record)
    stride = (width + 7) // 8
    assert len(record) == 5 + height * stride
    return {
        (left + x, y - bearing)
        for y in range(height) for x in range(width)
        if record[5 + y * stride + x // 8] & (0x80 >> (x % 8))
    }


def encode(points, advance):
    left = min(x for x, _ in points)
    top = min(y for _, y in points)
    width = max(x for x, _ in points) - left + 1
    height = max(y for _, y in points) - top + 1
    stride = (width + 7) // 8
    data = bytearray(height * stride)
    for x, y in points:
        column = x - left
        data[(y - top) * stride + column // 8] |= 0x80 >> (column % 8)
    return struct.pack('>BBbbB', height, width, left, -top, advance) + data


def raster(font, char, mode):
    mask, (left, top) = font.getmask2(char, mode=mode, anchor='ls')
    width, _ = mask.size
    return {
        (left + index % width, top + index // width)
        for index, value in enumerate(mask) if value >= 128
    }


def translation(reference, existing):
    if reference == existing:
        return (0, 0)
    if not reference or not existing or len(reference) != len(existing):
        return None
    dx = min(x for x, _ in existing) - min(x for x, _ in reference)
    dy = min(y for _, y in existing) - min(y for _, y in reference)
    if {(x + dx, y + dy) for x, y in reference} == existing:
        return (dx, dy)
    return None


def box_drawing(char):
    # GB2312 contains U+2500–U+254B. Use a shared junction and extend solid
    # strokes to the cell edges so adjacent drawing characters connect.
    words = unicodedata.name(char).removeprefix('BOX DRAWINGS ')
    if 'DASH' in words:
        weight, count, _, axis = words.split()
        runs = (1, 2, 5, 6, 9, 10) if count == 'TRIPLE' else (1, 4, 7, 10)
        stem = (6,) if weight == 'LIGHT' else (5, 6)
        if axis == 'HORIZONTAL':
            return {(x, y - 12) for x in runs for y in stem}
        return {(x, y - 11) for x in stem for y in runs}

    points = set()
    arms = {
        'LEFT': (range(7), None), 'RIGHT': (range(6, 12), None),
        'UP': (None, range(-11, -5)), 'DOWN': (None, range(-6, 1)),
    }
    axes = {'HORIZONTAL': ('LEFT', 'RIGHT'), 'VERTICAL': ('UP', 'DOWN')}
    weights = {'LIGHT': (6,), 'HEAVY': (5, 6)}
    default = words.split()[0]
    for group in words.split(' AND '):
        directions = group.split()
        weight = next((word for word in directions if word in weights), default)
        directions = [word for word in directions if word not in weights]
        stem = weights[weight]
        rows = tuple(column - 12 for column in stem)
        for direction in directions:
            for side in axes.get(direction, (direction,)):
                xs, ys = arms[side]
                points.update((x, y) for x in (xs or stem) for y in (ys or rows))
    return points


def repaired_glyphs(cmap, records):
    faces = []
    for name in SOURCE_NAMES:
        path = FONT_ROOT / name
        with TTFont(path, lazy=True) as font:
            faces.append((font.getBestCmap(), ImageFont.truetype(str(path), SIZE)))
    repaired = dict(records)
    status = Counter()
    examples = {}
    for cp, glyph in sorted(cmap.items()):
        char = chr(cp)
        old = records[glyph]
        existing = pixels(old)
        sources = [face for mapping, face in faces if cp in mapping]
        assert sources, f'No source font for U+{cp:04X}'
        hinted = [raster(face, char, '1') for face in sources]
        if 0x2500 <= cp <= 0x254B:
            wanted = box_drawing(char)
            kind = 'box drawing'
        elif char in '土士':
            # The 12-ppem hinting collapses both bars to the same length.
            # Preserve the contrast already present at 16 ppem.
            short_bar = -7 if char == '土' else -1
            assert {(1, short_bar), (10, short_bar)} <= hinted[0]
            wanted = hinted[0] - {(1, short_bar), (10, short_bar)}
            kind = 'distinct horizontal strokes'
        elif any(translation(bitmap, existing) is not None for bitmap in hinted):
            wanted = existing
            kind = 'already grid fitted'
        else:
            matches = [
                (delta, index)
                for index, face in enumerate(sources)
                if (delta := translation(raster(face, char, 'L'), existing)) is not None
            ]
            if matches:
                (dx, dy), index = min(matches, key=lambda match: (match[0] != (0, 0), match[1]))
                wanted = {(x + dx, y + dy) for x, y in hinted[index]}
                kind = 'grid fitted from outline'
            else:
                assert char in CUSTOM_GLYPHS, f'Unclassified original bitmap U+{cp:04X}'
                wanted = existing
                kind = 'custom glyph'

        assert bool(wanted) == bool(existing), f'Ink coverage changed to or from blank for U+{cp:04X}'
        assert all(-14 <= y <= 3 for _, y in wanted), f'12-ppem line cell overflow for U+{cp:04X}'
        if wanted != existing:
            repaired[glyph] = encode(wanted, old[4])
            if len(wanted) - len(existing) >= 4 and len(wanted) >= 1.4 * len(existing):
                examples[char] = (len(existing), len(wanted))
        status[kind] += 1
    return repaired, status, examples


def read_strikes(tables):
    bloc = tables['bloc']
    count = struct.unpack_from('>I', bloc, 4)[0]
    strikes = {}
    for index in range(count):
        metrics = bloc[8 + 48 * index:56 + 48 * index]
        array_offset, _, blocks = struct.unpack_from('>III', metrics)
        assert array_offset % 4 == 0
        for block in range(blocks):
            relative = struct.unpack_from('>I', bloc, array_offset + 8 * block + 4)[0]
            assert relative % 4 == 0
            image_offset = struct.unpack_from('>I', bloc, array_offset + relative + 4)[0]
            assert image_offset % 4 == 0
        first, last, x_size, y_size, depth = struct.unpack_from('>HHBBB', metrics, 40)
        assert x_size == y_size and depth == 1 and x_size not in strikes
        records = {
            glyph: glyph_record(tables, index, glyph)
            for glyph in range(first, last + 1)
        }
        strikes[x_size] = (metrics, records)
    return strikes


def rebuild_bitmap_tables(tables, strikes):
    image = bytearray(tables['bdat'][:4])
    location = bytearray(tables['bloc'][:8 + 48 * len(strikes)])
    for index, (metrics, records) in enumerate(strikes.values()):
        blocks = []
        offsets = [0]
        first = next(iter(records))
        # Format 3 keeps each subtable's relative image offsets in uint16.
        def flush(last):
            data_offset = len(image) - offsets[-1]
            subtable = struct.pack('>HHI', 3, 1, data_offset)
            subtable += struct.pack(f'>{len(offsets)}H', *offsets)
            # The Newton ARM scaler reads 32-bit offsets directly.
            blocks.append((first, last, subtable + bytes(-len(subtable) % 4)))
            image.extend(bytes(-len(image) % 4))

        for glyph, record in records.items():
            if offsets[-1] + len(record) > 60000:
                flush(glyph - 1)
                offsets = [0]
                first = glyph
            image.extend(record)
            offsets.append(offsets[-1] + len(record))
        flush(glyph)

        array_offset = len(location)
        assert array_offset % 4 == 0
        relative = 8 * len(blocks)
        for first, last, subtable in blocks:
            location.extend(struct.pack('>HHI', first, last, relative))
            relative += len(subtable)
        for _, _, subtable in blocks:
            location.extend(subtable)
        start = 8 + 48 * index
        struct.pack_into('>III', location, start, array_offset, relative, len(blocks))
        assert location[start + 12:start + 48] == metrics[12:]
    return bytes(location), bytes(image)


def rebuilt_font(path, tables, strikes, repaired):
    original = strikes[SIZE][1]
    updated = dict(strikes)
    updated[SIZE] = (strikes[SIZE][0], repaired)
    bloc, bdat = rebuild_bitmap_tables(tables, updated)
    patched = tables | {'bloc': bloc, 'bdat': bdat}
    result = BytesIO()
    writer = SFNTWriter(result, len(patched), path.read_bytes()[:4])
    for tag, data in patched.items():
        writer[tag] = data
    writer.close()
    check = SFNTReader(result, checkChecksums=2)
    verified = {tag: check[tag] for tag in check.keys()}
    readback = read_strikes(verified)
    for size, (metrics, records) in readback.items():
        assert metrics[12:] == updated[size][0][12:]
        assert records == updated[size][1]
    assert {tag: data for tag, data in verified.items() if tag not in ('bdat', 'bloc', 'head')} == {
        tag: data for tag, data in tables.items() if tag not in ('bdat', 'bloc', 'head')
    }
    assert all(original[glyph][4] == record[4] for glyph, record in repaired.items())
    return result.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lite', type=Path)
    parser.add_argument('full', type=Path)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    paths = {'lite': args.lite, 'full': args.full}
    tables = {edition: sfnt_tables(path) for edition, path in paths.items()}
    strikes = {edition: read_strikes(data) for edition, data in tables.items()}
    cmap = unicode_cmap(tables['lite'])
    assert cmap == unicode_cmap(tables['full'])
    for size in strikes['lite'].keys() & strikes['full'].keys():
        assert strikes['lite'][size][1] == strikes['full'][size][1]
    original = strikes['lite'][SIZE][1]
    repaired, status, examples = repaired_glyphs(cmap, original)
    assert repaired[cmap[ord('一')]] != repaired[cmap[ord('十')]]
    assert repaired[cmap[ord('土')]] != repaired[cmap[ord('士')]]
    assert repaired[cmap[ord('杲')]] != repaired[cmap[ord('果')]]
    outputs = {
        edition: rebuilt_font(path, tables[edition], strikes[edition], repaired)
        for edition, path in paths.items()
    }
    for edition, data in outputs.items():
        output = args.output / f'font-{edition}' / 'UniBeijingX.sfnt'
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(data)
    print(f'{len(cmap)} mapped characters, {sum(original[g] != repaired[g] for g in cmap.values())} updated')
    print(dict(status))
    print(f'{len(examples)} gained at least 4 pixels and 40% ink')
    print('  '.join(f'{char} {old}→{new}' for char, (old, new) in examples.items()))


if __name__ == '__main__':
    main()
