#import "StandardExport.h"
#include <stdio.h>
#include <errno.h>

BOOL UBXPublishStandardFiles(NSURL *source, NSURL *destination,
                            NSProgress *progress, NSError **error) {
  NSFileManager *manager = NSFileManager.defaultManager;
  if (!source.fileURL || !destination.fileURL || progress.cancelled) {
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain
        code:progress.cancelled ? NSUserCancelledError : NSFileWriteInvalidFileNameError
        userInfo:@{NSLocalizedDescriptionKey: @"导出已取消或目标路径无效。"}];
    return NO;
  }
  NSURL *staging = [destination.URLByDeletingLastPathComponent
      URLByAppendingPathComponent:[@".UBXExport-" stringByAppendingString:NSUUID.UUID.UUIDString]
      isDirectory:YES];
  if (![manager copyItemAtURL:source toURL:staging error:error]) {
    [manager removeItemAtURL:staging error:NULL];
    return NO;
  }
  BOOL published = NO;
  if (!progress.cancelled) {
    // The staging directory shares the destination filesystem. RENAME_EXCL
    // prevents a concurrently created destination from being overwritten.
    published = renamex_np(staging.fileSystemRepresentation,
                            destination.fileSystemRepresentation, RENAME_EXCL) == 0;
    if (!published && error)
      *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
  } else if (error) {
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
  }
  if (!published) [manager removeItemAtURL:staging error:NULL];
  return published;
}
