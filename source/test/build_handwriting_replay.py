#!/usr/bin/env python3
"""Build a QA-only package that replays the adaptive benchmark in installed Pinyin.pkg."""

import argparse
from pathlib import Path
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("queries", type=Path, help="Queries.bin produced by benchmark.py --adaptive")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(args.queries, args.output / "Queries.bin")
    shutil.copyfile(HERE / "HandwritingReplay.newt", args.output / "Main.newt")
    (args.output / "HandwritingReplay.nprj").write_text("""{
    name: "Release Handwriting Replay:UBX",
    copyright: "UniBeijingX local QA",
    platform: "Newton 2.1",
    parts: [{type: 'auto, main: "Main.newt", files: []}]
}
""")
    subprocess.run([ROOT / "external/toolchain/bin/tntk", "-P", ROOT / "external/toolchain/platform",
                    "-c", "HandwritingReplay.nprj"], cwd=args.output, check=True)


if __name__ == "__main__":
    main()
