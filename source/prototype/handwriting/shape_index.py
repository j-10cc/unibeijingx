"""Compact pen-lift independent spatial signatures for the C handwriting library."""

import struct

LEAF_SIZE = 24


def signature(strokes):
    xs, ys = zip(*(point for stroke in strokes for point in stroke))
    left, top = min(xs), min(ys)
    width, height = max(xs) - left, max(ys) - top
    min_span = max(1, (max(width, height) + 1) // 2)
    x_span, y_span = max(width, min_span), max(height, min_span)
    occupied = 0
    for stroke in strokes:
        path = [((15 * (2 * (x - left) + x_span - width) + x_span) // (2 * x_span),
                 (15 * (2 * (y - top) + y_span - height) + y_span) // (2 * y_span))
                for x, y in stroke]
        x1, y1 = path[0]
        occupied |= 1 << (x1 // 2 + 8 * (y1 // 2))
        for x2, y2 in path[1:]:
            steps = max(abs(x2 - x1), abs(y2 - y1))
            for i in range(1, steps + 1):
                x = (x1 * (steps - i) + x2 * i + steps // 2) // steps
                y = (y1 * (steps - i) + y2 * i + steps // 2) // steps
                occupied |= 1 << (x // 2 + 8 * (y // 2))
            x1, y1 = x2, y2
    return occupied


def centroid(records):
    occupied = 0
    for bit in (1 << cell for cell in range(64)):
        if 2 * sum(bool(shape & bit) for shape, _ in records) >= len(records):
            occupied |= bit
    return occupied


def leaves(records):
    if len(records) <= LEAF_SIZE:
        yield records
        return
    best_balance, best_bit = 0, 0
    for cell in range(64):
        bit = 1 << cell
        yes = sum(bool(shape & bit) for shape, _ in records)
        balance = min(yes, len(records) - yes)
        if balance > best_balance:
            best_balance, best_bit = balance, bit
    if not best_balance:
        yield records
        return
    first, second = [], []
    for record in records:
        (first if record[0] & best_bit else second).append(record)
    yield from leaves(first)
    yield from leaves(second)


def build_index(strokes, templates, dictionary):
    """HWS3 group representatives and ten-byte records keyed by C glyph ordinal."""
    records = []
    by_count = {}
    for char, feature in sorted(templates.items()):
        by_count.setdefault(len(feature), []).append(char)
    max_count = max(by_count)
    prefixes = [0]
    for count in range(max_count + 1):
        offset = struct.unpack_from(">I", dictionary, 8 + 4*count)[0]
        width = 2 + count + (count + 1)//2
        for i, char in enumerate(by_count.get(count, ())):
            start = offset + width*i
            assert int.from_bytes(dictionary[start:start+2], "big") == ord(char)
            records.append((signature(strokes[char]), len(records)))
        prefixes.append(len(records))
    groups, data = bytearray(), bytearray()
    for leaf in leaves(records):
        groups.extend(struct.pack(">QHH", centroid(leaf), len(data)//10, len(leaf)))
        for shape, ordinal in leaf:
            data.extend(struct.pack(">QH", shape, ordinal))
    return (b"HWS3" + struct.pack(">HBB", len(groups)//12, max_count, 0) +
            struct.pack(f">{len(prefixes)}H", *prefixes) + groups + data)
