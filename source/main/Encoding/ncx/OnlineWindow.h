#import <Cocoa/Cocoa.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSDictionary * _Nonnull (^UBXOnlineHelper)(NSDictionary *request,BOOL fetch,NSProgress *progress,void (^notice)(NSDictionary *));
@interface UBXOnlineWindow : NSObject <NSWindowDelegate,NSTableViewDataSource,NSTableViewDelegate,NSTextFieldDelegate>
@property(nonatomic,readonly) BOOL sourceBusy;
- (instancetype)initWithHelper:(UBXOnlineHelper)helper busy:(BOOL (^)(void))busy;
- (void)show;
@end
NS_ASSUME_NONNULL_END
