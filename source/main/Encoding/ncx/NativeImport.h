#pragma once
#import "NCXAPI.h"
@interface UBXNativeImporter : NSObject
+ (BOOL)installHandler:(void(^)(NCDockProtocolController*,NSURL*))handler;
+ (void)registerTypes;
+ (void)installStandardHandler:(void(^)(NCDockProtocolController*,NSURL*))handler;
// Required NCX translator protocol; our narrowly scoped doImport adapter
// transfers control to the existing confirmed file window before these run.
- (void)beginImport:(NSURL*)url context:(NCDocument*)context;
- (Ref)import;
- (void)importDone;
@end
