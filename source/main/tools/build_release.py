#!/usr/bin/env python3
"""Build all product components and optionally run their regression checks."""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]


def run(*args):
    subprocess.run(list(map(str, args)), check=True, cwd=ROOT)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=Path('/Applications/NCX.app'))
    parser.add_argument('--checks', action='store_true', help='Run product regression checks; requires local loopback sockets')
    args = parser.parse_args()
    output = ROOT / '.build/current'
    if output.exists():
        shutil.rmtree(output)
    output.mkdir(parents=True)
    python = sys.executable
    ncx = ROOT / 'source/main/Encoding/ncx'
    run(python, Path(__file__).with_name('build.py'), '--output', output / 'base-packages')
    run(python, ncx / 'build.py', '--output', output / 'plugin', '--app', args.app)
    run(python, ncx / 'build_delivery.py', '--output', output / 'installer',
        '--backend-bundle', output / 'plugin/UniBeijingXGB2312.bundle', '--app', args.app)
    if args.checks:
        run(python, ROOT / 'source/test/run.py',
            '--backend', output / 'plugin/UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend',
            '--installer', output / 'installer/NCX GB2312 安装器.app')
    print('Build complete:', output)


if __name__ == '__main__':
    main()
