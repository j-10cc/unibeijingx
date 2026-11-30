#!/usr/bin/env python3
"""Generate strict GB2312 tables and build the Newton package."""
import argparse
import hashlib
import json
import re
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[4]
COMPONENT = Path(__file__).resolve().parents[1]
# Fixed package timestamp (Mac epoch), retained for reproducible builds.
CONFIG = json.loads((ROOT/'source/main/tools/release_config.json').read_text())['encoding']
PACKAGE_CREATION_TIME = CONFIG['creation_time']
# tntk hardcodes header version 1. Newton uses this word to select upgrades.
PACKAGE_VERSION = CONFIG['device_build']
EXPECTED_TABLES = {
    'gb2312-to-unicode.bin': '3d26c3760aad828bec977cecd2c697f68226c877825abede3bb848b16b92c373',
    'unicode-to-gb2312.bin': 'b791caaa38931306daa7b65ce5132cde582a5c1833517892df6130069a9e2d45',
}

def tables():
    forward = bytearray(b'\xff\xff' * (87 * 94))
    reverse = []
    for lead in range(0xa1, 0xf8):
        for trail in range(0xa1, 0xff):
            pair = bytes((lead, trail))
            try:
                text = pair.decode('gb2312', errors='strict')
            except UnicodeDecodeError:
                continue
            assert text.encode('gb2312', errors='strict') == pair
            cp = ord(text)
            offset = ((lead - 0xa1) * 94 + trail - 0xa1) * 2
            forward[offset:offset+2] = cp.to_bytes(2, 'big')
            reverse.append((cp, pair))
    assert len(reverse) == len({cp for cp, _ in reverse}) == 7445
    backward = b''.join(cp.to_bytes(2, 'big') + pair for cp, pair in sorted(reverse))
    resources = {'gb2312-to-unicode.bin': bytes(forward), 'unicode-to-gb2312.bin': backward}
    for name, data in resources.items():
        if hashlib.sha256(data).hexdigest() != EXPECTED_TABLES[name]:
            raise RuntimeError('GB2312 mapping differs from the release mapping: ' + name)
    return resources

def build(output):
    reported = re.search(r'buildRevision:\s*(\d+)', (COMPONENT/'Main.newt').read_text())
    if not reported or int(reported[1]) != PACKAGE_VERSION:
        raise RuntimeError('Reported device build must match the package header version')
    if f'version: "{CONFIG["version"]}"' not in (COMPONENT/'Main.newt').read_text():
        raise RuntimeError('Newton display version differs from release_config')
    output.mkdir(parents=True, exist_ok=True)
    for name in ('Main.newt', 'Lifecycle.newt', 'Cape.newt', 'Lossless.newt', 'PIM.newt', 'Archive.newt', 'Bridge.newt', 'Replacement.newt', 'Transfer.newt', 'NativeImport.newt', 'Notifications.newt', 'NamesLinks.newt', 'DatesEditor.newt', 'ToDoEditor.newt', 'RecurringTodo.newt', 'Encoding.nprj'):
        shutil.copy2(COMPONENT / name, output / name)
    resources = tables()
    manifest = {'codec': 'Python standard-library gb2312 (strict EUC-CN)', 'characters': 7445,
                'files': {name: {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
                          for name, data in resources.items()}}
    for name, data in resources.items():
        (output / name).write_bytes(data)
    (output / 'mapping-manifest.json').write_text(json.dumps(manifest, indent=2)+'\n')
    subprocess.run([str(ROOT/'external/toolchain/bin/tntk'), '-P',
                    str(ROOT/'external/toolchain/platform'), '-c', 'Encoding.nprj'], cwd=output, check=True)
    package=output/'Encoding.pkg'
    data=bytearray(package.read_bytes())
    if data[:8] != b'package1':
        raise RuntimeError('Unexpected Newton package header')
    data[16:20]=PACKAGE_VERSION.to_bytes(4,'big')
    data[32:36]=PACKAGE_CREATION_TIME.to_bytes(4,'big')
    package.write_bytes(data)
    return package

if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--output', type=Path, default=ROOT/'.build/current/device')
    print(build(p.parse_args().output.resolve()))
