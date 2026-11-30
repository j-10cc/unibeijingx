#!/usr/bin/env python3
"""Extract the sorted, two-character handwriting lexicon from Dictionary.newt."""

import argparse
from pathlib import Path
import re
import struct


PRODUCT = Path(__file__).resolve().parents[1]


def phrase_data(dictionary):
    hanzi = {
        char for row in range(0xb0, 0xf8) for cell in range(0xa1, 0xff)
        for char in bytes((row, cell)).decode("gb2312", errors="ignore")
    }
    phrases = sorted({
        word for word in re.findall(r'"([^"\n]+)"', dictionary)
        if len(word) == 2 and set(word) <= hanzi
    })
    if not phrases:
        raise ValueError("No two-character GB2312 phrases in the Pinyin dictionary")
    return b"".join(struct.pack(">HH", *map(ord, word)) for word in phrases)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    data = phrase_data((PRODUCT / "Dictionary.newt").read_text(encoding="utf-8"))
    output = PRODUCT / "Phrases.bin"
    if args.check:
        if output.read_bytes() != data:
            parser.error("Phrases.bin differs from Dictionary.newt")
    else:
        output.write_bytes(data)
    print(f"{len(data)//4} phrases in {len(data)} bytes")


if __name__ == "__main__":
    main()
