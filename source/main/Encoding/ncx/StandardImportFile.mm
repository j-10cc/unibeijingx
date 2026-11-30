#import "StandardImportFile.h"
#import "native/Support.h"
#include <cstdio>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
using namespace ubx;
static void fail(NSString *s) {
  @throw [NSException exceptionWithName:@"UBXStandardImport" reason:s userInfo:nil];
}
static void check(BOOL ok, NSString *s) {
  if (!ok)
    fail(s);
}
@implementation UBXStandardImportFile {
  FILE *_file;
  NSUInteger _bytesRead, _peakGroupBytes, _index;
  NSString *_pending;
  BOOL _calendar, _ended;
}
- (NSUInteger)bytesRead {
  return _bytesRead;
}
- (NSUInteger)peakGroupBytes {
  return _peakGroupBytes;
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) {
    check(url.fileURL, @"仅支持本地标准文件。");
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
    check(fd >= 0, @"无法打开标准文件。");
    struct stat st;
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size > 64 * 1024 * 1024) {
      close(fd);
      fail(@"标准文件必须是最多 64 MiB 的普通文件。");
    }
    _file = fdopen(fd, "rb");
    if (!_file) {
      close(fd);
      fail(@"无法建立文件读取器。");
    }
    setvbuf(_file, NULL, _IOFBF, 4096);
  }
  return self;
}
- (void)dealloc {
  if (_file)
    fclose(_file);
}
- (NSString *)physical {
  NSMutableData *data = [NSMutableData new];
  int c;
  BOOL over = NO;
  while ((c = fgetc(_file)) != EOF) {
    if (++_bytesRead > 64 * 1024 * 1024)
      fail(@"标准文件在读取时超过 64 MiB。");
    if (c == '\n')
      break;
    if (data.length < 65536) {
      unsigned char b = c;
      [data appendBytes:&b length:1];
    } else
      over = YES;
  }
  check(!ferror(_file), @"标准文件读取失败。");
  if (c == EOF && !data.length && !over)
    return nil;
  check(!over, @"标准文件单行超过 64 KiB。");
  if (data.length && ((const char *)data.bytes)[data.length - 1] == '\r')
    [data setLength:data.length - 1];
  NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  check(s && [s rangeOfString:[NSString stringWithFormat:@"%C", (unichar)0]].location == NSNotFound,
        @"无效 UTF-8 或 NUL。");
  return s;
}
- (NSString *)line {
  NSString *first = _pending ?: [self physical];
  _pending = nil;
  if (!first)
    return nil;
  NSMutableString *line = nil;
  NSUInteger bytes = [first lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
  for (;;) {
    NSString *next = [self physical];
    if (!next)
      break;
    if (![next hasPrefix:@" "] && ![next hasPrefix:@"\t"]) {
      _pending = next;
      break;
    }
    bytes += [next lengthOfBytesUsingEncoding:NSUTF8StringEncoding] - 1;
    check(bytes <= 65536, @"折叠属性超过 64 KiB。");
    if (!line)
      line = [first mutableCopy];
    [line appendString:[next substringFromIndex:1]];
  }
  return line ?: first;
}
- (NSDictionary *)next {
  if (_ended)
    return nil;
  NSString *start = nil;
  while ((start = [self line])) {
    if ([start isEqual:@"BEGIN:VCALENDAR"]) {
      check(!_calendar, @"嵌套日历无效。");
      _calendar = YES;
      continue;
    }
    if ([start isEqual:@"END:VCALENDAR"]) {
      check(_calendar, @"日历结束标记无效。");
      _calendar = NO;
      continue;
    }
    if ([@[ @"BEGIN:VCARD", @"BEGIN:VEVENT", @"BEGIN:VTODO" ] containsObject:start])
      break;
    check(![start hasPrefix:@"BEGIN:"] && ![start hasPrefix:@"END:"], @"不支持的顶层组件。");
  }
  if (!start) {
    check(!_calendar, @"日历未正常结束。");
    _ended = YES;
    return nil;
  }
  check(_index < 10000, @"标准文件条目上限为 10000。");
  NSUInteger index = _index++;
  NSMutableData *standard = [NSMutableData new];
  NSMutableDictionary *hints = [NSMutableDictionary new];
  NSString *uid = nil, *first = start;
  NSUInteger wanted = 1, completed = 0, groupBytes = 0;
  BOOL unsupported = NO;
  do {
    NSMutableArray *stack = [NSMutableArray new];
    NSString *line = start;
    do {
      groupBytes += [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 2;
      _peakGroupBytes = MAX(_peakGroupBytes, groupBytes);
      check(groupBytes <= 196608, @"单条标准组件组超过 192 KiB，已停止，未发送当前条目。");
      if ([line hasPrefix:@"BEGIN:"]) {
        [stack addObject:[line substringFromIndex:6]];
        check(stack.count <= 3, @"标准组件嵌套过深。");
      }
      if ([line hasPrefix:@"END:"]) {
        check(stack.count && [[line substringFromIndex:4] isEqual:stack.lastObject],
              @"标准组件结束不匹配。");
        [stack removeLastObject];
      }
      NSRange colon = [line rangeOfString:@":"];
      NSString *k = colon.location == NSNotFound ? @"" : [line substringToIndex:colon.location];
      NSString *v =
          colon.location == NSNotFound ? @"" : [line substringFromIndex:colon.location + 1];
      if ([k hasPrefix:@"X-UBX-"] && [@[
            @"X-UBX-IMPORT-VERSION", @"X-UBX-UNDATED", @"X-UBX-COMPONENTS",
            @"X-UBX-STANDARD-SHA256", @"X-UBX-NATIVE"
          ] containsObject:k]) {
        check(completed == 0 && stack.count == 1 && !hints[k], @"重复或位置无效的 Import 属性。");
        hints[k] = v;
      } else {
        [standard appendData:[[line stringByAppendingString:@"\r\n"]
                                 dataUsingEncoding:NSUTF8StringEncoding]];
        if ([k isEqual:@"UID"] && stack.count == 1) {
          if (!uid)
            uid = v;
          else
            check([uid isEqual:v], @"系列例外 UID 不一致。");
        }
      }
      if (!stack.count)
        break;
      line = [self line];
      check(line != nil, @"组件未正常结束。");
    } while (YES);
    completed++;
    if (completed == 1) {
      unsupported = !hints.count;
      if (!unsupported) {
        check([hints[@"X-UBX-IMPORT-VERSION"] isEqual:@"1"], @"不支持的 Import 投影版本。");
        NSString *n = hints[@"X-UBX-COMPONENTS"];
        wanted = n.integerValue;
        check(wanted && wanted <= 64 &&
                  [n isEqual:[NSString stringWithFormat:@"%lu", (unsigned long)wanted]],
              @"无效组件计数。");
      }
    }
    if (completed < wanted) {
      start = [self line];
      check([first isEqual:@"BEGIN:VEVENT"] && [start isEqual:first], @"缺失系列例外组件。");
    }
  } while (completed < wanted);
  if (unsupported)
    return @{
      @"index" : @(index),
      @"uid" : uid ?: @"",
      @"error" : @"此文件没有受支持的原生字段投影；请重新生成在线标准文件，或选择原装 Names／Dates "
                 @"转换器。未写入。"
    };
  @try {
    try {
      need(uid.length && uid.length <= 256, @"missing/oversized UID");
      need(eq(sha256(standard), hints[@"X-UBX-STANDARD-SHA256"]),
           @"standard fields changed after projection; regenerate file");
      NSData *wire = [[NSData alloc] initWithBase64EncodedString:hints[@"X-UBX-NATIVE"] ?: @""
                                                         options:0];
      need(wire.length >= 2 && wire.length <= 32768, @"native group exceeds 32 KiB");
      Obj file = decode(wire);
      need(eq(slot(file, @"action"), S(@"archiveImport")), @"native projection action");
      NSString *kind = [first isEqual:@"BEGIN:VCARD"]   ? @"names"
                       : [first isEqual:@"BEGIN:VTODO"] ? @"todos"
                                                        : @"dates";
      need(eq(slot(file, @"kind"), S(kind)), @"standard/native application mismatch");
      Obj bundle = slot(file, @"bundle");
      pack(encode(
          bundle)); // existing passive graph/field validation, before SDK unflatten or writes
      NSArray *nodes = slot(bundle, @"records")[@"v"];
      need(nodes.count && nodes.count <= 32, @"native dependency group limit");
      if (eq(kind, @"todos"))
        need(nodes.count == 1 && [slot(slot(nodes[0], @"entry"), @"topics")[@"v"] count] == 1,
             @"task must be exactly one topic");
      return @{
        @"index" : @(index),
        @"uid" : uid,
        @"kind" : kind,
        @"file" : file,
        @"bytes" : @(wire.length),
        @"undated" : @([hints[@"X-UBX-UNDATED"] isEqual:@"TRUE"])
      };
    } catch (const Error &e) {
      fail([NSString stringWithUTF8String:e.what()]);
    }
  } @catch (NSException *e) {
    return @{@"index" : @(index), @"uid" : uid ?: @"", @"error" : e.reason ?: e.name};
  }
  return nil;
}
@end
@implementation UBXImportJournal {
  int _fd;
  NSURL *_url;
}
- (NSURL *)url {
  return _url;
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) {
    _fd = -1;
    check(url.fileURL, @"本地回执路径无效。");
    _fd = open(url.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    check(_fd >= 0, @"无法创建独立 Import 回执。");
    _url = url;
  }
  return self;
}
- (void)dealloc {
  if (_fd >= 0)
    close(_fd);
}
- (void)append:(NSDictionary *)row {
  NSError *e = nil;
  NSData *d = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:&e];
  check(d && d.length <= 65536, @"Import 回执无法序列化。");
  const char *p = (const char *)d.bytes;
  NSUInteger left = d.length;
  while (left) {
    ssize_t n = write(_fd, p, left);
    if (n < 0 && errno == EINTR)
      continue;
    check(n > 0, @"Import 回执写入失败，停止发送。");
    p += n;
    left -= n;
  }
  check(write(_fd, "\n", 1) == 1 && fsync(_fd) == 0, @"Import 回执未落盘，停止发送。");
}
@end
