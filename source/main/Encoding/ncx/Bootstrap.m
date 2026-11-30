// Copyright 2026 UniBeijingX contributors. Apache-2.0.
// NCX scans translator bundles lazily. The staged app loads this tiny library
// so the file-exchange menu is available before any backup or soup selection.
#import <Cocoa/Cocoa.h>
#import "delivery/DeliveryConfig.h"
@interface NSObject (UBXPlugInBootstrap)
+ (id)sharedController;
@end
@interface UBXNCXBootstrap : NSObject @end
@implementation UBXNCXBootstrap
+ (void)load {
    @autoreleasepool {
        // Keep filesystem work out of +load. Apply at willFinishLaunching,
        // before NCX opens its connection document.
        static id settingsObserver;
        settingsObserver=[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            if ([NSBundle.mainBundle.infoDictionary[@"UBXManagedCopyRevision"] isEqual:@2]) {
                NSMutableDictionary *arguments=[[NSUserDefaults.standardUserDefaults volatileDomainForName:NSArgumentDomain] mutableCopy];
                if(!arguments)arguments=[NSMutableDictionary new];
                if(!arguments[@"TCPIPPort"])arguments[@"TCPIPPort"]=UBXReadConnectionSettings(NULL)[@"ncxPort"];
                [NSUserDefaults.standardUserDefaults setVolatileDomain:arguments forName:NSArgumentDomain];
            }
            [NSNotificationCenter.defaultCenter removeObserver:settingsObserver];settingsObserver=nil;
        }];
        static id observer;
        observer=[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            Class controller=NSClassFromString(@"NCXPlugInController");
            if ([controller respondsToSelector:@selector(sharedController)]) {
                [controller sharedController];
                NSLog(@"UniBeijingX NCX file exchange entry ready");
            }
            [NSNotificationCenter.defaultCenter removeObserver:observer];observer=nil;
        }];
    }
}
@end
