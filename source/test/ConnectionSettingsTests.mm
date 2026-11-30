// Bounded settings reader, using an isolated profile.
#import "../main/Encoding/ncx/delivery/DeliveryConfig.h"
#include <chrono>
static unsigned checks = 0;
static void ck(BOOL ok, const char *label) {
  if (!ok) {
    fprintf(stderr, "FAIL %s\n", label);
    exit(1);
  }
  checks++;
  printf("PASS %s\n", label);
}
int main() {
  @autoreleasepool {
    ck([NSHomeDirectory() containsString:@"/.build/checks/"],
       "isolated settings home required");
    NSURL *url = UBXConnectionSettingsURL();
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtURL:url.URLByDeletingLastPathComponent
        withIntermediateDirectories:YES
                         attributes:nil
                              error:NULL];
    [fm removeItemAtURL:url error:NULL];
    ck([UBXReadConnectionSettings(NULL)[@"ncxPort"] isEqual:@13679],
       "missing file uses defaults");
    NSDictionary *valid = @{
      @"schema" : @"ubx.connection/1",
      @"revision" : @1,
      @"mode" : @"einstein",
      @"serialPort" : @45880,
      @"ncxPort" : @45881,
      @"autoStart" : @NO
    };
    NSError *error = nil;
    ck(UBXWriteConnectionSettings(valid, &error), "settings save natively");
    ck([UBXReadConnectionSettings(NULL) isEqual:valid],
       "bounded POSIX reader returns saved values");
    struct stat st;
    lstat(url.fileSystemRepresentation, &st);
    ck((st.st_mode & 0777) == 0600, "settings file is private");
    for (NSData *bytes in @[
           [NSData data],
           [@"{bad json}" dataUsingEncoding:NSUTF8StringEncoding],
           [NSMutableData dataWithLength:8193]
         ]) {
      [bytes writeToURL:url options:NSDataWritingAtomic error:NULL];
      NSString *message = nil;
      ck([UBXReadConnectionSettings(&message)[@"ncxPort"] isEqual:@13679] &&
             message != nil,
         "invalid or oversized settings use defaults with a visible reason");
    }
    [fm removeItemAtURL:url error:NULL];
    mkfifo(url.fileSystemRepresentation, 0600);
    NSString *message = nil;
    auto begin = std::chrono::steady_clock::now();
    NSDictionary *value = UBXReadConnectionSettings(&message);
    ck(message && value &&
           std::chrono::steady_clock::now() - begin < std::chrono::seconds(1),
       "FIFO settings cannot block startup");
    ck(!UBXWriteConnectionSettings(valid, &error),
       "writer does not open an existing FIFO");
    [fm removeItemAtURL:url error:NULL];
    NSURL *target = [url.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:@"outside-data"];
    NSData *sentinel = [@"preserve" dataUsingEncoding:NSUTF8StringEncoding];
    [sentinel writeToURL:target atomically:YES];
    symlink(target.fileSystemRepresentation, url.fileSystemRepresentation);
    message = nil;
    UBXReadConnectionSettings(&message);
    ck(message != nil, "symlink settings refuse");
    ck(!UBXWriteConnectionSettings(valid, &error),
       "settings writer does not follow symlink");
    ck([[NSData dataWithContentsOfURL:target] isEqual:sentinel],
       "symlink target remains unchanged");
    [fm removeItemAtURL:url error:NULL];
    ck(UBXWriteConnectionSettings(valid, &error),
       "valid settings recover after invalid file is removed");
    printf("%u connection settings checks passed\n", checks);
  }
}
