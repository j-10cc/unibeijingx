// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import <Cocoa/Cocoa.h>
@interface UBXConnectionWindow : NSObject <NSWindowDelegate>
- (instancetype)initWithBusy:(BOOL (^)(void))busy;
- (void)show;
@end
