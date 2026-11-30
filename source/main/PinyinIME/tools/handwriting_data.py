"""GB2312 stroke features and the production HWR1 C dictionary format."""

import json
import struct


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


def glyph_record(char, feature):
    record = ord(char).to_bytes(2, "big")
    record += bytes(value for _, value, _ in feature)
    layout = [pos for _, _, pos in feature]
    layout += [0] * (len(layout) % 2)
    record += bytes(lo + 16*hi for lo, hi in zip(layout[::2], layout[1::2]))
    return record


def pack(templates):
    last = max(map(len, templates.values()))
    buckets = [bytearray() for _ in range(last + 1)]
    for char, feature in sorted(templates.items()):
        buckets[len(feature)] += glyph_record(char, feature)
    offset = 8 + 4*(last + 2)
    indexes = [offset]
    for bucket in buckets:
        offset += len(bucket)
        indexes.append(offset)
    return (b"HWR1" + bytes((3, last, 0, 0))
            + struct.pack(f">{len(indexes)}I", *indexes) + b"".join(buckets))
