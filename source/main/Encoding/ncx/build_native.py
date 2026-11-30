#!/usr/bin/env python3
"""Developer build only. Output is a Mach-O backend; no Python is embedded."""
import argparse
from pathlib import Path
import subprocess

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]

def build(output):
    output=Path(output).resolve();output.parent.mkdir(parents=True,exist_ok=True)
    files=sorted(p.name for p in (HERE/'native').glob('*.mm'))
    command=['xcrun','clang++','-arch','x86_64','-arch','arm64','-mmacosx-version-min=11.0','-std=c++17','-fobjc-arc','-fblocks','-O2','-Wno-deprecated-declarations','-Wno-auto-var-id']
    command += [str(HERE/'native'/name) for name in files]
    command += ['-framework','Foundation','-framework','Security','-framework','Cocoa','-framework','ImageIO','-framework','CoreGraphics','-lz','-licucore','-o',str(output)]
    subprocess.run(command,check=True)
    subprocess.run(['codesign','--force','--sign','-',str(output)],check=True)
    return output

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,default=ROOT/'.build/current/UBXBackend')
    args=parser.parse_args();print(build(args.output))
