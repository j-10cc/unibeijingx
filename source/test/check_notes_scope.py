"""Check the final Notes-only replacement contract without a device."""
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[2]
def run():
 out=ROOT/'.build/checks/notes-scope';out.mkdir(parents=True,exist_ok=True)
 source=ROOT/'source/main/Encoding'
 body=r'''
DefGlobalVar('checks,0);
DefGlobalFn('ck,func(b,s) begin if not b then Throw('|evt.ex.msg|,s);checks:=checks+1;Print("PASS "&s&"\n");end);
DefGlobalVar('transfer,{_proto:ubxTransferProto});
ck(transfer:scope('[notes])[0]='notes,"Notes replacement scope accepted");
foreach kind in '[names,dates,todos] do begin
 local rejected:=nil;try transfer:scope([kind]) onexception |evt.ex| do rejected:=true;
 ck(rejected,"standard application cannot enter Notes replacement");
end;
local rejected:=nil;try transfer:scope('[notes,notes]) onexception |evt.ex| do rejected:=true;
ck(rejected,"duplicate application scope refused");
rejected:=nil;try transfer:file({kind:'notes,action:'archiveImport},'[notes]) onexception |evt.ex| do rejected:=true;
ck(rejected,"retired exchange action refused");
ck(transfer:file({kind:'notes,action:'import},'[notes]).kind='notes,"TXT file contract retained");
DefGlobalVar('replacement,{_proto:ubxReplacementProto,codec:{noteEntry:func(bytes,name) {}}});
rejected:=nil;try replacement:prepareFile({replacementConfirmed:true,kind:'names,action:'import}) onexception |evt.ex| do rejected:=true;
ck(rejected,"unsupported replacement refused before content preparation");
Print("NOTES_SCOPE_CHECKS="&checks&" PASS\n");
'''
 text='begin\n'+(source/'Replacement.newt').read_text()+'\n'+(source/'Transfer.newt').read_text()+'\n'+body+'\nreturn {name:"Notes scope",platform:"Newton 2.1",parts:[]};end\n'
 (out/'notes.nprj').write_text(text)
 p=subprocess.run([str(ROOT/'external/toolchain/bin/tntk'),'-P',str(ROOT/'external/toolchain/platform'),'-c','notes.nprj'],cwd=out,capture_output=True,text=True,timeout=30)
 print(p.stdout+p.stderr);assert p.returncode==0 and 'NOTES_SCOPE_CHECKS=8 PASS' in p.stdout
if __name__=='__main__':run()
