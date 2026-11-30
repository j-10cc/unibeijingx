// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import "NCXAPI.h"

// One instance per owned protocol operation. The caller owns desktop control,
// timeout/cancellation and durable intent; this class never retries a command.
@interface UBXDockExecutor : NSObject
@property(nonatomic) NSUInteger maxCallReplyBytes;
@property(nonatomic) NSUInteger maxEntryReplyBytes;
- (void)beginImport;
- (void)endImport;
- (int32_t)defaultStoreSignature;
@property(nonatomic,readonly) BOOL usable;
@property(nonatomic,readonly) NSUInteger transmittedBytes;
@property(nonatomic,copy) void (^willSend)(uint32_t tag,NSUInteger bytes,BOOL mutating);
@property(nonatomic,copy) void (^didSend)(int result);
- (instancetype)initWithSession:(NCSession *)session;
// Same endpoint implementation for legacy semantic calls and native commands.
+ (int)sendCallBody:(NSData *)body session:(NCSession *)session;
- (Ref)callBody:(NSData *)body;
- (Ref)callFunction:(const char *)name arguments:(RefArg)arguments;
- (void)selectStoreSignature:(int32_t)signature soup:(NSString *)soup;
- (Ref)readEntryID:(int32_t)uid;
// Raw operations intentionally do not claim application/relationship completion.
// Call only after the route's application semantics have been established.
- (int32_t)addEntry:(RefArg)entry;
- (void)changeEntry:(RefArg)entry;
- (int32_t)openCursor:(RefArg)specification;
- (Ref)cursorEntry:(int32_t)cursor advance:(BOOL)advance;
- (void)closeCursor:(int32_t)cursor;
- (void)invalidate;
@end
