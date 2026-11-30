#import "StandardImportDock.h"
#import "DockExecutor.h"
#import "StandardImportRun.h"
#import "native/Support.h"
using namespace ubx;
static Ref unflatten(NSData *d) {
  CPtrPipe p;
  p.init((void *)d.bytes, d.length, false, NULL);
  RefVar value(UnflattenRef(p));
  if (p.readPosition() != (long)d.length)
    @throw [NSException exceptionWithName:@"UBXImport"
                                   reason:@"Incomplete native object"
                                 userInfo:nil];
  return value;
}
static NSData *flat(RefArg r) {
  long n = FlattenRefSize(r);
  if (n < 2 || n > 32768)
    @throw [NSException exceptionWithName:@"UBXImport"
                                   reason:@"单条设备记录超过 32 KiB；未写入。"
                                 userInfo:nil];
  NSMutableData *d = [NSMutableData dataWithLength:n];
  CPtrPipe p;
  p.init(d.mutableBytes, n, false, NULL);
  FlattenRef(r, p);
  return d;
}
static Obj passive(id v, NSString *key = @"") {
  if (!v || v == NSNull.null)
    return B(false);
  if ([v isKindOfClass:NSNumber.class])
    return boolean(v) ? B([v boolValue]) : I([v longLongValue]);
  if (str(v))
    return [@[ @"command", @"representation", @"pathItem" ] containsObject:key] ? S(v) : T(v);
  if (arr(v)) {
    auto a = list();
    for (id x in v)
      [a addObject:passive(x, [key isEqual:@"path"] ? @"pathItem" : @"")];
    return A(a);
  }
  auto p = list();
  for (NSString *k in v)
    [p addObject:@[ k, passive(v[k], k) ]];
  return F(p);
}
NSDictionary *UBXStandardImportControlReply(RefArg r) {
  Obj n = decode(flat(r));
  need(eq(n[@"t"], @"frame"), @"native Import control reply must be a frame");
  auto d = dict();
  auto fields = list();
  NSDictionary *keys = @{
    @"ok" : @"ok", @"revision" : @"revision", @"storesignature" : @"storeSignature",
    @"message" : @"message", @"writeoutcome" : @"writeOutcome", @"day" : @"day",
    @"topic" : @"topic", @"existing" : @"existing", @"count" : @"count"
  };
  for (NSArray *p in n[@"v"]) {
    NSString *name = [[NSString alloc] initWithData:unhex(p[0][@"v"]) encoding:NSASCIIStringEncoding];
    NSString *k = keys[name.lowercaseString];
    Obj v = p[1];
    // Keep actual spelling and type for diagnostics, but never log record
    // bodies or an unexpected nested bundle. Normalize protocol keys only.
    [fields addObject:@{@"name" : name, @"type" : v[@"t"]}];
    if (!k)
      continue;
    if (eq(v[@"t"], @"nil"))
      d[k] = @NO;
    else if (eq(v[@"t"], @"true"))
      d[k] = @YES;
    else if (eq(v[@"t"], @"int") || eq(v[@"t"], @"string"))
      d[k] = v[@"v"];
  }
  d[@"replyFields"] = fields;
  return d;
}
@interface UBXStandardDockTransport : NSObject <UBXStandardImportTransport>
@property UBXDockExecutor *executor;
@property NSNumber *store;
@end
@implementation UBXStandardDockTransport
- (BOOL)usable {
  return self.executor.usable;
}
- (NSDictionary *)control:(NSDictionary *)r {
  NSData *d = encode(passive(r), 2, 8192, 4000);
  RefVar request(unflatten(d)), args(MakeArray(1));
  SetArraySlot(args, 0, request);
  RefVar answer([self.executor callFunction:"UBXNativeImport:UBX" arguments:args]);
  return UBXStandardImportControlReply(answer);
}
- (NSDictionary *)prepare:(NSDictionary *)r {
  return [self control:r];
}
- (NSDictionary *)finish:(NSDictionary *)r {
  return [self control:r];
}
- (void)selectSoup:(NSString *)soup {
  [self.executor selectStoreSignature:self.store.intValue soup:soup];
}
- (NSData *)readEntry:(NSNumber *)uid {
  RefVar r([self.executor readEntryID:uid.intValue]);
  return flat(r);
}
- (NSNumber *)add:(NSData *)d {
  RefVar r(unflatten(d));
  return @([self.executor addEntry:r]);
}
- (void)change:(NSData *)d {
  RefVar r(unflatten(d));
  [self.executor changeEntry:r];
}
@end
@interface NSObject (UBXStandardImportRuntime)
- (void)importDone:(int)error;
@end
void UBXRunStandardImport(NCDockProtocolController *dock, NSURL *url) {
  UBXDockExecutor *executor = [[UBXDockExecutor alloc] initWithSession:dock.session];
  executor.maxCallReplyBytes = 8192;
  executor.maxEntryReplyBytes = 32768;
  NSDictionary *result = nil;
  NSString *fatal = nil;
  BOOL started = NO, finishing = NO;
  UBXImportJournal *journal = nil;
  newton_try {
    @try {
      try {
        UBXStandardImportFile *reader = [[UBXStandardImportFile alloc] initWithURL:url];
        NSString *dir =
            [NSHomeDirectory() stringByAppendingPathComponent:
                                   @"Library/Application Support/UniBeijingX/Import Receipts"];
        NSError *error = nil;
        need([NSFileManager.defaultManager createDirectoryAtPath:dir
                                     withIntermediateDirectories:YES
                                                      attributes:@{
                                                        NSFilePosixPermissions : @0700
                                                      }
                                                           error:&error],
             error.localizedDescription ?: @"Cannot create receipt directory");
        journal = [[UBXImportJournal alloc]
            initWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:
                                                        [NSUUID.UUID.UUIDString
                                                            stringByAppendingString:@".jsonl"]]]];
        [journal append:@{
          @"schema" : @"ubx.native-import/1",
          @"file" : url.lastPathComponent,
          @"status" : @"starting"
        }];
        [executor beginImport];
        started = YES;
        NSNumber *signature = @([executor defaultStoreSignature]);
        UBXStandardDockTransport *transport = [UBXStandardDockTransport new];
        transport.executor = executor;
        transport.store = signature;
        result = [UBXStandardImportRun run:reader
                                 transport:transport
                                     store:signature
                                   journal:journal
                                 cancelled:^BOOL {
                                   return !dock.isTethered;
                                 }];
        if (executor.usable) {
          finishing = YES;
          [executor endImport];
        }
      } catch (const Error &e) {
        fatal = [NSString stringWithUTF8String:e.what()];
      }
    } @catch (NSException *e) {
      fatal = e.reason ?: e.name;
    }
  }
  newton_catch_all {
    fatal = [NSString stringWithFormat:@"Newton SDK exception %s (%ld)", CurrentException()->name,
                                       (long)CurrentException()->data];
    [executor invalidate];
  }
  end_try;
  if (fatal && started && !finishing && executor.usable) {
    @try {
      [executor endImport];
    } @catch (NSException *e) {
      [executor invalidate];
    }
  }
  if (fatal) {
    NSMutableDictionary *stopped = [result mutableCopy] ?: [NSMutableDictionary new];
    stopped[@"error"] = fatal;
    stopped[@"stopped"] = @YES;
    stopped[@"journal"] = journal.url.path ?: @"";
    result = stopped;
    @try {
      [journal append:@{@"summary" : result}];
    } @catch (NSException *e) {
    }
  }
  if (!executor.usable || (fatal && !started))
    @try {
      [dock.session close];
    } @catch (NSException *e) {
    }
  [(id)dock importDone:(fatal || [result[@"stopped"] boolValue] ||
                        [result[@"failed"] unsignedIntegerValue] ||
                        [result[@"unknown"] unsignedIntegerValue])
                           ? -28005
                           : 0];
  NSDictionary *saved = result;
  dispatch_async(dispatch_get_main_queue(), ^{
    NSAlert *a = [NSAlert new];
    a.messageText = @"标准文件 Import 结果";
    a.informativeText = [NSString
        stringWithFormat:@"成功：%@；失败：%@；未知：%@。%@\n回执：%@", saved[@"succeeded"] ?: @0,
                         saved[@"failed"] ?: @0, saved[@"unknown"] ?: @0,
                         saved[@"error"]
                             ?: ([saved[@"stopped"] boolValue] ? @"已停止，未自动重发。" : @""),
                         saved[@"journal"] ?: @""];
    [a runModal];
  });
}
