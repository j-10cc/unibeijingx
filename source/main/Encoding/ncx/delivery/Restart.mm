// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import <Cocoa/Cocoa.h>
#include <unistd.h>
int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc != 4)
      return 2;
    char *end = nullptr;
    long parent = strtol(argv[1], &end, 10);
    if (*end || parent <= 1 || (getppid() != parent && getppid() != 1))
      return 2;
    NSURL *url =
        [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
    NSDictionary *i = [NSDictionary
        dictionaryWithContentsOfURL:
            [url URLByAppendingPathComponent:@"Contents/Info.plist"]];
    if (![i[@"CFBundleIdentifier"] isEqual:@"org.unibeijingx.ncx.staged"] ||
        ![i[@"UBXManagedCopyRevision"] isEqual:@2])
      return 2;
    for (int j = 0; j < 300 && getppid() == parent; j++)
      usleep(100000);
    if (getppid() == parent)
      return 1;
    NSWorkspaceOpenConfiguration *c =
        NSWorkspaceOpenConfiguration.configuration;
    c.createsNewApplicationInstance = YES;
    c.arguments = @[ @"-ApplePersistenceIgnoreState", @"YES" ];
    NSString *home = [NSString stringWithUTF8String:argv[3]];
    if (!home.isAbsolutePath)
      return 2;
    c.environment = @{@"CFFIXED_USER_HOME" : home};
    __block BOOL done = NO;
    __block int status = 1;
    [NSWorkspace.sharedWorkspace
        openApplicationAtURL:url
               configuration:c
           completionHandler:^(NSRunningApplication *a, NSError *e) {
             status = a && !e ? 0 : 1;
             done = YES;
           }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!done && [deadline timeIntervalSinceNow] > 0)
      [NSRunLoop.currentRunLoop
          runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
    return status;
  }
}
