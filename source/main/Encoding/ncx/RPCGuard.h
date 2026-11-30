// Per-call deadline; closing the native session wakes its real event queue.
// No payload is replayed and no receiver is moved off the protocol thread.
#pragma once
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
static double UBXRPCNow() {
    static mach_timebase_info_data_t scale;static dispatch_once_t once;
    dispatch_once(&once,^{mach_timebase_info(&scale);});
    return (double)mach_continuous_time()*scale.numer/scale.denom/1e9;
}
@interface UBXRPCGuard : NSObject
@property id session;
@property dispatch_source_t timer;
@property(copy) BOOL (^cancelled)(void);
@property double deadline;
@property BOOL active;
@property NSString *termination;
@property NSString *closeError;
- (instancetype)initWithSession:(id)session timeout:(double)seconds cancelled:(BOOL (^)(void))cancelled;
- (NSString *)finish;
@end
@implementation UBXRPCGuard
- (instancetype)initWithSession:(id)session timeout:(double)seconds cancelled:(BOOL (^)(void))cancelled {
    if((self=[super init])) {
        self.session=session;self.cancelled=cancelled;self.deadline=UBXRPCNow()+seconds;self.active=YES;
        self.timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_global_queue(QOS_CLASS_UTILITY,0));
        __weak UBXRPCGuard *owner=self;
        dispatch_source_set_timer(self.timer,dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_MSEC),20*NSEC_PER_MSEC,2*NSEC_PER_MSEC);
        dispatch_source_set_event_handler(self.timer,^{
            UBXRPCGuard *g=owner;if(!g)return;
            @synchronized(g) {
                if(!g.active)return;
                BOOL stopped=g.cancelled&&g.cancelled();
                if(!stopped&&UBXRPCNow()<g.deadline)return;
                g.termination=stopped?@"cancelled":@"timedOut";g.active=NO;
                // NCSession.close stops I/O and signals eventReady via KVO.
                // Hold the lifetime gate so no late timer closes a newer call.
                // A local sentinel wakes receiveEvent even if native close raises.
                // It is queued on the Mac only, never sent to Newton.
                [g.session doEvent:'UBXT'];
                @try {[g.session close];} @catch(NSException *e) {g.closeError=e.name;}
            }
        });
        dispatch_resume(self.timer);
    }return self;
}
- (NSString *)finish {
    @synchronized(self) {self.active=NO;if(self.timer){dispatch_source_cancel(self.timer);self.timer=nil;}return self.termination;}
}
- (void)dealloc {if(_timer)dispatch_source_cancel(_timer);}
@end
