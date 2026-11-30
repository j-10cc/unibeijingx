#pragma once
#import <Foundation/Foundation.h>

// Publish an already generated standard-file directory beside the destination.
// A cancellation or failure before the final rename leaves existing files intact.
FOUNDATION_EXPORT BOOL UBXPublishStandardFiles(NSURL *source, NSURL *destination,
                                               NSProgress *progress, NSError **error);
