// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import <Foundation/Foundation.h>
// Development and production use the same splitter; no generated Base64/RPC
// list. The task owns one NSOF file per logical group and removes its own spool.
@interface UBXRecordFile : NSObject
@property(nonatomic,readonly) NSArray<NSDictionary*> *records;
@property(nonatomic,readonly) NSArray<NSString*> *kinds;
@property(nonatomic,readonly) NSString *token;
@property(nonatomic,readonly) BOOL online;
@property(nonatomic,readonly) NSUInteger largestUnitBytes;
@property(nonatomic,readonly) NSUInteger spoolBytes;
+ (instancetype)prepare:(NSDictionary*)job error:(NSError**)error;
- (NSData*)bodyForCommand:(NSString*)command index:(NSUInteger)index;
- (NSData*)bodyForCommand:(NSString*)command index:(NSUInteger)index target:(NSNumber*)signature;
@end
@interface UBXRecordExport : NSObject
- (instancetype)initWithKind:(NSString*)kind encoder:(NSData *(^)(NSDictionary *))encoder;
- (void)appendReply:(NSDictionary*)reply reference:(NSDictionary*)reference;
- (NSData*)finish;
@end
