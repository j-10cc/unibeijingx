#!/usr/bin/env python3
"""Developer build of the native installer; never embed Python or upstream NCX."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]
NATIVE=HERE/'delivery'
REV='a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e'
def command(*args):subprocess.run([str(x) for x in args],check=True)
def compile(target,sources,*flags):
    target.parent.mkdir(parents=True,exist_ok=True)
    command('xcrun','clang++','-arch','x86_64','-mmacosx-version-min=11.0','-std=c++17','-fobjc-arc','-fblocks','-O2',*sources,*flags,'-o',target)
def sign(path):command('codesign','--force','--sign','-',path)
def installer_resources(installer):
    resources=installer/'Contents/Resources'
    shutil.copyfile('/System/Library/CoreServices/Installer.app/Contents/Resources/AppIcon.icns',resources/'Installer.icns')
    shutil.copy2(HERE/'native/HTML-REFERENCES-NOTICE.txt',resources/'THIRD_PARTY_NOTICES.txt')
    path=installer/'Contents/Info.plist';info=plistlib.loads(path.read_bytes())
    info['CFBundleIconFile']='Installer.icns';path.write_bytes(plistlib.dumps(info))
def source_manifest(out,app):
    expected={'Contents/MacOS/NCX':'fe1d32490e02d7ef2332b07cbdc118d6012dc270c3aac9f9d2ca4a2c09db8f78','Contents/Frameworks/Newton.framework/Newton':'41cdf2fb60317b507c1613720fc1fe7ac2003f8cfcfa3da4f31dc6541c2d543c'}
    for name,sha in expected.items():
        if hashlib.sha256((app/name).read_bytes()).hexdigest()!=sha:raise RuntimeError('Build requires the documented NCX/Framework inputs')
    manifest={'files':{},'symlinks':{}}
    for p in sorted(app.rglob('*')):
        if p.name=='.DS_Store':continue
        relative=str(p.relative_to(app))
        if p.is_symlink():manifest['symlinks'][relative]=str(p.readlink())
        elif p.is_file():manifest['files'][relative]=hashlib.sha256(p.read_bytes()).hexdigest()
    out.mkdir(parents=True,exist_ok=True)
    target=out/'SourceManifest.mm'
    value=json.dumps(manifest,separators=(',',':'))
    target.write_text('#import <Foundation/Foundation.h>\nextern "C" NSDictionary *UBXNCXSourceManifest(void){static NSDictionary *v;static dispatch_once_t once;dispatch_once(&once,^{NSString*s=@'+json.dumps(value)+';v=[NSJSONSerialization JSONObjectWithData:[s dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];});return v;}\n')
    return target
def build(out,backend_bundle,app):
    # Use the plugin payload and version produced by the unified build.
    info=plistlib.loads((backend_bundle/'Contents/Info.plist').read_bytes())
    version=info['CFBundleShortVersionString'];host_build=info['CFBundleVersion']
    command('codesign','--verify','--deep','--strict',backend_bundle)
    installer=out/'NCX GB2312 安装器.app'
    if installer.exists():shutil.rmtree(installer)
    payload=installer/'Contents/Resources/Payload';payload.mkdir(parents=True)
    bundle=payload/'UniBeijingXGB2312.bundle';shutil.copytree(backend_bundle,bundle)
    for p in bundle.rglob('*'):
        if p.suffix.lower() in ('.py','.pyc','.pyo','.command') or p.is_symlink():raise RuntimeError('Unexpected script/symlink in native payload: '+str(p))
    command('xcrun','clang','-arch','x86_64','-mmacosx-version-min=11.0','-fobjc-arc','-fblocks','-O2','-dynamiclib',HERE/'Bootstrap.m','-framework','Cocoa','-install_name','@executable_path/../Frameworks/UBXNCXBootstrap.dylib','-o',payload/'UBXNCXBootstrap.dylib')
    compile(payload/'UBXRestart',[NATIVE/'Restart.mm'],'-framework','Cocoa')
    sign(payload/'UBXNCXBootstrap.dylib');sign(payload/'UBXRestart')
    files={str(p.relative_to(payload)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(payload.rglob('*')) if p.is_file()}
    (payload/'payload.plist').write_bytes(plistlib.dumps({'schema':'ubx.delivery/1','version':version,'files':files}))
    exe=installer/'Contents/MacOS/UBXInstaller'
    compile(exe,[NATIVE/'InstallerApp.mm',NATIVE/'InstallerCore.mm',source_manifest(out,app)],'-framework','Cocoa')
    shutil.copy2(ROOT/'LICENSE',installer/'Contents/Resources/LICENSE.txt')
    (installer/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.unibeijingx.ncx.installer','CFBundleName':'NCX GB2312 安装器','CFBundleDisplayName':'NCX GB2312 安装器','CFBundleExecutable':'UBXInstaller','CFBundlePackageType':'APPL','CFBundleVersion':host_build,'CFBundleShortVersionString':version,'NSHighResolutionCapable':True,'LSMinimumSystemVersion':'11.0','NSHumanReadableCopyright':'Copyright 2026 UniBeijingX contributors. Apache-2.0.'}))
    installer_resources(installer)
    sign(installer);command('codesign','--verify','--deep','--strict',installer)
    return installer
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,default=ROOT/'.build/current/installer')
    parser.add_argument('--backend-bundle',type=Path,default=ROOT/'.build/current/plugin/UniBeijingXGB2312.bundle')
    parser.add_argument('--app',type=Path,default=Path('/Applications/NCX.app'))
    args=parser.parse_args();print(build(args.output.resolve(),args.backend_bundle.resolve(),args.app.resolve()))
