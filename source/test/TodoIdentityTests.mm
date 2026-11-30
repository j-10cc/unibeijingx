// Affected task identity paths only. Actual SDK codec; isolated transport.
#import "StandardImportDock.h"
#import "StandardImportRun.h"
#import "native/Support.h"
using namespace ubx;
static unsigned checks;
static BOOL templateTask;
static void ck(BOOL ok, const char *label) {
  if (!ok) { fprintf(stderr, "FAIL %s\n", label); exit(1); }
  printf("PASS %s\n", label); checks++;
}
static NSDictionary *sdkReply(Obj n) {
  NSData *d = encode(n); CPtrPipe p; p.init((void *)d.bytes, d.length, false, NULL);
  RefVar value(UnflattenRef(p)); return UBXStandardImportControlReply(value);
}
@interface TaskTransport : NSObject <UBXStandardImportTransport>
@property id identity;
@property BOOL directReply, failFinish, disconnect;
@property NSData *day, *written;
@property NSDictionary *finishRequest;
@property NSUInteger adds, changes;
@end
@implementation TaskTransport
- (BOOL)usable { return !self.disconnect || !self.adds; }
- (NSDictionary *)prepare:(NSDictionary *)r {
  NSMutableDictionary *result;
  if (self.directReply) {
    result = [@{@"ok": @YES, @"revision": @1, @"storeSignature": @202,
                @"day": r[@"day"]} mutableCopy];
    if (self.identity) result[@"topic"] = self.identity;
  } else {
    Obj topic = boolean(self.identity) ? B([self.identity boolValue]) :
      str(self.identity) ? T(self.identity) : self.identity ? I(iv(self.identity)) : B(false);
    result = [sdkReply(F(@[@[@"OK", B(true)], @[@"REVISION", I(1)],
      @[@"STORESIGNATURE", I(202)], @[@"DAY", I(iv(r[@"day"]))], @[@"TOPIC", topic]])) mutableCopy];
  }
  if (self.day) result[@"existing"] = @7;
  return result;
}
- (void)selectSoup:(NSString *)s { ck([s isEqual:@"To Do List"], "task selects only To Do List"); }
- (NSData *)readEntry:(NSNumber *)uid { return self.day; }
- (NSNumber *)add:(NSData *)entry {
  self.adds++;
  if (self.disconnect) @throw [NSException exceptionWithName:@"UBXDockProtocol" reason:@"reply missing" userInfo:nil];
  self.written = entry; return @101;
}
- (void)change:(NSData *)entry { self.changes++; self.written = entry; }
- (NSDictionary *)finish:(NSDictionary *)r {
  self.finishRequest = r;
  return self.failFinish
    ? sdkReply(F(@[@[@"OK", B(false)], @[@"MESSAGE", T(@"application save failed")],
                   @[@"WRITEOUTCOME", T(@"unknown")]]))
    : sdkReply(F(@[@[@"OK", B(true)], @[@"REVISION", I(1)],
                   @[@"STORESIGNATURE", I(202)], @[@"COUNT", I(1)]]));
}
@end
static NSDictionary *taskRow(void) {
  Obj topic = F(@[@[@"unique", I(1)], @[@"text", T(@"中文待办")],
                  @[@"mtgDone", B(true)], @[@"mtgPriority", I(0)]]);
  Obj entry = F(@[@[@"class", S(@"todo")], @[@"date", I(templateTask?0:63122400)], @[@"topics", A(@[topic])]]);
  if(templateTask){setSlot(entry,@"lastRollover",I(63122400));setSlot(topic,@"repeatInfo",F(@[@[@"repeatType",I(4)],@[@"mtgInfo",I(1)],@[@"mtgStartDate",I(63122400)],@[@"mtgStopDate",I(63136800)]]));setSlot(topic,@"repeatDone",A(@[]));}
  Obj node = F(@[@[@"soup", T(@"To Do List")], @[@"entry", entry]]);
  return @{@"index": @0, @"uid": @"synthetic-task", @"kind": @"todos", @"bytes": @256,
    @"file": F(@[@[@"bundle", F(@[@[@"records", A(@[node])]])]])};
}
static NSDictionary *write(TaskTransport *t, NSString *root, NSString *name) {
  UBXImportJournal *j = [[UBXImportJournal alloc] initWithURL:[NSURL fileURLWithPath:
    [root stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"jsonl"]]]];
  return [UBXStandardImportRun writeRow:taskRow() transport:t store:@202
    receipt:^(NSDictionary *event) { [j append:event]; } willMutate:nil cancelled:^BOOL { return NO; }];
}
static NSData *existing(NSNumber *identity) {
  return encode(F(@[@[@"class", S(@"todo")], @[@"date", I(63122400)], @[@"_uniqueID", I(7)],
    @[@"Topics", A(@[F(@[@[@"unique", I(iv(identity))], @[@"text", T(@"本地待办")]])])]]));
}
int main(int argc, char **argv) { @autoreleasepool {
  if (argc != 2) { fprintf(stderr, "Usage: TodoIdentityTests output-directory\n"); return 2; }
  NSString *root = @(argv[1]);
  for (NSNumber *identity in @[@(-57954528), @(-1), @(-536870912), @0, @536870911]) {
    TaskTransport *t = [TaskTransport new]; t.identity = identity;
    NSDictionary *r = write(t, root, [NSString stringWithFormat:@"add-%@", identity]);
    ck(eq(r[@"status"], @"succeeded") && t.adds == 1, "signed topic ID imports once");
    Obj topic = slot(decode(t.written), @"topics")[@"v"][0];
    ck(eq(slot(topic, @"unique"), I(iv(identity))) && eq(slot(topic, @"mtgDone"), B(true)) &&
       eq(slot(topic, @"mtgPriority"), I(0)), "signed identity completion and priority survive NSOF write");
    ck(eq(t.finishRequest[@"refs"][0][@"topic"], identity) && eq(r[@"refs"][0][@"topic"], identity),
       "finish request and durable result preserve signed topic ID");
  }
  TaskTransport *t = [TaskTransport new]; t.identity = @(-57954528); t.day = existing(@(-42));
  NSDictionary *r = write(t, root, @"merge-negative");
  ck(eq(r[@"status"], @"succeeded") && !t.adds && t.changes == 1, "negative topic appends with cent to existing day");
  Obj topics = slot(decode(t.written), @"Topics");
  ck([topics[@"v"] count] == 2 && eq(slot(topics[@"v"][0], @"unique"), I(-42)) &&
     eq(slot(topics[@"v"][1], @"unique"), I(-57954528)), "existing local task and new negative identity retained");
  t = [TaskTransport new]; t.identity = @(-42); t.day = existing(@(-42)); r = write(t, root, @"collision");
  ck(eq(r[@"status"], @"failed") && !t.adds && !t.changes && !t.finishRequest,
     "negative identity collision refuses mutation");
  NSUInteger index = 0;
  for (id invalid in @[@YES, @NO, @"-57954528", @1.5, @536870912LL, @(-536870913LL), NSNull.null]) {
    t = [TaskTransport new]; t.directReply = YES; t.identity = invalid == NSNull.null ? nil : invalid;
    r = write(t, root, [NSString stringWithFormat:@"invalid-%lu", (unsigned long)index++]);
    ck(eq(r[@"status"], @"failed") && !t.adds && !t.changes && !t.finishRequest,
       "noninteger missing or out-of-range identity cannot write");
  }
  t = [TaskTransport new]; t.identity = @(-57954528); t.failFinish = YES;
  r = write(t, root, @"finish-failure");
  ck(eq(r[@"status"], @"unknown") && [r[@"stopped"] boolValue] && t.adds == 1 &&
     eq(r[@"refs"][0][@"topic"], @(-57954528)), "negative ID survives failed application confirmation without replay");
  t = [TaskTransport new]; t.identity = @(-57954528); t.disconnect = YES;
  r = write(t, root, @"disconnect");
  ck(eq(r[@"status"], @"unknown") && [r[@"stopped"] boolValue] && t.adds == 1 && !t.finishRequest,
     "missing add receipt stops negative-ID task without replay");
  templateTask=YES;t=[TaskTransport new];t.identity=@(-57954528);r=write(t,root,@"repeat-template");
  ck(eq(r[@"status"],@"succeeded")&&t.adds==1,"date-zero repeat template uses the shared task writer");
  Obj repeatEntry=decode(t.written);ck(eq(slot(repeatEntry,@"date"),I(0))&&eq(slot(repeatEntry,@"lastRollover"),I(63122400))&&slot(slot(repeatEntry,@"topics")[@"v"][0],@"repeatInfo"),"repeat template checkpoint and rule survive native add");
  templateTask=NO;
  printf("%u task identity checks passed\n", checks);
} }
