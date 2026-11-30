#!/usr/bin/env python3
"""Build a test copy of the production phrase and ten-candidate pad."""

import shutil
import subprocess

from build import PINYIN, ROOT

OUTPUT = ROOT / ".build/handwriting-phrase"


def main():
    stage = OUTPUT / "src"
    stage.mkdir(parents=True, exist_ok=True)
    for asset in PINYIN.iterdir():
        if asset.suffix in (".newt", ".bin", ".nprj"):
            shutil.copyfile(asset, stage / asset.name)
    subprocess.run([ROOT / "external/toolchain/bin/tntk", "-P", ROOT / "external/toolchain/platform",
                    "-c", "Pinyin.nprj"], cwd=stage, check=True)
    shutil.copyfile(stage / "Pinyin.pkg", OUTPUT / "Pinyin-Handwriting-Phrases-Preview.pkg")


if __name__ == "__main__":
    main()
