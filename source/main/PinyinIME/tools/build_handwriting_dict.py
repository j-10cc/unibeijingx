#!/usr/bin/env python3
"""Rebuild the two production handwriting dictionaries from Make Me a Hanzi."""

import argparse
from pathlib import Path
import sys

PRODUCT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PRODUCT.parents[1] / "prototype/handwriting"))
from build import features, gb2312, pack, template_strokes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("graphics", type=Path)
    parser.add_argument("--check", action="store_true", help="Compare with the checked-in assets")
    args = parser.parse_args()
    chars = gb2312()
    first = gb2312(level1_only=True)
    strokes = template_strokes(args.graphics, chars)
    if strokes.keys() != chars:
        parser.error("graphics.txt must cover every GB2312 Hanzi")
    templates = {char: features(shape) for char, shape in strokes.items()}
    for filename, level in (("Handwriting.bin", first), ("Secondary.bin", chars-first)):
        out = PRODUCT / filename
        data = pack({char: templates[char] for char in level}, "C")
        if args.check:
            if out.read_bytes() != data:
                raise ValueError(f"{filename} differs from the checked-in asset")
        else:
            out.write_bytes(data)
        print(filename, len(level), len(data))


if __name__ == "__main__":
    main()
