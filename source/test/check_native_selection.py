"""Run the actual native export selector; no device or application data."""
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[2]
BODY=r'''
DefGlobalVar('checks,0);DefGlobalFn('ck,func(ok,label) begin if not ok then Throw('|evt.ex.msg|,label);checks:=checks+1;Print("PASS "&label&"\n");end);
DefGlobalVar('storage,{GetSignature:func() 202});DefGlobalFn('EntryStore,func(e) storage);
DefGlobalVar('original,{_uniqueID:7,_modTime:55,_version:1,class:'todo,date:66708000,topics:[{unique:-42,text:"所选中文"},{unique:3,text:"同日其他待办"}]});
DefGlobalVar('adapter,{_proto:ubxArchiveProto,codec:{pim:{findRef:func(ref) original}},
 add:func(e,soup,state) begin AddArraySlot(state.originals,e);AddArraySlot(state.versions,e._modTime);AddArraySlot(state.records,{key:0,kind:'todos,soup:soup});return 0;end,
 copy:func(value,state,depth,owned) TotalClone(value),entry:func(node) nil,preflight:func(bundle,kind) bundle});
local refs:=[{soup:"To Do List",id:7,storeSignature:202,topic:-42}];
local result:=adapter:exportSelected('todos,refs,true);
ck(Length(result.bundle.records[0].entry.topics)=1 and result.bundle.records[0].entry.topics[0].unique=-42,"selected negative topic only reaches the passive record");
ck(Length(original.topics)=2 and original.topics[1].unique=3,"source container and unrelated task are unchanged");
original.date:=0;original.lastRollover:=66708000;original.topics[0].repeatInfo:={repeatType:4,mtgInfo:1,mtgStartDate:66708000,mtgStopDate:66718080};
result:=adapter:exportSelected('todos,refs,true);ck(result.bundle.records[0].entry.date=0 and result.bundle.records[0].entry.lastRollover=66708000 and result.bundle.records[0].entry.topics[0].repeatInfo.mtgInfo=1,"selected repeat template preserves checkpoint and rule");
refs[0].topic:=999;local rejected:=nil;try adapter:exportSelected('todos,refs,true) onexception |evt.ex| do rejected:=true;ck(rejected,"missing selected topic is rejected rather than exporting siblings");
Print("STANDARD_SELECTION_CHECKS="&checks&" PASS\n");
'''
def run():
    out=ROOT/'.build/checks/newton-selection';out.mkdir(parents=True,exist_ok=True)
    (out/'selection.nprj').write_text('begin\n'+(ROOT/'source/main/Encoding/Archive.newt').read_text()+'\n'+BODY+'\nreturn {name:"Standard selection",platform:"Newton 2.1",parts:[]};end\n')
    p=subprocess.run([str(ROOT/'external/toolchain/bin/tntk'),'-P',str(ROOT/'external/toolchain/platform'),'-c','selection.nprj'],cwd=out,capture_output=True,text=True,timeout=30)
    (out/'checks.log').write_text(p.stdout+p.stderr);print(p.stdout+p.stderr)
    assert p.returncode==0 and 'STANDARD_SELECTION_CHECKS=4 PASS' in p.stdout
if __name__=='__main__':run()
