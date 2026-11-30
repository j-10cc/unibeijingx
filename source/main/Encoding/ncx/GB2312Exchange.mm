// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "NCXAPI.h"
#import "DockExecutor.h"
#import "RecordFiles.h"
#import "NativeImport.h"
#import "StandardImportDock.h"
#import "StandardExport.h"
#import "BackendTask.h"
#import "native/Support.h"
#import <objc/runtime.h>
#import "OperationLog.h"
#import "RPCGuard.h"
#import "OnlineWindow.h"
#import "delivery/ConnectionWindow.h"
#include <vector>
#include <zlib.h>
@interface NCDockProtocolController (UBXImportCompletion)
- (void)importDone:(int)error;
@end

static const uint32_t kExchangeEvent = 'UBGX';
static const NSUInteger kArchiveLimit = 4194304;
static NSDictionary *archiveTool(NSData *data, NSString *operation, NSProgress *progress=nil, void (^notice)(NSDictionary *)=nil, NSURL *standardDestination=nil) {
    if (!data || data.length>kArchiveLimit) return @{@"error":@"输入超过 4 MiB 协调信封限制；单条标准投影使用其自身限额。"};
    NSBundle *bundle=[NSBundle bundleForClass:NSClassFromString(@"UBXGB2312Exchange")];
    NSURL *helper=[bundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/UBXBackend"];
    if (![NSFileManager.defaultManager isExecutableFileAtPath:helper.path]) return @{@"error":@"配套原生后端缺失或不可执行；请重新安装匹配的 NCX 扩展。"};
    NSURL *directory=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager; NSError *error=nil;
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:&error]) return @{@"error":error.localizedDescription};
    NSURL *input=[directory URLByAppendingPathComponent:@"input"], *output=[directory URLByAppendingPathComponent:@"output"];
    NSDictionary *reply=nil;
    if (![data writeToURL:input options:NSDataWritingAtomic error:&error]) reply=@{@"error":error.localizedDescription};
    else {
        NSTask *task=[NSTask new];
        UBXConfigureBackendTask(task,helper,@[operation,input.path,output.path]);
        NSPipe *messages=[NSPipe pipe];task.standardError=messages;task.standardOutput=[NSFileHandle fileHandleWithNullDevice];
        if (![task launchAndReturnError:&error]) reply=@{@"error":error.localizedDescription};
        else {
            if(progress) {
                NSData *last=nil;
                while(task.isRunning) {
                    if(progress.cancelled){[task terminate];break;}
                    NSData *current=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"notice"]];
                    if(current && ![current isEqual:last]){last=current;NSDictionary *value=[NSJSONSerialization JSONObjectWithData:current options:0 error:NULL];if(notice&&[value isKindOfClass:NSDictionary.class])dispatch_async(dispatch_get_main_queue(),^{notice(value);});}
                    [NSThread sleepForTimeInterval:0.1];
                }
            }
            NSData *message=[messages.fileHandleForReading readDataToEndOfFile];[task waitUntilExit];
            if(progress.cancelled)reply=@{@"error":@"在线操作已取消；没有发送 Newton 数据。",@"cancelled":@YES};
            else if (task.terminationStatus!=0) reply=@{@"error":[[NSString alloc] initWithData:message encoding:NSUTF8StringEncoding] ?: @"扩展交换包校验失败。"};
            else {
                if (standardDestination) {
                    NSData *reportData=[NSData dataWithContentsOfURL:[output URLByAppendingPathComponent:@"report.json"]];
                    NSDictionary *report=reportData?[NSJSONSerialization JSONObjectWithData:reportData options:0 error:&error]:nil;
                    if (![report[@"schema"] isEqual:@"ubx.standard-files/1"])
                        reply=@{@"error":@"导出缺少有效文件清单。"};
                    else if (UBXPublishStandardFiles(output,standardDestination,progress,&error))
                        reply=@{@"outputDirectory":standardDestination.path,@"report":report};
                    else reply=@{@"error":error.localizedDescription?:@"无法保存导出文件夹。"};
                } else {
                NSData *result=[NSData dataWithContentsOfURL:output options:0 error:&error];
                reply=result?@{@"data":result}:@{@"error":error.localizedDescription ?: @"无法读取交换包。"};
                }
            }
        }
    }
    [fm removeItemAtURL:directory error:NULL];return reply;
}
static Ref slot(RefArg r, const char *key) { return GetFrameSlot(r, MakeSymbol(key)); }
static void put(RefArg r, const char *key, RefArg value) { SetFrameSlot(r, MakeSymbol(key), value); }
static Ref stringRef(NSString *s) {
    std::vector<UniChar> chars(s.length + 1);
    [s getCharacters:chars.data() range:NSMakeRange(0, s.length)];
    return MakeStringOfLength(chars.data(), (ArrayIndex)s.length);
}
static NSString *nsString(RefArg r) {
    if (!IsString(r)) return nil;
    return [NSString stringWithCharacters:GetUString(r) length:Length(r)/2-1];
}
static Ref requestRef(NSDictionary *job) {
    RefVar r(AllocateFrame());
    put(r, "protocol", MAKEINT(1));
    put(r, "hostRevision", MAKEINT(1));
    put(r, "action", MakeSymbol([job[@"action"] UTF8String]));
    put(r, "kind", MakeSymbol([job[@"kind"] UTF8String]));
    put(r, "offset", MAKEINT([job[@"offset"] intValue]));
    if ([job[@"replacementConfirmed"] isEqual:@YES]) put(r,"replacementConfirmed",TRUEREF);
    if ([job[@"clearKinds"] isKindOfClass:NSArray.class]) {
        RefVar scope(MakeArray((ArrayIndex)[job[@"clearKinds"] count]));
        for(NSUInteger i=0;i<[job[@"clearKinds"] count];i++) SetArraySlot(scope,(ArrayIndex)i,MakeSymbol([job[@"clearKinds"][i] UTF8String]));
        put(r,"clearKinds",scope);
    }
    if (job[@"token"]) put(r,"token",stringRef(job[@"token"]));
    if (job[@"command"]) put(r,"command",MakeSymbol([job[@"command"] UTF8String]));
    for (NSString *key in @[@"wireTotal",@"wireA",@"wireB"]) {
        if (job[key]) put(r,key.UTF8String,MAKEINT([job[key] intValue]));
    }
    if (job[@"name"]) put(r, "name", stringRef(job[@"name"]));
    NSData *data = job[@"data"];
    if (data && [job[@"action"] isEqual:@"archiveImport"]) {
        CPtrPipe pipe; pipe.init((void *)data.bytes, data.length, false, NULL);
        put(r,"bundle",UnflattenRef(pipe));
    } else if (data) {
        RefVar binary(AllocateBinary(MakeSymbol("binary"), (ArrayIndex)data.length));
        WITH_LOCKED_BINARY(binary, p) { memcpy(p, data.bytes, data.length); } END_WITH_LOCKED_BINARY(binary)
        put(r, "bytes", binary);
    }
    NSArray *refs = job[@"refs"];
    if (refs) {
        RefVar array(MakeArray((ArrayIndex)refs.count));
        for (NSUInteger i=0; i<refs.count; i++) {
            NSDictionary *ref = refs[i]; RefVar item(AllocateFrame());
            put(item, "soup", stringRef(ref[@"soup"]));
            put(item, "id", MAKEINT([ref[@"id"] intValue]));
            if (ref[@"storeSignature"]) put(item,"storeSignature",MAKEINT([ref[@"storeSignature"] intValue]));
            if (ref[@"topic"]) put(item, "topic", MAKEINT([ref[@"topic"] intValue]));
            SetArraySlot(array, (ArrayIndex)i, item);
        }
        put(r, "refs", array);
    }
    return r;
}
static NSArray *descriptors(RefArg array) {
    if (!IsArray(array)) return @[];
    NSMutableArray *result = [NSMutableArray array];
    for (ArrayIndex i=0; i<Length(array); i++) {
        RefVar r(GetArraySlot(array, i));
        NSMutableDictionary *item = [NSMutableDictionary dictionary];
        item[@"soup"] = nsString(slot(r,"soup")) ?: @"";
        RefVar idRef(slot(r,"id")); item[@"id"] = @(RVALUE(idRef));
        RefVar storeRef(slot(r,"storeSignature"));if(ISINT(storeRef))item[@"storeSignature"]=@(((long)(Ref)storeRef)>>kRefTagBits);
        RefVar modified(slot(r,"modified"));if(ISINT(modified))item[@"modified"]=@(((long)(Ref)modified)>>kRefTagBits);
        RefVar topic(slot(r,"topic")); if (ISINT(topic)) item[@"topic"] = @(RVALUE(topic));
        item[@"title"] = nsString(slot(r,"title")) ?: @"";
        for (NSString *key in @[@"recordType",@"when",@"identity"]) item[key]=nsString(slot(r,key.UTF8String)) ?: @"";
        [result addObject:item];
    }
    return result;
}
static NSDictionary *replyDictionary(RefArg reply) {
    if (!IsFrame(reply)) return @{@"error":@"Newton 未返回交换结果。请确认设备组件已安装，必要时断开并重连；导入中断时先核对 Newton 记录，避免重复。"};
    if (ISNIL(slot(reply,"ok"))) {
        NSMutableDictionary *error=[@{@"error":nsString(slot(reply,"message"))?:@"Newton 拒绝了文件交换。",@"writeOutcome":nsString(slot(reply,"writeOutcome"))?:@"unknown",@"recordFailure":@(!ISNIL(slot(reply,"recordFailure")))} mutableCopy];
        NSString *token=nsString(slot(reply,"wireToken"));
        if(token&&slot(reply,"wirePreDispatch")==TRUEREF){error[@"wireToken"]=token;error[@"wirePreDispatch"]=@YES;}
        return error;
    }
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithObject:@YES forKey:@"ok"];
    for (NSString *key in @[@"standardFileRevision",@"recordTransferRevision",@"sequentialListRevision",@"exportPartRevision",@"protocol",@"componentBuild",@"snapshotWireBytes",@"snapshotWireNodes",@"snapshotChildren",@"snapshotRevision",@"snapshotTransferRevision",@"snapshotChunkBytes",@"snapshotTextRevision",@"snapshotChecksumRevision",@"snapshotRecordRevision",@"storeReferenceRevision",@"importPolicyRevision",@"archivePreflightRevision",@"cityReferenceRevision",@"printerReferenceRevision",@"namesFieldRevision",@"legacyTodoRevision",@"fontInspectionRevision",@"companionFontStyleRevision",@"datesExceptionRevision",@"archiveWireBytes",@"archiveWireNodes",@"archiveWireDepth",@"archiveAttachments",@"ntEncodingRevision",@"ntEncodingStoreRevision",@"capeIntegrationRevision",@"taskCount",@"materializedCount",@"cleared",@"apiRevision",@"hostMinRevision",@"semanticRevision",@"listRevision",@"csvVersion",@"archiveVersion",@"recurringTodoRevision",@"nativeBehaviorRevision",@"annualLinkRevision",@"shortMeetingEditorRevision",@"ordinaryTodoEditorRevision",@"noteBytes",@"csvBytes",@"records",@"archiveContentBytes"]) {
        RefVar value(slot(reply,key.UTF8String)); if (ISINT(value)) out[key]=@(RVALUE(value));
    }
    for (NSString *key in @[@"componentVersion",@"companionFontVersion",@"companionFontVariant"]) {
        NSString *value=nsString(slot(reply,key.UTF8String)); if (value) out[key]=value;
    }
    for (NSString *key in @[@"wireRevision",@"clearBatchRevision",@"safeWriteRevision",@"wireTotal",@"wireOffset",@"wireA",@"wireB"]) {
        RefVar value(slot(reply,key.UTF8String));if(ISINT(value))out[key]=@(RVALUE(value));
    }
    RefVar signature(slot(reply,"defaultStoreSignature"));
    if(ISINT(signature))out[@"defaultStoreSignature"]=@(((long)(Ref)signature)>>kRefTagBits);
    NSString *storeName=nsString(slot(reply,"defaultStoreName"));if(storeName)out[@"defaultStoreName"]=storeName;
    if(slot(reply,"defaultStoreReadOnly")==TRUEREF)out[@"defaultStoreReadOnly"]=@YES;
    NSString *wireToken=nsString(slot(reply,"wireToken"));if(wireToken)out[@"wireToken"]=wireToken;
    if(slot(reply,"pendingClear")==TRUEREF)out[@"pendingClear"]=@YES;
    if(slot(reply,"clearMutated")==TRUEREF)out[@"clearMutated"]=@YES;
    Ref fontInstalled=slot(reply,"companionFontInstalled");
    if (ISNIL(fontInstalled) || fontInstalled==TRUEREF) out[@"companionFontInstalled"]=@(fontInstalled==TRUEREF);
    RefVar rows(slot(reply,"rows")); if (IsArray(rows)) out[@"rows"] = descriptors(rows);
    for (NSString *key in @[@"refs",@"taskRefs",@"materializedRefs",@"identities"]) {RefVar refs(slot(reply,key.UTF8String));if(IsArray(refs))out[key]=descriptors(refs);}
    RefVar next(slot(reply,"next")); if (ISINT(next)) out[@"next"] = @(RVALUE(next));
    RefVar count(slot(reply,"count")); if (ISINT(count)) out[@"count"] = @(RVALUE(count));
    RefVar dependencies(slot(reply,"dependencies")); if (ISINT(dependencies)) out[@"dependencies"] = @(RVALUE(dependencies));
    RefVar bytes(slot(reply,"bytes"));
    if (IsBinary(bytes) && !IsString(bytes)) {
        WITH_LOCKED_BINARY(bytes, p) { out[@"data"] = [NSData dataWithBytes:p length:Length(bytes)]; } END_WITH_LOCKED_BINARY(bytes)
    }
    RefVar bundle(slot(reply,"bundle"));
    if (IsFrame(bundle)) {
        std::vector<unsigned char> data((size_t)FlattenRefSize(bundle));
        CPtrPipe pipe;pipe.init(data.data(),data.size(),false,NULL);FlattenRef(bundle,pipe);
        out[@"data"]=[NSData dataWithBytes:data.data() length:(NSUInteger)pipe.writePosition()];
    }
    return out;
}

// Validate the same reported contract for UI and test callers. No cached
// capabilities survive a reconnect or an on-device component replacement.
static NSString *capabilityError(NSDictionary *info, NSDictionary *job) {
    if (info[@"error"]) return info[@"error"];
    if ([job[@"wireRequired"] boolValue]&&(![info[@"wireRevision"] isEqual:@1]||
        (job[@"recordFile"]&&![info[@"clearBatchRevision"] isEqual:@1])))
        return @"请安装本 NCX 附带的 GB2312 Encoding 组件，然后重新连接。";
    if([job[@"action"]isEqual:@"standardExport"]&&![info[@"standardFileRevision"]isEqual:@1])
        return @"请安装本 NCX 附带的 GB2312 Encoding 组件，然后重连，以使用 VCF／ICS 本地导出。";
    if([job[@"wireRequired"]boolValue]&&job[@"recordFile"]&&![info[@"safeWriteRevision"]isEqual:@1])
        return @"请先安装配套的 GB2312 Encoding 组件，启用低内存和存储目标保护。";
    if(![info[@"storeReferenceRevision"] isEqual:@1])return @"请安装配套 GB2312 Encoding 组件，以正确辨识存储卡与内部记录。";
    if([info[@"componentBuild"] integerValue]<36)return @"请安装本 NCX 附带的 GB2312 Encoding 组件，以启用存储卡身份及 Cape 元数据修复，再断开并重新连接。";
    if((job[@"recordFile"]||job[@"partExport"]||[job[@"action"]isEqual:@"listCursor"])&&(![info[@"recordTransferRevision"]isEqual:@1]||![info[@"sequentialListRevision"]isEqual:@1]||![info[@"exportPartRevision"]isEqual:@1]||[info[@"componentBuild"]integerValue]<37))return @"请安装配套 GB2312 Encoding 组件，再使用当前文件交换。";
    if ([@[@"import",@"archiveImport"] containsObject:job[@"action"]] && ![info[@"importPolicyRevision"] isEqual:@2])
        return @"设备组件不支持标准清空导入，请安装配套 Encoding.pkg 并重连。";
    for (NSString *key in @[@"protocol",@"apiRevision",@"hostMinRevision",@"semanticRevision",@"listRevision",@"nativeBehaviorRevision",@"annualLinkRevision",@"shortMeetingEditorRevision",@"ordinaryTodoEditorRevision"])
        if (![info[key] isKindOfClass:NSNumber.class] || [info[key] integerValue]!=1)
            return @"设备组件版本／能力不兼容。请安装本 NCX bundle 附带的 Encoding.pkg，断开并重新连接。";
    if (![info[@"recurringTodoRevision"] isEqual:@2] || ![info[@"componentBuild"] isKindOfClass:NSNumber.class] || [info[@"componentBuild"] integerValue]<21) return @"设备组件缺少原生待办处理能力，请安装配套组件并重新连接。";
    if (![info[@"ntEncodingRevision"] isEqual:@2] || ![info[@"ntEncodingStoreRevision"] isEqual:@1] || ![info[@"capeIntegrationRevision"] isEqual:@1]) return @"设备编码能力不匹配，请安装配套组件并重新连接。";
    if (![info[@"archivePreflightRevision"] isEqual:@1] || ![info[@"datesExceptionRevision"] isEqual:@2]) return @"设备组件缺少原生字段或嵌套例外校验，请安装配套组件并重新连接。";
    if (![info[@"archiveVersion"] isEqual:@3] || ![info[@"cityReferenceRevision"] isEqual:@2] || ![info[@"printerReferenceRevision"] isEqual:@1] || ![info[@"namesFieldRevision"] isEqual:@1] || ![info[@"legacyTodoRevision"] isEqual:@1] || ![info[@"fontInspectionRevision"] isEqual:@1]) return @"设备组件缺少原生字段／关联交换能力，请安装配套组件并重新连接。";
    if (![info[@"companionFontInstalled"] isKindOfClass:NSNumber.class] || ![info[@"companionFontStyleRevision"] isKindOfClass:NSNumber.class]) return @"设备组件未报告字体兼容状态，请更新配套组件。";
    if ([info[@"companionFontInstalled"] boolValue] && [info[@"companionFontStyleRevision"] integerValue]<5) return @"已安装的 UniBeijingX 字体过旧。请更新配套 Font 1.0.1（保留 Lite／Full 选择），再继续文件交换。";
    if (![info[@"componentVersion"] isKindOfClass:NSString.class] || ![info[@"componentVersion"] length]) return @"设备组件未报告版本，请安装配套组件并重新连接。";
    NSDictionary *limits=@{@"noteBytes":@4096,@"records":@100,@"archiveContentBytes":@196608,@"archiveWireBytes":@262144,@"archiveWireNodes":@16000,@"archiveWireDepth":@32,@"archiveAttachments":@256};
    for (NSString *key in limits)
        if (![info[key] isKindOfClass:NSNumber.class] || [info[key] integerValue]<[limits[key] integerValue]) return @"设备组件容量与宿主不匹配，请安装配套组件并重新连接。";
    return nil;
}
@interface UBXExchangeOperation : NSObject
@property UBXOperationLog *log;
@property NSString *identifier;
@property BOOL cancelRequested;
@property BOOL userCancelled;
@property BOOL payloadSent;
@property BOOL deviceSucceeded;
@property BOOL rpcInterrupted;
@property NSDictionary *deviceResult;
@property(copy) void (^progress)(NSString *);
- (BOOL)phase:(NSString *)phase fields:(NSDictionary *)fields error:(NSError **)error;
- (BOOL)beginPayload:(NSError **)error;
- (void)cancel;
- (NSDictionary *)resolveReply:(NSDictionary *)reply importing:(BOOL)importing;
@end

static NSTimeInterval snapshotWaitDeadline(NSUInteger length) {return MIN(600.0,MAX(180.0,60.0+length/512.0));}
static NSDictionary *communicationException(const char *name, intptr_t data) {
    NSString *domain=name?[NSString stringWithUTF8String:name]:@"NewtonException";
    return @{@"error":[NSString stringWithFormat:@"Dock 通信异常（%@，数据 %ld）；未自动重试。",domain,(long)data],@"exceptionDomain":domain,@"exceptionData":@(data)};
}
static NSDictionary *boundedRPC(NCDockProtocolController *dock,UBXExchangeOperation *operation,
                               NSDictionary *description,NSTimeInterval seconds,BOOL cleaning,
                               NSDictionary *(^work)(void (^queued)(int))) {
    NSMutableDictionary *meta=[description mutableCopy];meta[@"rpcID"]=NSUUID.UUID.UUIDString;
    meta[@"status"]=@"prepared";meta[@"deadlineSeconds"]=@(seconds);NSError *journalError=nil;
    BOOL (^save)(NSDictionary *)=^BOOL(NSDictionary *m){return !operation.identifier||[operation.log recordRPC:operation.identifier metadata:m error:NULL];};
    if(operation.identifier&&![operation.log recordRPC:operation.identifier metadata:meta error:&journalError])
        return @{@"error":journalError.localizedDescription?:@"无法记录 RPC；没有发送本次请求。",@"writeOutcome":@"notWritten"};
    if(operation.cancelRequested&&!cleaning)return @{@"error":@"已停止；没有发送本次请求。",@"cancelled":@YES,@"writeOutcome":@"notWritten"};
    double started=UBXRPCNow();
    UBXRPCGuard *guard=[[UBXRPCGuard alloc]initWithSession:dock.session timeout:seconds cancelled:^BOOL{return !cleaning&&operation.cancelRequested;}];
    __block BOOL traceOK=YES;
    void (^queued)(int)=^(int code){NSMutableDictionary *m=[meta mutableCopy];m[@"status"]=@"sendReturned";m[@"sendResult"]=@(code);m[@"elapsedSeconds"]=@(UBXRPCNow()-started);traceOK=save(m)&&traceOK;};
    __block NSDictionary *result=nil;
    @try {
        newton_try {result=work(queued);}
        newton_catch_all {result=communicationException(CurrentException()->name,(intptr_t)CurrentException()->data);} end_try;
    } @catch(NSException *e) {
        NSMutableDictionary *failure=[@{@"error":e.reason?:[@"Dock 调用异常：" stringByAppendingString:e.name],@"exceptionDomain":e.name} mutableCopy];
        for(NSString *key in @[@"dockError",@"replyTag",@"sessionDisabled"])if(e.userInfo[key])failure[key]=e.userInfo[key];result=failure;
    }
    if([result[@"sessionDisabled"] boolValue])operation.rpcInterrupted=YES;
    NSString *termination=[guard finish];
    if(termination){operation.rpcInterrupted=YES;result=@{@"error":[termination isEqual:@"timedOut"]?@"本次 Dock 请求已超过等待期限，会话已停用；结果需核对，未重发。":@"已停止等待并停用当前 Dock 会话；已发出的请求结果需核对，未重发。",@"rpcTermination":termination,@"sessionDisabled":@YES,@"cancelled":@([termination isEqual:@"cancelled"])};}
    if(guard.closeError){NSMutableDictionary *r=[result mutableCopy];r[@"closeError"]=guard.closeError;result=r;}
    NSMutableDictionary *end=[meta mutableCopy];end[@"status"]=termination?:((result[@"error"])?@"failed":@"reply");end[@"elapsedSeconds"]=@(UBXRPCNow()-started);end[@"ok"]=@(!result[@"error"]&&([result[@"ok"] boolValue]||[result[@"exists"] boolValue]));
    for(NSString *key in @[@"replyTag",@"dockError",@"exceptionDomain",@"exceptionData",@"cleared",@"closeError"])if(result[key])end[key]=result[key];
    traceOK=save(end)&&traceOK;
    if(!traceOK){NSMutableDictionary *r=[result mutableCopy]?:[NSMutableDictionary new];r[@"journalWarning"]=@"RPC 元数据未完整保存；请核对操作记录。";result=r;}
    return result?:@{@"error":@"Dock 没有返回结果。"};
}
static NSDictionary *callExchange(NCDockProtocolController *dock,NSDictionary *job,UBXExchangeOperation *operation=nil) {
    NSData *serialized=job[@"snapshotCall"];
    NSMutableDictionary *meta=[@{@"command":job[@"rpcCommand"]?:job[@"action"]?:@"exchange",@"kind":job[@"kind"]?:@"names"} mutableCopy];
    for(NSString *key in @[@"rpcIndex",@"rpcStep"])if(job[key])meta[key]=job[key];
    if(serialized.length){
        meta[@"requestBytes"]=@(serialized.length);meta[@"requestSHA256"]=[UBXOperationLog fingerprint:serialized];
        return boundedRPC(dock,operation,meta,snapshotWaitDeadline(serialized.length),[job[@"rpcCleanup"] boolValue],^NSDictionary *(void (^queued)(int)){
            UBXDockExecutor *executor=[[UBXDockExecutor alloc]initWithSession:dock.session];executor.didSend=queued;
            RefVar value([executor callBody:serialized]);NSMutableDictionary *reply=[replyDictionary(value) mutableCopy];reply[@"replyTag"]=@"cres";return reply;
        });
    }
    RefVar args(MakeArray(1));RefVar request(requestRef(job));SetArraySlot(args,0,request);RefVar name(MakeSymbol("UBXFileExchange:UBX"));
    for(unsigned n=0;n<4;n++){
        RefVar padding(AllocateBinary(MakeSymbol("binary"),n));WITH_LOCKED_BINARY(padding,p){memset(p,0,n);}END_WITH_LOCKED_BINARY(padding)
        put(request,"transportPadding",padding);if((FlattenRefSize(name)+FlattenRefSize(args))%4==0)break;
    }
    meta[@"encoding"]=@"joined NSOF";meta[@"requestBytes"]=@(FlattenRefSize(name)+FlattenRefSize(args));
    return boundedRPC(dock,operation,meta,snapshotWaitDeadline([job[@"data"] length]),[job[@"rpcCleanup"] boolValue],^NSDictionary *(void (^queued)(int)){
        UBXDockExecutor *executor=[[UBXDockExecutor alloc]initWithSession:dock.session];executor.didSend=queued;
        if ([job[@"action"] isEqual:@"wire"]) executor.maxCallReplyBytes=2032;
        RefVar value([executor callFunction:"UBXFileExchange:UBX" arguments:args]);
        NSMutableDictionary *reply=[replyDictionary(value) mutableCopy];reply[@"replyTag"]=@"cres";return reply;
    });
}

#include "ExchangeWire.inc"

// A per-operation object outlives disconnects. Late replies cannot change a
// newer operation's cancellation state or overwrite its durable record.
@implementation UBXExchangeOperation
- (BOOL)phase:(NSString *)phase fields:(NSDictionary *)fields error:(NSError **)error {
    NSMutableDictionary *values=[fields mutableCopy]?:[NSMutableDictionary dictionary];values[@"phase"]=phase;
    BOOL ok=!self.identifier || [self.log update:self.identifier fields:values error:error];
    if (ok && self.progress) self.progress(phase);return ok;
}
- (BOOL)beginPayload:(NSError **)error {
    @synchronized(self) {
        if (self.cancelRequested) return NO;
        // Write ahead of the potentially mutating RPC. A crash here is
        // conservatively unknown, never an excuse to replay an import.
        if (![self phase:@"sending" fields:@{@"payloadSent":@YES} error:error]) return NO;
        self.payloadSent=YES;return YES;
    }
}
- (void)cancel { @synchronized(self) { self.cancelRequested=YES; } }
- (NSDictionary *)resolveReply:(NSDictionary *)reply importing:(BOOL)importing {
    @synchronized(self) {
    if (importing && self.deviceSucceeded && self.deviceResult) return self.deviceResult;
    if (!reply[@"error"]) return reply;
    NSString *state=importing && self.payloadSent && ![reply[@"writeOutcome"] isEqual:@"notWritten"]?@"unknown":([reply[@"cancelled"] boolValue]?@"cancelled":([reply[@"partialConfirmed"]boolValue]?@"partial":(self.payloadSent?@"failed":@"notSent")));
    NSString *message=reply[@"error"];
    if ([state isEqual:@"unknown"]) message=[message stringByAppendingString:@" 替换未确认完成，原数据可能已清空并部分导入；请核对操作记录，旧请求结束后重新执行完整替换。"];
    else if ([state isEqual:@"partial"]) message=[message stringByAppendingString:@" 本次已确认的清空或写入保留；停止请求没有继续修改。详情见操作记录。"];
    else if (!self.payloadSent) message=[message stringByAppendingString:@" 尚未发送清空或写入请求。"];
    NSError *error=nil;
    if (![self phase:@"finished" fields:@{@"state":state,@"message":message} error:&error]) message=[message stringByAppendingFormat:@" 操作记录更新失败：%@。",error.localizedDescription];
    NSMutableDictionary *updated=[reply mutableCopy];updated[@"error"]=message;updated[@"operationState"]=state;return updated;
    }
}
@end

@interface UBXDockExchange : NSObject
@property(weak) NCDockProtocolController *dock;
@property NSDictionary *job;
@property NSDictionary *batchInfo;
@property NSDictionary *connectionInfo;
@property(weak) NCSession *capabilitySession;
@property BOOL exportRetried;
@property NCSession *blockedSession;
@property NSUInteger batchStep;
@property BOOL batchMayWrite;
@property NSMutableArray *batchRefs;
@property NSUInteger batchCount;
@property NSUInteger batchTasks;
@property NSUInteger batchDependencies;
@property NSMutableArray *recordResults;
@property NSUInteger recordIndex;
@property BOOL fileChecked,fileStarted,fileCleared,fileClearMutated;
@property NSUInteger clearStep;
@property UBXWireCall *wireCall;
@property UBXRecordExport *exportParts;
@property(copy) NSData *(^standardEncoder)(NSDictionary *);
@property(copy) void (^completion)(NSDictionary *);
- (NSArray *)eventTags;
- (NSProgress *)setupProgress;
- (void)do_UBGX:(NCDockEvent *)event;
- (NSDictionary*)recordStep:(NSDictionary*)job more:(BOOL*)more;
- (NSDictionary*)exportStep:(NSDictionary*)job more:(BOOL*)more;
- (NSDictionary*)exchangeStep:(NSDictionary*)request operation:(UBXExchangeOperation*)op beforeExecute:(BOOL (^)(void))beforeExecute;
- (void)finish:(NSDictionary *)result job:(NSDictionary *)job;
@end
@implementation UBXDockExchange
- (id)init {
    if ((self=[super init])) [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(disconnected:) name:@"DockDidDisconnect" object:nil];
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)disconnected:(NSNotification *)notification {
    if (notification.object!=self.dock) return;
    // The native notification is posted after the protocol loop has ended.
    // Only then may a later handshake reuse the same NCSession object.
    if(self.blockedSession==self.dock.session)self.blockedSession=nil;
    NSDictionary *job=self.job;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self finish:@{@"error":@"Dock 连接已断开。"} job:job];
    });
}
- (void)finish:(NSDictionary *)result job:(NSDictionary *)job {
    if (!job || self.job!=job) return;
    if(result[@"error"] && (job[@"recordFile"])){
        NSMutableDictionary *r=[result mutableCopy];
        BOOL knownNoWrite=[result[@"writeOutcome"]isEqual:@"notWritten"]&&![(UBXExchangeOperation*)job[@"operation"]rpcInterrupted];
        r[@"writeOutcome"]=(!self.batchMayWrite||knownNoWrite)?@"notWritten":@"unknown";
        if(knownNoWrite&&(self.fileClearMutated||self.batchCount))r[@"partialConfirmed"]=@YES;
        r[@"recordResults"]=[self.recordResults copy];r[@"count"]=@(self.batchCount);r[@"refs"]=[self.batchRefs copy];
        [(UBXExchangeOperation *)job[@"operation"] phase:@"recordStopped" fields:@{@"recordResults":[self.recordResults copy],@"count":@(self.batchCount),@"refs":[self.batchRefs copy]} error:NULL];result=r;
    }
    if (result[@"error"]) [(UBXExchangeOperation *)job[@"operation"] cancel];
    if([(UBXExchangeOperation *)job[@"operation"] rpcInterrupted])self.blockedSession=self.dock.session;
    self.dock.operationInProgress=0;
    void (^done)(NSDictionary *)=self.completion;
    self.job=nil; self.completion=nil;self.exportParts=nil;self.wireCall=nil;
    if (done) done(result);
}
- (NSArray *)eventTags { return @[@"UBGX"]; }
- (NSProgress *)setupProgress { return nil; }
#include "RecordCoordinator.inc"
- (NSDictionary*)exchangeStep:(NSDictionary*)request operation:(UBXExchangeOperation*)op beforeExecute:(BOOL (^)(void))beforeExecute {
    if(![self.batchInfo[@"wireRevision"] isEqual:@1]){
        if(beforeExecute&&!beforeExecute())return @{@"error":@"请求未发送。",@"writeOutcome":@"notWritten"};
        return callExchange(self.dock,request,op);
    }
    if(!self.wireCall)self.wireCall=[[UBXWireCall alloc]initWithRequest:request beforeExecute:beforeExecute];
    NSDictionary *reply=[self.wireCall advance:self.dock operation:op];
    if(reply)self.wireCall=nil;
    return reply;
}
- (void)do_UBGX:(NCDockEvent *)event {
    NSDictionary *job=self.job;NCDockProtocolController *dock=self.dock;
    if(!job||!dock)return;
    UBXExchangeOperation *operation=job[@"operation"];
    __block NSDictionary *result=nil;__block BOOL more=NO;
    newton_try {
        [dock setDesktopControl:YES];NSError *logError=nil;
        if(operation.cancelRequested&&!job[@"recordFile"])result=@{@"error":@"已停止后续步骤。",@"cancelled":@YES};
        if(self.capabilitySession!=dock.session){self.connectionInfo=nil;self.capabilitySession=dock.session;}
        NSDictionary *info=self.batchInfo?:self.connectionInfo;
        if([job[@"action"]isEqual:@"info"])info=nil;
        if(info){NSString*failure=capabilityError(info,job);if(failure)result=@{@"error":failure};}
        if(!result&&!info){
            if(![operation phase:@"probing" fields:nil error:&logError])result=@{@"error":logError.localizedDescription};
            else {
                RefVar args(MakeArray(1));SetArraySlot(args,0,MakeSymbol("UBXFileExchange:UBX"));
                NSDictionary *probe=boundedRPC(dock,operation,@{@"command":@"GlobalFnExists",@"encoding":@"joined NSOF"},180,NO,^NSDictionary *(void (^queued)(int)){
                    UBXDockExecutor *executor=[[UBXDockExecutor alloc]initWithSession:dock.session];executor.didSend=queued;
                    RefVar exists([executor callFunction:"GlobalFnExists" arguments:args]);return @{@"exists":@(!ISNIL(exists))};
                });
                if(probe[@"error"])result=probe;
                else if(![probe[@"exists"] boolValue])result=@{@"error":@"NCX 未确认设备组件；请安装配套组件后重连。"};
                else {info=callExchange(dock,@{@"action":@"info",@"kind":@"notes"},operation);NSString *error=capabilityError(info,job);
                    if(error)result=@{@"error":error};
                    else if(![operation phase:@"ready" fields:@{@"componentVersion":info[@"componentVersion"],@"componentBuild":info[@"componentBuild"]} error:&logError])result=@{@"error":logError.localizedDescription};
                    else {self.connectionInfo=info;if(job[@"recordFile"]||job[@"partExport"])self.batchInfo=info;}
                }
            }
        }
        if(!result){
            self.batchInfo=info;
            if([job[@"action"] isEqual:@"info"])result=info;
            else if(job[@"recordFile"])result=[self recordStep:job more:&more];
            else if(job[@"partExport"])result=[self exportStep:job more:&more];
            else if(!operation.payloadSent&&![operation beginPayload:&logError])result=logError?@{@"error":logError.localizedDescription}:@{@"error":@"已取消；没有发送文件。",@"cancelled":@YES};
            else {
                NSMutableDictionary *reply=[[self exchangeStep:job operation:operation beforeExecute:nil]mutableCopy];
                if(!reply){more=YES;result=@{@"ok":@YES};}
                else {reply[@"componentVersion"]=info[@"componentVersion"];result=reply;}
                if(reply&&!reply[@"error"]){
                    @synchronized(operation){
                        NSMutableDictionary *fields=[@{@"deviceSucceeded":@YES} mutableCopy];
                        for(NSString *key in @[@"refs",@"taskRefs",@"materializedRefs",@"taskCount",@"materializedCount",@"count",@"dependencies",@"recordResults",@"failedCount",@"unknownCount",@"partial"])if(reply[key])fields[key]=reply[key];
                        if([@[@"import",@"archiveImport"] containsObject:job[@"action"]])fields[@"state"]=[reply[@"unknownCount"] unsignedIntegerValue]?@"unknown":([reply[@"partial"] boolValue]?@"partial":@"succeeded");
                        if(![operation phase:@"deviceReply" fields:fields error:&logError])reply[@"journalWarning"]=logError.localizedDescription;
                        operation.deviceResult=[reply copy];operation.deviceSucceeded=YES;
                    }
                }
            }
        }
    }newton_catch_all{result=communicationException(CurrentException()->name,(intptr_t)CurrentException()->data);}end_try;
    if(!operation.rpcInterrupted){newton_try{[dock setDesktopControl:NO];}newton_catch_all{}end_try;}
    dispatch_async(dispatch_get_main_queue(),^{
        if(self.job!=job)return;
        if(more&&!result[@"error"]){
            self.batchStep++;
            // Return control and yield between ordinary operations, allowing
            // native notifications/cache work to drain; no rapid RPC loop.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,750*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(self.job==job)[dock.session doEvent:kExchangeEvent];});
        }else [self finish:result?:@{@"error":@"Dock 连接已中断。"} job:job];
    });
}

@end

@interface UBXGB2312Exchange : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate>
@property NSPanel *window;
@property NSPopUpButton *kind;
@property NSPopUpButton *format;
@property NSTableView *table;
@property NSTextField *status;
@property NSArray<NSDictionary *> *rows;
@property NSMutableArray<NSButton *> *buttons;
@property UBXDockExchange *component;
@property BOOL busy;
@property NSNumber *next;
@property NSString *listToken;
@property(weak) NCSession *listSession;
@property BOOL reconnectAfterInstall;
@property(weak) NCDockProtocolController *installationDock;
@property UBXOperationLog *operationLog;
@property NSError *recoveryError;
@property BOOL logRecovered;
@property UBXExchangeOperation *activeOperation;
@property NSButton *cancelButton;
@property NSPanel *historyWindow;
@property NSTableView *historyTable;
@property NSTextView *historyDetails;
@property NSArray<NSDictionary *> *historyRecords;
@property UBXOnlineWindow *onlineWindow;
@property UBXConnectionWindow *connectionWindow;
- (void)show:(id)sender;
- (void)performJob:(NSDictionary *)job completion:(void (^)(NSDictionary *))completion;
- (void)performJob:(NSDictionary *)job target:(NSDictionary *)target completion:(void (^)(NSDictionary *))completion;
- (void)receiveNativeImport:(NCDockProtocolController*)dock url:(NSURL*)url;
- (NSDictionary *)archiveData:(NSData *)data operation:(NSString *)operation;
@end
@implementation UBXGB2312Exchange
- (NSDictionary *)archiveData:(NSData *)data operation:(NSString *)operation { return archiveTool(data,operation); }
- (NSString *)capabilityError:(NSDictionary *)info job:(NSDictionary *)job { return capabilityError(info,job); }
- (id)init {
    if ((self=[super init])) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(installationDisconnected:) name:@"DockDidDisconnect" object:nil];
        __weak UBXGB2312Exchange *importOwner=self;
        BOOL nativeImportReady=[UBXNativeImporter installHandler:^(NCDockProtocolController*d,NSURL*u){[importOwner receiveNativeImport:d url:u];}];
        if(nativeImportReady)[UBXNativeImporter installStandardHandler:^(NCDockProtocolController*d,NSURL*u){UBXRunStandardImport(d,u);}];
        if(!nativeImportReady)NSLog(@"GB2312 native Import ABI unavailable");
        self.rows=@[]; self.buttons=[NSMutableArray array]; self.component=[UBXDockExchange new];
        NSURL *directory=[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/UniBeijingX/Exchange Operations"] isDirectory:YES];
        self.operationLog=[[UBXOperationLog alloc] initWithDirectory:directory];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!NSApp) return;
            [UBXNativeImporter registerTypes];
            NSMenu *file = NSApp.mainMenu.itemArray.count>1 ? [NSApp.mainMenu.itemArray[1] submenu] : NSApp.mainMenu;
            [file addItem:[NSMenuItem separatorItem]];
            NSMenuItem *item=[[NSMenuItem alloc] initWithTitle:@"GB2312 文件交换…" action:@selector(show:) keyEquivalent:@""];
            item.target=self; [file addItem:item];
            NSMenuItem *online=[[NSMenuItem alloc]initWithTitle:@"在线导出 VCF／ICS…" action:@selector(showOnline:) keyEquivalent:@""];
            online.target=self;[file addItem:online];
            __weak UBXGB2312Exchange *connectionOwner=self;
            self.connectionWindow=[[UBXConnectionWindow alloc]initWithBusy:^BOOL{return connectionOwner.busy||connectionOwner.onlineWindow.sourceBusy;}];
            NSMenuItem *connection=[[NSMenuItem alloc]initWithTitle:@"连接设置…" action:@selector(showConnection:) keyEquivalent:@""];
            connection.target=self;[file addItem:connection];
        });
    }
    return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)receiveNativeImport:(NCDockProtocolController*)dock url:(NSURL*)url {
    // Finish the Newton file chooser, then obtain the same Mac clearing
    // confirmation used by the file window. No success notification yet.
    NSDictionary *r=boundedRPC(dock,nil,@{@"command":@"nativeImportHandoff"},60,NO,^NSDictionary*(void(^queued)(int)){
        int code=[dock.session sendEvent:'dimp' length:0 data:NULL length:0];queued(code);if(code)return @{@"error":@"无法接收原生 Import。"};
        NCDockEvent *e=[dock.session receiveEvent:0];if(e.tag!='dres'||e.dataLength!=4||e.value!=0)return @{@"error":@"Newton 未确认原生 Import。"};
        code=[dock.session sendEvent:'opdn' length:0 data:NULL length:0];return code?@{@"error":@"无法结束原生文件选择。"}:@{@"ok":@YES};
    });
    if(r[@"error"]){@try{[dock.session close];}@catch(NSException*e){}[(id)dock importDone:-28011];return;}
    dock.operationInProgress=0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,750*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        [self show:nil];
        if(!dock.isTethered||[self connectedDocument].dock!=dock){[self showError:@"原生 Import 的连接已结束；没有写入。结束其他设备连接后再选择文件。"];[(id)dock importDone:-28011];return;}
        NSError *error=nil;NSData *data=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&error];
        if(![url.pathExtension.lowercaseString isEqual:@"txt"]){[self showError:@"此入口仅接受 Notes TXT；联系人和日程请选择 VCF／ICS 的 GB2312 Standard Import。"];
            [(id)dock importDone:-28005];return;}
        NSString *kind=@"notes",*action=@"import";
        [self performJob:@{@"action":action,@"kind":kind,@"name":url.lastPathComponent,@"data":data,@"sourceURL":url.absoluteString} completion:^(NSDictionary*reply){[self applyImportReply:reply];[(id)dock importDone:reply[@"error"]?-28005:0];}];
    });
}
- (void)showConnection:(id)sender {[self.connectionWindow show];}
- (void)showOnline:(id)sender {
    if(!self.onlineWindow){
        __weak UBXGB2312Exchange *owner=self;
        Class cls=NSClassFromString(@"UBXOnlineWindow");
        self.onlineWindow=[[cls alloc]initWithHelper:^NSDictionary *(NSDictionary *request,BOOL fetch,NSProgress *progress,void (^notice)(NSDictionary *)){
            NSData *input=[NSJSONSerialization dataWithJSONObject:request options:0 error:NULL];
            if (fetch) {
                if (![request[@"action"] isEqual:@"exportStandard"] ||
                    ![request[@"destination"] isKindOfClass:NSString.class])
                    return @{@"error":@"请选择 VCF／ICS 导出文件夹。"};
                NSData *profile=[NSJSONSerialization dataWithJSONObject:request[@"profile"] options:0 error:NULL];
                NSURL *destination=[NSURL fileURLWithPath:request[@"destination"] isDirectory:YES];
                return archiveTool(profile,@"onlineStandard",progress,notice,destination);
            }
            NSDictionary *result=archiveTool(input,@"onlineUI",progress,notice);
            return result;
        } busy:^BOOL{return owner.busy;}];
    }
    [self.onlineWindow show];
}
- (void)installationDisconnected:(NSNotification *)notification {
    self.listToken=nil;self.listSession=nil;self.component.connectionInfo=nil;self.component.capabilitySession=nil;
    if (notification.object==self.component.dock) dispatch_async(dispatch_get_main_queue(), ^{
        [self applyListReply:@{@"rows":@[]}];
        if (!self.busy) self.status.stringValue=@"Dock 已断开；操作结果见“操作记录”；重连后请读取列表并重新选择。";
    });
    if (notification.object!=self.installationDock) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.reconnectAfterInstall=NO; self.installationDock=nil;
        self.status.stringValue=@"请重新连接 Newton，等待握手完成后交换文件。";
    });
}
- (NSString *)selectedKind { return @[@"notes",@"names",@"dates",@"todos"][self.kind.indexOfSelectedItem]; }
- (NSButton *)button:(NSString *)title action:(SEL)action x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSButton *b=[[NSButton alloc] initWithFrame:NSMakeRect(x,y,width,30)];
    b.title=title; b.bezelStyle=NSBezelStyleRounded; b.target=self; b.action=action;
    [self.window.contentView addSubview:b]; [self.buttons addObject:b]; return b;
}
- (void)show:(id)sender {
    [self ensureOperationLog];
    if (!self.window) {
        self.window=[[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,740,480) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.window.title=@"UniBeijingX · GB2312 文件交换"; self.window.delegate=self;
        self.window.releasedWhenClosed=NO; [self.window center];
        self.kind=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(16,432,150,28)];
        [self.kind addItemsWithTitles:@[@"Notes",@"Names",@"Dates",@"待办"]];
        self.kind.target=self; self.kind.action=@selector(changeKind:); [self.window.contentView addSubview:self.kind];
        self.format=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(176,432,320,28)];
        [self.format addItemsWithTitles:@[@"GB2312 文本 · .txt"]];
        [self.window.contentView addSubview:self.format];
        [self button:@"操作记录…" action:@selector(showHistory:) x:497 y:431 width:100];
        [self button:@"安装组件" action:@selector(install:) x:600 y:431 width:125];
        NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(16,90,708,328)];
        self.table=[[NSTableView alloc] initWithFrame:scroll.bounds]; self.table.allowsMultipleSelection=YES;
        for (NSString *key in @[@"title",@"recordType",@"when",@"soup",@"identity"]) {
            NSTableColumn *c=[[NSTableColumn alloc] initWithIdentifier:key];
            c.title=@{@"title":@"标题／名称",@"recordType":@"类型",@"when":@"日期／时间",@"soup":@"数据集",@"identity":@"ID / 待办 topic"}[key];
            c.width=[@{@"title":@230,@"recordType":@75,@"when":@135,@"soup":@120,@"identity":@140}[key] doubleValue];
            [self.table addTableColumn:c];
        }
        self.table.dataSource=self; self.table.delegate=self; scroll.documentView=self.table; scroll.hasVerticalScroller=YES;scroll.hasHorizontalScroller=YES;
        [self.window.contentView addSubview:scroll];
        [self button:@"读取设备列表" action:@selector(refresh:) x:16 y:48 width:140];
        [self button:@"下一页" action:@selector(nextPage:) x:159 y:48 width:85];
        self.cancelButton=[self button:@"停止后续步骤" action:@selector(cancelOperation:) x:247 y:48 width:150];
        [self.buttons removeObject:self.cancelButton];self.cancelButton.enabled=NO;
        [self button:@"导入文件…" action:@selector(importFile:) x:416 y:48 width:145];
        [self button:@"导出所选…" action:@selector(exportFile:) x:568 y:48 width:156];
        self.status=[NSTextField labelWithString:@"Notes 使用 GB2312 TXT；Names 使用 VCF；Dates／待办使用 ICS。VCF／ICS 从 Newton Dock Import 新增导入。"];
        self.status.frame=NSMakeRect(18,12,704,28); self.status.maximumNumberOfLines=2; [self.window.contentView addSubview:self.status];
    }
    [self.window makeKeyAndOrderFront:nil];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return tableView==self.historyTable?self.historyRecords.count:self.rows.count; }
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (tableView!=self.historyTable) return self.rows[row][column.identifier];
    NSDictionary *record=self.historyRecords[row];NSString *key=column.identifier;
    if ([key isEqual:@"state"]) return [self stateName:record[@"state"]];
    if ([key isEqual:@"name"]) return record[@"name"]?:[[NSURL URLWithString:record[@"targetURL"]?:@""] lastPathComponent]?:@"";
    return record[key]?:@"";
}
- (NSString *)stateName:(NSString *)state {
    return @{@"running":@"进行中",@"notSent":@"未发送",@"succeeded":@"成功",@"partial":@"已完成（含失败条目）",@"failed":@"失败",@"unknown":@"结果未知",@"cancelled":@"已停止"}[state]?:state;
}
- (NSString *)phaseName:(NSString *)phase {
    return @{@"prepared":@"已记录文件",@"validating":@"本地校验",@"probing":@"核对组件",@"sending":@"已准备发送请求，等待设备",@"ready":@"设备组件已确认",@"deviceReply":@"收到设备结果",@"saving":@"保存本地文件",@"finished":@"结束",@"recovered":@"重启后核对",@"reviewed":@"人工已核对",@"cancelRequested":@"已请求停止后续步骤"}[phase]?:phase;
}
- (void)cancelOperation:(id)sender {
    self.activeOperation.userCancelled=YES;
    [self.activeOperation cancel];
    self.status.stringValue=self.activeOperation.payloadSent?@"已请求停止后续步骤；正在等待已发出的设备请求。不会撤销已写入的导入。":@"已请求停止；当前探测结束后不再发送文件数据，请等待。";
    self.cancelButton.enabled=NO;
    NSError *error=nil;
    if (![self.activeOperation phase:@"cancelRequested" fields:@{@"cancelRequested":@YES} error:&error]) self.status.stringValue=[self.status.stringValue stringByAppendingFormat:@" 停止请求的本地记录写入失败：%@。",error.localizedDescription];
}
- (BOOL)windowShouldClose:(NSWindow *)window {
    if (window==self.window && self.busy) { [self cancelOperation:nil];return NO; }
    return YES;
}
- (void)reloadHistory {
    self.historyRecords=[self.operationLog records];[self.historyTable reloadData];[self.historyTable deselectAll:nil];
    self.historyDetails.string=self.operationLog.lastError.localizedDescription?:@"选择一项查看阶段、指纹及设备返回的引用。结果未知时请先核对 Newton；本窗口不会重发任何请求。";
}
- (void)showHistory:(id)sender {
    if (!self.historyWindow) {
        self.historyWindow=[[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,760,520) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.historyWindow.title=@"UniBeijingX · 操作记录与结果核对";self.historyWindow.releasedWhenClosed=NO;[self.historyWindow center];
        NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(16,268,728,235)];scroll.hasVerticalScroller=YES;scroll.hasHorizontalScroller=YES;
        self.historyTable=[[NSTableView alloc] initWithFrame:scroll.bounds];self.historyTable.delegate=self;self.historyTable.dataSource=self;
        for (NSString *key in @[@"name",@"action",@"kind",@"state",@"id"]) {
            NSTableColumn *column=[[NSTableColumn alloc] initWithIdentifier:key];column.title=@{@"name":@"文件",@"action":@"操作",@"kind":@"应用",@"state":@"结果",@"id":@"操作编号"}[key];
            column.width=[key isEqual:@"name"]?240:([key isEqual:@"id"]?280:90);[self.historyTable addTableColumn:column];
        }
        scroll.documentView=self.historyTable;[self.historyWindow.contentView addSubview:scroll];
        NSScrollView *details=[[NSScrollView alloc] initWithFrame:NSMakeRect(16,60,728,195)];details.hasVerticalScroller=YES;
        self.historyDetails=[[NSTextView alloc] initWithFrame:details.bounds];self.historyDetails.editable=NO;self.historyDetails.font=[NSFont systemFontOfSize:12];details.documentView=self.historyDetails;
        [self.historyWindow.contentView addSubview:details];
        for (unsigned i=0;i<2;i++) {
            NSButton *button=[[NSButton alloc] initWithFrame:NSMakeRect(16+i*170,16,164,30)];button.bezelStyle=NSBezelStyleRounded;
            button.title=i?@"标记已核对…":@"刷新本地记录";button.target=self;button.action=i?@selector(reviewOperation:):@selector(refreshHistory:);[self.historyWindow.contentView addSubview:button];
        }
    }
    [self reloadHistory];[self.historyWindow makeKeyAndOrderFront:nil];
}
- (void)refreshHistory:(id)sender { [self reloadHistory]; }
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object!=self.historyTable || self.historyTable.selectedRow<0) return;
    NSDictionary *record=self.historyRecords[self.historyTable.selectedRow];
    NSMutableString *text=[NSMutableString stringWithFormat:@"结果：%@%@\n阶段：%@\n操作编号：%@\n",[self stateName:record[@"state"]],[record[@"reviewed"] boolValue]?@"（人工已核对）":@"",[self phaseName:record[@"phase"]],record[@"id"]];
    for (NSString *key in @[@"sourceURL",@"targetURL"]) if(record[key]) [text appendFormat:@"文件：%@\n",[NSURL URLWithString:record[key]].path];
    if(record[@"componentVersion"]) [text appendFormat:@"组件：%@ / build %@\n",record[@"componentVersion"],record[@"componentBuild"]];
    if(record[@"fileSHA256"]) [text appendFormat:@"输入文件指纹：%@\n",record[@"fileSHA256"]];
    if(record[@"clearConfirmed"]) [text appendFormat:@"设备已确认清空：%@ 条用户记录。\n",record[@"clearedCount"]?:@"数量未报告"];
    else if(record[@"clearProgress"]) [text appendFormat:@"清空尚未完成；设备最近确认已移除 %@ 条。\n",record[@"clearProgress"]];
    if(record[@"lastConfirmedRPC"]) [text appendFormat:@"最后确认请求：%@ / step %@\n",record[@"lastConfirmedRPC"][@"command"],record[@"lastConfirmedRPC"][@"rpcStep"]?:@"探测"];
    if(record[@"currentRPC"]) [text appendFormat:@"当前请求：%@ / %@ / %.2f 秒\n",record[@"currentRPC"][@"command"],record[@"currentRPC"][@"status"],[record[@"currentRPC"][@"elapsedSeconds"] doubleValue]];
    if(record[@"message"]) [text appendFormat:@"%@\n",record[@"message"]];
    for(NSDictionary *row in record[@"recordResults"])[text appendFormat:@"条目 %@ / %@ / %@：%@ — %@\n",row[@"index"],row[@"kind"],[NSString stringWithFormat:@"%@ [%@]",row[@"title"]?:@"",row[@"source"]?:@""],[self stateName:row[@"status"]],row[@"message"]?:@""];
    if(record[@"refs"]) {
        [text appendString:[@[@"import",@"archiveImport"] containsObject:record[@"action"]]?@"设备确认的记录引用：\n":@"所选来源记录：\n"];
        for(NSDictionary *ref in record[@"refs"]) [text appendFormat:@"%@ / %@%@\n",ref[@"soup"],ref[@"id"],ref[@"topic"]?[@" / topic " stringByAppendingString:[ref[@"topic"] description]]:@""];
    } else if([record[@"state"] isEqual:@"unknown"]) [text appendString:@"没有收到确认引用；请按文件内容在 Newton 核对，不能据此推断未写入。\n"];
    for(NSString *key in @[@"taskRefs",@"materializedRefs"]) if([record[key] count]) {
        [text appendString:[key isEqual:@"taskRefs"]?@"新增待办／模板：\n":@"生成的完成历史／补期实例：\n"];
        for(NSDictionary *ref in record[key]) [text appendFormat:@"%@ / %@ / topic %@\n",ref[@"soup"],ref[@"id"],ref[@"topic"]];
    }
    [text appendString:@"阶段记录：\n"];
    for(NSDictionary *event in record[@"events"]) [text appendFormat:@"%@\n",[self phaseName:event[@"phase"]]];
    self.historyDetails.string=text;
}
- (void)reviewOperation:(id)sender {
    if (self.historyTable.selectedRow<0) return;
    NSDictionary *record=self.historyRecords[self.historyTable.selectedRow];
    if (![record[@"state"] isEqual:@"unknown"]) {self.historyDetails.string=@"只有结果未知的操作需要人工核对；成功引用保留在记录中。";return;}
    NSAlert *alert=[NSAlert new];alert.messageText=@"已经核对 Newton 中的导入结果？";
    alert.informativeText=@"此标记只记录人工核对，不会把未知结果改成成功，也不会再次导入。确认后可手动重新选择完整文件；再次导入仍须确认清空对应应用并重建。";
    [alert addButtonWithTitle:@"返回核对"];[alert addButtonWithTitle:@"已核对设备"];
    [alert beginSheetModalForWindow:self.historyWindow completionHandler:^(NSModalResponse response){
        if (response!=NSAlertSecondButtonReturn) return;
        NSError *error=nil;
        if (![self.operationLog update:record[@"id"] fields:@{@"reviewed":@YES,@"phase":@"reviewed",@"reviewedAt":@(NSDate.date.timeIntervalSince1970)} error:&error]) self.historyDetails.string=error.localizedDescription;
        else [self reloadHistory];
    }];
}
- (void)changeKind:(id)sender { [self.table deselectAll:nil]; self.rows=@[]; self.next=nil; [self.table reloadData];
    [self.format removeAllItems];[self.format addItemWithTitle:[@[@"GB2312 文本 · .txt",@"vCard · .vcf（UTF-8）",@"iCalendar · .ics（UTF-8）",@"iCalendar 待办 · .ics（UTF-8）"] objectAtIndex:self.kind.indexOfSelectedItem]];
    self.status.stringValue=@"请读取当前类型的设备列表；VCF／ICS 由 Newton Dock Import 导入。";
}
- (NCDocument *)connectedDocument {
    id current=NSDocumentController.sharedDocumentController.currentDocument;
    if ([current respondsToSelector:@selector(dock)] && [[current dock] isTethered]) return current;
    for (id document in NSDocumentController.sharedDocumentController.documents)
        if ([document respondsToSelector:@selector(dock)] && [[document dock] isTethered]) return document;
    return nil;
}
- (void)showError:(NSString *)message {
    self.status.stringValue=message; NSAlert *a=[NSAlert new]; a.messageText=@"GB2312 文件交换未完成"; a.informativeText=message;
    [a beginSheetModalForWindow:self.window completionHandler:nil];
}
- (void)ensureOperationLog {
    if(self.logRecovered)return;
    NSError *error=nil;
    self.logRecovered=[self.operationLog recoverInterrupted:&error];self.recoveryError=error;
}
- (BOOL)confirmReplacementKinds:(NSArray<NSString *> *)kinds {
    return [self confirmReplacementKinds:kinds report:nil];
}
- (NSString *)replacementWarningForKinds:(NSArray<NSString *> *)kinds report:(NSDictionary *)report {
    NSDictionary *names=@{@"notes":@"Notes 笔记",@"names":@"Names 联系人",@"dates":@"Dates 日程",@"todos":@"待办"};
    NSMutableArray *labels=[NSMutableArray new];for(NSString *k in kinds)[labels addObject:names[k]?:k];
    NSString *warning=[NSString stringWithFormat:@"将清空 %@ 中的全部用户记录（包括本地修改），以本文件内容替换。只清空并写入同一目标存储，机主与系统配置会保留。开始清空后无法撤销；若中途失败，请先核对已完成的记录。",[labels componentsJoinedByString:@"、"]];
    NSUInteger skipped=0,accepted=0,fields=0;
    for(NSDictionary *source in report[@"sources"]){skipped+=[source[@"skipped"] count];fields+=[source[@"fields"] count];}
    for(NSNumber *count in [report[@"accepted"] allValues])accepted+=count.unsignedIntegerValue;
    if(skipped)warning=[warning stringByAppendingFormat:@"\n\n本次在线来源有 %lu 条可导入，%lu 条因无法完整转换而跳过。跳过项不会出现在替换结果中；Newton 中原有的对应记录也会被清空。请核对下方清单。",(unsigned long)accepted,(unsigned long)skipped];
    if(fields)warning=[warning stringByAppendingFormat:@"\n\n将保留 %lu 条记录；其中 %lu 处字段作了转换、默认放置或省略。无法写入的字段不会导致整条记录被丢弃，请核对下方字段清单。联系人照片经缩小及黑白转换后显示在其备注中。",(unsigned long)accepted,(unsigned long)fields];
    return warning;
}
- (BOOL)confirmReplacementKinds:(NSArray<NSString *> *)kinds report:(NSDictionary *)report {
    return [self confirmReplacementKinds:kinds report:report targetName:nil];
}
- (BOOL)confirmReplacementKinds:(NSArray<NSString *> *)kinds report:(NSDictionary *)report targetName:(NSString *)name {
    NSAlert *alert=[NSAlert new];alert.alertStyle=NSAlertStyleWarning;
    alert.messageText=@"清空当前数据并导入？";
    NSString *warning=[self replacementWarningForKinds:kinds report:report];
    alert.informativeText=name.length?[NSString stringWithFormat:@"目标存储：%@（Newton 当前默认存储）。\n\n%@",name,warning]:warning;
    if([report[@"sources"] count]) {
        NSMutableString *details=[NSMutableString new];
        for(NSDictionary *source in report[@"sources"])for(NSDictionary *row in source[@"skipped"])
            [details appendFormat:@"%@ / %@ / %@ / %@\n%@：%@\n\n",source[@"provider"],source[@"account"],row[@"application"],row[@"id"]==NSNull.null?@"无来源 ID":row[@"id"],row[@"code"],row[@"reason"]];
        for(NSDictionary *source in report[@"sources"])for(NSDictionary *row in source[@"fields"])
            [details appendFormat:@"%@ / %@ / %@ / %@\n字段 %@（%@）：%@\n\n",source[@"provider"],source[@"account"],row[@"application"],row[@"id"]==NSNull.null?@"无来源 ID":row[@"id"],row[@"field"],row[@"action"],row[@"reason"]];
        NSScrollView *scroll=[[NSScrollView alloc]initWithFrame:NSMakeRect(0,0,480,180)];scroll.hasVerticalScroller=YES;
        NSTextView *text=[[NSTextView alloc]initWithFrame:scroll.bounds];text.editable=NO;text.string=details;
        text.autoresizingMask=NSViewWidthSizable;text.verticallyResizable=YES;text.textContainer.widthTracksTextView=YES;
        scroll.documentView=text;alert.accessoryView=scroll;
    }
    [alert addButtonWithTitle:@"取消"];[alert addButtonWithTitle:@"清空并导入"];
    return [alert runModal]==NSAlertSecondButtonReturn;
}
- (void)performJob:(NSDictionary *)job completion:(void (^)(NSDictionary *))completion {
    if(![job[@"action"]isEqual:@"import"]){
        [self performJob:job target:nil completion:completion];return;
    }
    // Fetch the real device storage before the destructive confirmation.
    // A stale info response cannot authorize a different connection.
    NCSession *session=[self connectedDocument].dock.session;
    [self performJob:@{@"action":@"info",@"kind":@"notes"} target:nil completion:^(NSDictionary *info){
        if(info[@"error"]){completion(info);return;}
        if(!session||session!=[self connectedDocument].dock.session||![info[@"safeWriteRevision"]isEqual:@1]||
           ![info[@"defaultStoreSignature"]isKindOfClass:NSNumber.class]||![info[@"defaultStoreName"]length]||
           [info[@"defaultStoreReadOnly"]boolValue]){
            completion(@{@"error":@"无法确认可写的默认存储。请检查存储卡及配套组件，然后重新连接。",@"writeOutcome":@"notWritten"});return;
        }
        [self performJob:job target:info completion:completion];
    }];
}
- (void)performJob:(NSDictionary *)job target:(NSDictionary *)target completion:(void (^)(NSDictionary *))completion {
    [self ensureOperationLog];
    // A serialized destructive call is derived only after this job's warning
    // and scope checks, never accepted from a caller-supplied dictionary.
    NSMutableDictionary *cleanJob=[job mutableCopy];[cleanJob removeObjectForKey:@"snapshotCall"];[cleanJob removeObjectForKey:@"snapshotPlan"];[cleanJob removeObjectForKey:@"recordFile"];[cleanJob removeObjectForKey:@"partExport"];[cleanJob removeObjectForKey:@"onlineSession"];job=cleanJob;
    if ([@[@"onlineSync",@"archiveImport",@"archiveExport"]containsObject:job[@"action"]] ||
        ([@[@"import",@"export"]containsObject:job[@"action"]]&&![job[@"kind"]isEqual:@"notes"])) {
        completion(@{@"error":@"Names、Dates 和待办仅使用 VCF／ICS；请从 Newton Dock Import 导入。旧 CSV／扩展格式已移除。"});return;
    }
    BOOL importing=[job[@"action"]isEqual:@"import"];
    BOOL exporting=[@[@"export",@"standardExport"]containsObject:job[@"action"]];
    NCDocument *doc=[self connectedDocument];NSString *error=nil;
    UBXExchangeOperation *operation=[UBXExchangeOperation new];operation.log=self.operationLog;
    if (self.busy || self.onlineWindow.sourceBusy) error=@"请等待当前交换或在线读取完成。";
    else if (self.recoveryError) error=[@"无法恢复操作记录；尚未发送文件：" stringByAppendingString:self.recoveryError.localizedDescription];
    if (error) {completion(@{@"error":error});return;}
    NSString *validationError=nil;
    if (importing) {
        NSMutableDictionary *snapshot=[job mutableCopy];NSData *input=job[@"data"];
        NSUInteger limit=[job[@"action"] isEqual:@"archiveImport"]?kArchiveLimit:([job[@"kind"] isEqual:@"notes"]?4096:65536);
        if (![input isKindOfClass:NSData.class]) validationError=job[@"localError"]?:@"无法读取所选文件。";
        else {
            snapshot[@"inputBytes"]=@(input.length);
            if (input.length>limit) {validationError=[NSString stringWithFormat:@"文件超过 %lu 字节限制。",(unsigned long)limit];[snapshot removeObjectForKey:@"data"];snapshot[@"fingerprintUnavailable"]=@"文件超过容量限制，未计算内容指纹；没有发送文件。";}
            else snapshot[@"data"]=[NSData dataWithBytes:input.bytes length:input.length];
        }
        if ([job[@"name"] length]>255) validationError=@"文件名超过 255 字符限制。";
        job=snapshot;
    }
    if ([doc respondsToSelector:@selector(fileURL)] && doc.fileURL) {NSMutableDictionary *identified=[job mutableCopy];identified[@"device"]=doc.fileURL.lastPathComponent;job=identified;}
    if (importing || exporting) {
        NSError *failure=nil;operation.identifier=[self.operationLog beginJob:job error:&failure];
        if (!operation.identifier) {completion(@{@"error":[@"无法保存操作记录，尚未发送文件：" stringByAppendingString:failure.localizedDescription?:@"未知日志错误"]});return;}
    }
    if (validationError) {
        [operation phase:@"finished" fields:@{@"state":@"failed",@"message":validationError} error:NULL];
        completion(@{@"error":[validationError stringByAppendingString:@" 文件数据尚未发送。"]});return;
    }
    if (importing) {
        NSDictionary *pending=[self.operationLog unreviewedImport:job];
        if (pending) {
            NSString *message=[NSString stringWithFormat:@"相同文件的上次导入结果未知（%@）；请先在操作记录中核对 Newton 并标记已核对，再确认完整清空重建。没有发送文件。",pending[@"id"]];
            [operation phase:@"finished" fields:@{@"state":@"notSent",@"message":message} error:NULL];
            completion(@{@"error":message,@"writeOutcome":@"notWritten",@"pendingOperation":pending[@"id"]});return;
        }
    }
    if (!doc) error=@"请先使用 NCX 与 Newton 建立 Dock 连接。";
    else if(doc.dock.session==self.component.blockedSession)error=@"当前 Dock 会话已因超时或停止而停用；请断开并重新连接，核对结果后再确认完整导入。没有重发请求。";
    else if (doc.isNewton1) error=@"此组件要求 Newton OS 2.1。";
    else if (doc.dock.operationInProgress!=0 || doc.dock.session.isProtocolActive) error=@"NCX 正在进行其他操作，请等待完成。";
    else if (self.reconnectAfterInstall) error=@"设备组件安装完成后，请断开并重新建立 Dock 连接，再交换文件。";
    if (error) {
        [operation phase:@"finished" fields:@{@"state":@"notSent",@"message":error} error:NULL];completion(@{@"error":error});return;
    }
    if (importing) {
        NSArray *kinds=@[job[@"kind"]];
        if(![self confirmReplacementKinds:kinds report:nil targetName:target[@"defaultStoreName"]]) {
            [operation phase:@"finished" fields:@{@"state":@"cancelled",@"message":@"已取消清空导入；没有发送文件。"} error:NULL];
            completion(@{@"cancelled":@YES,@"error":@"已取消；原有数据未清空。",@"writeOutcome":@"notWritten"});return;
        }
        if(!doc.dock.isTethered||[self connectedDocument]!=doc||![target[@"defaultStoreSignature"]isKindOfClass:NSNumber.class]){
            NSString *message=@"确认后设备连接已变化；没有发送清空或写入。";
            [operation phase:@"finished" fields:@{@"state":@"notSent",@"message":message} error:NULL];
            completion(@{@"error":message,@"writeOutcome":@"notWritten"});return;
        }
        NSMutableDictionary *confirmed=[job mutableCopy];confirmed[@"replacementConfirmed"]=@YES;confirmed[@"clearKinds"]=kinds;job=confirmed;
        confirmed[@"targetSignature"]=target[@"defaultStoreSignature"];
        NSError *recordError=nil;UBXRecordFile *file=[UBXRecordFile prepare:confirmed error:&recordError];
        if(!file){[operation phase:@"finished" fields:@{@"state":@"notSent",@"message":recordError.localizedDescription} error:NULL];completion(@{@"error":recordError.localizedDescription,@"writeOutcome":@"notWritten"});return;}
        confirmed[@"recordFile"]=file;[confirmed removeObjectForKey:@"data"];job=confirmed;
    }
    NSMutableDictionary *submitted=[job mutableCopy];if(exporting)submitted[@"partExport"]=@YES;
    submitted[@"wireRequired"]=@(![job[@"action"]isEqual:@"info"]);submitted[@"operation"]=operation;job=submitted;
    self.busy=YES;self.activeOperation=operation;self.cancelButton.enabled=YES;
    self.kind.enabled=NO;self.format.enabled=NO;for (NSButton *button in self.buttons) button.enabled=NO;
    self.status.stringValue=@"等待 Dock；文件数据尚未发送。";
    self.component.dock=doc.dock;self.component.job=[job copy];
    self.component.recordResults=[NSMutableArray new];for(NSDictionary *meta in ((UBXRecordFile*)job[@"recordFile"]).records){NSMutableDictionary *r=[meta mutableCopy];r[@"status"]=@"notSent";r[@"message"]=@"尚未发送。";[self.component.recordResults addObject:r];}
    self.component.recordIndex=0;self.component.clearStep=0;self.component.fileChecked=((UBXRecordFile*)job[@"recordFile"]).online;self.component.fileStarted=NO;self.component.fileCleared=NO;self.component.fileClearMutated=NO;self.component.wireCall=nil;self.component.exportParts=nil;self.component.exportRetried=NO;
    self.component.batchInfo=nil;self.component.batchStep=0;self.component.batchMayWrite=NO;self.component.batchRefs=[NSMutableArray new];self.component.batchCount=0;self.component.batchTasks=0;self.component.batchDependencies=0;
    __weak UBXGB2312Exchange *weakSelf=self;
    __weak UBXExchangeOperation *weakOperation=operation;
    operation.progress=^(NSString *phase) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UBXGB2312Exchange *owner=weakSelf;UBXExchangeOperation *current=weakOperation;
            if (!owner.busy || owner.activeOperation!=current || current.cancelRequested) return;
            owner.status.stringValue=@{@"probing":@"正在核对设备组件；文件数据尚未发送。",@"sending":@"请求已发出，正在等待设备结果；已发出的导入不能撤销。",@"deviceReply":@"已收到设备结果，正在处理本地文件。",@"recordChecking":@"逐条核对文件；尚未清空或写入。",@"recordClearing":@"正在清空已确认的目标应用。",@"recordImporting":@"正在逐条写入；每条成功或失败结果保存在 Mac 操作记录。"}[phase]?:@"正在处理文件交换。";
        });
    };
    self.component.completion=^(NSDictionary *reply) {
        UBXGB2312Exchange *owner=weakSelf;
        if (importing && operation.deviceSucceeded && operation.deviceResult) reply=operation.deviceResult;
        reply=[operation resolveReply:reply importing:importing];
        if (!reply[@"error"] && (importing || !job[@"targetURL"])) {
            NSMutableDictionary *fields=[@{@"state":[reply[@"unknownCount"] unsignedIntegerValue]?@"unknown":([reply[@"partial"] boolValue]?@"partial":@"succeeded")} mutableCopy];
            for (NSString *key in @[@"refs",@"taskRefs",@"materializedRefs",@"taskCount",@"materializedCount",@"count",@"dependencies",@"recordResults",@"failedCount",@"unknownCount",@"partial",@"unchangedCount",@"recoveryOnly",@"sourceFailures",@"migration"]) if(reply[key]) fields[key]=reply[key];
            if (importing && operation.userCancelled) fields[@"message"]=@"停止请求之后设备仍确认导入成功；已写入的记录没有撤销。";
            NSError *failure=nil;
            if (![operation phase:@"finished" fields:fields error:&failure]) {NSMutableDictionary *updated=[reply mutableCopy];updated[@"journalWarning"]=failure.localizedDescription;reply=updated;}
        }
        owner.busy=NO;owner.kind.enabled=YES;owner.format.enabled=YES;owner.cancelButton.enabled=NO;
        for (NSButton *button in owner.buttons) button.enabled=YES;
        completion(reply);if (owner.activeOperation==operation)owner.activeOperation=nil;
    };
    doc.dock.operationInProgress=6;[doc.dock.session registerEventHandler:self.component];[doc.dock.session doEvent:kExchangeEvent];
}
- (void)applyListReply:(NSDictionary *)reply {
    [self.table deselectAll:nil];self.rows=reply[@"rows"];self.next=reply[@"next"];[self.table reloadData];
}
- (void)loadOffset:(NSNumber *)offset {
    NCSession *session=[self connectedDocument].dock.session;
    if(offset.integerValue==0){self.listToken=NSUUID.UUID.UUIDString;self.listSession=session;}
    if(!self.listToken||self.listSession!=session){[self showError:@"列表会话已结束，请重新读取列表。"];return;}
    [self performJob:@{@"action":@"listCursor",@"kind":[self selectedKind],@"offset":offset,@"token":self.listToken} completion:^(NSDictionary *r) {
        if (r[@"error"]) { [self showError:r[@"error"]]; return; }
        [self applyListReply:r];
        self.status.stringValue=[NSString stringWithFormat:@"组件 %@ · 已读取 %lu 条%@；已清空选择，请重新选择导出。",r[@"componentVersion"],(unsigned long)self.rows.count,self.next?@"，还有下一页":@""];
    }];
}
- (void)refresh:(id)sender { [self loadOffset:@0]; }
- (void)nextPage:(id)sender { if (self.next) [self loadOffset:self.next]; else self.status.stringValue=@"没有下一页；可重新读取设备列表。"; }
- (void)install:(id)sender {
    NCDocument *doc=[self connectedDocument];
    if (!doc || doc.dock.operationInProgress!=0 || doc.dock.session.isProtocolActive) { [self showError:@"请先建立空闲的 Dock 连接。" ]; return; }
    NSURL *pkg=[[NSBundle bundleForClass:self.class] URLForResource:@"Encoding" withExtension:@"pkg"];
    self.reconnectAfterInstall=YES; self.installationDock=doc.dock;
    [doc.dock installPackages:@[pkg]];
    self.status.stringValue=@"已交给 NCX 安装。安装结束后请断开并重连 Dock，再交换文件。";
}
- (void)applyImportReply:(NSDictionary *)r {
    BOOL unchanged=[r[@"writeOutcome"] isEqual:@"notWritten"] || [r[@"operationState"] isEqual:@"notSent"] || [r[@"operationState"] isEqual:@"cancelled"];
    if ([r[@"cancelled"] boolValue] && unchanged) {self.status.stringValue=@"已取消导入；原有数据未清空。";return;}
    if (r[@"error"]) { [self showError:r[@"error"]]; return; }
    if(r[@"recordResults"]){self.status.stringValue=[NSString stringWithFormat:@"逐条写入结束：成功 %@ 条，失败 %@ 条，结果未知 %@ 条。详情见操作记录。",r[@"count"]?:@0,r[@"failedCount"]?:@0,r[@"unknownCount"]?:@0];[self applyListReply:@{@"rows":@[]}];return;}
    self.status.stringValue=r[@"dependencies"] ? [NSString stringWithFormat:@"已清空对应应用并导入 %@ 条所选记录及 %@ 条关联记录。",r[@"count"],r[@"dependencies"]] : [NSString stringWithFormat:@"已清空目标应用并导入 %@ 条记录。",r[@"count"]];
    if ([r[@"taskCount"] integerValue]>0) self.status.stringValue=[self.status.stringValue stringByAppendingFormat:@" 新增 %@ 项待办／模板，生成 %@ 项历史／补期实例；引用见操作记录。",r[@"taskCount"],r[@"materializedCount"]?:@0];
    if (r[@"journalWarning"]) self.status.stringValue=[self.status.stringValue stringByAppendingFormat:@" 设备已确认成功，但日志写入失败：%@；请记下返回引用 %@。",r[@"journalWarning"],r[@"refs"]];
    [self applyListReply:@{@"rows":@[]}];
}
- (void)importFile:(id)sender {
    if(![[self selectedKind]isEqual:@"notes"]){NSAlert*a=[NSAlert new];a.messageText=@"从 Newton Dock Import 导入";
      a.informativeText=@"在线与本地生成的文件使用相同入口：在 Newton 的 Dock 点 Import，选择 VCF／ICS，再选择 GB2312 Standard Import。逐条新增并保存回执，不清空现有数据。";
      [a beginSheetModalForWindow:self.window completionHandler:nil];return;}
    NSOpenPanel *panel=[NSOpenPanel openPanel];panel.allowedFileTypes=@[@"txt"];panel.canChooseDirectories=NO;panel.allowsMultipleSelection=NO;
    panel.message=@"选择 Notes 的严格 GB2312 TXT；导入前将提示清空 Notes。";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){
      if(response!=NSModalResponseOK)return;NSError*error=nil;NSData*bytes=[NSData dataWithContentsOfURL:panel.URL options:NSDataReadingMappedIfSafe error:&error];
      NSMutableDictionary*job=[@{@"action":@"import",@"kind":@"notes",@"name":panel.URL.lastPathComponent,@"sourceURL":panel.URL.absoluteString}mutableCopy];
      if(bytes)job[@"data"]=bytes;else job[@"localError"]=error.localizedDescription?:@"无法读取文件。";
      [self performJob:job completion:^(NSDictionary*r){[self applyImportReply:r];}];
    }];
}
- (void)exportFile:(id)sender {
    NSMutableArray *refs=[NSMutableArray array];
    [self.table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [refs addObject:self.rows[i]]; }];
    if (refs.count==0 || refs.count>100 || ([[self selectedKind] isEqual:@"notes"] && refs.count!=1)) { [self showError:@"请选择 1 至 100 条记录；纯文本 Notes 每文件一篇。" ]; return; }
    NSSavePanel *panel=[NSSavePanel savePanel];
    NSString *extension=[@{@"notes":@"txt",@"names":@"vcf",@"dates":@"ics",@"todos":@"ics"} objectForKey:[self selectedKind]];
    panel.allowedFileTypes=@[extension];panel.nameFieldStringValue=[[self selectedKind] stringByAppendingPathExtension:extension];
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response!=NSModalResponseOK) return;
        [self performJob:@{@"action":[[self selectedKind]isEqual:@"notes"]?@"export":@"standardExport",@"kind":[self selectedKind],@"refs":refs,@"targetURL":panel.URL.absoluteString} completion:^(NSDictionary *r) {
            if (r[@"error"]) { [self showError:r[@"error"]]; return; }
            UBXExchangeOperation *operation=self.activeOperation;
            NSError *error=nil;
            if (operation.cancelRequested) {
                [operation phase:@"finished" fields:@{@"state":@"cancelled",@"message":@"已停止，目标文件未替换。"} error:NULL];self.status.stringValue=@"已停止后续步骤；目标文件未替换。";return;
            }
            if (![operation phase:@"saving" fields:@{@"expectedSHA256":[UBXOperationLog fingerprint:r[@"data"]]} error:&error]) { [self showError:[@"无法保存操作记录；目标文件未替换：" stringByAppendingString:error.localizedDescription]];return; }
            if (![r[@"data"] writeToURL:panel.URL options:NSDataWritingAtomic error:&error]) {
                [operation phase:@"finished" fields:@{@"state":@"failed",@"message":error.localizedDescription?:@"无法保存文件。"} error:NULL];[self showError:error.localizedDescription?:@"无法保存文件。"];return;
            }
            if (![operation phase:@"finished" fields:@{@"state":@"succeeded",@"count":r[@"count"]?:@0} error:&error]) {
                self.status.stringValue=@"文件已保存，但操作记录更新失败；重启后会按目标文件指纹核对。";return;
            }
            self.status.stringValue=[NSString stringWithFormat:@"已导出 %@ 条所选记录%@。",r[@"count"],[[self selectedKind]isEqual:@"notes"]?@"（严格 GB2312 TXT）":@"（VCF／ICS，可从 Dock Import 导入）"];
        }];
    }];
}
@end
