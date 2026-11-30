// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Support.h"
#include <algorithm>
#include <zlib.h>
namespace ubx {
static NSString *symText(Obj n) {
  need(eq(n[@"t"], @"symbol"), @"expected symbol");
  NSString *s = [[NSString alloc] initWithData:unhex(n[@"v"])
                                      encoding:NSASCIIStringEncoding];
  need(s != nil, @"non-ASCII class symbol");
  return s;
}
static void validateNode(Obj n, int depth, size_t &count, size_t cap) {
  need(depth <= 32 && ++count <= cap, @"manifest nesting/node limit");
  need(obj(n), @"invalid typed node");
  NSString *t = n[@"t"];
  NSDictionary *f = @{
    @"nil" : @[ @"t" ],
    @"true" : @[ @"t" ],
    @"int" : @[ @"t", @"v" ],
    @"char" : @[ @"t", @"v" ],
    @"symbol" : @[ @"t", @"v" ],
    @"string" : @[ @"t", @"v" ],
    @"binary" : @[ @"t", @"c", @"v" ],
    @"array" : @[ @"t", @"c", @"v" ],
    @"frame" : @[ @"t", @"v" ]
  };
  need(str(t) && f[t] && keys(n, f[t], true), @"unexpected typed node fields");
  if (eq(t, @"int") || eq(t, @"char")) {
    long long v = iv(n[@"v"]);
    need(eq(t, @"int") ? (v >= -(1LL << 29) && v < (1LL << 29))
                       : (v >= 0 && v <= 65535),
         @"integer/char range");
  } else if (eq(t, @"string")) {
    need(str(n[@"v"]), @"string required");
    NSString *s = n[@"v"];
    size_t chars = s.length;
    for (NSUInteger i = 1; i < s.length; i++)
      if ([s characterAtIndex:i] >= 0xdc00 &&
          [s characterAtIndex:i] <= 0xdfff &&
          [s characterAtIndex:i - 1] >= 0xd800 &&
          [s characterAtIndex:i - 1] <= 0xdbff)
        chars--;
    need(chars <= 32768, @"string limit");
  } else if (eq(t, @"symbol")) {
    NSData *d = unhex(n[@"v"]);
    need(d.length > 0 && d.length <= 255 && !memchr(d.bytes, 0, d.length),
         @"invalid symbol");
  } else if (eq(t, @"binary") || eq(t, @"array")) {
    validateNode(n[@"c"], depth + 1, count, cap);
    NSString *c = eq(t, @"array") && eq(n[@"c"][@"t"], @"nil")
                      ? @""
                      : [symText(n[@"c"]) lowercaseString];
    need(!contains(
             @[
               @"codeblock", @"function", @"_function", @"nativefunction",
               @"alias", @"weakarray"
             ],
             c),
         @"unsafe native class");
    if (eq(t, @"binary"))
      need(unhex(n[@"v"]).length <= ordinaryBytes, @"binary limit");
    else {
      need(arr(n[@"v"]) && [n[@"v"] count] <= 4096, @"array limit");
      for (Obj x in n[@"v"])
        validateNode(x, depth + 1, count, cap);
    }
  } else if (eq(t, @"frame")) {
    need(arr(n[@"v"]) && [n[@"v"] count] <= 256, @"frame limit");
    auto seen = [NSMutableSet set];
    for (Obj p in n[@"v"]) {
      need(arr(p) && [p count] == 2, @"invalid frame pair");
      validateNode(p[0], depth + 1, count, cap);
      need(eq(p[0][@"t"], @"symbol"), @"duplicate/non-symbol slot");
      NSMutableData *d = [unhex(p[0][@"v"]) mutableCopy];
      uint8_t *b = (uint8_t *)d.mutableBytes;
      for (NSUInteger i = 0; i < d.length; i++)
        if (b[i] >= 'A' && b[i] <= 'Z')
          b[i] += 32;
      need(d.length && ![seen containsObject:d], @"duplicate/non-symbol slot");
      [seen addObject:d];
      NSString *k = [[NSString alloc] initWithData:d
                                          encoding:NSISOLatin1StringEncoding];
      need(!eq(k, @"_proto") && !eq(k, @"_parent") && ![k hasSuffix:@"script"],
           @"executable/prototype slot");
      validateNode(p[1], depth + 1, count, cap);
    }
  }
}
void validate(Obj n, size_t cap) {
  size_t count = 0;
  validateNode(n, 0, count,
               cap ? cap : (isSnapshot(n) ? snapshotNodes : ordinaryNodes));
}
struct Reader {
  NSData *data;
  size_t pos = 1, nodes = 0;
  NSMutableArray *refs = list();
  std::set<size_t> active;
  NSData *raw(size_t n) {
    need(n <= snapshotBytes && pos + n <= data.length, @"truncated NSOF");
    NSData *v = [data subdataWithRange:NSMakeRange(pos, n)];
    pos += n;
    return v;
  }
  uint8_t byte() { return *(const uint8_t *)raw(1).bytes; }
  uint32_t xl() {
    uint32_t n = byte();
    if (n == 255) {
      const uint8_t *p = (const uint8_t *)raw(4).bytes;
      n = (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (p[2] << 8) | p[3];
    }
    return n;
  }
  Obj read(int depth = 0) {
    need(depth <= 32 && ++nodes <= snapshotNodes, @"NSOF nesting/node limit");
    uint8_t tag = byte();
    if (tag == 0) {
      uint32_t v = xl();
      if (!(v & 3))
        return I(int32_t(v) >> 2);
      need(v == 0x1a, @"non-data immediate");
      return B(true);
    }
    if (tag == 10)
      return B(false);
    if (tag == 1 || tag == 2) {
      uint16_t n = byte();
      if (tag == 2)
        n = (n << 8) | byte();
      return @{@"t" : @"char", @"v" : @(n)};
    }
    if (tag == 9) {
      uint32_t i = xl();
      need(i < refs.count && !active.count(i), @"invalid or cyclic precedent");
      Obj n = refs[i];
      walk(n, [&](Obj) { nodes++; });
      need(nodes <= snapshotNodes, @"expanded NSOF node limit");
      return n;
    }
    need(tag == 3 || tag == 4 || tag == 5 || tag == 6 || tag == 7 || tag == 8 ||
             tag == 11,
         @"unsupported NSOF object");
    auto n = dict();
    size_t i = refs.count;
    [refs addObject:n];
    active.insert(i);
    if (tag == 7) {
      n[@"t"] = @"symbol";
      n[@"v"] = hex(raw(xl()));
    } else if (tag == 8) {
      NSData *d = raw(xl());
      need(d.length >= 2 && d.length % 2 == 0, @"invalid string");
      const uint8_t *p = (const uint8_t *)d.bytes;
      if (p[d.length - 2] == 0 && p[d.length - 1] == 0) {
        n[@"t"] = @"string";
        n[@"v"] = fromUTF16([d subdataWithRange:NSMakeRange(0, d.length - 2)]);
      } else {
        size_t end = d.length;
        for (size_t q = 0; q < d.length; q += 2)
          if (!p[q] && !p[q + 1]) {
            end = q;
            break;
          }
        need(end < d.length && d.length - end >= 6, @"truncated rich string");
        n[@"t"] = @"binary";
        n[@"c"] = S(@"string");
        n[@"v"] = hex(d);
      }
    } else if (tag == 3) {
      uint32_t size = xl();
      Obj c = read(depth + 1);
      n[@"t"] = @"binary";
      n[@"c"] = c;
      n[@"v"] = hex(raw(size));
    } else if (tag == 4 || tag == 5) {
      uint32_t size = xl();
      need(size <= 4096, @"array limit");
      Obj c = tag == 4 ? read(depth + 1) : S(@"array");
      auto a = list();
      for (uint32_t q = 0; q < size; q++)
        [a addObject:read(depth + 1)];
      n[@"t"] = @"array";
      n[@"c"] = c;
      n[@"v"] = a;
    } else if (tag == 6) {
      uint32_t size = xl();
      need(size <= 256, @"frame slot limit");
      auto k = list(), v = list();
      for (uint32_t q = 0; q < size; q++)
        [k addObject:read(depth + 1)];
      for (Obj key in k)
        [v addObject:[@[ key, read(depth + 1) ] mutableCopy]];
      n[@"t"] = @"frame";
      n[@"v"] = v;
    } else {
      NSData *d = raw(4);
      const uint8_t *p = (const uint8_t *)d.bytes;
      n[@"t"] = @"frame";
      auto v = list();
      NSArray *k = @[ @"top", @"left", @"bottom", @"right" ];
      for (int q = 0; q < 4; q++)
        [v addObject:[@[ S(k[q]), I(p[q]) ] mutableCopy]];
      n[@"v"] = v;
    }
    active.erase(i);
    return n;
  }
};
Obj decode(NSData *d) {
  need(d.length > 0 && d.length <= snapshotBytes &&
           ((const uint8_t *)d.bytes)[0] == 2,
       @"invalid NSOF version/size");
  Reader r{d};
  Obj n = r.read();
  need(r.pos == d.length, @"trailing NSOF bytes");
  validate(n);
  need(isSnapshot(n) || d.length <= ordinaryBytes, @"ordinary NSOF byte limit");
  return n;
}
NSData *encode(Obj node, int shared, size_t bytes, size_t count) {
  validate(node, count);
  size_t cap = bytes ?: isSnapshot(node) ? snapshotBytes : ordinaryBytes;
  if (shared)
    encode(node, 0, cap, count);
  auto out = [NSMutableData dataWithBytes:"\2" length:1];
  auto refs = dict();
  size_t objects = 0;
  auto byte = [&](uint8_t c) { [out appendBytes:&c length:1]; };
  auto xl = [&](uint32_t v) {
    if (v < 255)
      byte(v);
    else {
      byte(255);
      uint8_t p[] = {uint8_t(v >> 24), uint8_t(v >> 16), uint8_t(v >> 8),
                     uint8_t(v)};
      [out appendBytes:p length:4];
    }
  };
  std::function<void(Obj)> emit = [&](Obj n) {
    NSString *t = n[@"t"];
    if (contains(@[ @"symbol", @"string", @"binary", @"array", @"frame" ], t)) {
      if (shared &&
          (shared == 2 || contains(@[ @"symbol", @"string", @"binary" ], t))) {
        NSString *k = jsonText(n, true, true);
        if (refs[k]) {
          byte(9);
          xl([refs[k] unsignedIntValue]);
          return;
        }
        refs[k] = @(objects);
      }
      objects++;
    }
    if (eq(t, @"nil"))
      byte(10);
    else if (eq(t, @"true") || eq(t, @"int")) {
      byte(0);
      xl(eq(t, @"true") ? 0x1a : uint32_t(uint32_t(iv(n[@"v"])) * 4u));
    } else if (eq(t, @"char")) {
      byte(2);
      uint16_t c = iv(n[@"v"]);
      byte(c >> 8);
      byte(c);
    } else if (eq(t, @"symbol") || eq(t, @"string") || eq(t, @"binary")) {
      NSData *d = eq(t, @"string") ? utf16(n[@"v"], true) : unhex(n[@"v"]);
      bool rich =
          eq(t, @"binary") && eq([symText(n[@"c"]) lowercaseString], @"string");
      byte(eq(t, @"symbol") ? 7 : (eq(t, @"string") || rich) ? 8 : 3);
      xl((uint32_t)d.length);
      if (eq(t, @"binary") && !rich)
        emit(n[@"c"]);
      [out appendData:d];
    } else if (eq(t, @"array")) {
      byte(4);
      xl((uint32_t)[n[@"v"] count]);
      emit(n[@"c"]);
      for (Obj v in n[@"v"])
        emit(v);
    } else {
      byte(6);
      xl((uint32_t)[n[@"v"] count]);
      for (NSArray *p in n[@"v"])
        emit(p[0]);
      for (NSArray *p in n[@"v"])
        emit(p[1]);
    }
    need(out.length <= cap, @"expanded NSOF byte limit");
  };
  emit(node);
  return out;
}

static uint16_t u16(const uint8_t *p) { return p[0] | (p[1] << 8); }
static uint32_t u32(const uint8_t *p) {
  return uint32_t(u16(p)) | (uint32_t(u16(p + 2)) << 16);
}
static void le16(NSMutableData *d, uint16_t v) {
  uint8_t p[] = {uint8_t(v), uint8_t(v >> 8)};
  [d appendBytes:p length:2];
}
static void le32(NSMutableData *d, uint32_t v) {
  le16(d, v);
  le16(d, v >> 16);
}
static NSData *deflateData(NSData *d) {
  z_stream s = {};
  need(deflateInit2(&s, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8,
                    Z_DEFAULT_STRATEGY) == Z_OK,
       @"ZIP compression failed");
  auto out = [NSMutableData dataWithLength:compressBound(d.length)];
  s.next_in = (Bytef *)d.bytes;
  s.avail_in = (uInt)d.length;
  s.next_out = (Bytef *)out.mutableBytes;
  s.avail_out = (uInt)out.length;
  int status = deflate(&s, Z_FINISH);
  size_t size = s.total_out;
  deflateEnd(&s);
  need(status == Z_STREAM_END, @"ZIP compression failed");
  out.length = size;
  return out;
}
static NSMutableDictionary *zipRead(NSData *d) {
  need(d.length > 0 && d.length <= snapshotBytes * 4, @"container byte limit");
  const uint8_t *p = (const uint8_t *)d.bytes;
  size_t e = d.length;
  while (e >= 22) {
    e--;
    if (e + 22 <= d.length && u32(p + e) == 0x06054b50 &&
        e + 22 + u16(p + e + 20) <= d.length)
      break;
  }
  need(e + 22 <= d.length && u32(p + e) == 0x06054b50,
       @"invalid ZIP directory");
  need(!u16(p + e + 4) && !u16(p + e + 6) && u16(p + e + 8) == u16(p + e + 10),
       @"multi-disk ZIP unsupported");
  size_t count = u16(p + e + 10), offset = u32(p + e + 16), total = 0;
  need(count <= 258 && offset <= e && uint64_t(offset) + u32(p + e + 12) <= e,
       @"duplicate/member limit");
  auto members = dict();
  for (size_t i = 0; i < count; i++) {
    need(offset + 46 <= e && u32(p + offset) == 0x02014b50,
         @"invalid ZIP member");
    const uint8_t *c = p + offset;
    uint16_t flags = u16(c + 8), method = u16(c + 10), nl = u16(c + 28),
             el = u16(c + 30), cl = u16(c + 32);
    size_t compressed = u32(c + 20), size = u32(c + 24), local = u32(c + 42);
    need(offset + 46 + nl + el + cl <= e && !(flags & 1) &&
             (method == 0 || method == 8) && size <= snapshotBytes * 4,
         @"invalid archive member");
    need(compressed != 0xffffffff && size != 0xffffffff && local != 0xffffffff,
         @"oversized ZIP64 member");
    NSString *name = [[NSString alloc] initWithBytes:c + 46
                                              length:nl
                                            encoding:NSASCIIStringEncoding];
    need(name && ![members objectForKey:name] &&
             [name rangeOfString:@"\0"].location == NSNotFound,
         @"duplicate/member limit");
    total += size;
    need(total <= snapshotBytes * 5, @"uncompressed byte limit");
    need(local + 30 <= d.length && u32(p + local) == 0x04034b50,
         @"invalid ZIP local header");
    size_t body = local + 30 + u16(p + local + 26) + u16(p + local + 28);
    need(body + compressed <= d.length && u16(p + local + 8) == method &&
             !(u16(p + local + 6) & 1),
         @"truncated ZIP member");
    auto value = [NSMutableData dataWithLength:size];
    if (method == 0) {
      need(size == compressed, @"ZIP member size mismatch");
      memcpy(value.mutableBytes, p + body, size);
    } else {
      z_stream z = {};
      need(inflateInit2(&z, -MAX_WBITS) == Z_OK, @"invalid ZIP stream");
      z.next_in = (Bytef *)p + body;
      z.avail_in = (uInt)compressed;
      uint8_t empty;
      z.next_out = size ? (Bytef *)value.mutableBytes : &empty;
      z.avail_out = (uInt)(size ?: 1);
      int status = inflate(&z, Z_FINISH);
      size_t actual = z.total_out;
      inflateEnd(&z);
      need(status == Z_STREAM_END && actual == size,
           @"truncated/oversized ZIP stream");
    }
    need(crc32(0, (const Bytef *)value.bytes, (uInt)value.length) ==
             u32(c + 16),
         @"ZIP checksum mismatch");
    members[name] = value;
    offset += 46 + nl + el + cl;
  }
  need(members[@"manifest.csv"] &&
           count <= 257 + (members[@"online-report.json"] ? 1 : 0),
       @"attachment member limit");
  return members;
}
static NSData *zipWrite(NSArray *members) {
  auto out = [NSMutableData data], central = [NSMutableData data];
  for (NSArray *member in members) {
    NSString *name = member[0];
    NSData *data = member[1],
           *n = [name dataUsingEncoding:NSASCIIStringEncoding],
           *z = deflateData(data);
    uint32_t crc = (uint32_t)crc32(0, (const Bytef *)data.bytes,
                                   (uInt)data.length),
             offset = (uint32_t)out.length;
    le32(out, 0x04034b50);
    for (int v : {20, 0, 8, 0, (46 << 9) | (10 << 5) | 25})
      le16(out, v);
    le32(out, crc);
    le32(out, (uint32_t)z.length);
    le32(out, (uint32_t)data.length);
    le16(out, (uint16_t)n.length);
    le16(out, 0);
    [out appendData:n];
    [out appendData:z];
    le32(central, 0x02014b50);
    for (int v : {0x314, 20, 0, 8, 0, (46 << 9) | (10 << 5) | 25})
      le16(central, v);
    le32(central, crc);
    le32(central, (uint32_t)z.length);
    le32(central, (uint32_t)data.length);
    le16(central, (uint16_t)n.length);
    for (int i = 0; i < 4; i++)
      le16(central, 0);
    le32(central, 0600 << 16);
    le32(central, offset);
    [central appendData:n];
  }
  size_t start = out.length;
  [out appendData:central];
  le32(out, 0x06054b50);
  le16(out, 0);
  le16(out, 0);
  le16(out, (uint16_t)members.count);
  le16(out, (uint16_t)members.count);
  le32(out, (uint32_t)central.length);
  le32(out, (uint32_t)start);
  le16(out, 0);
  return out;
}
static Obj validReport(Obj r, NSData *data) {
  need(keys(r, @[ @"schema", @"accepted", @"sources", @"payloadSHA256" ],
            true) &&
           contains(@[ @"ubx.online-report/1", @"ubx.online-report/2" ],
                    r[@"schema"]) &&
           eq(r[@"payloadSHA256"], sha256(data)),
       @"online report schema/payload mismatch");
  need(isSnapshot(decode(data)), @"online report requires snapshot");
  Obj counts = r[@"accepted"], sources = r[@"sources"];
  need(obj(counts) && [counts count] > 0 &&
           keys(counts, @[ @"names", @"dates", @"todos" ]),
       @"online report counts");
  for (Obj n in [counts allValues])
    need(integer(n) && iv(n) >= 0 && iv(n) <= 102400, @"online report counts");
  need(arr(sources) && [sources count] > 0 && [sources count] <= 100,
       @"online report sources");
  size_t total = 0;
  for (Obj source in sources) {
    bool v2 = [r[@"schema"] hasSuffix:@"/2"];
    need(keys(source,
              v2 ? @[ @"provider", @"account", @"skipped", @"fields" ]
                 : @[ @"provider", @"account", @"skipped" ],
              true) &&
             contains(@[ @"graph", @"ews" ], source[@"provider"]) &&
             str(source[@"account"]) && [source[@"account"] length] > 0 &&
             chars(source[@"account"]) <= 128 && arr(source[@"skipped"]) &&
             (truth(source[@"skipped"]) || truth(source[@"fields"])),
         @"online report source");
    need(!source[@"fields"] || arr(source[@"fields"]),
         @"online report field list");
    for (NSString *k in @[ @"skipped", @"fields" ])
      for (Obj row in source[k]) {
        bool field = eq(k, @"fields");
        need(
            keys(
                row,
                field
                    ? @[ @"application", @"id", @"field", @"action", @"reason" ]
                    : @[ @"application", @"id", @"code", @"reason" ],
                true) &&
                counts[row[@"application"]] &&
                (none(row[@"id"]) ||
                 (str(row[@"id"]) && chars(row[@"id"]) <= 4096)) &&
                str(row[@"reason"]) && [row[@"reason"] length] > 0 &&
                chars(row[@"reason"]) <= 512,
            @"online report record");
        NSString *v = field ? row[@"field"] : row[@"code"];
        need(str(v) && v.length > 0 && chars(v) <= (field ? 256 : 64) &&
                 (!field || contains(@[ @"omitted", @"converted", @"fallback" ],
                                     row[@"action"])),
             @"online report changed field");
        total++;
      }
  }
  need(total <= 100000, @"online report record/field limit");
  return r;
}
static NSArray *header() {
  return @[ @"schema", @"record", @"field", @"index", @"label", @"value" ];
}
NSData *pack(NSData *data, Obj report) {
  Obj n = copy(decode(data));
  encode(n);
  size_t cap = isSnapshot(n) ? snapshotBytes : ordinaryBytes;
  auto assets = dict();
  std::function<void(Obj)> attach = [&](Obj v) {
    if (eq(v[@"t"], @"binary") && v[@"v"]) {
      NSData *b = unhex(v[@"v"]);
      NSString *h = sha256(b);
      assets[h] = b;
      [v removeObjectForKey:@"v"];
      v[@"asset"] = h;
      v[@"size"] = @(b.length);
    }
    if (eq(v[@"t"], @"frame")) {
      for (NSArray *p in v[@"v"])
        attach(p[1]);
    } else if (eq(v[@"t"], @"array"))
      for (Obj x in v[@"v"])
        attach(x);
  };
  attach(n);
  need(assets.count <= 256, @"attachment member limit");
  NSString *j = jsonText(n);
  auto gb = [NSMutableString string];
  for (NSUInteger i = 0; i < j.length; i++) {
    unichar c = [j characterAtIndex:i];
    NSString *s = [[NSString alloc] initWithCharacters:&c length:1];
    try {
      gbEncode(s);
      [gb appendString:s];
    } catch (const Error &) {
      [gb appendFormat:@"\\u%04x", c];
    }
  }
  NSData *manifest = gbEncode(csvWrite(@[
    header(), @[ @"ubx.archive/1", @"bundle", @"tree", @"0", @"typed-json", gb ]
  ]));
  need(manifest.length <= cap * 4, @"manifest byte limit");
  auto members =
      [NSMutableArray arrayWithObject:@[ @"manifest.csv", manifest ]];
  size_t total = manifest.length;
  for (NSString *h in sorted(assets.allKeys)) {
    [members addObject:@[ format(@"assets/%@.bin", h), assets[h] ]];
    total += [assets[h] length];
  }
  if (report) {
    auto r = [object(report) mutableCopy];
    r[@"payloadSHA256"] = sha256(data);
    NSData *b = jsonData(validReport(r, data));
    total += b.length;
    [members addObject:@[ @"online-report.json", b ]];
  }
  need(total <= cap * 5, @"uncompressed byte limit");
  NSData *z = zipWrite(members);
  need(z.length <= cap * 4, @"container byte limit");
  return z;
}
NSData *unpack(NSData *data) {
  auto files = zipRead(data);
  size_t total = 0;
  for (NSData *d in files.allValues)
    total += d.length;
  NSArray *rows = csvRead(gbDecode(files[@"manifest.csv"]));
  need(rows.count == 2 && eq(rows[0], header()) && [rows[1] count] == 6 &&
           eq([rows[1] subarrayWithRange:NSMakeRange(0, 5)],
              @[ @"ubx.archive/1", @"bundle", @"tree", @"0", @"typed-json" ]),
       @"manifest schema/version");
  Obj n = json([rows[1][5] dataUsingEncoding:NSUTF8StringEncoding]);
  size_t cap = isSnapshot(n) ? snapshotBytes : ordinaryBytes;
  need(data.length <= cap * 4 && total <= cap * 5,
       @"container format byte limit");
  auto used = [NSMutableSet setWithObject:@"manifest.csv"];
  size_t nodes = 0;
  std::function<void(Obj, int)> restore = [&](Obj v, int depth) {
    need(depth <= 32 &&
             ++nodes <=
                 (cap == snapshotBytes ? snapshotNodes : ordinaryNodes) &&
             obj(v),
         @"manifest tree limit");
    if (eq(v[@"t"], @"binary")) {
      need(keys(v, @[ @"t", @"c", @"asset", @"size" ], true),
           @"invalid attachment node");
      NSString *h = v[@"asset"];
      need(
          str(h) && h.length == 64 &&
              [h rangeOfCharacterFromSet:[[NSCharacterSet
                                             characterSetWithCharactersInString:
                                                 @"0123456789abcdef"]
                                             invertedSet]]
                      .location == NSNotFound,
          @"invalid asset hash");
      NSString *p = format(@"assets/%@.bin", h);
      NSData *d = files[p];
      need(d && integer(v[@"size"]) && iv(v[@"size"]) >= 0 &&
               iv(v[@"size"]) <= ordinaryBytes,
           @"missing/oversized asset");
      need(d.length == iv(v[@"size"]) && eq(sha256(d), h),
           @"asset checksum/length mismatch");
      [used addObject:p];
      [v removeObjectForKey:@"asset"];
      [v removeObjectForKey:@"size"];
      v[@"v"] = hex(d);
    }
    if (eq(v[@"t"], @"frame")) {
      for (Obj p in array(v[@"v"])) {
        need(arr(p) && [p count] == 2, @"invalid frame pair");
        restore(p[0], depth + 1);
        restore(p[1], depth + 1);
      }
    } else if (eq(v[@"t"], @"array"))
      for (Obj c in array(v[@"v"]))
        restore(c, depth + 1);
    if (v[@"c"])
      restore(v[@"c"], depth + 1);
  };
  restore(n, 0);
  NSData *raw = encode(n);
  if (files[@"online-report.json"]) {
    validReport(json(files[@"online-report.json"]), raw);
    [used addObject:@"online-report.json"];
  }
  need(eq([NSSet setWithArray:files.allKeys], used),
       @"unreferenced/unsafe archive member");
  return raw;
}
Obj report(NSData *d) {
  unpack(d);
  auto files = zipRead(d);
  return files[@"online-report.json"] ? json(files[@"online-report.json"])
                                      : @{};
}
static NSSet *kinds(Obj root) {
  NSDictionary *r = slots(root);
  if (eq(r[@"format"], S(@"ubx.snapshot/1"))) {
    Obj files = r[@"files"];
    need(eq(files[@"t"], @"array") && [files[@"v"] count] > 0 &&
             [files[@"v"] count] <= 256,
         @"scope: snapshot files");
    auto seen = [NSMutableSet set], out = [NSMutableSet set];
    for (Obj item in files[@"v"]) {
      auto child = slots(item);
      NSString *k = symText(child[@"kind"]), *a = symText(child[@"action"]);
      need(contains(@[ @"names", @"dates", @"todos" ], k),
           @"scope: invalid snapshot application");
      [seen addObject:k];
      [out addObject:k];
      if (eq(a, @"archiveImport"))
        [out unionSet:kinds(child[@"bundle"])];
      else
        need(eq(a, @"import"), @"scope: snapshot action");
    }
    Obj apps = r[@"applications"];
    auto values = list();
    for (Obj a in apps[@"v"])
      [values addObject:symText(a)];
    need(eq(apps[@"t"], @"array") && [values count] == seen.count &&
             eq([NSSet setWithArray:values], seen),
         @"scope: snapshot applications");
    return out;
  }
  Obj records = r[@"records"];
  need(eq(records[@"t"], @"array") && [records[@"v"] count] > 0 &&
           [records[@"v"] count] <= 100,
       @"scope: records");
  auto out = [NSMutableSet set];
  for (Obj x in records[@"v"])
    [out addObject:symText(slots(x)[@"kind"])];
  need([out isSubsetOfSet:[NSSet setWithArray:@[
              @"notes", @"names", @"dates", @"todos"
            ]]],
       @"scope: unsupported application");
  return out;
}
NSArray *scope(NSData *d) { return sorted(kinds(decode(d)).allObjects); }
static NSData *packet(Obj request, bool share, size_t bytes, size_t nodes) {
  NSData *name = encode(S(@"UBXFileExchange:UBX"));
  for (int pad = 0; pad < 4; pad++) {
    setSlot(request, @"transportPadding", @{
      @"t" : @"binary",
      @"c" : S(@"binary"),
      @"v" : hex([NSData dataWithBytes:"\0\0\0" length:pad])
    });
    NSData *args = encode(A(@[ request ]), share ? 2 : 0, bytes, nodes);
    if ((name.length + args.length) % 4 == 0) {
      auto d = [name mutableCopy];
      [d appendData:args];
      return d;
    }
  }
  throw Error(@"Dock call alignment");
}
#ifdef UBX_NATIVE_TEST
NSData *dock(NSData *d) {
  Obj root = decode(d);
  if (!isSnapshot(root))
    return [NSData data];
  encode(root);
  auto clear = list();
  for (NSString *k in scope(d))
    [clear addObject:S(k)];
  Obj req = F(@[
    @[ @"protocol", I(1) ], @[ @"action", S(@"archiveImport") ],
    @[ @"kind", slot(root, @"applications")[@"v"][0] ], @[ @"offset", I(0) ],
    @[ @"replacementConfirmed", B(true) ], @[ @"clearKinds", A(clear) ],
    @[
      @"transportPadding", @{@"t" : @"binary", @"c" : S(@"binary"), @"v" : @""}
    ],
    @[ @"bundle", root ]
  ]);
  return packet(req, true, snapshotBytes + 4096, snapshotNodes + 512);
}
#endif
// Split roots on the Mac. Connected native identities travel together, so a
// birthday link or a series/exception graph never becomes a dangling alias.
NSArray *streamRecords(Obj f, bool splitTopics) {
  auto out=list();NSString *kind=symText(slot(f,@"kind"));
  if(eq(slot(f,@"action"),S(@"import"))) {
    if(eq(kind,@"notes"))return @[@{@"file":f,@"title":slot(f,@"name")[@"v"]?:@"Notes",@"source":@"note"}];
    NSArray *rows=csvRead(gbDecode(unhex(slot(f,@"bytes")[@"v"])));
    need(rows.count&&[rows[0] isEqual:@[@"schema",@"record",@"field",@"index",@"label",@"value"]],@"snapshot CSV header");
    auto ids=list();auto groups=dict();
    for(NSUInteger i=1;i<rows.count;i++) {
      NSArray *r=rows[i];need(r.count==6,@"snapshot CSV columns");
      if(!groups[r[1]]){groups[r[1]]=list();[ids addObject:r[1]];}
      [groups[r[1]] addObject:r];
    }
    for(NSString *key in ids) {
      auto part=[NSMutableArray arrayWithObject:rows[0]];[part addObjectsFromArray:groups[key]];
      NSString *title=nil,*first=@"",*last=@"";for(NSArray *r in groups[key]){if(eq(r[2],@"first"))first=r[5];if(eq(r[2],@"last"))last=r[5];if(!title&&contains(@[@"title",@"company"],r[2])&&[r[5] length])title=r[5];}
      if(eq(kind,@"names")&&(first.length||last.length))title=[last stringByAppendingString:first];if(!title.length)title=key;
      [out addObject:@{@"file":F(@[@[@"action",S(@"import")],@[@"kind",S(kind)],@[@"bytes",@{@"t":@"binary",@"c":S(@"binary"),@"v":hex(gbEncode(csvWrite(part)))}]]),@"title":title,@"source":key}];
    }return out;
  }
  Obj b=slot(f,@"bundle");NSArray *records=slot(b,@"records")[@"v"],*roots=slot(b,@"roots")[@"v"];
  auto groups=list();
  for(Obj root in roots) {
    auto reachable=[NSMutableSet set];std::function<void(Obj)> visit;
    std::function<void(NSUInteger)> add=[&](NSUInteger i){need(i<records.count,@"snapshot link range");if([reachable containsObject:@(i)])return;[reachable addObject:@(i)];visit(slot(records[i],@"entry"));};
    visit=[&](Obj n){if(eq(n[@"t"],@"frame")){if(eq(slot(n,@"class"),S(@"ubx.link"))){add((NSUInteger)iv(slot(n,@"target")[@"v"]));return;}for(NSArray *p in n[@"v"])visit(p[1]);}else if(eq(n[@"t"],@"array"))for(Obj v in n[@"v"])visit(v);};
    add((NSUInteger)iv(root[@"v"]));auto selected=[NSMutableArray arrayWithObject:root];
    // Merge overlapping dependency closures to avoid importing shared nodes twice.
    for(NSInteger i=groups.count-1;i>=0;i--){Obj g=groups[i];if([reachable intersectsSet:g[@"nodes"]]){[reachable unionSet:g[@"nodes"]];[selected addObjectsFromArray:g[@"roots"]];[groups removeObjectAtIndex:i];i=groups.count;}}
    [groups addObject:@{@"nodes":reachable,@"roots":selected}];
  }
  for(Obj g in groups) {
    NSArray *indexes=sorted([g[@"nodes"] allObjects]);auto map=dict();auto nodes=list(), selected=list();
    for(NSUInteger i=0;i<indexes.count;i++)map[indexes[i]]=I(i);
    std::function<Obj(Obj)> remap=[&](Obj n)->Obj{
      if(eq(n[@"t"],@"frame")){auto pairs=list();for(NSArray *p in n[@"v"])[pairs addObject:@[p[0],remap(p[1])]];Obj v=@{@"t":@"frame",@"v":pairs};if(eq(slot(v,@"class"),S(@"ubx.link")))setSlot(v,@"target",map[slot(n,@"target")[@"v"]]);return v;}
      if(eq(n[@"t"],@"array")){auto a=list();for(Obj v in n[@"v"])[a addObject:remap(v)];return @{@"t":@"array",@"c":n[@"c"],@"v":a};}return n;
    };
    for(NSNumber *i in indexes){Obj node=remap(records[i.unsignedIntegerValue]);setSlot(node,@"key",map[i]);[nodes addObject:node];}
    for(Obj r in g[@"roots"])[selected addObject:map[r[@"v"]]];
    Obj entry=slot(nodes[[selected[0][@"v"] unsignedIntegerValue]],@"entry");NSString *title=nil;
    for(NSString *k in @[@"mtgText",@"text",@"sorton",@"company"])if(eq(slot(entry,k)[@"t"],@"string")&&[slot(entry,k)[@"v"] length]){title=slot(entry,k)[@"v"];break;}
    if(eq(kind,@"names")){Obj name=slot(entry,@"name");if(!eq(name[@"t"],@"frame"))name=F(@[]);NSString *first=eq(slot(name,@"first")[@"t"],@"string")?slot(name,@"first")[@"v"]:@"",*last=eq(slot(name,@"last")[@"t"],@"string")?slot(name,@"last")[@"v"]:@"";NSString *full=[last stringByAppendingString:first];if(full.length)title=full;}
    if(!title.length)title=format(@"%@ #%@",kind,g[@"roots"][0][@"v"]);
    auto makeFile=[&](NSArray *ns,NSArray *rs)->Obj{return F(@[@[@"action",S(@"archiveImport")],@[@"kind",S(kind)],@[@"bundle",F(@[@[@"format",slot(b,@"format")],@[@"records",A(ns)],@[@"roots",A(rs)],@[@"folders",slot(b,@"folders")]])]]);};
    // Native To Do stores many unrelated tasks in a day container. Send one
    // topic at a time; the existing native importer merges into that day.
    NSArray *topics=slot(entry,@"topics")[@"v"];
    if(splitTopics&&eq(kind,@"todos")&&nodes.count==1&&iv(slot(entry,@"date")[@"v"])>0&&topics.count>1) {
      NSUInteger j=0;for(Obj topic in topics){Obj n=remap(nodes[0]);setSlot(slot(n,@"entry"),@"topics",A(@[topic]));[out addObject:@{@"file":makeFile(@[n],@[I(0)]),@"title":slot(topic,@"text")[@"v"]?:@"",@"source":format(@"%@/%lu",g[@"roots"][0][@"v"],(unsigned long)j++)}];}
    }else [out addObject:@{@"file":makeFile(nodes,selected),@"title":title?:@"",@"source":[g[@"roots"][0][@"v"] description]}];
  }return out;
}
} // namespace ubx
