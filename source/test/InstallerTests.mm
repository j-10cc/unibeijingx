// Native installation/core tests. Uses only local source copies and synthetic
// config.
#import "../main/Encoding/ncx/delivery/DeliveryConfig.h"
#import "../main/Encoding/ncx/delivery/InstallerCore.h"
#import <CommonCrypto/CommonDigest.h>
#include <mach-o/loader.h>
#include <sys/stat.h>
static unsigned checks = 0;
static void ck(BOOL ok, const char *label) {
  if (!ok) {
    fprintf(stderr, "FAIL %s\n", label);
    exit(1);
  }
  checks++;
  printf("PASS %s\n", label);
}
static NSURL *at(NSURL *u, NSString *p) {
  return [u URLByAppendingPathComponent:p];
}
static NSData *read(NSURL *u) { return [NSData dataWithContentsOfURL:u]; }
static void copy(NSURL *a, NSURL *b) {
  NSError *e = nil;
  ck([NSFileManager.defaultManager copyItemAtURL:a toURL:b error:&e],
     "fixture copy succeeds");
}
int main(int argc, const char **argv) {
  @autoreleasepool {
    ck(argc == 4, "arguments supplied");
    NSURL *source =
              [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]],
          *payload =
              [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]],
          *work =
              [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[3]]];
    NSFileManager *fm = NSFileManager.defaultManager;
    ck([NSHomeDirectory() hasPrefix:[work.path stringByAppendingString:@"/"]],
       "test uses an isolated Foundation home");
    [fm createDirectoryAtURL:work
        withIntermediateDirectories:YES
                         attributes:nil
                              error:NULL];
    NSError *error = nil;
    ck(UBXInspectNCX(source, &error) != nil,
       "frozen original passes full file and symlink integrity check");
    NSData *original = read(at(source, @"Contents/MacOS/NCX"));
    NSData *patched = UBXPatchedExecutable(original, &error);
    ck(patched != nil && patched.length == original.length,
       "native Mach-O patch does not move file contents");
    const struct mach_header_64 *h =
        (const struct mach_header_64 *)original.bytes;
    NSUInteger cursor = 32, first = original.length;
    for (uint32_t i = 0; i < h->ncmds; i++) {
      const struct load_command *c =
          (const struct load_command *)((const char *)original.bytes + cursor);
      if (c->cmd == LC_SEGMENT_64) {
        const struct segment_command_64 *s =
            (const struct segment_command_64 *)c;
        const struct section_64 *sections = (const struct section_64 *)(s + 1);
        for (uint32_t j = 0; j < s->nsects; j++)
          if (sections[j].offset)
            first = MIN(first, sections[j].offset);
      }
      cursor += c->cmdsize;
    }
    ck([[original subdataWithRange:NSMakeRange(first, original.length - first)]
           isEqual:[patched subdataWithRange:NSMakeRange(first, patched.length -
                                                                    first)]],
       "all bytes after header padding remain unchanged");
    ck([UBXPatchedExecutable(patched, &error) isEqual:patched],
       "bootstrap patch is idempotent");
    ck(!UBXPatchedExecutable(
           [@"invalid" dataUsingEncoding:NSUTF8StringEncoding], &error),
       "invalid Mach-O refuses");
    NSMutableData *malformed = [original mutableCopy];
    uint32_t bad = UINT32_MAX;
    [malformed replaceBytesInRange:NSMakeRange(20, 4) withBytes:&bad];
    ck(!UBXPatchedExecutable(malformed, &error),
       "malformed load command bounds refuse");
    NSMutableData *noSpace = [original mutableCopy];
    ((unsigned char *)noSpace.mutableBytes)[32 + h->sizeofcmds] = 1;
    ck(!UBXPatchedExecutable(noSpace, &error),
       "nonzero header padding refuses");
    NSURL *target = at(work, @"中文 空格/NCX GB2312.app");
    BOOL installed = UBXInstallNCX(source, target, payload, NO, &error);
    if (!installed)
      fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
    ck(installed, "native installation to Chinese and space path succeeds");
    ck(UBXManagedCopy(target),
       "generated copy has managed marker and independent bundle identity");
    ck([read(at(source, @"Contents/MacOS/NCX")) isEqual:original],
       "original executable is unchanged");
    NSDictionary *newInfo = [NSDictionary
        dictionaryWithContentsOfURL:at(target, @"Contents/Info.plist")];
    ck(newInfo[@"SUFeedURL"] == nil,
       "managed copy does not use upstream update feed");
    ck([read(at(target, @"Contents/PlugIns/UniBeijingXGB2312.bundle/Contents/"
                        @"Helpers/UBXBackend"))
           isEqual:
               read(at(
                   payload,
                   @"UniBeijingXGB2312.bundle/Contents/Helpers/UBXBackend"))],
       "compiled backend bytes retained after install");
    ck([read(at(target, @"Contents/PlugIns/UniBeijingXGB2312.bundle/Contents/"
                        @"Resources/Encoding.pkg"))
           isEqual:read(at(payload, @"UniBeijingXGB2312.bundle/Contents/"
                                    @"Resources/Encoding.pkg"))],
       "device27 bytes retained");
    ck([fm isExecutableFileAtPath:at(target, @"Contents/Helpers/UBXRestart")
                                      .path],
       "native restart helper is installed and executable");
    NSData *before = read(at(target, @"Contents/Info.plist"));
    ck(!UBXInstallNCX(source, target, payload, NO, &error),
       "existing target refuses without explicit update");
    ck([read(at(target, @"Contents/Info.plist")) isEqual:before],
       "refused replacement preserves old target");
    ck(!UBXInstallNCX(source, source, payload, YES, &error),
       "original app cannot be an update target");
    NSURL *wrong = at(work, @"foreign.app");
    [fm createDirectoryAtURL:wrong
        withIntermediateDirectories:YES
                         attributes:nil
                              error:NULL];
    ck(!UBXInstallNCX(source, wrong, payload, YES, &error),
       "unmanaged app is never replaced");
    NSDictionary *config = @{
      @"schema" : @"ubx.connection/1",
      @"revision" : @1,
      @"mode" : @"einstein",
      @"serialPort" : @45790,
      @"ncxPort" : @45791,
      @"autoStart" : @NO
    };
    ck(UBXWriteConnectionSettings(config, &error),
       "native connection settings persist atomically");
    ck([UBXReadConnectionSettings(NULL) isEqual:config],
       "saved connection settings read back");
    NSURL *
        log = [NSURL
           fileURLWithPath:
               [NSHomeDirectory()
                   stringByAppendingPathComponent:
                       @"Library/Application Support/UniBeijingX/Exchange "
                       @"Operations/d2-preservation-test"]],
       *online = [NSURL
           fileURLWithPath:[NSHomeDirectory()
                               stringByAppendingPathComponent:
                                   @"Library/Application "
                                   @"Support/UniBeijingX/Online/profile.json"]];
    for (NSURL *url in @[ log, online ])
      [fm createDirectoryAtURL:url.URLByDeletingLastPathComponent
          withIntermediateDirectories:YES
                           attributes:nil
                                error:NULL];
    NSData *sentinel =
        [@"preserve data" dataUsingEncoding:NSUTF8StringEncoding];
    [sentinel writeToURL:log atomically:YES];
    [sentinel writeToURL:online atomically:YES];
    ck(UBXInstallNCX(source, target, payload, YES, &error),
       "explicit managed-copy update succeeds");
    ck([UBXReadConnectionSettings(NULL) isEqual:config] &&
           [read(log) isEqual:sentinel] && [read(online) isEqual:sentinel],
       "update retains external settings and user data");
    NSMutableDictionary *invalid = [config mutableCopy];
    invalid[@"ncxPort"] = invalid[@"serialPort"];
    ck(!UBXWriteConnectionSettings(invalid, &error),
       "colliding bridge ports refuse without replacing config");
    ck([UBXReadConnectionSettings(NULL) isEqual:config],
       "invalid settings do not overwrite previous settings");
    invalid[@"mode"] = @"direct";
    ck(UBXValidConnectionSettings(invalid),
       "direct NCX mode does not require an unused serial port");
    invalid[@"ncxPort"] = @YES;
    ck(!UBXValidConnectionSettings(invalid), "boolean port refuses");
    NSURL *badPayload = at(work, @"bad-payload");
    copy(payload, badPayload);
    [sentinel writeToURL:at(badPayload, @"UBXRestart") atomically:YES];
    NSData *oldExecutable = read(at(target, @"Contents/MacOS/NCX"));
    ck(!UBXInstallNCX(source, target, badPayload, YES, &error),
       "corrupted payload refuses before update");
    ck([read(at(target, @"Contents/MacOS/NCX")) isEqual:oldExecutable],
       "failed update retains old executable");
    NSURL *badSource = at(work, @"bad-source.app");
    copy(source, badSource);
    [sentinel writeToURL:at(badSource, @"Contents/Resources/injected.txt")
              atomically:YES];
    ck(!UBXInspectNCX(badSource, &error), "modified original bundle refuses");
    NSURL *pluginDirectory = [NSURL
        fileURLWithPath:
            [NSHomeDirectory()
                stringByAppendingPathComponent:
                    @"Library/Application Support/Newton Connection/PlugIns"]];
    [fm createDirectoryAtURL:pluginDirectory
        withIntermediateDirectories:YES
                         attributes:nil
                              error:NULL];
    NSURL *conflict = at(pluginDirectory, @"UniBeijingXGB2312.bundle");
    [fm createDirectoryAtURL:conflict
        withIntermediateDirectories:NO
                         attributes:nil
                              error:NULL];
    ck(UBXConflictingUserPlugins().count > 0,
       "old external user plugin is identified");
    ck(!UBXInstallNCX(source, at(work, @"conflict.app"), payload, NO, &error),
       "mixed external plugin blocks install without deletion");
    ck([fm fileExistsAtPath:conflict.path],
       "conflicting user plugin is not removed");
    [fm removeItemAtURL:conflict error:NULL];
    printf("%u delivery installation checks passed\n", checks);
  }
}
