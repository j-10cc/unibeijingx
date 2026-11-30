#!/usr/bin/env python3
"""Single entry point for the frozen release source and both distribution media."""
import argparse,hashlib,json,shutil,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
def run(*args):subprocess.run(list(map(str,args)),check=True,cwd=ROOT)
def record_release(*, prune=True):
 config=json.loads((ROOT/'source/main/tools/release_config.json').read_text());wanted={'UniBeijingX-'+config['version']+'.zip','GB2312-Encoding-'+config['encoding']['version']+'-Local.dmg'}
 for path in (ROOT/'release').iterdir():
  if prune and path.is_file() and (path.name.startswith(('UniBeijingX-','GB2312-Encoding-'))) and path.name not in wanted:path.unlink()
 paths=set()
 for base in ['source/main','source/test','docs/image']:
  paths.update(p for p in (ROOT/base).rglob('*') if p.is_file() and '__pycache__' not in p.parts and p.name!='.DS_Store')
 paths.update(ROOT/name for name in ['docs/USER_GUIDE_zh-CN.md','docs/USER_GUIDE_GB2312_zh-CN.md'])
 sources={str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(paths)}
 for name in ['.gitignore','README.md','LICENSE','THIRD_PARTY_NOTICES.md','external/README.md','source/README.md']:
  sources[name]=hashlib.sha256((ROOT/name).read_bytes()).hexdigest()
 record={'versions':config,'sources':sources,'media':{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((ROOT/'release').iterdir()) if p.is_file() and p.name in wanted}}
 previous=ROOT/'RELEASE.json'
 if previous.exists():
  prior=json.loads(previous.read_text())
  if prior.get('versions')==config and prior.get('media')==record['media'] and 'verification' in prior:
   record['verification']=prior['verification']
 (ROOT/'RELEASE.json').write_text(json.dumps(record,ensure_ascii=False,indent=2)+'\n')
 print('Release complete:',', '.join(sorted(wanted)))

def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--app',type=Path,default=Path('/Applications/NCX.app'));p.add_argument('--checks',action='store_true',help='Run synthetic final-source checks; requires local loopback sockets');a=p.parse_args()
 out=ROOT/'.build/current'
 if out.exists():shutil.rmtree(out)
 out.mkdir(parents=True)
 py=sys.executable;ncx=ROOT/'source/main/Encoding/ncx';tools=Path(__file__).resolve().parent
 run(py,tools/'build.py','--output',out/'base-packages')
 run(py,ncx/'build.py','--output',out/'plugin','--app',a.app)
 run(py,ncx/'build_delivery.py','--output',out/'installer','--backend-bundle',out/'plugin/UniBeijingXGB2312.bundle','--app',a.app)
 installer=out/'installer/NCX GB2312 安装器.app'
 if a.checks:run(py,ROOT/'source/test/run.py','--backend',out/'plugin/UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend','--installer',installer)
 run(py,tools/'package_final_media.py','--stage',out/'media','--installer',installer,'--base-inputs',out/'base-packages','--pdf-python',py,'--evidence',out/'verification')
 record_release()
if __name__=='__main__':main()
