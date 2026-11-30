// Bounded standard-file reader. No device or whole-file object tree.
#pragma once
#import <Foundation/Foundation.h>
@interface UBXStandardImportFile : NSObject
@property(nonatomic, readonly) NSUInteger peakGroupBytes;
@property(nonatomic, readonly) NSUInteger bytesRead;
- (instancetype)initWithURL:(NSURL *)url;
// nil at EOF. A rejected row has error/index; accepted row has file/uid/index.
- (NSDictionary *)next;
@end
@interface UBXImportJournal : NSObject
@property(nonatomic, readonly) NSURL *url;
- (instancetype)initWithURL:(NSURL *)url;
- (void)append:(NSDictionary *)row;
@end
