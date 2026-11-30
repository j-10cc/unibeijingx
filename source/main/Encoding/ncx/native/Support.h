// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import <Foundation/Foundation.h>
#include <functional>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

namespace ubx {
using Obj = id;
struct Error : std::runtime_error {
  __strong NSString *code;
  int httpStatus;
  Error(NSString *message, NSString *kind = @"validation", int status = 0)
      : std::runtime_error(message.UTF8String ?: "Invalid data"), code(kind),
        httpStatus(status) {}
};
inline void need(bool ok, NSString *message, NSString *code = @"validation") {
  if (!ok)
    throw Error(message, code);
}
inline bool obj(Obj x) { return [x isKindOfClass:NSDictionary.class]; }
inline bool arr(Obj x) { return [x isKindOfClass:NSArray.class]; }
inline bool str(Obj x) { return [x isKindOfClass:NSString.class]; }
bool bigInteger(Obj value);
inline bool number(Obj x) {
  return [x isKindOfClass:NSNumber.class] || bigInteger(x);
}
inline bool boolean(Obj x) {
  return x == (__bridge id)kCFBooleanTrue || x == (__bridge id)kCFBooleanFalse;
}
inline bool isTrue(Obj x) { return boolean(x) && [x boolValue]; }
inline bool integer(Obj x) {
  return number(x) && !boolean(x) && strchr("cCsSiIlLqQ", [x objCType][0]);
}
inline Obj null() { return NSNull.null; }
inline bool none(Obj x) { return !x || x == NSNull.null; }
inline bool truth(Obj x) {
  if (none(x))
    return false;
  if (number(x))
    return [x doubleValue] != 0;
  if ([x respondsToSelector:@selector(length)])
    return [x length] > 0;
  if ([x respondsToSelector:@selector(count)])
    return [x count] > 0;
  return true;
}
inline NSString *string(Obj x) {
  need(str(x), @"text required");
  return x;
}
inline NSArray *array(Obj x) {
  need(arr(x), @"array required");
  return x;
}
inline NSDictionary *object(Obj x) {
  need(obj(x), @"record required");
  return x;
}
inline Obj get(Obj x, NSString *key, Obj fallback = nil) {
  Obj v = obj(x) ? x[key] : nil;
  return v ?: fallback;
}
inline bool eq(Obj a, Obj b) { return a == b || [a isEqual:b]; }
inline bool has(Obj x, NSString *key) { return obj(x) && x[key] != nil; }
inline NSString *sget(Obj x, NSString *key, NSString *fallback = @"") {
  Obj v = get(x, key);
  return none(v) ? fallback : string(v);
}
inline long long iv(Obj x) {
  need(integer(x), @"integer required");
  if (bigInteger(x))
    throw Error(@"integer range");
  return [x longLongValue];
}
NSMutableDictionary *dict();
inline NSMutableArray *list() { return [NSMutableArray array]; }
inline bool contains(NSArray *a, Obj x) { return x && [a containsObject:x]; }
inline NSArray *words(NSString *s) {
  return [s componentsSeparatedByString:@" "];
}
inline bool keys(Obj x, NSArray *allowed, bool exact = false) {
  if (!obj(x))
    return false;
  NSSet *a = [NSSet setWithArray:allowed];
  return [[NSSet setWithArray:[x allKeys]] isSubsetOfSet:a] &&
         (!exact || [x count] == a.count);
}
Obj copy(Obj value);
Obj json(NSData *data);
NSData *jsonData(Obj value, bool sort = false, bool ascii = false);
NSString *jsonText(Obj value, bool sort = false, bool ascii = false);
NSData *unhex(Obj text);
NSString *hex(NSData *data);
NSString *sha256(NSData *data);
NSData *utf16(NSString *text, bool terminal = false);
NSString *fromUTF16(NSData *data);
NSData *gbEncode(NSString *text);
NSString *gbDecode(NSData *data);
NSArray *csvRead(NSString *text);
NSString *csvWrite(NSArray *rows);
void atomicWrite(NSString *path, NSData *data);
NSArray *sorted(NSArray *values);
NSString *format(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
size_t chars(NSString *text);
NSString *prefix(NSString *text, size_t count);
constexpr size_t ordinaryBytes = 262144, snapshotBytes = 1048576,
                 ordinaryNodes = 16000, snapshotNodes = 64000;
Obj S(NSString *text);
Obj I(long long value);
Obj T(NSString *text, NSString *cls = nil);
Obj B(bool value);
Obj A(NSArray *values);
Obj F(NSArray *pairs);
Obj slot(Obj frame, NSString *key);
void setSlot(Obj frame, NSString *key, Obj value);
NSDictionary *slots(Obj frame);
bool isSnapshot(Obj node);
void walk(Obj node, const std::function<void(Obj)> &fn);
void validate(Obj node, size_t nodeLimit = 0);
Obj decode(NSData *data);
NSData *encode(Obj node, int shared = 0, size_t byteLimit = 0,
               size_t nodeLimit = 0);
NSData *pack(NSData *data, Obj report = nil);
NSData *unpack(NSData *data);
Obj report(NSData *data);
NSArray *scope(NSData *data);
#ifdef UBX_NATIVE_TEST
// Historical whole-snapshot protocol oracle, never a product entry point.
NSData *dock(NSData *data);
#endif
NSArray *streamRecords(Obj file, bool splitTopics = true);
NSData *buildSnapshot(Obj input, Obj *manifest = nullptr);
NSString *nativeText(Obj text);
Obj validateRecord(Obj record);
NSData *online(NSString *operation, NSData *input, NSString *notice);
} // namespace ubx

namespace ubx { Obj projectNativeRecord(Obj record, NSString *app, Obj profile); }
namespace ubx {
NSString *standardSourceNamespace(Obj source, NSString *app);
NSString *standardSourceUIDKey(Obj source, NSString *app, NSString *collection, NSString *identifier);
Obj fetchStandardSnapshot(Obj profile);
void writeStandardFiles(Obj snapshot, NSString *destination);
NSData *nativeStandardPart(Obj request);
}
