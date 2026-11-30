#pragma once
#import "StandardImportFile.h"
// The runner is identical for the real Dock adapter and fault-injected tests.
@protocol UBXStandardImportTransport <NSObject>
- (NSDictionary *)prepare:(NSDictionary *)control;
- (void)selectSoup:(NSString *)soup;
- (NSData *)readEntry:(NSNumber *)identifier;
- (NSNumber *)add:(NSData *)entry;
- (void)change:(NSData *)entry;
- (NSDictionary *)finish:(NSDictionary *)control;
- (BOOL)usable;
@end
@interface UBXStandardImportRun : NSObject
+ (NSDictionary *)writeRow:(NSDictionary *)row
                 transport:(id<UBXStandardImportTransport>)transport
                     store:(NSNumber *)store
                   receipt:(void (^)(NSDictionary *))receipt
                willMutate:(void (^)(void))willMutate
                 cancelled:(BOOL (^)(void))cancelled;
+ (NSDictionary *)run:(UBXStandardImportFile *)input
            transport:(id<UBXStandardImportTransport>)transport
                store:(NSNumber *)store
              journal:(UBXImportJournal *)journal
            cancelled:(BOOL (^)(void))cancelled;
@end
