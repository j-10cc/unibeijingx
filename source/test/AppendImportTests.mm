// Re-importing a standard file appends; its UID is never a device update key.
#import "StandardImportRun.h"
#import "native/Support.h"
using namespace ubx;
static unsigned checks;
static void ck(BOOL ok,const char *label){if(!ok){fprintf(stderr,"FAIL %s\n",label);exit(1);}checks++;printf("PASS %s\n",label);}
@interface AppendTransport:NSObject<UBXStandardImportTransport>
@property NSInteger nextID,nextTopic;
@property NSUInteger adds,changes;
@property NSData *day;
@property NSNumber *dayID;
@end
@implementation AppendTransport
- (instancetype)init{if((self=[super init])){_nextID=100;_nextTopic=-42;}return self;}
- (BOOL)usable{return YES;}
- (void)selectSoup:(NSString *)soup{}
- (NSDictionary *)prepare:(NSDictionary *)r{
 auto d=[@{@"ok":@YES,@"revision":@1,@"storeSignature":@202}mutableCopy];
 if(r[@"day"]){d[@"day"]=r[@"day"];d[@"topic"]=@(self.nextTopic++);if(self.dayID)d[@"existing"]=self.dayID;}
 return d;
}
- (NSNumber *)add:(NSData *)wire{
 self.adds++;NSNumber *uid=@(++self.nextID);Obj e=decode(wire);
 if(eq(slot(e,@"class"),S(@"todo"))){setSlot(e,@"_uniqueID",I(uid.longLongValue));self.day=encode(e);self.dayID=uid;}
 return uid;
}
- (NSData *)readEntry:(NSNumber *)uid{return self.day;}
- (void)change:(NSData *)wire{self.changes++;self.day=wire;}
- (NSDictionary *)finish:(NSDictionary *)r{return @{@"ok":@YES,@"revision":@1,@"storeSignature":@202,@"count":@([r[@"refs"]count])};}
@end
int main(int argc,char **argv){@autoreleasepool{
 ck(argc==2,"synthetic fixtures supplied");
 for(NSString *kind in @[@"names",@"dates",@"todos"]){
  NSString *name=@{@"names":@"contacts.vcf",@"dates":@"calendar.ics",@"todos":@"tasks.ics"}[kind];
  UBXStandardImportFile *file=[[UBXStandardImportFile alloc]initWithURL:[NSURL fileURLWithPath:[@(argv[1])stringByAppendingPathComponent:name]]];
  NSDictionary *row=[file next];ck(row&&!row[@"error"]&&[row[@"uid"]length],"valid standard row contains a source UID");
  AppendTransport *transport=[AppendTransport new];
  NSDictionary *(^write)(void)=^NSDictionary *{return [UBXStandardImportRun writeRow:row transport:transport store:@202 receipt:nil willMutate:nil cancelled:^{return NO;}];};
  NSDictionary *first=write(),*second=write();
  ck([first[@"status"]isEqual:@"succeeded"]&&[second[@"status"]isEqual:@"succeeded"],"same UID can be imported twice successfully");
  if([kind isEqual:@"todos"]){
   NSArray *topics=slot(decode(transport.day),@"topics")[@"v"];
   ck(transport.adds==1&&transport.changes==1&&topics.count==2,"second task appends to the existing date container");
   ck(!eq(slot(topics[0],@"unique"),slot(topics[1],@"unique")),"repeated source UID receives a distinct task identity");
   ck(eq(first[@"refs"][0][@"id"],second[@"refs"][0][@"id"])&&!eq(first[@"refs"][0][@"topic"],second[@"refs"][0][@"topic"]),"task receipts distinguish two appended tasks in one container");
  }else{
   ck(transport.changes==0&&transport.adds==2*[first[@"refs"]count],"re-import adds records and never updates the previous source record");
   ck(!eq(first[@"refs"][0][@"id"],second[@"refs"][0][@"id"]),"re-import returns new device record IDs");
  }
 }
 printf("%u append-only Import checks passed\n",checks);
}}
