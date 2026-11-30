#!/usr/bin/env python3
"""Final-source checks with synthetic inputs; never opens a Dock session."""
import argparse,json,os,platform,subprocess,shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
HERE=Path(__file__).resolve().parent
SRC=ROOT/'source/main/Encoding/ncx'
HEADERS=ROOT/'external/ncx/newton-connection-a3e5c7d6bb66afd0617d9f8bf87bff5d6dddd69e'
def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--backend',type=Path,default=ROOT/'.build/current/plugin/UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend');p.add_argument('--installer',type=Path);p.add_argument('--only',nargs='+');p.add_argument('--sdk',action='store_true',help='Also run Intel-only Newton.framework identity codec checks');a=p.parse_args()
 out=ROOT/'.build/checks'
 if not a.only and out.exists():shutil.rmtree(out)
 out.mkdir(parents=True,exist_ok=True);results=[]
 def execute(name,cmd,env=None):
  result=subprocess.run(list(map(str,cmd)),env=env,capture_output=True,text=True,timeout=90);(out/(name+'.log')).write_text(result.stdout+result.stderr);result.check_returncode();count=sum(l.startswith('PASS ') for l in result.stdout.splitlines());results.append({'name':name,'checks':count,'passed':True});print(name,count,'PASS',flush=True)
 def compile(name,files,extra=(),arch=None):
  cmd=['xcrun','clang++','-arch',arch or ('arm64' if platform.machine()=='arm64' else 'x86_64'),'-std=c++17','-fobjc-arc','-fblocks','-Wno-auto-var-id','-I',SRC,'-F',HEADERS,HERE/(name+'.mm'),*[SRC/f for f in files],'-framework','Cocoa','-framework','CoreServices','-lz',*extra,'-o',out/name]
  result=subprocess.run(list(map(str,cmd)),capture_output=True,text=True);(out/(name+'-build.log')).write_text(result.stdout+result.stderr);result.check_returncode();return out/name
 for script in ['check_handwriting_assets.py','check_native_methods.py','check_native_selection.py','check_notes_scope.py']:
  if not a.only or script in a.only:execute(script,['python3',HERE/script])
 for name,files,args in [('AppendImportTests',['StandardImportRun.mm','StandardImportFile.mm','native/Support.mm','native/Archive.mm'],[HERE/'fixtures']),('BackendTaskTests',[],[]),('NativeImportTests',['NativeImport.mm'],[]),('OperationLogTests',['OperationLog.mm'],[out/'operations']),('LocalStandardTests',['RecordFiles.mm','StandardImportFile.mm','native/Support.mm','native/Archive.mm'],[a.backend.resolve(),out/'standard',HERE/'fixtures'])]:
  if a.only and name not in a.only:continue
  if name=='LocalStandardTests':(out/'standard').mkdir(exist_ok=True)
  execute(name,[compile(name,files),*args])
 # Native settings and delivery use an isolated home, never the user's configuration.
 if not a.only or 'ConnectionSettingsTests' in a.only:
  name='ConnectionSettingsTests';home=out/'settings-home';home.mkdir(exist_ok=True);env=dict(os.environ,CFFIXED_USER_HOME=str(home));execute(name,[compile(name,[])],env)

 if not a.only or 'SerialBridgeTests' in a.only:
  binary=out/'SerialBridgeTests';subprocess.run(['xcrun','clang++','-std=c++17',str(HERE/'SerialBridgeTests.cpp'),str(SRC/'delivery/SerialBridge.cpp'),'-o',str(binary)],check=True);(out/'bridge').mkdir(exist_ok=True);execute('SerialBridgeTests',[binary,out/'bridge'])
 if a.installer and (not a.only or 'InstallerTests' in a.only):
  name='InstallerTests';work=out/'installation'
  if work.exists():shutil.rmtree(work)
  home=work/'home';home.mkdir(parents=True,exist_ok=True);env=dict(os.environ,CFFIXED_USER_HOME=str(home));generated=a.installer.resolve().parent/'SourceManifest.mm';binary=compile(name,['delivery/InstallerCore.mm'],[generated]);execute(name,[binary,'/Applications/NCX.app',a.installer.resolve()/'Contents/Resources/Payload',work],env)
 if a.sdk and (not a.only or 'TodoIdentityTests' in a.only):
  work=out/'todo-identity'
  if work.exists():shutil.rmtree(work)
  work.mkdir(parents=True)
  framework=Path('/Applications/NCX.app/Contents/Frameworks');name='TodoIdentityTests';binary=compile(name,['StandardImportRun.mm','StandardImportDock.mm','StandardImportFile.mm','DockExecutor.mm','native/Support.mm','native/Archive.mm'],[framework/'Newton.framework/Newton'],'x86_64');execute(name,[binary,work],dict(os.environ,DYLD_FRAMEWORK_PATH=str(framework)))
 (out/('results-'+('-'.join(a.only) if a.only else 'all')+'.json')).write_text(json.dumps(results,indent=2)+'\n')
if __name__=='__main__':main()
