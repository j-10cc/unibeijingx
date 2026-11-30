// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "DockExecutor.h"
#import <objc/runtime.h>
#include <arpa/inet.h>
#include <vector>
// Existing ordinary-file protocol limit + envelope, not a measured device RAM
// guarantee. The file/record planner must impose its own supported bounds.
static const NSUInteger commandLimit=262144+4096;
// Preserve the existing host envelope ceiling for legacy semantic requests.
// This is not permission to send native entries of that size.
static const NSUInteger callLimit=4*1024*1024;
@protocol UBXNativeEndpoint
- (int)write:(const void *)bytes length:(unsigned int)length;
@end
@protocol UBXNativeEndpointController
- (int)error;
- (id<UBXNativeEndpoint>)endpoint;
@end
@interface NCSession (UBXNativeTimer)
- (void)resetTickler:(int64_t)seconds;
@end
static void reject(NSString *message,NSString *name=@"UBXDockInput",NSDictionary *detail=nil){
 @throw [NSException exceptionWithName:name reason:message userInfo:detail];
}
static NSData *flatten(RefArg ref,NSUInteger limit=commandLimit){
 long n=FlattenRefSize(ref);if(n<=0||(NSUInteger)n>limit)reject(@"单条 Dock 对象超过已配置边界。");
 NSMutableData *d=[NSMutableData dataWithLength:n];CPtrPipe p;p.init(d.mutableBytes,n,false,NULL);FlattenRef(ref,p);
 if(p.writePosition()!=n)reject(@"Dock 对象序列化长度不一致。");return d;
}
static NSData *word(int32_t value){uint32_t n=htonl((uint32_t)value);return [NSData dataWithBytes:&n length:4];}
static bool validID(int64_t value){return value>=0&&value<536870912;}
static Ref field(RefArg f,const char *name){return GetFrameSlot(f,MakeSymbol(name));}
static int endpointSend(NCSession *session,uint32_t tag,NSData *body,BOOL indeterminate){
 if(!body||body.length>(tag=='cgfn'?callLimit:commandLimit)||body.length>UINT_MAX-19)return -28007;
 Ivar q=class_getInstanceVariable(object_getClass(session),"dockEventQueue");
 id queue=q?object_getIvar(session,q):nil;
 Ivar e=queue?class_getInstanceVariable(object_getClass(queue),"ep"):NULL;
 id<UBXNativeEndpointController> controller=e?object_getIvar(queue,e):nil;
 if(![(id)controller respondsToSelector:@selector(error)]||![(id)controller respondsToSelector:@selector(endpoint)]||![session respondsToSelector:@selector(resetTickler:)])return -28030;
 int code=[controller error];if(code)return code;
 id<UBXNativeEndpoint> ep=[controller endpoint];if(![(id)ep respondsToSelector:@selector(write:length:)])return -28030;
 // Indeterminate cgfn is delimited by two NSOF roots: trailing alignment
 // bytes would become the prefix of the next Dock header (error -28016).
 NSMutableData *wire=[NSMutableData dataWithLength:16+(indeterminate?body.length:((body.length+3)&~NSUInteger(3)))];
 uint32_t h[]={htonl('newt'),htonl('dock'),htonl(tag),htonl(indeterminate?UINT32_MAX:(uint32_t)body.length)};
 memcpy(wire.mutableBytes,h,16);if(body.length)memcpy((uint8_t*)wire.mutableBytes+16,body.bytes,body.length);
 [session resetTickler:30];return [ep write:wire.bytes length:(unsigned)wire.length];
}
@interface UBXDockExecutor ()
@property NCSession *session;
@property(nonatomic,readwrite) BOOL usable;
@property(nonatomic,readwrite) NSUInteger transmittedBytes;
@property NSString *selectedSoup;
@property NSMutableSet<NSNumber *> *cursors;
@end
@implementation UBXDockExecutor
- (instancetype)initWithSession:(NCSession *)session {
 if((self=[super init])){_session=session;_usable=session!=nil;_cursors=[NSMutableSet new];}return self;
}
+ (int)sendCallBody:(NSData *)body session:(NCSession *)session {
 if(!body.length)return -28007;
 return endpointSend(session,'cgfn',body,YES);
}
- (void)invalidate {self.usable=NO;self.selectedSoup=nil;[self.cursors removeAllObjects];}
- (void)poison:(NSString *)message {
 [self invalidate];@try{newton_try{[self.session close];}newton_catch_all{}end_try;}@catch(NSException *e){}
 reject(message,@"UBXDockProtocol",@{@"sessionDisabled":@YES});
}
- (Ref)decode:(NCDockEvent *)event {
 RefVar value;BOOL failed=NO;
 newton_try {value=event.ref;}newton_catch_all{failed=YES;}end_try;
 if(failed)[self poison:@"Dock 对象无法解码；会话已停用，未重发。"];
 return value;
}
- (NCDockEvent *)exchange:(uint32_t)tag body:(NSData *)body expected:(uint32_t)expected mutating:(BOOL)mutating indefinite:(BOOL)indefinite {
 if(!self.usable)reject(@"此 Dock 执行器已停用，未重发。",@"UBXDockProtocol",@{@"sessionDisabled":@YES});
 if(!body||body.length>(tag=='cgfn'?callLimit:commandLimit))reject(@"Dock 请求超过配置边界。");
 NSUInteger size=16+(indefinite?body.length:((body.length+3)&~NSUInteger(3)));
 // Durable intent/cancellation must succeed before touching the endpoint.
 if(self.willSend)self.willSend(tag,size,mutating);
 int code=endpointSend(self.session,tag,body,indefinite);
 if(self.didSend)self.didSend(code);
 if(code){[self invalidate];reject(@"Dock 发送失败，结果需核对；未重发。",@"UBXDockSend",@{@"dockError":@(code),@"sessionDisabled":@YES});}
 self.transmittedBytes+=size;
 NCDockEvent *e=nil;NSString *receiveFailure=nil;
 newton_try {e=[self.session receiveEvent:0];}
 newton_catch_all {receiveFailure=[NSString stringWithFormat:@"Dock 接收异常（%s，数据 %ld）；未重发。",CurrentException()->name,(long)(intptr_t)CurrentException()->data];}end_try;
 if(receiveFailure)[self poison:receiveFailure];
 if(!e)[self poison:@"Dock 没有返回当前命令结果；未重发。"];
 if((e.tag=='dres'||e.tag=='adid'||e.tag=='ldta')&&e.dataLength!=4)[self poison:@"Dock 整数回复长度无效。"];
 if(e.tag=='dres'){
  if(e.value!=0)reject([NSString stringWithFormat:@"Newton 拒绝了当前原生命令（错误 %d）。",e.value],@"UBXDockRejected",@{@"dockError":@(e.value),@"replyTag":@"dres"});
  if(expected!='dres')[self poison:@"Dock 返回了不匹配的确认；未将其当成记录 ID。"];
 // The pinned SDK Cursor.mm asks for 'ref ', but its receiver only logs tag
 // mismatches. Actual OS 2.1 crsr/next return 'entr'. Accept both documented
 // object replies only for cursor reads, not for add/update/function replies.
 }else if(e.tag!=expected&&!(expected=='ref '&&e.tag=='entr'))[self poison:@"Dock 回复类型不匹配；会话已停用，未重发。"];
 if(expected=='cres'||expected=='entr'||expected=='ref '||expected=='stor'){
  NSUInteger limit=expected=='cres'?(self.maxCallReplyBytes?:callLimit):(expected=='entr'||expected=='ref ')?(self.maxEntryReplyBytes?:commandLimit):commandLimit;
  if(e.dataLength<2||e.dataLength>limit)[self poison:@"Dock 对象回复长度超过配置边界。"];
 }
 return e;
}
- (Ref)callBody:(NSData *)body {
 if(!body.length)reject(@"Dock 调用正文为空。");
 NCDockEvent *e=[self exchange:'cgfn' body:body expected:'cres' mutating:YES indefinite:YES];return [self decode:e];
}
- (Ref)callFunction:(const char *)name arguments:(RefArg)arguments {
 if(!name||!name[0]||strlen(name)>255||!IsArray(arguments))reject(@"无效的 Dock 函数调用。");
 RefVar fn(MakeSymbol(name));NSMutableData *body=[flatten(fn) mutableCopy];[body appendData:flatten(arguments,callLimit)];
 if(body.length>callLimit)reject(@"Dock 调用超过配置边界。");
 // cgfn has an indeterminate wire length: its two NSOF roots delimit it.
 return [self callBody:body];
}
- (void)selectStoreSignature:(int32_t)signature soup:(NSString *)soup {
 if(![soup isKindOfClass:NSString.class]||!soup.length||soup.length>25||[soup rangeOfString:[NSString stringWithFormat:@"%C",(unichar)0]].location!=NSNotFound)reject(@"无效的 Soup 名称。");
 if(self.cursors.count)reject(@"请先释放当前操作的游标，再切换存储或 Soup。");
 self.selectedSoup=nil;
 NCDockEvent *reply=[self exchange:'gsto' body:NSData.data expected:'stor' mutating:NO indefinite:NO];
 RefVar stores([self decode:reply]),selected;
 if(!IsArray(stores)||Length(stores)>64)[self poison:@"设备存储列表无效。"];
 unsigned count=0;for(unsigned i=0;i<Length(stores);i++){
  RefVar s(GetArraySlot(stores,i));if(!IsFrame(s))continue;RefVar sig(field(s,"signature"));
  if(ISINT(sig)&&RINT(sig)==signature){selected=s;count++;}
 }
 if(count!=1)reject(@"目标存储不存在或身份不唯一；不会改写默认存储。",@"UBXDockStore");
 RefVar store(AllocateFrame());for(const char *k:{"name","kind","signature"})SetFrameSlot(store,MakeSymbol(k),field(selected,k));
 [self exchange:'ssto' body:flatten(store) expected:'dres' mutating:NO indefinite:NO];
 NSMutableData *name=[[soup dataUsingEncoding:NSUTF16BigEndianStringEncoding]mutableCopy];uint16_t zero=0;[name appendBytes:&zero length:2];
 [self exchange:'ssou' body:name expected:'dres' mutating:NO indefinite:NO];self.selectedSoup=[soup copy];
}
- (void)beginImport {[self exchange:'dimp' body:NSData.data expected:'dres' mutating:NO indefinite:NO];}
- (void)endImport {if(!self.usable)return;int code=endpointSend(self.session,'opdn',NSData.data,NO);if(code)[self poison:@"Import 结束报文发送失败；已确认回执保留。"];}
- (int32_t)defaultStoreSignature {
 NCDockEvent *reply=[self exchange:'gsto' body:NSData.data expected:'stor' mutating:NO indefinite:NO];RefVar stores([self decode:reply]);
 if(!IsArray(stores)||Length(stores)>64)[self poison:@"设备存储列表无效。"];
 unsigned count=0;int32_t signature=0;
 for(unsigned i=0;i<Length(stores);i++){RefVar s(GetArraySlot(stores,i));if(IsFrame(s)&&NOTNIL(field(s,"defaultStore"))){RefVar sig(field(s,"signature"));if(!ISINT(sig)||NOTNIL(field(s,"readOnly")))reject(@"默认存储只读或身份无效。");signature=RINT(sig);count++;}}
 if(count!=1)reject(@"无法唯一确认默认存储；没有发送记录。");return signature;
}
- (void)requireSelection {if(!self.selectedSoup||!self.usable)reject(@"请先选择已核实身份的存储和 Soup。");}
- (Ref)readEntryID:(int32_t)uid {
 [self requireSelection];if(!validID(uid))reject(@"无效的记录 ID。");
 NCDockEvent *e=[self exchange:'rete' body:word(uid) expected:'entr' mutating:NO indefinite:NO];RefVar value([self decode:e]);
 if(!IsFrame(value)||!ISINT(field(value,"_uniqueId"))||RINT(field(value,"_uniqueId"))!=uid)[self poison:@"读回记录身份不匹配。"];
 return value;
}
- (int32_t)addEntry:(RefArg)entry {
 [self requireSelection];if(!IsFrame(entry)||!ISNIL(field(entry,"_uniqueId")))reject(@"新增记录不能携带设备 ID。");
 NCDockEvent *e=[self exchange:'adde' body:flatten(entry) expected:'adid' mutating:YES indefinite:NO];
 if(!validID(e.value))[self poison:@"Newton 返回了无效记录 ID。"];
 return e.value;
}
- (void)changeEntry:(RefArg)entry {
 [self requireSelection];if(!IsFrame(entry)||!ISINT(field(entry,"_uniqueId"))||!validID(RINT(field(entry,"_uniqueId"))))reject(@"修改记录必须包含有效 ID。");
 [self exchange:'cent' body:flatten(entry) expected:'dres' mutating:YES indefinite:NO];
}
- (int32_t)openCursor:(RefArg)specification {
 [self requireSelection];if(!ISNIL(specification)&&!IsFrame(specification))reject(@"无效的原生查询条件。");
 if(self.cursors.count>=4)reject(@"当前操作的原生游标数量达到上限。");
 RefVar request(AllocateFrame());SetFrameSlot(request,MakeSymbol("querySpec"),specification);
 NCDockEvent *e=[self exchange:'qury' body:flatten(request) expected:'ldta' mutating:NO indefinite:NO];
 // Cursor IDs are opaque 32-bit protocol handles, not Newton integer entry IDs.
 if([self.cursors containsObject:@(e.value)])[self poison:@"设备返回了重复的活动游标。"];
 [self.cursors addObject:@(e.value)];return e.value;
}
- (Ref)cursorEntry:(int32_t)cursor advance:(BOOL)advance {
 if(![self.cursors containsObject:@(cursor)])reject(@"游标不属于当前操作。");
 NCDockEvent *e=[self exchange:advance?'next':'crsr' body:word(cursor) expected:'ref ' mutating:NO indefinite:NO];
 RefVar value([self decode:e]);if(!ISNIL(value)&&!IsFrame(value))[self poison:@"游标返回了无效记录。"];
 return value;
}
- (void)closeCursor:(int32_t)cursor {
 if(![self.cursors containsObject:@(cursor)])reject(@"游标不属于当前操作。");
 [self exchange:'cfre' body:word(cursor) expected:'dres' mutating:NO indefinite:NO];[self.cursors removeObject:@(cursor)];
}
@end
