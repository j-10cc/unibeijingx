#import "StandardImportRun.h"
#import "native/Support.h"
using namespace ubx;
static NSString *sym(Obj n) {
  need(eq(n[@"t"], @"symbol"), @"symbol required");
  return [[NSString alloc] initWithData:unhex(n[@"v"]) encoding:NSASCIIStringEncoding];
}
static Obj field(Obj n, NSString *k) {
  for (NSArray *p in n[@"v"])
    if ([sym(p[0]) caseInsensitiveCompare:k] == NSOrderedSame)
      return p[1];
  return nil;
}
// Newton symbols compare without case. Keep the spelling already on disk.
static void updateField(Obj frame, NSString *name, Obj value) {
  NSMutableArray *pairs = frame[@"v"];
  for (NSUInteger i = 0; i < pairs.count; ++i) {
    NSArray *pair = pairs[i];
    if ([sym(pair[0]) caseInsensitiveCompare:name] == NSOrderedSame) {
      pairs[i] = @[ pair[0], value ];
      return;
    }
  }
  setSlot(frame, name, value);
}
static Obj seed(Obj n, NSUInteger origin, NSArray *path, NSMutableArray *links) {
  if (eq(n[@"t"], @"frame")) {
    if (eq(slot(n, @"class"), S(@"ubx.link"))) {
      need(path.count && path.count <= 16 && links.count < 128, @"native link bounds");
      auto l = [@{
        @"origin" : @(origin),
        @"target" : slot(n, @"target")[@"v"],
        @"path" : path
      } mutableCopy];
      if (slot(n, @"representation"))
        l[@"representation"] = sym(slot(n, @"representation"));
      [links addObject:l];
      return B(false);
    }
    auto p = list();
    for (NSArray *v in n[@"v"])
      [p addObject:@[ v[0], seed(v[1], origin, [path arrayByAddingObject:sym(v[0])], links) ]];
    return @{@"t" : @"frame", @"v" : p};
  }
  if (eq(n[@"t"], @"array")) {
    auto a = list();
    for (NSUInteger i = 0; i < [n[@"v"] count]; i++)
      [a addObject:seed(n[@"v"][i], origin, [path arrayByAddingObject:@(i)], links)];
    return @{@"t" : @"array", @"c" : n[@"c"], @"v" : a};
  }
  return n;
}
static void logControlReply(NSDictionary *status, NSDictionary *reply,
                            void (^receipt)(NSDictionary *)) {
  if (!receipt)
    return;
  NSMutableDictionary *event = [status mutableCopy];
  NSMutableDictionary *details = [NSMutableDictionary new];
  for (NSString *key in @[@"ok", @"revision", @"storeSignature", @"message", @"writeOutcome",
                          @"day", @"topic", @"existing", @"count", @"replyFields"])
    if (reply[key])
      details[key] = reply[key];
  event[@"status"] = @"reply";
  event[@"reply"] = details;
  receipt(event);
}
@implementation UBXStandardImportRun
+ (NSDictionary *)writeRow:(NSDictionary *)row
                 transport:(id<UBXStandardImportTransport>)transport
                     store:(NSNumber *)store
                   receipt:(void (^)(NSDictionary *))receipt
                willMutate:(void (^)(void))willMutate
                 cancelled:(BOOL (^)(void))cancelled {
  NSMutableDictionary *status =
      [@{@"index" : row[@"index"] ?: @0, @"uid" : row[@"uid"] ?: @"", @"storeSignature" : store}
          mutableCopy];
  BOOL pending = NO;
  NSMutableArray *refs = list();
  NSString *phase = @"prepare";
  @try {
    try {
      Obj file = row[@"file"], bundle = slot(file, @"bundle");
      NSArray *nodes = slot(bundle, @"records")[@"v"];
      NSMutableArray *links = list(), *entries = list();
      BOOL task = eq(row[@"kind"], @"todos");
      NSUInteger workingBytes = [row[@"bytes"] unsignedIntegerValue];
      NSMutableOrderedSet *soups = [NSMutableOrderedSet new];
      for (NSUInteger i = 0; i < nodes.count; i++) {
        NSString *soup = slot(nodes[i], @"soup")[@"v"];
        [soups addObject:soup];
        Obj entry = seed(slot(nodes[i], @"entry"), i, @[], links);
        need(!field(entry, @"_uniqueId"), @"import cannot carry a target ID");
        encode(entry, 2, 32768, ordinaryNodes);
        [entries addObject:entry];
      }
      need(workingBytes <= 32768, @"native record exceeds 32 KiB");
      NSMutableDictionary *control = [@{
        @"revision" : @1,
        @"command" : @"prepare",
        @"storeSignature" : store,
        @"bytes" : @(workingBytes),
        @"soups" : soups.array
      } mutableCopy];
      if (eq(row[@"kind"], @"todos")) {
        control[@"day"] = slot(entries[0], @"date")[@"v"];
        control[@"undated"] = row[@"undated"] ?: @NO;
      }
      status[@"phase"] = phase;
      status[@"status"] = @"preparing";
      if (receipt)
        receipt(status);
      NSDictionary *ready = [transport prepare:control];
      logControlReply(status, ready, receipt);
      need(eq(ready[@"ok"], @YES) && eq(ready[@"revision"], @1) &&
               eq(ready[@"storeSignature"], store),
           ready[@"message"] ?: @"native Import control not ready");
      for (NSUInteger i = 0; i < nodes.count; i++) {
        if (cancelled && cancelled())
          @throw [NSException exceptionWithName:@"UBXImportCancelled"
                                         reason:@"已取消；已确认的记录保留。"
                                       userInfo:nil];
        NSString *soup = slot(nodes[i], @"soup")[@"v"];
        phase = @"selectSoup";
        [transport selectSoup:soup];
        Obj entry = entries[i];
        NSNumber *existing = nil;
        if (eq(row[@"kind"], @"todos")) {
          Obj topic = slot(entry, @"topics")[@"v"][0];
          // ROM StringToTopic returns a signed Newton integer, unlike the
          // nonnegative soup entry ID returned by Dock adid.
          need(integer(ready[@"topic"]) && iv(ready[@"topic"]) >= -536870912LL &&
                   iv(ready[@"topic"]) < 536870912LL,
               @"invalid native task identity");
          setSlot(topic, @"unique", I(iv(ready[@"topic"])));
          need(integer(ready[@"day"]) && iv(ready[@"day"]) >= 0, @"missing native task day");
          setSlot(entry, @"date", I(iv(ready[@"day"])));
          existing = ready[@"existing"];
          if (existing) {
            NSData *old = [transport readEntry:existing];
            need(old.length <= 32768, @"existing task day exceeds 32 KiB; not modified");
            Obj day = decode(old);
            Obj oldTopics = field(day, @"topics");
            need(eq(field(day, @"class"), S(@"todo")) &&
                     eq(field(day, @"date"), slot(entry, @"date")) &&
                     eq(field(day, @"_uniqueID"), I(iv(existing))) && eq(oldTopics[@"t"], @"array"),
                 @"native task day changed");
            need([oldTopics[@"v"] count] < 1024, @"native task day full");
            for (Obj t in oldTopics[@"v"])
              need(!eq(field(t, @"unique"), slot(topic, @"unique")), @"task identity collision");
            NSMutableArray *topics = [oldTopics[@"v"] mutableCopy];
            [topics addObject:topic];
            updateField(day, @"topics", A(topics));
            updateField(day, @"needsSort", B(true));
            entry = day;
          }
        }
        NSData *wire = encode(entry, 2, 32768, ordinaryNodes);
        phase = existing ? @"cent" : @"adde";
        status[@"phase"] = phase;
        status[@"part"] = @(i);
        status[@"bytes"] = @(wire.length);
        status[@"status"] = @"unknown";
        status[@"refs"] = [refs copy];
        if (receipt)
          receipt(status);
        if (willMutate)
          willMutate();
        pending = YES;
        NSNumber *uid = existing;
        if (existing)
          [transport change:wire];
        else
          uid = [transport add:wire];
        need(integer(uid) && iv(uid) >= 0 && iv(uid) < 536870912, @"invalid Dock record ID");
        NSMutableDictionary *ref =
            [@{@"soup" : soup, @"id" : uid, @"storeSignature" : store} mutableCopy];
        if (eq(row[@"kind"], @"todos"))
          ref[@"topic"] = ready[@"topic"];
        [refs addObject:ref];
        status[@"refs"] = [refs copy];
        status[@"status"] = @"acknowledged";
        if (receipt)
          receipt(status);
        pending = NO;
      }
      phase = @"finish";
      status[@"phase"] = phase;
      status[@"status"] = @"unknown";
      if (receipt)
        receipt(status);
      pending = YES;
      NSMutableDictionary *finish = [@{
        @"revision" : @1,
        @"command" : @"finish",
        @"bytes" : @(workingBytes),
        @"storeSignature" : store,
        @"refs" : refs,
        @"links" : links
      } mutableCopy];
      Obj folders=slot(bundle,@"folders");
      if(folders && [folders[@"v"] count]) {
        NSMutableDictionary *titles=[NSMutableDictionary new];
        for(NSArray *pair in folders[@"v"])titles[sym(pair[0])]=pair[1][@"v"];
        finish[@"folders"]=titles;
      }
      NSDictionary *done = [transport finish:finish];
      logControlReply(status, done, receipt);
      need(eq(done[@"ok"], @YES) && eq(done[@"revision"], @1) &&
               eq(done[@"storeSignature"], store) &&
               [done[@"count"] unsignedIntegerValue] == refs.count,
           done[@"message"] ?: @"application finish not confirmed");
      status[@"status"] = @"succeeded";
      if (receipt)
        receipt(status);
      pending = NO;

    } catch (const Error &e) {
      @throw [NSException exceptionWithName:@"UBXStandardImport"
                                     reason:[NSString stringWithUTF8String:e.what()]
                                   userInfo:nil];
    }
  } @catch (NSException *e) {
    BOOL rejected = [e.name isEqual:@"UBXDockRejected"];
    status[@"status"] = pending && !rejected ? @"unknown" : refs.count ? @"partial" : @"failed";
    status[@"phase"] = phase;
    status[@"refs"] = [refs copy];
    status[@"error"] = e.reason ?: e.name;
    if (e.userInfo[@"dockError"])
      status[@"dockError"] = e.userInfo[@"dockError"];
    status[@"sessionDisabled"] = @(![transport usable]);
    status[@"stopped"] = @(refs.count || (pending && !rejected) || ![transport usable] ||
                           [e.name isEqual:@"UBXImportCancelled"]);
    if (receipt)
      receipt(status);
  }
  return status;
}

+ (NSDictionary *)run:(UBXStandardImportFile *)input
            transport:(id<UBXStandardImportTransport>)transport
                store:(NSNumber *)store
              journal:(UBXImportJournal *)journal
            cancelled:(BOOL (^)(void))cancelled {
  NSUInteger succeeded = 0, failed = 0, unknown = 0;
  BOOL stopped = NO;
  NSString *fatal = nil;
  @try {
    for (;;) {
      @autoreleasepool {
        if (cancelled && cancelled()) {
          stopped = YES;
          break;
        }
        NSDictionary *row = [input next];
        if (!row)
          break;
        NSMutableDictionary *status =
            [@{@"index" : row[@"index"], @"uid" : row[@"uid"] ?: @"", @"storeSignature" : store}
                mutableCopy];
        if (row[@"error"]) {
          status[@"status"] = @"failed";
          status[@"error"] = row[@"error"];
          [journal append:status];
          failed++;
          continue;
        }
        NSDictionary *written = [self writeRow:row
                                     transport:transport
                                         store:store
                                       receipt:^(NSDictionary *event) {
                                         [journal append:event];
                                       }
                                    willMutate:nil
                                     cancelled:cancelled];
        if (eq(written[@"status"], @"succeeded"))
          succeeded++;
        else if (eq(written[@"status"], @"unknown"))
          unknown++;
        else
          failed++;
        if ([written[@"stopped"] boolValue]) {
          stopped = YES;
          break;
        }
      }
    }
  } @catch (NSException *e) {
    fatal = e.reason ?: e.name;
    stopped = YES;
  }
  NSMutableDictionary *summary = [@{
    @"schema" : @"ubx.native-import-result/1",
    @"succeeded" : @(succeeded),
    @"failed" : @(failed),
    @"unknown" : @(unknown),
    @"stopped" : @(stopped),
    @"peakGroupBytes" : @(input.peakGroupBytes),
    @"bytesRead" : @(input.bytesRead),
    @"journal" : journal.url.path
  } mutableCopy];
  if (fatal)
    summary[@"error"] = fatal;
  @try {
    [journal append:@{@"summary" : summary}];
  } @catch (NSException *e) {
    summary[@"journalError"] = e.reason ?: e.name;
    summary[@"stopped"] = @YES;
  }
  return summary;
}
@end
