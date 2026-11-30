// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
static inline NSURL *UBXConnectionSettingsURL(void) {
  return [NSURL
      fileURLWithPath:[NSHomeDirectory()
                          stringByAppendingPathComponent:
                              @"Library/Application "
                              @"Support/UniBeijingX/Connection/settings.json"]];
}
static inline NSDictionary *UBXDefaultConnectionSettings(void) {
  return @{
    @"schema" : @"ubx.connection/1",
    @"mode" : @"einstein",
    @"serialPort" : @3679,
    @"ncxPort" : @13679,
    @"autoStart" : @NO
  };
}
static inline BOOL UBXPortValue(id v) {
  return [v isKindOfClass:NSNumber.class] &&
         CFGetTypeID((__bridge CFTypeRef)v) != CFBooleanGetTypeID() &&
         [v doubleValue] == [v integerValue] && [v integerValue] >= 1024 &&
         [v integerValue] <= 65535;
}
static inline BOOL UBXValidConnectionSettings(id v) {
  if (![v isKindOfClass:NSDictionary.class] || [v count] != 6)
    return NO;
  return [v[@"schema"] isEqual:@"ubx.connection/1"] &&
         [@[ @"einstein", @"direct" ] containsObject:v[@"mode"]] &&
         UBXPortValue(v[@"serialPort"]) && UBXPortValue(v[@"ncxPort"]) &&
         ([v[@"mode"] isEqual:@"direct"] ||
          ![v[@"serialPort"] isEqual:v[@"ncxPort"]]) &&
         (v[@"autoStart"] == (__bridge id)kCFBooleanTrue ||
          v[@"autoStart"] == (__bridge id)kCFBooleanFalse) &&
         [v[@"revision"] isEqual:@1];
}
static inline NSDictionary *UBXReadConnectionSettings(NSString **message) {
  NSMutableDictionary *fallback = [UBXDefaultConnectionSettings() mutableCopy];
  fallback[@"revision"] = @1;
  // Bound startup I/O before allocating data; a misplaced FIFO/symlink must
  // never block application launch. Avoid Foundation's legacy-host reader.
  int fd = open(UBXConnectionSettingsURL().fileSystemRepresentation,
                O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0 && errno == ENOENT)
    return fallback;
  unsigned char bytes[8193];
  size_t used = 0;
  BOOL valid = NO;
  if (fd >= 0) {
    struct stat st;
    valid = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size >= 0 &&
            st.st_size <= 8192;
    while (valid && used < sizeof(bytes)) {
      ssize_t n = read(fd, bytes + used, sizeof(bytes) - used);
      if (n == 0)
        break;
      if (n < 0) {
        if (errno == EINTR)
          continue;
        valid = NO;
        break;
      }
      used += (size_t)n;
    }
    close(fd);
  }
  NSData *data =
      valid && used <= 8192 ? [NSData dataWithBytes:bytes length:used] : nil;
  NSDictionary *v = data && data.length <= 8192
                        ? [NSJSONSerialization JSONObjectWithData:data
                                                          options:0
                                                            error:NULL]
                        : nil;
  if (!UBXValidConnectionSettings(v)) {
    if (message)
      *message = @"连接设置无效，当前使用默认端口；请重新保存设置。";
    return fallback;
  }
  return v;
}
static inline BOOL UBXWriteConnectionSettings(NSDictionary *v,
                                              NSError **error) {
  if (!UBXValidConnectionSettings(v)) {
    if (error)
      *error = [NSError errorWithDomain:@"UniBeijingX"
                                   code:1
                               userInfo:@{
                                 NSLocalizedDescriptionKey :
                                     @"请选择不同的端口（1024–65535）。"
                               }];
    return NO;
  }
  NSURL *url = UBXConnectionSettingsURL();
  NSFileManager *fm = NSFileManager.defaultManager;
  struct stat existing;
  if (lstat(url.fileSystemRepresentation, &existing) == 0 &&
      !S_ISREG(existing.st_mode)) {
    if (error)
      *error = [NSError
          errorWithDomain:@"UniBeijingX"
                     code:2
                 userInfo:@{
                   NSLocalizedDescriptionKey :
                       @"连接设置路径不是普通文件，请先移走该文件或链接。"
                 }];
    return NO;
  }
  if (![fm createDirectoryAtURL:url.URLByDeletingLastPathComponent
          withIntermediateDirectories:YES
                           attributes:@{
                             NSFilePosixPermissions : @0700
                           }
                                error:error])
    return NO;
  NSData *data =
      [NSJSONSerialization dataWithJSONObject:v
                                      options:NSJSONWritingPrettyPrinted
                                        error:error];
  if (!data || ![data writeToURL:url options:NSDataWritingAtomic error:error])
    return NO;
  return [fm setAttributes:@{
    NSFilePosixPermissions : @0600
  }
              ofItemAtPath:url.path
                     error:error];
}
