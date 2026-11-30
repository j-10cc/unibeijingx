#import "NativeImport.h"
#import <objc/runtime.h>
#import <objc/message.h>
static unsigned checks,originalCalls,errorCalls,handlerCalls;static id plugin;static int lastError;
static void ck(BOOL b,const char*s){if(!b){fprintf(stderr,"FAIL %s\n",s);exit(1);}checks++;printf("PASS %s\n",s);}
static void original(id d,SEL s,NSUInteger i){originalCalls++;}
static void done(id d,SEL s,int e){errorCalls++;lastError=e;}
static id shared(id c,SEL s){return plugin;}
int main(){@autoreleasepool{
 Class c=objc_allocateClassPair(NSObject.class,"NCDockProtocolController",0);class_addIvar(c,"translators",sizeof(id),3,"@");class_addIvar(c,"entriesToImport",sizeof(id),3,"@");class_addMethod(c,sel_registerName("doImport:"),(IMP)original,"v@:Q");class_addMethod(c,sel_registerName("importDone:"),(IMP)done,"v@:i");objc_registerClassPair(c);
 Class pc=objc_allocateClassPair(NSObject.class,"NCXPlugInController",0);class_addIvar(pc,"importFormats",sizeof(id),3,"@");class_addMethod(object_getClass(pc),sel_registerName("sharedController"),(IMP)shared,"@@:");objc_registerClassPair(pc);plugin=[pc new];NSMutableDictionary*formats=[@{@"UniBeijingX GB2312":@{@"public.plain-text":@{}},@"Names":@{@"public.vcard":@{}}}mutableCopy];object_setIvar(plugin,class_getInstanceVariable(pc,"importFormats"),formats);
 id d=[c new];Ivar names=class_getInstanceVariable(c,"translators"),files=class_getInstanceVariable(c,"entriesToImport");NSURL*url=[NSURL fileURLWithPath:@"/tmp/r1.txt"];
 ck([UBXNativeImporter installHandler:^(NCDockProtocolController*dock,NSURL*u){handlerCalls++;ck([u isEqual:url],"selected file URL preserved without evaluating content");}],"supported NCX ABI accepts scoped handler");
 void(^call)(NSUInteger)=^(NSUInteger index){((void(*)(id,SEL,NSUInteger))objc_msgSend)(d,sel_registerName("doImport:"),index);};
 object_setIvar(d,names,@[@"Names",@"UniBeijingX GB2312"]);object_setIvar(d,files,@[url]);call(0);ck(originalCalls==1&&handlerCalls==0,"stock Names translator retains original implementation");call(1);ck(handlerCalls==1&&originalCalls==1,"GB2312 translator uses common file pipeline only");
 object_setIvar(d,files,@[]);call(1);ck(errorCalls==1&&lastError==-28005&&handlerCalls==1,"empty selection fails explicitly without success callback");
 object_setIvar(d,files,@[url,url]);call(1);ck(errorCalls==2,"multiple selected sources fail before importing");
 object_setIvar(d,files,@[[NSURL URLWithString:@"https://invalid.example/a.txt"]]);call(1);ck(errorCalls==3,"remote URL rejected by native handoff");
 call(9);ck(originalCalls==2,"unowned translator index falls through to NCX");
 [UBXNativeImporter registerTypes];ck([formats[@"UniBeijingX GB2312"]count]==1,"Notes translator exposes TXT only, no retired formats");ck([formats[@"Names"]count]==1,"native vCard formats are untouched");
 __block unsigned standard=0;
 [UBXNativeImporter installStandardHandler:^(NCDockProtocolController*dock,NSURL*u){standard++;}];
 [UBXNativeImporter registerTypes];
 ck([formats[@"GB2312 Standard Import"]count]==2,"separate VCF and ICS translator registered");
 object_setIvar(d,names,@[@"Dates",@"GB2312 Standard Import"]);object_setIvar(d,files,@[[NSURL fileURLWithPath:@"/tmp/tasks.ics"]]);
 call(0);call(1);ck(originalCalls==3&&standard==1&&handlerCalls==1,"standard Import scoped to explicit translator, stock Dates untouched");
 printf("%u native Import adapter checks passed\n",checks);
}}
