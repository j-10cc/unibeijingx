#!/usr/bin/env python3
"""Assemble exactly two user media using the frozen user-facing layout."""
import argparse
import hashlib
import importlib.util
import json
import plistlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile
from datetime import datetime
from zoneinfo import ZoneInfo

ROOT=Path(__file__).resolve().parents[3]
CONFIG=json.loads((Path(__file__).with_name('release_config.json')).read_text())
BASE='UniBeijingX-'+CONFIG['version']

def sha(data):return hashlib.sha256(data).hexdigest()
def base_filenames():
    return set(CONFIG['packages']) | {'LICENSE','THIRD_PARTY_NOTICES.md','ARPHICPL.TXT','用户手册.pdf'}

def assemble_base(stage,base_inputs,pdf_python):
    stage.mkdir(parents=True,exist_ok=False)
    spec=importlib.util.spec_from_file_location('base_build',Path(__file__).with_name('build.py'))
    build=importlib.util.module_from_spec(spec);spec.loader.exec_module(build);build.validate_product_version()
    base=stage/BASE;base.mkdir()
    previous=ROOT/'release'/(BASE+'.zip')
    for name,info in CONFIG['packages'].items():
        if base_inputs:data=(base_inputs/name).read_bytes()
        else:
            with zipfile.ZipFile(previous) as z:data=z.read(BASE+'/'+name)
        assert len(data)==info['bytes'] and sha(data)==info['sha256'],name
        if name.startswith('Font-'):
            assert (' / Version '+CONFIG['version']).encode('utf-16-be') in data, 'Stale visible About: '+name
            assert CONFIG['version'].encode('utf-16-be') in data
        (base/name).write_bytes(data)
    assert CONFIG['version'] in (ROOT/'docs/USER_GUIDE.md').read_text().splitlines()[0], 'Stale manual version'
    pdf=stage/'UniBeijingX-用户手册.pdf'
    subprocess.run([str(pdf_python),str(Path(__file__).with_name('manual_pdf.py')),'--output',str(pdf)],check=True)
    shutil.copy2(pdf,base/'用户手册.pdf')
    for name in ['LICENSE','THIRD_PARTY_NOTICES.md']:shutil.copy2(ROOT/name,base/name)
    shutil.copy2(ROOT/'source/main/PinyinIME/licenses/ARPHICPL.TXT',base/'ARPHICPL.TXT')
    assert {p.name for p in base.iterdir()}==base_filenames()
    output=ROOT/'release';output.mkdir(exist_ok=True);base_zip=output/(BASE+'.zip')
    with tempfile.NamedTemporaryFile(dir=output,suffix='.zip',delete=False) as temp:tmp=Path(temp.name)
    try:
        with zipfile.ZipFile(tmp,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
            for p in sorted(base.iterdir()):
                entry=zipfile.ZipInfo(BASE+'/'+p.name,date_time=(2026,11,1,0,0,0));entry.compress_type=zipfile.ZIP_DEFLATED;entry.external_attr=0o100644<<16;entry.create_system=3;z.writestr(entry,p.read_bytes())
        with zipfile.ZipFile(tmp) as z:assert z.testzip() is None
        tmp.replace(base_zip)
    finally:tmp.unlink(missing_ok=True)
    return base_zip

def assemble(stage,installer,base_inputs,pdf_python,evidence,encoding_only=False):
    app_info=plistlib.loads((installer/'Contents/Info.plist').read_bytes())
    version=app_info['CFBundleShortVersionString'];host_build=int(app_info['CFBundleVersion'])
    enc_name='GB2312-Encoding-'+version+'-Local'
    output=ROOT/'release';output.mkdir(exist_ok=True)
    base_zip=output/(BASE+'.zip')
    if not encoding_only:
        base_zip=assemble_base(stage,base_inputs,pdf_python)
    else:
        stage.mkdir(parents=True,exist_ok=False)
        with zipfile.ZipFile(base_zip) as z:
            assert z.testzip() is None
            assert set(z.namelist())=={BASE+'/'+n for n in base_filenames()}
            for name,info in CONFIG['packages'].items():
                data=z.read(BASE+'/'+name)
                assert len(data)==info['bytes'] and sha(data)==info['sha256'],name
    pdf=stage/'UniBeijingX-用户手册.pdf'
    if encoding_only:
        with zipfile.ZipFile(base_zip) as z:
            pdf.write_bytes(z.read(BASE+'/用户手册.pdf'))
    enc=stage/'encoding-media';enc.mkdir()
    app=enc/'NCX GB2312 安装器.app';shutil.copytree(installer,app,symlinks=True)
    pkg=app/'Contents/Resources/Payload/UniBeijingXGB2312.bundle/Contents/Resources/Encoding.pkg'
    shutil.copy2(pkg,enc/'GB2312 Encoding.pkg')
    shutil.copy2(pdf,enc/'用户手册.pdf')
    shutil.copy2(ROOT/'LICENSE',enc/'LICENSE')
    assert {p.name for p in enc.iterdir()}=={'NCX GB2312 安装器.app','GB2312 Encoding.pkg','用户手册.pdf','LICENSE'}
    image=output/(enc_name+'.dmg');temporary_image=stage/(enc_name+'.dmg')
    subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict',str(app)],check=True)
    subprocess.run(['/usr/bin/hdiutil','create','-srcfolder',str(enc),'-volname','GB2312 Encoding '+version,'-format','UDZO','-fs','HFS+',str(temporary_image)],check=True)
    temporary_image.replace(image)
    record={'date':datetime.now(ZoneInfo('Asia/Shanghai')).date().isoformat(),'base_reused':encoding_only,'base':{'path':str(base_zip.relative_to(ROOT)),'sha256':sha(base_zip.read_bytes()),'bytes':base_zip.stat().st_size},'encoding':{'path':str(image.relative_to(ROOT)),'sha256':sha(image.read_bytes()),'bytes':image.stat().st_size},'newton_package_sha256':sha(pkg.read_bytes()),'host_build':host_build,'device_build':int.from_bytes(pkg.read_bytes()[16:20],'big'),'stage':str(stage.relative_to(ROOT)),'layout':'source/main/tools/README.md'}
    evidence.mkdir(parents=True,exist_ok=True);(evidence/'media.json').write_text(json.dumps(record,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(record,ensure_ascii=False))

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--stage',type=Path,default=ROOT/'.build/current/media');p.add_argument('--installer',type=Path,default=ROOT/'.build/current/installer/NCX GB2312 安装器.app');p.add_argument('--base-inputs',type=Path);p.add_argument('--pdf-python',type=Path,default=Path(sys.executable),help='Developer Python with ReportLab installed; never shipped')
    p.add_argument('--evidence',type=Path,default=ROOT/'.build/current/verification')
    mode=p.add_mutually_exclusive_group()
    mode.add_argument('--base-only',action='store_true',help='Build just the four-package base ZIP')
    mode.add_argument('--encoding-only',action='store_true',help='Reuse the unchanged base ZIP without rebuilding its PDF or packages')
    a=p.parse_args()
    if a.base_only:
        archive=assemble_base(a.stage.resolve(),a.base_inputs.resolve() if a.base_inputs else None,a.pdf_python)
        print(archive)
    else:
        assemble(a.stage.resolve(),a.installer.resolve(),a.base_inputs.resolve() if a.base_inputs else None,a.pdf_python,a.evidence.resolve(),a.encoding_only)
