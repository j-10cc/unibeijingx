#!/usr/bin/env python3
"""Build the NCX 3.x Intel plug-in with Command Line Tools (no Xcode project)."""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import json
from build_native import build as build_backend

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]
REV='a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e'

def build(out, app):
    config=json.loads((ROOT/"source/main/tools/release_config.json").read_text())["encoding"]
    source=ROOT/'external/ncx'/('newton-connection-'+REV)
    if not (source/'Newton.framework/Headers/Objects.h').is_file():
        raise SystemExit('Missing pinned NCX headers: see external/README.md')
    subprocess.run([sys.executable,str(HERE.parent/'tools/build.py'),'--output',str(out/'device')],check=True)
    bundle=out/'UniBeijingXGB2312.bundle'
    mac=bundle/'Contents/MacOS';resources=bundle/'Contents/Resources'
    mac.mkdir(parents=True,exist_ok=True);resources.mkdir(parents=True,exist_ok=True)
    info={'CFBundleIdentifier':'org.unibeijingx.ncx.gb2312','CFBundleName':'UniBeijingX GB2312',
          'CFBundleExecutable':'UniBeijingXGB2312','CFBundlePackageType':'BNDL',
          'CFBundleVersion':str(config['host_build']),'CFBundleShortVersionString':config['version'],
          'NCApplication':'UniBeijingX GB2312',
          'NCImportFormats':{uti:{'soup':'Names','importer':'UBXNativeImporter'} for uti in ['public.plain-text']},
          # An unused class key loads our controller without replacing stock translators.
          'NCExportFormats':{'ubxfileexchange:ubx':{'exporter':'UBXGB2312Exchange','type':'org.unibeijingx.exchange'}}}
    (bundle/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    shutil.copy2(out/'device/Encoding.pkg',resources/'Encoding.pkg')
    # Python remains a developer-side reference only. Remove old generated
    # runtime resources when rebuilding an existing developer output folder.
    for name in ('archive.py','snapshot.py','online.py','UBXPhoto'):
        (resources/name).unlink(missing_ok=True)
    if (resources/'sources').exists():shutil.rmtree(resources/'sources')
    helper=bundle/'Contents/Helpers/UBXBackend'
    build_backend(helper)
    shutil.copy2(HERE/'native/HTML-REFERENCES-NOTICE.txt',resources/'HTML-REFERENCES-NOTICE.txt')
    cmd=['xcrun','clang++','-arch','x86_64','-mmacosx-version-min=11.0','-std=c++17','-fobjc-arc',
         '-fblocks','-bundle','-undefined','dynamic_lookup','-I',str(HERE),'-F',str(source),
         str(HERE/'GB2312Exchange.mm'),str(HERE/'DockExecutor.mm'),str(HERE/'RecordFiles.mm'),str(HERE/'NativeImport.mm'),str(HERE/'StandardImportFile.mm'),str(HERE/'StandardImportRun.mm'),str(HERE/'StandardImportDock.mm'),str(HERE/'StandardExport.mm'),str(HERE/'native/Support.mm'),str(HERE/'native/Archive.mm'),str(HERE/'OperationLog.mm'),str(HERE/'OnlineWindow.mm'),
         str(HERE/'delivery/ConnectionWindow.mm'),str(HERE/'delivery/SerialBridge.cpp'),'-framework','Cocoa','-framework','CoreServices','-lz',
         str(app/'Contents/Frameworks/Newton.framework/Newton'),'-o',str(mac/'UniBeijingXGB2312')]
    subprocess.run(cmd,check=True)
    subprocess.run(['codesign','--force','--sign','-',str(bundle)],check=True)
    print(bundle)
    return bundle

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--output',type=Path,default=ROOT/'.build/current/plugin')
    p.add_argument('--app',type=Path,default=Path('/Applications/NCX.app'))
    a=p.parse_args();build(a.output.resolve(),a.app.resolve())
