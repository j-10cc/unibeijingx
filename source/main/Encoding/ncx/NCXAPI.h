// Narrow declarations for NCX 3.x's published Objective-C runtime interfaces.
#import <Cocoa/Cocoa.h>
#define __NEWTONMEMORY_H 1
#define hasByteSwapping 1
#ifdef ALIGN
#undef ALIGN
#endif
#include <Newton/Objects.h>
#include <Newton/Unicode.h>
#include <Newton/Iterators.h>
#include <Newton/Pipes.h>
@class NCDockEvent;
@interface NCSession : NSObject
@property(readonly) BOOL isProtocolActive;
- (void)registerEventHandler:(id)handler;
- (void)doEvent:(uint32_t)event;
- (Ref)callGlobalFunction:(const char *)name with:(RefArg)arguments;
- (int)sendEvent:(uint32_t)tag length:(unsigned int)length data:(const void *)data length:(unsigned int)dataLength;
- (NCDockEvent *)receiveEvent:(uint32_t)tag;
- (void)suppressTimeout:(BOOL)suppress;
- (void)close;
@end
@interface NCDockEvent : NSObject
@property(readonly) uint32_t tag;
@property(readonly) unsigned int dataLength;
@property(assign) int value;
@property Ref ref;
@end
@interface NCDockProtocolController : NSObject
@property(readonly) NCSession *session;
@property(readonly) BOOL isTethered;
@property(assign) int operationInProgress;
- (void)setDesktopControl:(BOOL)enabled;
- (void)installPackages:(NSArray<NSURL *> *)packages;
@end
@interface NCDocument : NSDocument
@property(readonly) NCDockProtocolController *dock;
@property(readonly) BOOL isNewton1;
@end
extern long FlattenRefSize(RefArg);
extern void FlattenRef(RefArg, CPipe &);
extern Ref UnflattenRef(CPipe &);
extern Ref MakeStringOfLength(const UniChar *, ArrayIndex);
