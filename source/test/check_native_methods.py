"""Run only native NewtonScript methods with isolated OS substitutes; no device."""
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[2]
BODY=r'''
DefGlobalVar('checks,0);DefGlobalFn('ck,func(ok,label) begin if not ok then Throw('|evt.ex.msg|,label);checks:=checks+1;Print("PASS "&label&"\n");end);
DefGlobalVar('calls,[]);DefGlobalVar('heapOK,true);DefGlobalVar('mounted,202);DefGlobalVar('readOnly,nil);DefGlobalVar('dayEntry,nil);DefGlobalVar('savedEntries,[]);
DefGlobalFn('EntryStore,func(e) store);
DefGlobalFn('EntryChangeXmit,func(e,app) AddArraySlot(calls,{id:e._uniqueID,app:app}));
DefGlobalFn('MakeEntryAlias,func(e) {id:e._uniqueID,store:202});
DefGlobalFn('SetNextAlarm,func() AddArraySlot(calls,'alarm));
DefGlobalFn('Time,func() 66708001);
DefGlobalFn('GetRoot,func() {paperroll:{MakeTextNote:func(text,other) {data:[{_proto:{nativeParagraph:true}}]}},calendar:{GetToDo:func() {StringToTopic:func(text,level) {unique:123,source:0,viewBounds:{left:0,top:0,right:240,bottom:16+StrLen(text)}}},initializeAlarms:func() AddArraySlot(calls,'initialize)}});
DefGlobalVar('store,{GetSignature:func() 202,HasSoup:func(name) true,GetSoup:func(name) {name:name,Query:func(spec) begin local matches:=[];
 if spec.indexPath='date then begin if dayEntry then AddArraySlot(matches,dayEntry);end
 else foreach e in savedEntries do if e._uniqueID=spec.beginKey then AddArraySlot(matches,e);
 return {items:matches,index:0,Entry:func() if self.index<Length(self.items) then self.items[self.index] else nil,Next:func() self.index:=self.index+1};end}});
DefGlobalVar('codec,{bridge:{importWriteStarted:nil,willWrite:func() self.importWriteStarted:=true,writable:func(sig) begin if sig<>mounted or readOnly then Throw('|evt.ex.msg|,"store missing/read-only");return store;end,heap:func(n) begin if not heapOK then Throw('|evt.ex.msg|,"low memory");end,member:func(s,name) AddArraySlot(calls,name)},recurringTodo:{idInUse:func(s,id) id=123},archive:{resolve:func(e,saved,depth,cities) Clone(e),wireValue:func(e,b,d) b.nsof:=if e.large then 32768 else 200}});
codec.archive.resolve:=resolveProto.resolve;
codec.archive.cityValue:=func(marker) [Clone("Shanghai"),1,2];
DefGlobalVar('adapter,{_proto:ubxNativeImportProto,codec:codec});
local request:={revision:1,command:'prepare,storeSignature:202,bytes:900,soups:["To Do List"],day:66708000};
local ready:=adapter:handle(request);ck(ready.ok and ready.topic=124 and ready.day=66708000,"native topic ID collision advances safely");
ck(Length(calls)=1 and StrEqual(calls[0],"To Do List"),"prepare creates metadata only, no record or alarm write");
request.undated:=true;ready:=adapter:handle(request);ck(ready.day=66708000,"undated task uses current native carrier day");RemoveSlot(request,'undated);
dayEntry:={_uniqueID:7,date:66708000,topics:[]};ready:=adapter:handle(request);ck(ready.existing=7,"existing target-store day identified");
dayEntry.large:=true;ready:=adapter:handle(request);ck(not ready.ok and StrEqual(ready.writeOutcome,"notWritten"),"oversized existing container rejected before transfer");dayEntry:=nil;
heapOK:=nil;calls:=[];ready:=adapter:handle(request);ck(not ready.ok and Length(calls)=0,"low-memory guard precedes soup preparation and writes");heapOK:=true;
mounted:=101;ready:=adapter:handle(request);ck(not ready.ok and Length(calls)=0,"missing card never falls back to internal store");mounted:=202;readOnly:=true;ready:=adapter:handle(request);ck(not ready.ok,"read-only target refused");readOnly:=nil;
request.bytes:=32769;ready:=adapter:handle(request);ck(not ready.ok,"over-limit declared record refused");request.bytes:=900;
request.soups:=["Notes"];ready:=adapter:handle(request);ck(not ready.ok,"outside-scope soup refused");request.soups:=["To Do List"];
local original:={nested:{items:[{_alias:nil,title:"保留"}]}};local replacement:={id:10};local changed:=adapter:setPath(original,'[nested,items,0,_alias],0,replacement);
ck(original.nested.items[0]._alias=nil and changed.nested.items[0]._alias.id=10,"card-backed nested objects copied before alias assignment");
ck(StrEqual(changed.nested.items[0].title,"保留"),"unrelated nested fields retained");
savedEntries:=[{_uniqueID:10,class:'person,bdayEvent:nil},{_uniqueID:11,class:'meeting}];calls:=[];
local finish:={revision:1,command:'finish,storeSignature:202,refs:[{soup:"Names",id:10},{soup:"Repeat Notes",id:11}],links:[{origin:0,target:1,path:'[bdayEvent]}]};
local done:=adapter:handle(finish);ck(done.ok and done.count=2 and savedEntries[0].bdayEvent.id=11,"annual relationship resolves only confirmed IDs");
ck(savedEntries[0].bdayEvent.store=202,"annual alias binds actual card store");ck(Length(calls)=4,"application notifications and alarm refresh confirmed");
finish.refs[0].id:=999;calls:=[];done:=adapter:handle(finish);ck(not done.ok and Length(calls)=0,"missing receipt entry prevents finalize writes");finish.refs[0].id:=10;
finish.links[0].target:=2;done:=adapter:handle(finish);ck(not done.ok and Length(calls)=0,"dangling dependency rejected before writes");
local localTopic:={unique:9,text:"本地待办"};local imported:={unique:124,text:"中文长标题"};
savedEntries:=[{_uniqueID:7,class:'todo,topics:[localTopic,imported]}];calls:=[];
finish.refs:=[{soup:"To Do List",id:7,topic:124}];finish.links:=[];done:=adapter:handle(finish);
ck(done.ok and savedEntries[0].topics[1].viewBounds.bottom=16+StrLen(imported.text),"layout rendered from the confirmed task text");
ck(savedEntries[0].topics[0]=localTopic and Length(calls)=1 and calls[0].app='todo,"unrelated task retained and no global alarm refresh");
dayEntry:=nil;request.day:=0;ready:=adapter:handle(request);ck(ready.ok and ready.day=0 and ready.topic=124,"repeat template date zero reserves a native topic");
request.day:=-1440;ready:=adapter:handle(request);ck(not ready.ok and StrEqual(ready.writeOutcome,"notWritten"),"negative carrier day refused without a record write");
DefGlobalFn('GetFolderList,func(app,other) []);DefGlobalFn('GetFolderStr,func(tag) "unused");
DefGlobalFn('AddFolder,func(title,app) begin AddArraySlot(calls,{folder:title,app:app});return 'mappedFolder;end);
savedEntries:=[{_uniqueID:1,class:'person,labels:'localFolder}];calls:=[];
local folderReply:=adapter:handle({revision:1,command:'finish,storeSignature:202,refs:[{soup:"Names",id:1}],links:[],folders:{localFolder:"中文文件夹"}});
ck(folderReply.ok and savedEntries[0].labels='mappedFolder and StrEqual(calls[0].folder,"中文文件夹") and calls[0].app='cardfile,"local contact folder title maps to a target folder during application save");
savedEntries:=[{_uniqueID:1,class:'person,notes:[{viewStationery:'para,text:"中文富文本"}]}];
local restored:=adapter:handle({revision:1,command:'finish,storeSignature:202,refs:[{soup:"Names",id:1}],links:[],bytes:900});
ck(restored.ok and savedEntries[0].notes[0]._proto.nativeParagraph,"shared native restoration restores paragraph prototypes");
savedEntries:=[{_uniqueID:1,class:'worksite,cityAlias:{class:'|ubx.cityRef/1|,snapshot:{name:"Shanghai"}}}];
restored:=adapter:handle({revision:1,command:'finish,storeSignature:202,refs:[{soup:"Names",id:1}],links:[],bytes:900});
ck(restored.ok and IsArray(savedEntries[0].cityAlias) and StrEqual(savedEntries[0].cityAlias[0],"Shanghai"),"shared native restoration resolves city marker before app save");
Print("NATIVE_CONTROL_CHECKS="&checks&" PASS\n");
'''
def run():
    out=ROOT/'.build/checks/newton-controls';out.mkdir(parents=True,exist_ok=True)
    archive=(ROOT/'source/main/Encoding/Archive.newt').read_text()
    method=archive[archive.index(' resolve:func('):archive.index(' emptyDay:func(')].strip().rstrip(',')
    text="begin\nDefGlobalVar('resolveProto,{"+method+"});\n"+(ROOT/'source/main/Encoding/NativeImport.newt').read_text()+'\n'+BODY+'\nreturn {name:"Native controls",platform:"Newton 2.1",parts:[]};end\n'
    (out/'controls.nprj').write_text(text)
    r=subprocess.run([str(ROOT/'external/toolchain/bin/tntk'),'-P',str(ROOT/'external/toolchain/platform'),'-c','controls.nprj'],cwd=out,capture_output=True,text=True,timeout=30)
    (out/'checks.log').write_text(r.stdout+r.stderr)
    print(r.stdout+r.stderr)
    assert r.returncode==0 and 'NATIVE_CONTROL_CHECKS=24 PASS' in r.stdout
if __name__=='__main__':run()
