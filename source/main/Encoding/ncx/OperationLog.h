// Durable workflow metadata only. Never stores imported content or retries RPC.
#import <Foundation/Foundation.h>

@interface UBXOperationLog : NSObject
@property(readonly) NSURL *directory;
@property(readonly) NSError *lastError;
+ (NSString *)fingerprint:(NSData *)data;
+ (NSString *)fileFingerprint:(NSURL *)url error:(NSError **)error;
- (id)initWithDirectory:(NSURL *)directory;
- (NSString *)beginJob:(NSDictionary *)job error:(NSError **)error;
- (BOOL)update:(NSString *)identifier fields:(NSDictionary *)fields error:(NSError **)error;
// Bounded metadata only; no payload, credentials or record text.
- (BOOL)recordRPC:(NSString *)identifier metadata:(NSDictionary *)metadata error:(NSError **)error;
- (NSArray<NSDictionary *> *)records;
- (BOOL)recoverInterrupted:(NSError **)error;
- (NSDictionary *)unreviewedImport:(NSDictionary *)job;
@end
