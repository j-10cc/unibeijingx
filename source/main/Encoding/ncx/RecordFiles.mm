// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "RecordFiles.h"
#import "native/Support.h"
using namespace ubx;
static Obj bytes(NSData*d){return @{@"t":@"binary",@"c":S(@"binary"),@"v":hex(d)};}
static NSString *symbol(Obj n){need(eq(n[@"t"],@"symbol"),@"symbol required");return [[NSString alloc]initWithData:unhex(n[@"v"]) encoding:NSASCIIStringEncoding];}
// Newton symbols are case-insensitive. Native To Do exports use Date, while
// generated snapshots use date. Preserve the original frame and spelling.
static Obj nativeSlot(Obj frame,NSString*key){
 for(NSArray*pair in array(frame[@"v"]))if([symbol(pair[0]) caseInsensitiveCompare:key]==NSOrderedSame)return pair[1];
 return nil;
}
static void raise(const Error&e){@throw [NSException exceptionWithName:@"UBXRecordFile" reason:[NSString stringWithUTF8String:e.what()] userInfo:nil];}
@interface UBXRecordFile ()
@property(nonatomic,readwrite) NSArray *records;
@property(nonatomic,readwrite) NSArray *kinds;
@property(nonatomic,readwrite) NSString *token;
@property(nonatomic,readwrite) BOOL online;
@property(nonatomic,readwrite) NSUInteger largestUnitBytes;
@property(nonatomic,readwrite) NSUInteger spoolBytes;
@property NSURL *directory;
@end
@implementation UBXRecordFile
+ (instancetype)prepare:(NSDictionary*)job error:(NSError**)error {
 @try {try {
  UBXRecordFile *p=[self new];p.token=NSUUID.UUID.UUIDString;
  need([job[@"data"]isKindOfClass:NSData.class]&&[job[@"data"]length]<=4194304,@"file input limit");
  NSData *input=job[@"data"];NSString *kind=job[@"kind"];need(contains(@[@"notes",@"names",@"dates",@"todos"],kind),@"file application");
  need(eq(job[@"action"],@"import")&&eq(kind,@"notes")&&input.length<=4096,@"Only Notes TXT is imported from this window; use Newton Dock Import for VCF/ICS");
  NSString *text=gbDecode(input);need([text rangeOfString:[NSString stringWithFormat:@"%C",(unichar)0]].location==NSNotFound,@"NUL in input");
  need(str(job[@"name"])&&[job[@"name"]length]<=255,@"filename required");
  p.online=NO;p.kinds=@[@"notes"];
  NSArray *files=@[F(@[@[@"action",S(@"import")],@[@"kind",S(@"notes")],@[@"name",T(job[@"name"])],@[@"bytes",bytes(input)]])];
  NSError *failure=nil;p.directory=[NSURL fileURLWithPath:[NSTemporaryDirectory()stringByAppendingPathComponent:[@"UBXRecords-" stringByAppendingString:p.token]] isDirectory:YES];
  need([NSFileManager.defaultManager createDirectoryAtURL:p.directory withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&failure],failure.localizedDescription?:@"cannot create record workspace");
  auto metadata=list();NSUInteger fileIndex=0;
  for(Obj file in files){@autoreleasepool{
   NSArray *units=streamRecords(file,p.online);need(units.count==1,@"one Notes text per file");
   for(Obj u in units){NSUInteger i=metadata.count;need(i<4096,@"record index limit");
    NSData *wire=nil;
    wire=encode(u[@"file"],2,ordinaryBytes,ordinaryNodes);
    p.largestUnitBytes=MAX(p.largestUnitBytes,wire.length);p.spoolBytes+=wire.length;
    need(p.spoolBytes<=4194304,@"record workspace exceeds 4 MiB");
    NSURL *url=[p.directory URLByAppendingPathComponent:format(@"%lu.nsof",(unsigned long)i)];
    need([wire writeToURL:url options:NSDataWritingAtomic error:&failure],failure.localizedDescription?:@"cannot write record workspace");
    need([NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:url.path error:&failure],failure.localizedDescription?:@"cannot protect record workspace");
    [metadata addObject:@{@"index":@(i),@"kind":symbol(slot(file,@"kind")),@"title":u[@"title"]?:@"",@"source":format(@"file:%lu/record:%@",(unsigned long)fileIndex,u[@"source"]),@"bytes":@(wire.length),@"sha256":sha256(wire)}];
   }fileIndex++;
  }}p.records=metadata;return p;
 }catch(const Error&e){raise(e);}}
 @catch(NSException*e){if(error)*error=[NSError errorWithDomain:@"org.unibeijingx.recordfile" code:1 userInfo:@{NSLocalizedDescriptionKey:e.reason?:e.name}];return nil;}
 return nil;
}
- (void)dealloc {if(_directory)[NSFileManager.defaultManager removeItemAtURL:_directory error:NULL];}
- (NSData*)bodyForCommand:(NSString*)command index:(NSUInteger)index {
 return [self bodyForCommand:command index:index target:nil];
}
- (NSData*)bodyForCommand:(NSString*)command index:(NSUInteger)index target:(NSNumber*)signature {
 try {
  need(contains(@[@"check",@"start",@"clear",@"apply",@"finish",@"abort",@"skip"],command),@"transfer command");
  if(eq(command,@"start"))for(NSDictionary *meta in self.records){if(meta[@"error"])continue;NSData*d=[NSData dataWithContentsOfURL:[self.directory URLByAppendingPathComponent:format(@"%@.nsof",meta[@"index"])]];need(d&&eq(sha256(d),meta[@"sha256"]),@"record workspace changed before clear");}
  auto kinds=list();for(NSString*k in self.kinds)[kinds addObject:S(k)];
  Obj r=F(@[@[@"protocol",I(1)],@[@"hostRevision",I(1)],@[@"action",S(@"transfer")],@[@"command",S(command)],@[@"token",T(self.token)],@[@"clearKinds",A(kinds)],@[@"replacementConfirmed",B(true)],@[@"index",I(index)]]);
  if(signature&&(eq(command,@"check")||eq(command,@"start")))setSlot(r,@"storeSignature",I(signature.longLongValue));
  if(signature&&eq(command,@"start"))setSlot(r,@"largestUnitBytes",I(self.largestUnitBytes+1024));
  if(eq(command,@"check")||eq(command,@"apply")){
   need(index<self.records.count,@"record index");NSData*d=[NSData dataWithContentsOfURL:[self.directory URLByAppendingPathComponent:format(@"%lu.nsof",(unsigned long)index)]];
   need(d&&d.length==[self.records[index][@"bytes"]unsignedIntegerValue]&&eq(sha256(d),self.records[index][@"sha256"]),@"record workspace changed; no request sent");setSlot(r,@"file",decode(d));
  }
  auto body=[encode(S(@"UBXFileExchange:UBX"))mutableCopy];[body appendData:encode(A(@[r]),2,ordinaryBytes+4096,ordinaryNodes+256)];return body;
 }catch(const Error&e){raise(e);}return nil;
}
@end
@interface UBXRecordExport ()
@property NSString *kind;
@property NSMutableData *output;
@property NSMutableDictionary *versions;
@property(copy) NSData *(^encoder)(NSDictionary *);
@property NSUInteger parts;
@end
@implementation UBXRecordExport
- (instancetype)initWithKind:(NSString*)kind encoder:(NSData *(^)(NSDictionary *))encoder {
 if((self=[super init])){_kind=kind;_encoder=[encoder copy];_output=[NSMutableData new];_versions=dict();
  if(!eq(kind,@"notes")&&!eq(kind,@"names"))[_output appendData:[@"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//UniBeijingX//GB2312 Encoding Standard Files//EN\r\nCALSCALE:GREGORIAN\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
 }return self;
}
- (void)appendReply:(NSDictionary*)reply reference:(NSDictionary*)reference {
 try {
  need(++self.parts<=100,@"export selection limit");NSData*d=reply[@"data"];need([d isKindOfClass:NSData.class],@"missing export data");
  NSData *piece=d;
  if(eq(self.kind,@"notes")){need(self.parts==1&&d.length<=4096,@"one Notes text per file");gbDecode(d);}
  else {
   Obj b=decode(d);NSArray *nodes=nativeSlot(b,@"records")[@"v"],*roots=nativeSlot(b,@"roots")[@"v"],*ids=reply[@"identities"];
   need(nodes.count&&nodes.count<=32&&roots.count==1&&arr(ids)&&ids.count==nodes.count,@"bounded standard export identity sidecar");
   NSUInteger root=[roots[0][@"v"]unsignedIntegerValue];need(root<ids.count,@"missing standard root");
   for(NSDictionary *ident in ids){need(integer(ident[@"storeSignature"])&&integer(ident[@"id"])&&integer(ident[@"modified"])&&str(ident[@"soup"]),@"invalid export identity");
    NSString *key=format(@"%@/%@/%@",ident[@"storeSignature"],ident[@"soup"],ident[@"id"]);need(!self.versions[key]||eq(self.versions[key],ident[@"modified"]),@"source changed while exporting; refresh and export again");self.versions[key]=ident[@"modified"];
   }
   NSDictionary *ident=ids[root];for(NSString*k in @[@"soup",@"id",@"storeSignature"])need(eq(ident[k],reference[k]),@"standard export source identity mismatch");
   if(eq(self.kind,@"todos")){NSArray *topics=nativeSlot(nativeSlot(nodes[root],@"entry"),@"topics")[@"v"];need(topics.count==1&&eq(nativeSlot(topics[0],@"unique")[@"v"],reference[@"topic"]),@"standard export must contain exactly the selected task");}
   NSString *uid=[@"urn:ubx:newton:" stringByAppendingString:sha256(jsonData(@[ident[@"storeSignature"],ident[@"soup"],ident[@"id"],reference[@"topic"]?:NSNull.null],true))];
   need(self.encoder!=nil,@"standard export encoder unavailable");piece=self.encoder(@{@"kind":self.kind,@"uid":uid,@"bundle":[d base64EncodedStringWithOptions:0]});need(piece.length&&piece.length<=196608,@"invalid standard export group");
  }
  need(self.output.length+piece.length<=64*1024*1024-16,@"standard file exceeds 64 MiB");[self.output appendData:piece];
 }catch(const Error&e){raise(e);}
}
- (NSData*)finish {
 try {need(self.parts>0,@"empty export");NSMutableData *result=[self.output mutableCopy];
  if(!eq(self.kind,@"notes")&&!eq(self.kind,@"names"))[result appendData:[@"END:VCALENDAR\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
  return result;
 }catch(const Error&e){raise(e);}return nil;
}
@end
