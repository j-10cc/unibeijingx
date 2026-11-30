#!/usr/bin/env python3
"""Check that both production C assets cover the intended GB2312 ranges."""

from pathlib import Path
import struct
import sys

PRODUCT = Path(__file__).resolve().parents[1] / "main/PinyinIME"
sys.path.insert(0, str(PRODUCT / "tools"))

from build_phrase_dict import phrase_data


def records(path):
    data = path.read_bytes()
    assert data[:5] == b"HWR1\x03", path
    buckets = struct.unpack_from(f">{data[5]+2}I", data, 8)
    assert buckets[0] == 8 + 4*len(buckets) and buckets[-1] == len(data), path
    labels = set()
    for count, (start, stop) in enumerate(zip(buckets, buckets[1:])):
        record_bytes = 2 + count + (count+1)//2
        assert start <= stop and (stop-start) % record_bytes == 0, path
        last = 0
        for offset in range(start, stop, record_bytes):
            value, = struct.unpack_from(">H", data, offset)
            assert value > last and value not in labels, path
            labels.add(value)
            last = value
    return labels


def gb2312(start, stop):
    return {ord(char) for row in range(start, stop) for col in range(0xa1, 0xff)
            for char in bytes([row, col]).decode("gb2312", errors="ignore")}


first = records(PRODUCT / "Handwriting.bin")
second = records(PRODUCT / "Secondary.bin")
assert len(first) == 3755 and first == gb2312(0xb0, 0xd8)
print("PASS Level 1 asset and format")
assert len(second) == 3008 and second == gb2312(0xd8, 0xf8)
print("PASS Level 2 asset and format")
assert len(first | second) == 6763 and not first & second
print("PASS Full disjoint GB2312 coverage")
phrases = (PRODUCT / "Phrases.bin").read_bytes()
assert phrases == phrase_data((PRODUCT / "Dictionary.newt").read_text(encoding="utf-8"))
assert (ord("北"), ord("京")) in set(struct.iter_unpack(">HH", phrases))
print("PASS Handwriting phrase lexicon matches the production Pinyin dictionary")
