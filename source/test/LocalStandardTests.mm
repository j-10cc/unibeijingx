#import "RecordFiles.h"
#import "BackendTask.h"
#import "StandardImportFile.h"
#import "native/Support.h"
using namespace ubx;
static unsigned checks;
static void ck(BOOL ok,const char*s){if(!ok){fprintf(stderr,"FAIL %s\n",s);exit(1);}printf("PASS %s\n",s);checks++;}
static BOOL raises(void(^f)(void)){@try{f();}@catch(NSException*e){return YES;}return NO;}
static NSDictionary *part(NSDictionary*row){Obj b=slot(row[@"file"],@"bundle");auto ids=list();for(NSUInteger i=0;i<[slot(b,@"records")[@"v"]count];i++)[ids addObject:@{@"soup":slot(slot(b,@"records")[@"v"][i],@"soup")[@"v"],@"id":@(100+i),@"storeSignature":@202,@"modified":@55}];return @{@"data":encode(b),@"identities":ids};}
static NSDictionary *reference(NSDictionary*row,NSDictionary*reply){Obj b=slot(row[@"file"],@"bundle");NSUInteger i=[slot(b,@"roots")[@"v"][0][@"v"]unsignedIntegerValue];auto ref=[reply[@"identities"][i]mutableCopy];if(eq(row[@"kind"],@"todos"))ref[@"topic"]=slot(slot(slot(slot(b,@"records")[@"v"][i],@"entry"),@"topics")[@"v"][0],@"unique")[@"v"];return ref;}
int main(int argc,char**argv){@autoreleasepool{
 NSString*helper=@(argv[1]),*root=@(argv[2]),*fixture=@(argv[3]);
 NSData *(^encoder)(NSDictionary*)=^NSData*(NSDictionary*r){NSString*input=[root stringByAppendingPathComponent:@"request.json"],*output=[root stringByAppendingPathComponent:@"part"];
 [jsonData(r)writeToFile:input atomically:YES];NSTask*t=[NSTask new];UBXConfigureBackendTask(t,[NSURL fileURLWithPath:helper],@[@"nativeStandard",input,output]);NSPipe*err=[NSPipe pipe];t.standardError=err;t.standardOutput=[NSFileHandle fileHandleWithNullDevice];[t launchAndReturnError:NULL];NSData*errors=[err.fileHandleForReading readDataToEndOfFile];[t waitUntilExit];if(t.terminationStatus)@throw [NSException exceptionWithName:@"Encoding" reason:[[NSString alloc]initWithData:errors encoding:NSUTF8StringEncoding] userInfo:nil];return [NSData dataWithContentsOfFile:output];};
 for(NSString*kind in @[@"names",@"dates",@"todos"]){NSString*name=@{@"names":@"contacts.vcf",@"dates":@"calendar.ics",@"todos":@"tasks.ics"}[kind];
  UBXStandardImportFile*reader=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:[fixture stringByAppendingPathComponent:name]]];UBXRecordExport*writer=[[UBXRecordExport alloc]initWithKind:kind encoder:encoder];auto original=list();
  while(NSDictionary*row=[reader next]){ck(!row[@"error"],"existing standard fixture is valid");NSDictionary*reply=part(row);NSDictionary*ref=reference(row,reply);
   if(eq(kind,@"todos")){Obj b=slot(row[@"file"],@"bundle"),e=slot(slot(b,@"records")[@"v"][0],@"entry");setSlot(slot(e,@"topics")[@"v"][0],@"unique",I(-57954528-original.count));reply=part(row);ref=[ref mutableCopy];((NSMutableDictionary*)ref)[@"topic"]=@(-57954528-(long long)original.count);}
   @try{[writer appendReply:reply reference:ref];}@catch(NSException*e){fprintf(stderr,"%s\n",e.reason.UTF8String);return 1;}[original addObject:row];
  }
  NSString*out=[root stringByAppendingPathComponent:name];NSData*bytes=[writer finish];[bytes writeToFile:out atomically:YES];reader=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:out]];NSUInteger n=0;
  while(NSDictionary*row=[reader next]){ck(!row[@"error"],"local output passes same Import reader as online files");ck(eq(slot(row[@"file"],@"bundle"),slot(original[n++][@"file"],@"bundle")),"native fields and dependent records round-trip unchanged");}
  ck(n==original.count,"selected record count is unchanged");NSString*text=[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding];ck([text containsString:eq(kind,@"names")?@"BEGIN:VCARD":eq(kind,@"dates")?@"BEGIN:VEVENT":@"BEGIN:VTODO"],"public standard component matches application");
  BOOL folded=YES;for(NSString*line in [text componentsSeparatedByString:@"\r\n"])folded&=[line lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=75;ck(folded,"standard line folding stays within 75 octets");
 }
 UBXRecordExport*notes=[[UBXRecordExport alloc]initWithKind:@"notes" encoder:nil];NSData*text=gbEncode(@"中文笔记");[notes appendReply:@{@"data":text} reference:@{}];ck([[notes finish]isEqual:text],"Notes remains strict GB2312 TXT");
 UBXStandardImportFile*f=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:[fixture stringByAppendingPathComponent:@"tasks.ics"]]];NSDictionary*row=[f next];NSDictionary*good=part(row);auto ref=[reference(row,good)mutableCopy];ref[@"storeSignature"]=@203;UBXRecordExport*w=[[UBXRecordExport alloc]initWithKind:@"todos" encoder:encoder];ck(raises(^{[w appendReply:good reference:ref];}),"wrong target identity refuses standard export");
 Obj b=slot(row[@"file"],@"bundle"),e=slot(slot(b,@"records")[@"v"][0],@"entry");Obj topics=slot(e,@"topics");[topics[@"v"]addObject:copy(topics[@"v"][0])];w=[[UBXRecordExport alloc]initWithKind:@"todos" encoder:encoder];ck(raises(^{[w appendReply:part(row) reference:reference(row,good)];}),"unselected sibling task cannot leak into export");
 // A local recurring template remains one VTODO and retains its native checkpoint.
 [topics[@"v"]removeLastObject];setSlot(e,@"date",I(0));setSlot(e,@"lastRollover",I(63122400));
 setSlot(topics[@"v"][0],@"repeatInfo",F(@[@[@"repeatType",I(4)],@[@"mtgInfo",I(1)],@[@"mtgStartDate",I(63122400)],@[@"mtgStopDate",I(63136800)]]));setSlot(topics[@"v"][0],@"repeatDone",A(@[]));
 w=[[UBXRecordExport alloc]initWithKind:@"todos" encoder:encoder];NSDictionary*templatePart=part(row);[w appendReply:templatePart reference:reference(row,templatePart)];NSData*templateData=[w finish];NSString*path=[root stringByAppendingPathComponent:@"template.ics"];[templateData writeToFile:path atomically:YES];
 f=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:path]];NSDictionary*read=[f next];ck(read&&!read[@"error"]&&![f next],"repeating template is one valid shared Import group");ck(eq(slot(read[@"file"],@"bundle"),b),"template checkpoint recurrence and signed identity are retained");
 ck([[[NSString alloc]initWithData:templateData encoding:NSUTF8StringEncoding]containsString:@"RRULE:FREQ=DAILY"],"template exposes a public daily VTODO rule");
 // Newton monthly rules can select more than one week position.
 UBXStandardImportFile*calendarReader=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:[fixture stringByAppendingPathComponent:@"calendar.ics"]]];NSDictionary*monthly=[calendarReader next];Obj mb=slot(monthly[@"file"],@"bundle");NSUInteger mr=[slot(mb,@"roots")[@"v"][0][@"v"]unsignedIntegerValue];Obj me=slot(slot(mb,@"records")[@"v"][mr],@"entry");setSlot(me,@"repeatType",I(1));setSlot(me,@"mtgInfo",I(67));setSlot(me,@"exceptions",A(@[]));
 w=[[UBXRecordExport alloc]initWithKind:@"dates" encoder:encoder];NSDictionary*mp=part(monthly);[w appendReply:mp reference:reference(monthly,mp)];NSData*md=[w finish];ck([[[NSString alloc]initWithData:md encoding:NSUTF8StringEncoding]containsString:@"BYSETPOS=1,2"],"native multiple monthly positions become one accurate ICS rule");
 NSString*monthlyPath=[root stringByAppendingPathComponent:@"monthly.ics"];[md writeToFile:monthlyPath atomically:YES];calendarReader=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:monthlyPath]];NSDictionary*monthlyBack=[calendarReader next];ck(monthlyBack&&!monthlyBack[@"error"]&&eq(slot(monthlyBack[@"file"],@"bundle"),mb),"multiple-position recurrence round-trips unchanged");
 NSError*error=nil;ck(![UBXRecordFile prepare:@{@"action":@"import",@"kind":@"names",@"name":@"old.csv",@"data":gbEncode(@"old")} error:&error],"retired CSV cannot enter destructive Notes pipeline");
 printf("LOCAL_STANDARD_CHECKS=%u PASS\n",checks);
}}
