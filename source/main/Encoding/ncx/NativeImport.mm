// Native Newton Dock Import entry, scoped to this plugin's translator only.
#import "NativeImport.h"
#import <objc/runtime.h>
#import <CoreServices/CoreServices.h>
static void(^importHandler)(NCDockProtocolController*,NSURL*);
static void(^standardHandler)(NCDockProtocolController*,NSURL*);
static NSString *const standardName=@"GB2312 Standard Import";
static NSString *const appName=@"UniBeijingX GB2312";
static Ivar formatsIvar;
static BOOL adapterReady;
@interface NSObject (UBXImportRuntime)
+ (instancetype)sharedController;
- (void)importDone:(int)error;
@end
@implementation UBXNativeImporter
+ (BOOL)installHandler:(void(^)(NCDockProtocolController*,NSURL*))handler {
 importHandler=[handler copy];Class c=NSClassFromString(@"NCDockProtocolController");
 Ivar translations=class_getInstanceVariable(c,"translators"),files=class_getInstanceVariable(c,"entriesToImport");
 Method method=class_getInstanceMethod(c,NSSelectorFromString(@"doImport:"));
 if(!translations||!files||!method)return NO;
 if(ivar_getTypeEncoding(translations)[0]!='@'||ivar_getTypeEncoding(files)[0]!='@')return NO;
 static dispatch_once_t once;dispatch_once(&once,^{
  IMP original=method_getImplementation(method);
  method_setImplementation(method,imp_implementationWithBlock(^(NCDockProtocolController*d,NSUInteger index){
   id names=object_getIvar(d,translations);
   if(![names isKindOfClass:NSArray.class]||index>=[names count]||(![names[index]isEqual:appName]&&(!standardHandler||![names[index]isEqual:standardName]))){((void(*)(id,SEL,NSUInteger))original)(d,NSSelectorFromString(@"doImport:"),index);return;}
   id sources=object_getIvar(d,files);NSURL *url=[sources isKindOfClass:NSArray.class]&&[sources count]==1?sources[0]:nil;
   if(![url isKindOfClass:NSURL.class]||!url.fileURL||!importHandler){[(id)d importDone:-28005];return;}
   // Do not invoke NCX's stock addEntry loop or rely on backup-derived NCApp.
   if([names[index]isEqual:standardName])standardHandler(d,url);else importHandler(d,url);
  }));
 });adapterReady=YES;return YES;
}
+ (void)installStandardHandler:(void(^)(NCDockProtocolController*,NSURL*))handler {standardHandler=[handler copy];}
+ (void)registerTypes {
 Class controller=NSClassFromString(@"NCXPlugInController");formatsIvar=class_getInstanceVariable(controller,"importFormats");
 if(!formatsIvar)return;id instance=[controller sharedController];NSMutableDictionary *formats=object_getIvar(instance,formatsIvar);
 if(!adapterReady){[formats removeObjectForKey:appName];return;}
 if(standardHandler){NSMutableDictionary*standard=[NSMutableDictionary new];for(NSString*extension in @[@"vcf",@"ics"]){NSString*type=CFBridgingRelease(UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,(__bridge CFStringRef)extension,NULL));if(type)standard[type]=@{@"importer":[UBXNativeImporter new],@"soup":@"Names"};}formats[standardName]=standard;}
 NSDictionary *ours=formats[appName];if(!ours)return;
 if(ours[@"public.plain-text"])formats[appName]=@{@"public.plain-text":ours[@"public.plain-text"]};

}
- (void)beginImport:(NSURL*)url context:(NCDocument*)context {NSLog(@"GB2312 native Import adapter unavailable; file not written.");}
- (Ref)import {return NILREF;}
- (void)importDone {}
@end
