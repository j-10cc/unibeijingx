// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Support.h"
#include "GB2312.inc"
#import <CommonCrypto/CommonDigest.h>
#include <cmath>
#include <fcntl.h>
#include <unistd.h>
// Python's JSON source decoder retains arbitrary integers. Keep their decimal
// representation instead of rejecting an entire source or rounding a detail.
@interface UBXJSONInteger : NSObject <NSCopying>
@property(nonatomic, copy) NSString *decimal;
@end
@implementation UBXJSONInteger
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
- (const char *)objCType {
  return "q";
}
- (NSString *)description {
  return self.decimal;
}
- (double)doubleValue {
  return strtod(self.decimal.UTF8String, NULL);
}
- (long long)longLongValue {
  return strtoll(self.decimal.UTF8String, NULL, 10);
}
- (BOOL)boolValue {
  return YES;
}
- (NSUInteger)hash {
  return self.decimal.hash;
}
- (BOOL)isEqual:(id)other {
  return [other isKindOfClass:UBXJSONInteger.class] &&
         [self.decimal isEqual:[other description]];
}
@end
// Preserve JSON insertion order for the retained incremental field fitting.
@interface UBXOrderedDictionary : NSMutableDictionary
@property(nonatomic, strong) NSMutableDictionary *storage;
@property(nonatomic, strong) NSMutableArray *order;
@end
@implementation UBXOrderedDictionary
- (instancetype)init {
  if ((self = [super init])) {
    _storage = [NSMutableDictionary dictionary];
    _order = [NSMutableArray array];
  }
  return self;
}
- (NSUInteger)count {
  return self.storage.count;
}
- (id)objectForKey:(id)key {
  return [self.storage objectForKey:key];
}
- (NSEnumerator *)keyEnumerator {
  return [self.order objectEnumerator];
}
- (NSArray *)allKeys {
  return [self.order copy];
}
- (void)setObject:(id)value forKey:(id<NSCopying>)key {
  if (![self.storage objectForKey:key])
    [self.order addObject:key];
  [self.storage setObject:value forKey:key];
}
- (void)removeObjectForKey:(id)key {
  [self.storage removeObjectForKey:key];
  [self.order removeObject:key];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
  UBXOrderedDictionary *d = [[UBXOrderedDictionary alloc] init];
  for (id key in self.order)
    d[key] = self.storage[key];
  return d;
}
- (id)copyWithZone:(NSZone *)zone {
  return [[NSDictionary alloc] initWithDictionary:self];
}
@end
namespace ubx {
bool bigInteger(Obj value) {
  return [value isKindOfClass:UBXJSONInteger.class];
}
size_t chars(NSString *s) {
  size_t n = 0;
  for (NSUInteger i = 0; i < s.length; i++, n++)
    if ([s characterAtIndex:i] >= 0xd800 && [s characterAtIndex:i] <= 0xdbff &&
        i + 1 < s.length && [s characterAtIndex:i + 1] >= 0xdc00 &&
        [s characterAtIndex:i + 1] <= 0xdfff)
      i++;
  return n;
}
NSString *prefix(NSString *s, size_t count) {
  NSUInteger i = 0;
  for (size_t n = 0; i < s.length && n < count; n++, i++)
    if ([s characterAtIndex:i] >= 0xd800 && [s characterAtIndex:i] <= 0xdbff &&
        i + 1 < s.length && [s characterAtIndex:i + 1] >= 0xdc00 &&
        [s characterAtIndex:i + 1] <= 0xdfff)
      i++;
  return [s substringToIndex:i];
}
NSMutableDictionary *dict() { return [[UBXOrderedDictionary alloc] init]; }
NSString *format(NSString *fmt, ...) {
  va_list a;
  va_start(a, fmt);
  NSString *s = [[NSString alloc] initWithFormat:fmt arguments:a];
  va_end(a);
  return s;
}
NSArray *sorted(NSArray *values) {
  return [values sortedArrayUsingSelector:@selector(compare:)];
}
Obj copy(Obj x) {
  if (obj(x)) {
    auto d = dict();
    for (NSString *k in x)
      d[k] = copy(x[k]);
    return d;
  }
  if (arr(x)) {
    auto a = list();
    for (Obj v in x)
      [a addObject:copy(v)];
    return a;
  }
  return x;
}
NSData *unhex(Obj value) {
  NSString *s = string(value);
  auto d = [NSMutableData data];
  int hi = -1;
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' ||
        c == '\f') {
      need(hi < 0, @"invalid hex");
      continue;
    }
    int n = c >= '0' && c <= '9'   ? c - '0'
            : c >= 'a' && c <= 'f' ? c - 'a' + 10
            : c >= 'A' && c <= 'F' ? c - 'A' + 10
                                   : -1;
    need(n >= 0, @"invalid hex");
    if (hi < 0)
      hi = n;
    else {
      uint8_t b = (hi << 4) | n;
      [d appendBytes:&b length:1];
      hi = -1;
    }
  }
  need(hi < 0, @"invalid hex");
  return d;
}
NSString *hex(NSData *d) {
  const uint8_t *p = (const uint8_t *)d.bytes;
  std::string s;
  s.reserve(d.length * 2);
  for (NSUInteger i = 0; i < d.length; i++) {
    s += "0123456789abcdef"[p[i] >> 4];
    s += "0123456789abcdef"[p[i] & 15];
  }
  return [[NSString alloc] initWithBytes:s.data()
                                  length:s.size()
                                encoding:NSASCIIStringEncoding];
}
NSString *sha256(NSData *d) {
  uint8_t h[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(d.bytes, (CC_LONG)d.length, h);
  return hex([NSData dataWithBytes:h length:sizeof h]);
}
NSData *utf16(NSString *s, bool terminal) {
  auto d = [NSMutableData data];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    uint8_t b[] = {uint8_t(c >> 8), uint8_t(c)};
    [d appendBytes:b length:2];
  }
  if (terminal) {
    uint16_t z = 0;
    [d appendBytes:&z length:2];
  }
  return d;
}
NSString *fromUTF16(NSData *d) {
  need(d.length % 2 == 0, @"invalid UTF-16");
  std::vector<unichar> v(d.length / 2);
  const uint8_t *p = (const uint8_t *)d.bytes;
  for (size_t i = 0; i < v.size(); i++)
    v[i] = (p[2 * i] << 8) | p[2 * i + 1];
  return [[NSString alloc] initWithCharacters:v.data() length:v.size()];
}
NSData *gbEncode(NSString *s) {
  auto d = [NSMutableData data];
  static std::map<unichar, uint16_t> reverse;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (int i = 0; i < 87 * 94; i++)
      if (GB2312[i])
        reverse.emplace(GB2312[i],
                        uint16_t(((i / 94 + 0xa1) << 8) | (i % 94 + 0xa1)));
  });
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c < 128) {
      uint8_t b = c;
      [d appendBytes:&b length:1];
    } else {
      auto p = reverse.find(c);
      need(p != reverse.end(), @"unsupported GB2312 character");
      uint8_t b[] = {uint8_t(p->second >> 8), uint8_t(p->second)};
      [d appendBytes:b length:2];
    }
  }
  return d;
}
NSString *gbDecode(NSData *d) {
  auto s = [NSMutableString string];
  const uint8_t *p = (const uint8_t *)d.bytes;
  for (NSUInteger i = 0; i < d.length; i++) {
    unichar c = p[i];
    if (c >= 128) {
      need(c >= 0xa1 && c <= 0xf7 && i + 1 < d.length && p[i + 1] >= 0xa1 &&
               p[i + 1] <= 0xfe,
           @"invalid GB2312 bytes");
      c = GB2312[(c - 0xa1) * 94 + p[++i] - 0xa1];
      need(c != 0, @"unmapped GB2312 bytes");
    }
    [s appendString:[[NSString alloc] initWithCharacters:&c length:1]];
  }
  return s;
}

// Small bounded JSON parser: reject duplicate keys and retain lone UTF-16
// surrogates in passive archive strings, which NSJSONSerialization normalizes.
struct Parser {
  NSString *s;
  NSUInteger p = 0;
  size_t nodes = 0;
  unichar at() {
    need(p < s.length, @"truncated JSON");
    return [s characterAtIndex:p];
  }
  void ws() {
    while (p < s.length &&
           contains(@[ @32, @9, @10, @13 ], @([s characterAtIndex:p])))
      p++;
  }
  NSString *quoted() {
    need(at() == '"', @"JSON string required");
    p++;
    auto out = [NSMutableString string];
    while (p < s.length) {
      unichar c = [s characterAtIndex:p++];
      if (c == '"')
        return out;
      need(c >= 32, @"invalid JSON control");
      if (c == '\\') {
        need(p < s.length, @"truncated JSON escape");
        c = [s characterAtIndex:p++];
        if (c == 'u') {
          need(p + 4 <= s.length, @"truncated JSON unicode");
          unsigned v = 0;
          for (int i = 0; i < 4; i++) {
            unichar x = [s characterAtIndex:p++];
            int h = x >= '0' && x <= '9'   ? x - '0'
                    : x >= 'a' && x <= 'f' ? x - 'a' + 10
                    : x >= 'A' && x <= 'F' ? x - 'A' + 10
                                           : -1;
            need(h >= 0, @"invalid JSON unicode");
            v = v * 16 + h;
          }
          c = v;
        } else {
          NSString *codes = @"\"\\/bfnrt";
          NSString *values = @"\"\\/\b\f\n\r\t";
          NSRange r = [codes
              rangeOfString:[[NSString alloc] initWithCharacters:&c length:1]];
          need(r.location != NSNotFound, @"invalid JSON escape");
          c = [values characterAtIndex:r.location];
        }
      }
      [out appendString:[[NSString alloc] initWithCharacters:&c length:1]];
    }
    throw Error(@"unterminated JSON string");
  }
  Obj value(int depth = 0) {
    ws();
    need(depth <= 1000, @"JSON nesting limit");
    ++nodes;
    unichar c = at();
    if (c == '"')
      return quoted();
    if (c == '{' || c == '[') {
      bool object = c == '{';
      p++;
      Obj out = object ? (Obj)dict() : (Obj)list();
      ws();
      if (at() == (object ? '}' : ']')) {
        p++;
        return out;
      }
      for (;;) {
        NSString *k = nil;
        if (object) {
          ws();
          k = quoted();
          ws();
          need(at() == ':', @"JSON colon required");
          p++;
          need(out[k] == nil, @"duplicate JSON key");
        }
        Obj v = value(depth + 1);
        if (object)
          out[k] = v;
        else
          [out addObject:v];
        ws();
        c = at();
        p++;
        if (c == (object ? '}' : ']'))
          return out;
        need(c == ',', @"invalid JSON separator");
      }
    }
    for (NSString *literal in
         @[ @"null", @"true", @"false", @"NaN", @"Infinity", @"-Infinity" ]) {
      if (p + literal.length <= s.length &&
          [[s substringWithRange:NSMakeRange(p, literal.length)]
              isEqual:literal]) {
        p += literal.length;
        if (eq(literal, @"NaN"))
          return @(NAN);
        if (eq(literal, @"Infinity"))
          return @(INFINITY);
        if (eq(literal, @"-Infinity"))
          return @(-INFINITY);
        return [literal isEqual:@"null"] ? null()
                                         : @([literal isEqual:@"true"]);
      }
    }
    NSUInteger begin = p;
    if (c == '-')
      p++;
    need(p < s.length, @"JSON number");
    if (at() == '0')
      p++;
    else {
      need(at() >= '1' && at() <= '9', @"invalid JSON number");
      while (p < s.length && [s characterAtIndex:p] >= '0' &&
             [s characterAtIndex:p] <= '9')
        p++;
    }
    bool real = false;
    if (p < s.length && [s characterAtIndex:p] == '.') {
      real = true;
      p++;
      NSUInteger b = p;
      while (p < s.length && [s characterAtIndex:p] >= '0' &&
             [s characterAtIndex:p] <= '9')
        p++;
      need(p > b, @"invalid JSON fraction");
    }
    if (p < s.length &&
        ([s characterAtIndex:p] == 'e' || [s characterAtIndex:p] == 'E')) {
      real = true;
      p++;
      if (p < s.length &&
          ([s characterAtIndex:p] == '+' || [s characterAtIndex:p] == '-'))
        p++;
      NSUInteger b = p;
      while (p < s.length && [s characterAtIndex:p] >= '0' &&
             [s characterAtIndex:p] <= '9')
        p++;
      need(p > b, @"invalid JSON exponent");
    }
    NSString *v = [s substringWithRange:NSMakeRange(begin, p - begin)];
    if (real) {
      double d = v.doubleValue;
      return @(d);
    }
    const char *raw = v.UTF8String;
    char *end;
    errno = 0;
    long long n = strtoll(raw, &end, 10);
    need(!*end, @"JSON integer range");
    if (errno == ERANGE) {
      UBXJSONInteger *big = [UBXJSONInteger new];
      big.decimal = v;
      return big;
    }
    need(!errno, @"JSON integer range");
    return @(n);
  }
};
Obj json(NSData *d) {
  NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
  need(s != nil, @"invalid JSON UTF-8");
  Parser p{s};
  Obj v = p.value();
  p.ws();
  need(p.p == s.length, @"trailing JSON");
  return v;
}
static NSString *quote(NSString *s, bool ascii) {
  auto out = [NSMutableString stringWithString:@"\""];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '"' || c == '\\') {
      [out appendFormat:@"\\%C", c];
      continue;
    }
    NSString *control = c == '\b'   ? @"b"
                        : c == '\f' ? @"f"
                        : c == '\n' ? @"n"
                        : c == '\r' ? @"r"
                        : c == '\t' ? @"t"
                                    : nil;
    if (control) {
      [out appendFormat:@"\\%@", control];
      continue;
    }
    if (c < 32 || (ascii && c > 127) || (c >= 0xd800 && c <= 0xdfff)) {
      if (!ascii && c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
        unichar b = [s characterAtIndex:i + 1];
        if (b >= 0xdc00 && b <= 0xdfff) {
          [out appendString:[s substringWithRange:NSMakeRange(i++, 2)]];
          continue;
        }
      }
      [out appendFormat:@"\\u%04x", c];
    } else
      [out appendString:[[NSString alloc] initWithCharacters:&c length:1]];
  }
  [out appendString:@"\""];
  return out;
}
NSString *jsonText(Obj x, bool sort, bool ascii) {
  if (none(x))
    return @"null";
  if (str(x))
    return quote(x, ascii);
  if (boolean(x))
    return [x boolValue] ? @"true" : @"false";
  if (number(x)) {
    if (bigInteger(x))
      return [x description];
    double d = [x doubleValue];
    if (std::isnan(d))
      return @"NaN";
    if (std::isinf(d))
      return d < 0 ? @"-Infinity" : @"Infinity";
    NSString *s = [x description];
    if (!integer(x) && [s rangeOfString:@"."].location == NSNotFound &&
        [s.lowercaseString rangeOfString:@"e"].location == NSNotFound)
      s = [s stringByAppendingString:@".0"];
    return s;
  }
  auto parts = list();
  if (arr(x)) {
    for (Obj v in x)
      [parts addObject:jsonText(v, sort, ascii)];
    return format(@"[%@]", [parts componentsJoinedByString:@","]);
  }
  need(obj(x), @"invalid JSON value");
  for (NSString *k in (sort ? sorted([x allKeys]) : [x allKeys])) {
    need(str(k), @"JSON key required");
    [parts addObject:format(@"%@:%@", quote(k, ascii),
                            jsonText(x[k], sort, ascii))];
  }
  return format(@"{%@}", [parts componentsJoinedByString:@","]);
}
NSData *jsonData(Obj x, bool sort, bool ascii) {
  return [jsonText(x, sort, ascii) dataUsingEncoding:NSUTF8StringEncoding];
}
NSArray *csvRead(NSString *s) {
  auto rows = list();
  auto row = list();
  auto field = [NSMutableString string];
  bool quoted = false, after = false, start = true;
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < s.length && [s characterAtIndex:i + 1] == '"') {
          [field appendString:@"\""];
          i++;
        } else {
          quoted = false;
          after = true;
        }
      } else
        [field appendString:[[NSString alloc] initWithCharacters:&c length:1]];
      continue;
    }
    if (c == '"' && start) {
      quoted = true;
      start = false;
      continue;
    }
    if (c == ',' || c == '\r' || c == '\n') {
      [row addObject:[field copy]];
      [field setString:@""];
      start = true;
      after = false;
      if (c != ',') {
        [rows addObject:row];
        row = list();
        if (c == '\r' && i + 1 < s.length && [s characterAtIndex:i + 1] == '\n')
          i++;
      }
      continue;
    }
    need(!after, @"invalid CSV closing quote");
    start = false;
    [field appendString:[[NSString alloc] initWithCharacters:&c length:1]];
  }
  need(!quoted, @"unterminated CSV quote");
  if (field.length || row.count || !start || after) {
    [row addObject:field];
    [rows addObject:row];
  }
  return rows;
}
NSString *csvWrite(NSArray *rows) {
  auto s = [NSMutableString string];
  for (NSArray *row in rows) {
    auto fields = list();
    for (Obj v in row) {
      NSString *f = str(v) ? v : [v description];
      if ([f rangeOfCharacterFromSet:
                  [NSCharacterSet
                      characterSetWithCharactersInString:@",\"\r\n"]]
              .location != NSNotFound)
        f = format(@"\"%@\"", [f stringByReplacingOccurrencesOfString:@"\""
                                                           withString:@"\"\""]);
      [fields addObject:f];
    }
    [s appendFormat:@"%@\r\n", [fields componentsJoinedByString:@","]];
  }
  return s;
}
void atomicWrite(NSString *path, NSData *d) {
  NSString *dir = path.stringByDeletingLastPathComponent;
  NSString *temp = [dir
      stringByAppendingPathComponent:format(@".%@.%@", path.lastPathComponent,
                                            NSUUID.UUID.UUIDString)];
  int fd =
      open(temp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
  need(fd >= 0, @"cannot create private output");
  bool ok = true;
  const uint8_t *p = (const uint8_t *)d.bytes;
  size_t left = d.length;
  while (left) {
    ssize_t n = write(fd, p, left);
    if (n < 0 && errno == EINTR)
      continue;
    if (n <= 0) {
      ok = false;
      break;
    }
    left -= n;
    p += n;
  }
  if (ok)
    ok = fsync(fd) == 0;
  close(fd);
  if (ok)
    ok = rename(temp.fileSystemRepresentation, path.fileSystemRepresentation) ==
         0;
  if (!ok)
    unlink(temp.fileSystemRepresentation);
  need(ok, @"cannot commit output");
}
Obj S(NSString *s) {
  NSData *d = [s dataUsingEncoding:NSASCIIStringEncoding];
  need(d != nil, @"ASCII symbol required");
  return @{@"t" : @"symbol", @"v" : hex(d)};
}
Obj I(long long n) {
  need(n >= -(1LL << 29) && n < (1LL << 29), @"integer range");
  return @{@"t" : @"int", @"v" : @(n)};
}
Obj T(NSString *s, NSString *cls) {
  need(str(s), @"text required");
  if (cls)
    return @{@"t" : @"binary", @"c" : S(cls), @"v" : hex(utf16(s, true))};
  return @{@"t" : @"string", @"v" : s};
}
Obj B(bool v) { return @{@"t" : v ? @"true" : @"nil"}; }
Obj A(NSArray *v) {
  return [@{@"t" : @"array", @"c" : S(@"array"), @"v" : [v mutableCopy]}
      mutableCopy];
}
Obj F(NSArray *pairs) {
  auto a = list();
  for (NSArray *p in pairs)
    [a addObject:[@[ S(p[0]), p[1] ] mutableCopy]];
  return [@{@"t" : @"frame", @"v" : a} mutableCopy];
}
Obj slot(Obj n, NSString *k) {
  for (NSArray *p in array(n[@"v"]))
    if (eq(p[0], S(k)))
      return p[1];
  return nil;
}
void setSlot(Obj n, NSString *k, Obj v) {
  auto a = array(n[@"v"]);
  for (NSUInteger i = 0; i < a.count; i++)
    if (eq(a[i][0], S(k))) {
      n[@"v"][i] = [@[ S(k), v ] mutableCopy];
      return;
    }
  [n[@"v"] addObject:[@[ S(k), v ] mutableCopy]];
}
NSDictionary *slots(Obj n) {
  need(eq(n[@"t"], @"frame"), @"expected frame");
  auto d = dict();
  for (NSArray *p in array(n[@"v"]))
    d[gbDecode(unhex(p[0][@"v"]))] = p[1];
  return d;
}
bool isSnapshot(Obj n) {
  return obj(n) && eq(n[@"t"], @"frame") &&
         eq(slot(n, @"format"), S(@"ubx.snapshot/1"));
}
void walk(Obj n, const std::function<void(Obj)> &fn) {
  fn(n);
  NSString *t = n[@"t"];
  if (eq(t, @"frame")) {
    for (NSArray *p in n[@"v"]) {
      walk(p[0], fn);
      walk(p[1], fn);
    }
  } else if (eq(t, @"array")) {
    walk(n[@"c"], fn);
    for (Obj v in n[@"v"])
      walk(v, fn);
  } else if (eq(t, @"binary"))
    walk(n[@"c"], fn);
}
} // namespace ubx
