// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "InstallerCore.h"
#import <CommonCrypto/CommonDigest.h>
#include <mach-o/loader.h>
#include <stdexcept>
#include <stdio.h>
#include <sys/stat.h>
static void need(BOOL ok, NSString *message) {
  if (!ok)
    throw std::runtime_error(message.UTF8String ?: "Installation failed");
}
static void result(BOOL ok, NSError *error) {
  need(ok, error.localizedDescription ?: @"文件操作未完成。");
}
static NSError *failure(const std::exception &e) {
  return [NSError errorWithDomain:@"UniBeijingX.Install"
                             code:1
                         userInfo:@{
                           NSLocalizedDescriptionKey :
                                   [NSString stringWithUTF8String:e.what()]
                               ?: @"安装未完成。"
                         }];
}
static NSDictionary *info(NSURL *app) {
  return [NSDictionary
      dictionaryWithContentsOfURL:
          [app URLByAppendingPathComponent:@"Contents/Info.plist"]];
}
static NSString *digest(NSData *d) {
  unsigned char h[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(d.bytes, (CC_LONG)d.length, h);
  NSMutableString *s = [NSMutableString new];
  for (unsigned char c : h)
    [s appendFormat:@"%02x", c];
  return s;
}
static NSString *fileDigest(NSURL *u) {
  NSData *d = [NSData dataWithContentsOfURL:u
                                    options:NSDataReadingMappedIfSafe
                                      error:NULL];
  need(d != nil, @"无法读取安装组件。");
  return digest(d);
}
static void command(NSString *path, NSArray *arguments) {
  NSTask *t = [NSTask new];
  t.executableURL = [NSURL fileURLWithPath:path];
  t.arguments = arguments;
  NSPipe *p = [NSPipe pipe];
  t.standardError = p;
  t.standardOutput = [NSFileHandle fileHandleWithNullDevice];
  NSError *e = nil;
  result([t launchAndReturnError:&e], e);
  NSData *d = [p.fileHandleForReading readDataToEndOfFile];
  [t waitUntilExit];
  need(t.terminationStatus == 0,
       [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]
           ?: @"签名校验失败。");
}
static uint32_t word(NSData *d, NSUInteger off) {
  need(off <= d.length && d.length - off >= 4, @"无效的 Mach-O 文件。");
  uint32_t n;
  memcpy(&n, (const char *)d.bytes + off, 4);
  return n;
}
NSData *UBXPatchedExecutable(NSData *input, NSError **error) {
  try {
    need(input.length >= 32 && word(input, 0) == MH_MAGIC_64 &&
             word(input, 4) == CPU_TYPE_X86_64 && word(input, 12) == MH_EXECUTE,
         @"仅支持当前已验收的 Intel NCX 3.0.2 可执行文件。");
    uint32_t count = word(input, 16), bytes = word(input, 20);
    need(bytes <= input.length - 32 && count <= bytes / 8,
         @"无效的 Mach-O 加载命令。");
    NSUInteger offset = 32, end = 32 + bytes, first = input.length;
    BOOL installed = NO;
    NSString *path = @"@executable_path/../Frameworks/UBXNCXBootstrap.dylib";
    NSData *name = [path dataUsingEncoding:NSUTF8StringEncoding];
    for (uint32_t i = 0; i < count; i++) {
      need(offset <= end && end - offset >= 8, @"无效的 Mach-O 加载命令。");
      uint32_t cmd = word(input, offset), size = word(input, offset + 4);
      need(size >= 8 && size <= end - offset, @"无效的 Mach-O 加载命令。");
      if (cmd == LC_LOAD_DYLIB) {
        need(size >= 24, @"无效的动态库加载命令。");
        uint32_t pos = word(input, offset + 8);
        need(pos >= 24 && pos < size, @"无效的动态库路径。");
        const char *p = (const char *)input.bytes + offset + pos;
        const char *zero = (const char *)memchr(p, 0, size - pos);
        need(zero != nullptr, @"动态库路径未终止。");
        if ((size_t)(zero - p) == name.length &&
            memcmp(p, name.bytes, name.length) == 0)
          installed = YES;
      }
      if (cmd == LC_SEGMENT_64) {
        need(size >= 72, @"无效的 Mach-O 段。");
        uint32_t n = word(input, offset + 64);
        need(n <= (size - 72) / 80, @"无效的 Mach-O 节。");
        for (uint32_t j = 0; j < n; j++) {
          uint32_t file = word(input, offset + 72 + j * 80 + 48);
          if (file)
            first = MIN(first, file);
        }
      }
      offset += size;
    }
    need(offset == end, @"Mach-O 头部长度不一致。");
    if (installed)
      return input;
    NSUInteger size = (24 + name.length + 1 + 7) & ~7;
    need(first >= end && size <= first - end && size <= input.length - end,
         @"NCX 头部没有足够空间；原版不会被修改。");
    const unsigned char *raw = (const unsigned char *)input.bytes;
    for (NSUInteger i = end; i < end + size; i++)
      need(raw[i] == 0, @"NCX 头部填充不是空白；原版不会被修改。");
    NSMutableData *out = [input mutableCopy];
    struct dylib_command load{};
    load.cmd = LC_LOAD_DYLIB;
    load.cmdsize = (uint32_t)size;
    load.dylib.name.offset = 24;
    [out replaceBytesInRange:NSMakeRange(end, 24) withBytes:&load];
    [out replaceBytesInRange:NSMakeRange(end + 24, name.length)
                   withBytes:name.bytes];
    count++;
    bytes += (uint32_t)size;
    [out replaceBytesInRange:NSMakeRange(16, 4) withBytes:&count];
    [out replaceBytesInRange:NSMakeRange(20, 4) withBytes:&bytes];
    return out;
  } catch (const std::exception &e) {
    if (error)
      *error = failure(e);
    return nil;
  }
}
BOOL UBXManagedCopy(NSURL *app) {
  NSDictionary *i = info(app);
  return [i[@"CFBundleIdentifier"] isEqual:@"org.unibeijingx.ncx.staged"] &&
         [i[@"UBXManagedCopyRevision"] isEqual:@2];
}
NSArray<NSURL *> *UBXConflictingUserPlugins(void) {
  NSMutableArray *a = [NSMutableArray new];
  for (NSString *base in @[
         [NSHomeDirectory()
             stringByAppendingPathComponent:@"Library/Application Support"],
         @"/Library/Application Support"
       ]) {
    NSURL *folder = [NSURL
        fileURLWithPath:
            [base stringByAppendingPathComponent:@"Newton Connection/PlugIns"]];
    for (NSURL *url in
         [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder
                                     includingPropertiesForKeys:nil
                                                        options:0
                                                          error:NULL]) {
      NSDictionary *i = info(url);
      if ([i[@"CFBundleIdentifier"] isEqual:@"org.unibeijingx.ncx.gb2312"] ||
          [url.lastPathComponent isEqual:@"UniBeijingXGB2312.bundle"])
        [a addObject:url];
    }
  }
  return a;
}
static BOOL exists(NSURL *u) {
  struct stat st;
  return lstat(u.fileSystemRepresentation, &st) == 0;
}
static BOOL within(NSURL *child, NSURL *parent) {
  NSString *c = child.URLByResolvingSymlinksInPath.URLByStandardizingPath.path,
           *p = parent.URLByResolvingSymlinksInPath.URLByStandardizingPath.path;
  return [c isEqual:p] || [c hasPrefix:[p stringByAppendingString:@"/"]];
}
static void validateSourceFiles(NSURL *source) {
  NSDictionary *expected = UBXNCXSourceManifest();
  NSMutableSet *files = [NSMutableSet new], *links = [NSMutableSet new];
  NSDirectoryEnumerator *entries =
      [NSFileManager.defaultManager enumeratorAtURL:source
                         includingPropertiesForKeys:nil
                                            options:0
                                       errorHandler:nil];
  for (NSURL *u in entries) {
    NSString *relative = [u.path substringFromIndex:source.path.length + 1];
    if ([u.lastPathComponent isEqual:@".DS_Store"])
      continue;
    struct stat st;
    need(lstat(u.fileSystemRepresentation, &st) == 0, @"无法检查 NCX 文件。");
    if (S_ISLNK(st.st_mode)) {
      NSString *target =
          [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:u.path
                                                                  error:NULL];
      need([expected[@"symlinks"][relative] isEqual:target],
           @"NCX 符号链接不匹配已验收版本。");
      [links addObject:relative];
    } else if (S_ISREG(st.st_mode)) {
      need([expected[@"files"][relative] isEqual:fileDigest(u)],
           @"NCX 文件不匹配已验收的 3.0.2（67）原版；不会修改它。");
      [files addObject:relative];
    } else
      need(S_ISDIR(st.st_mode), @"NCX 中含有无效文件类型。");
  }
  need([files isEqual:[NSSet setWithArray:[expected[@"files"] allKeys]]] &&
           [links isEqual:[NSSet setWithArray:[expected[@"symlinks"] allKeys]]],
       @"NCX 原版文件不完整。");
}
NSDictionary *UBXInspectNCX(NSURL *source, NSError **error) {
  try {
    NSDictionary *i = info(source);
    need([source.pathExtension.lowercaseString isEqual:@"app"] &&
             [i[@"CFBundleIdentifier"] isEqual:@"com.newton.connection"] &&
             [i[@"CFBundleShortVersionString"] isEqual:@"3.0.2"] &&
             [i[@"CFBundleVersion"] isEqual:@"67"],
         @"请选择已有的官方 NCX 3.0.2（67）；不使用已改装副本作为原件。");
    NSString *exe = i[@"CFBundleExecutable"];
    need([exe isKindOfClass:NSString.class] && exe.length &&
             [exe.lastPathComponent isEqual:exe],
         @"NCX 可执行文件名无效。");
    NSURL *binary = [source
              URLByAppendingPathComponent:[@"Contents/MacOS/"
                                              stringByAppendingString:exe]],
          *framework =
              [source URLByAppendingPathComponent:
                          @"Contents/Frameworks/Newton.framework/Newton"];
    need(within(binary, source) && within(framework, source) &&
             exists(framework),
         @"NCX 或 Newton.framework 不完整，或引用了应用外部文件。");
    NSData *d = [NSData dataWithContentsOfURL:binary
                                      options:NSDataReadingMappedIfSafe
                                        error:NULL];
    NSError *e = nil;
    result(UBXPatchedExecutable(d, &e) != nil, e);
    validateSourceFiles(source);
    return @{
      @"version" : i[@"CFBundleShortVersionString"],
      @"build" : i[@"CFBundleVersion"],
      @"executable" : exe,
      @"sha256" : digest(d)
    };
  } catch (const std::exception &e) {
    if (error)
      *error = failure(e);
    return nil;
  }
}
static void checkPayload(NSURL *payload) {
  NSDictionary *manifest =
      [NSDictionary dictionaryWithContentsOfURL:
                        [payload URLByAppendingPathComponent:@"payload.plist"]];
  need([manifest[@"schema"] isEqual:@"ubx.delivery/1"] &&
           [manifest[@"files"] isKindOfClass:NSDictionary.class],
       @"安装器的组件清单无效。");
  NSMutableSet *actual = [NSMutableSet new];
  NSDirectoryEnumerator *entries =
      [NSFileManager.defaultManager enumeratorAtURL:payload
                         includingPropertiesForKeys:nil
                                            options:0
                                       errorHandler:nil];
  for (NSURL *u in entries) {
    struct stat st;
    need(lstat(u.fileSystemRepresentation, &st) == 0 && !S_ISLNK(st.st_mode),
         @"安装组件不能是符号链接。");
    if (!S_ISREG(st.st_mode))
      continue;
    NSString *relative = [u.path substringFromIndex:payload.path.length + 1];
    if ([relative isEqual:@"payload.plist"])
      continue;
    need(![@[ @"py", @"pyc", @"pyo", @"command" ]
             containsObject:u.pathExtension.lowercaseString],
         @"安装器包含禁止交付的脚本。");
    need([manifest[@"files"][relative] isEqual:fileDigest(u)],
         @"安装组件校验失败，请重新获取安装器。");
    [actual addObject:relative];
  }
  need([actual isEqual:[NSSet setWithArray:[manifest[@"files"] allKeys]]],
       @"安装组件缺失。");
  for (NSString *required in @[
         @"UniBeijingXGB2312.bundle/Contents/MacOS/UniBeijingXGB2312",
         @"UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend",
         @"UniBeijingXGB2312.bundle/Contents/Resources/Encoding.pkg",
         @"UBXNCXBootstrap.dylib", @"UBXRestart"
       ])
    need([actual containsObject:required], @"配套原生组件不完整。");
}
BOOL UBXInstallNCX(NSURL *source, NSURL *destination, NSURL *payload,
                   BOOL updating, NSError **error) {
  NSURL *staging = nil;
  BOOL committed = NO;
  try {
    NSError *e = nil;
    NSDictionary *original = UBXInspectNCX(source, &e);
    result(original != nil, e);
    checkPayload(payload);
    need([destination.pathExtension.lowercaseString isEqual:@"app"] &&
             !within(destination, source) && !within(source, destination),
         @"目标必须是原版以外的独立 .app 路径。");
    need(!UBXConflictingUserPlugins().count,
         @"用户或系统插件目录有旧版 UniBeijingX "
         @"插件。请移走旧插件后重试，避免混载；安装器不会自动删除它。");
    BOOL existed = exists(destination);
    struct stat previous{};
    if (existed)
      need(lstat(destination.fileSystemRepresentation, &previous) == 0 &&
               !S_ISLNK(previous.st_mode),
           @"目标不能是符号链接。");
    need(!existed || (updating && UBXManagedCopy(destination)),
         @"目标已经存在；只允许明确更新本安装器生成的副本。");
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace
             .runningApplications)
      need(!a.bundleURL || !within(a.bundleURL, destination),
           @"请先退出目标 NCX 副本再更新；原版无需退出。");
    NSFileManager *fm = NSFileManager.defaultManager;
    result([fm createDirectoryAtURL:destination.URLByDeletingLastPathComponent
               withIntermediateDirectories:YES
                                attributes:nil
                                     error:&e],
           e);
    staging = [destination.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:[NSString
                                        stringWithFormat:@".UBX-install-%@.app",
                                                         NSUUID.UUID
                                                             .UUIDString]];
    result([fm copyItemAtURL:source toURL:staging error:&e], e);
    validateSourceFiles(staging);
    NSMutableDictionary *i = [info(staging) mutableCopy];
    i[@"CFBundleIdentifier"] = @"org.unibeijingx.ncx.staged";
    i[@"CFBundleDisplayName"] = @"NCX GB2312";
    i[@"UBXManagedCopyRevision"] = @2;
    i[@"UBXDeliveryVersion"] = info([payload URLByAppendingPathComponent:@"UniBeijingXGB2312.bundle"])[@"CFBundleShortVersionString"];
    i[@"UBXOriginalExecutableSHA256"] = original[@"sha256"];
    for (NSString *k in [i allKeys])
      if ([k hasPrefix:@"SU"])
        [i removeObjectForKey:k]; // Disable upstream updates for this managed
                                  // copy.
    result([i writeToURL:[staging
                             URLByAppendingPathComponent:@"Contents/Info.plist"]
                   error:&e],
           e);
    NSURL *plugins = [staging URLByAppendingPathComponent:@"Contents/PlugIns"];
    result([fm createDirectoryAtURL:plugins
               withIntermediateDirectories:YES
                                attributes:nil
                                     error:&e],
           e);
    for (NSURL *u in [fm contentsOfDirectoryAtURL:plugins
                       includingPropertiesForKeys:nil
                                          options:0
                                            error:NULL])
      if ([info(u)[@"CFBundleIdentifier"]
              isEqual:@"org.unibeijingx.ncx.gb2312"])
        result([fm removeItemAtURL:u error:&e], e);
    NSURL *newBundle =
        [plugins URLByAppendingPathComponent:@"UniBeijingXGB2312.bundle"];
    if (exists(newBundle))
      result([fm removeItemAtURL:newBundle error:&e], e);
    result([fm copyItemAtURL:[payload URLByAppendingPathComponent:
                                          @"UniBeijingXGB2312.bundle"]
                       toURL:newBundle
                       error:&e],
           e);
    for (NSString *n in @[ @"UBXNCXBootstrap.dylib", @"UBXRestart" ]) {
      NSURL *u = [staging
          URLByAppendingPathComponent:[n hasSuffix:@"dylib"]
                                          ? [@"Contents/Frameworks/"
                                                stringByAppendingString:n]
                                          : [@"Contents/Helpers/"
                                                stringByAppendingString:n]];
      result([fm createDirectoryAtURL:u.URLByDeletingLastPathComponent
                 withIntermediateDirectories:YES
                                  attributes:nil
                                       error:&e],
             e);
      if (exists(u))
        result([fm removeItemAtURL:u error:&e], e);
      result([fm copyItemAtURL:[payload URLByAppendingPathComponent:n]
                         toURL:u
                         error:&e],
             e);
      result([fm setAttributes:@{
               NSFilePosixPermissions : @0755
             }
                  ofItemAtPath:u.path
                         error:&e],
             e);
    }
    for (NSString *n in @[
           @"Contents/MacOS/UniBeijingXGB2312", @"Contents/Helpers/UBXBackend"
         ])
      result([fm setAttributes:@{
               NSFilePosixPermissions : @0755
             }
                  ofItemAtPath:[newBundle URLByAppendingPathComponent:n].path
                         error:&e],
             e);
    NSURL *exe =
        [staging URLByAppendingPathComponent:
                     [@"Contents/MacOS/"
                         stringByAppendingString:original[@"executable"]]];
    NSData *patched =
        UBXPatchedExecutable([NSData dataWithContentsOfURL:exe], &e);
    result(patched != nil, e);
    result([patched writeToURL:exe options:NSDataWritingAtomic error:&e], e);
    result([fm setAttributes:@{
             NSFilePosixPermissions : @0755
           }
                ofItemAtPath:exe.path
                       error:&e],
           e);
    // Our nested code is signed inside out. The local host copy is ad-hoc;
    // Developer ID / quarantine acceptance is a later release gate.
    for (NSString *n in @[ @"Contents/Helpers/UBXBackend", @"" ])
      command(@"/usr/bin/codesign", @[
        @"--force", @"--sign", @"-",
        n.length ? [newBundle URLByAppendingPathComponent:n].path
                 : newBundle.path
      ]);
    command(@"/usr/bin/codesign", @[
      @"--force", @"--sign", @"-",
      [staging URLByAppendingPathComponent:@"Contents/Helpers/UBXRestart"].path
    ]);
    command(@"/usr/bin/codesign", @[
      @"--force", @"--sign", @"-",
      [staging URLByAppendingPathComponent:
                   @"Contents/Frameworks/UBXNCXBootstrap.dylib"]
          .path
    ]);
    NSMutableArray<NSURL *> *nested = [NSMutableArray new];
    for (NSURL *u in [fm enumeratorAtURL:staging
              includingPropertiesForKeys:nil
                                 options:0
                            errorHandler:nil]) {
      struct stat st;
      if (lstat(u.fileSystemRepresentation, &st) != 0)
        continue;
      BOOL code = S_ISDIR(st.st_mode) && [@[
                    @"framework", @"plugin", @"app", @"bundle", @"xpc",
                    @"mdimporter", @"qlgenerator"
                  ] containsObject:u.pathExtension.lowercaseString];
      if (S_ISREG(st.st_mode)) {
        NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:u
                                                                 error:NULL];
        NSData *head = [file readDataOfLength:4];
        [file closeFile];
        if (head.length == 4) {
          uint32_t magic = word(head, 0);
          code = magic == MH_MAGIC || magic == MH_MAGIC_64 ||
                 magic == MH_CIGAM || magic == MH_CIGAM_64 ||
                 magic == 0xcafebabe || magic == 0xbebafeca;
        }
      }
      if (code)
        [nested addObject:u];
    }
    NSMutableSet<NSString *> *primary =
        [NSMutableSet setWithObject:exe.URLByResolvingSymlinksInPath.path];
    for (NSURL *u in nested) {
      struct stat st;
      if (lstat(u.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode))
        continue;
      BOOL framework = [u.pathExtension.lowercaseString isEqual:@"framework"];
      NSDictionary *metadata =
          framework
              ? [NSDictionary
                    dictionaryWithContentsOfURL:
                        [u URLByAppendingPathComponent:@"Resources/Info.plist"]]
              : info(u);
      NSString *name = metadata[@"CFBundleExecutable"];
      if ([name isKindOfClass:NSString.class])
        [primary
            addObject:[u URLByAppendingPathComponent:
                              framework ? name
                                        : [@"Contents/MacOS/"
                                              stringByAppendingString:name]]
                          .URLByResolvingSymlinksInPath.path];
    }
    [nested filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(
                                                  NSURL *u,
                                                  NSDictionary *bindings) {
              return ![primary
                  containsObject:u.URLByResolvingSymlinksInPath.path];
            }]];
    [nested sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
      return a.path.length > b.path.length   ? NSOrderedAscending
             : a.path.length < b.path.length ? NSOrderedDescending
                                             : [a.path compare:b.path];
    }];
    for (NSURL *u in nested)
      command(@"/usr/bin/codesign", @[ @"--force", @"--sign", @"-", u.path ]);
    command(@"/usr/bin/codesign",
            @[ @"--force", @"--sign", @"-", staging.path ]);
    command(@"/usr/bin/codesign",
            @[ @"--verify", @"--deep", @"--strict", staging.path ]);
    need([fileDigest(
             [source URLByAppendingPathComponent:
                         [@"Contents/MacOS/"
                             stringByAppendingString:original[@"executable"]]])
             isEqual:original[@"sha256"]],
         @"安装期间原版 NCX 已改变；没有提交副本。");
    need(!exists(destination) || (updating && UBXManagedCopy(destination)),
         @"目标在安装期间改变；没有覆盖。");
    if (existed) {
      struct stat current;
      need(lstat(destination.fileSystemRepresentation, &current) == 0 &&
               current.st_dev == previous.st_dev &&
               current.st_ino == previous.st_ino,
           @"目标在安装期间改变；没有覆盖。");
    }
    int rc = renamex_np(staging.fileSystemRepresentation,
                        destination.fileSystemRepresentation,
                        existed ? RENAME_SWAP : RENAME_EXCL);
    need(rc == 0, @"无法原子提交副本；已有目标保持不变。");
    committed = YES;
    if (existed)
      [fm removeItemAtURL:staging error:NULL];
    return YES;
  } catch (const std::exception &e) {
    if (error)
      *error = failure(e);
    if (staging && !committed)
      [NSFileManager.defaultManager removeItemAtURL:staging error:NULL];
    return NO;
  }
}
