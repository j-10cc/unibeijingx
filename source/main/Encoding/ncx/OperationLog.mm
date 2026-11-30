#import "OperationLog.h"
#import <CommonCrypto/CommonDigest.h>
#include <sys/file.h>
#include <fcntl.h>
#include <errno.h>
#include <unistd.h>

@interface UBXOperationLog ()
@property NSURL *directory;
@property NSError *lastError;
@property int lockFD;
@end

@implementation UBXOperationLog
static NSError *logError(NSString *message) {
    return [NSError errorWithDomain:@"org.unibeijingx.exchange.log" code:1
                          userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSString *hexDigest(unsigned char *bytes) {
    NSMutableString *text=[NSMutableString string];
    for (unsigned i=0;i<CC_SHA256_DIGEST_LENGTH;i++) [text appendFormat:@"%02x",bytes[i]];
    return text;
}
static BOOL validRecord(NSDictionary *r) {
    if(![r[@"action"] isKindOfClass:NSString.class] || ![@[@"import",@"archiveImport",@"export",@"standardExport",@"archiveExport",@"onlineSync"] containsObject:r[@"action"]] ||
       ![@[@"notes",@"names",@"dates",@"todos"] containsObject:r[@"kind"]] ||
       ![@[@"running",@"succeeded",@"partial",@"failed",@"notSent",@"unknown",@"cancelled"] containsObject:r[@"state"]] ||
       ![r[@"phase"] isKindOfClass:NSString.class] || ![r[@"created"] isKindOfClass:NSNumber.class] ||
       ![r[@"updated"] isKindOfClass:NSNumber.class] || ![r[@"events"] isKindOfClass:NSArray.class])return NO;
    for(NSString *key in @[@"payloadSent",@"reviewed",@"deviceSucceeded",@"componentBuild",@"inputBytes"])
        if(r[key] && ![r[key] isKindOfClass:NSNumber.class])return NO;
    for(NSString *key in @[@"name",@"sourceURL",@"targetURL",@"message",@"fileSHA256",@"expectedSHA256",@"componentVersion",@"device",@"fingerprintUnavailable"])
        if(r[key] && ![r[key] isKindOfClass:NSString.class])return NO;
    for(id event in r[@"events"])if(![event isKindOfClass:NSDictionary.class] || ![event[@"phase"] isKindOfClass:NSString.class] || ![event[@"time"] isKindOfClass:NSNumber.class])return NO;
    for(NSString *key in @[@"refs",@"taskRefs",@"materializedRefs"])if(r[key]) {
        if(![r[key] isKindOfClass:NSArray.class])return NO;
        for(id ref in r[key])if(![ref isKindOfClass:NSDictionary.class] || ![ref[@"soup"] isKindOfClass:NSString.class] || ![ref[@"id"] isKindOfClass:NSNumber.class] || (ref[@"topic"] && ![ref[@"topic"] isKindOfClass:NSNumber.class]))return NO;
    }
    return YES;
}
+ (NSString *)fingerprint:(NSData *)data {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,digest);return hexDigest(digest);
}
+ (NSString *)fileFingerprint:(NSURL *)url error:(NSError **)error {
    if (!url.isFileURL) { if(error)*error=logError(@"操作记录中的目标不是本地文件。");return nil; }
    NSInputStream *stream=[NSInputStream inputStreamWithURL:url];[stream open];
    CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);uint8_t bytes[65536];NSInteger count;
    while ((count=[stream read:bytes maxLength:sizeof(bytes)])>0) CC_SHA256_Update(&ctx,bytes,(CC_LONG)count);
    NSError *failure=count<0?(stream.streamError?:logError(@"无法读取目标文件指纹。")):nil;[stream close];
    if (failure) { if(error)*error=failure;return nil; }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&ctx);return hexDigest(digest);
}
- (id)initWithDirectory:(NSURL *)directory {
    if ((self=[super init])) {self.directory=directory;self.lockFD=-1;}return self;
}
- (void)dealloc { if(self.lockFD>=0)close(self.lockFD); }
- (NSURL *)url:(NSString *)identifier {
    if (![identifier isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:identifier]) return nil;
    return [self.directory URLByAppendingPathComponent:[identifier stringByAppendingPathExtension:@"json"]];
}
- (BOOL)fail:(NSError *)failure error:(NSError **)error {
    self.lastError=failure;if(error)*error=failure;return NO;
}
- (BOOL)acquire:(NSError **)error {
    if(self.lockFD>=0)return YES;
    NSError *failure=nil;
    if(![NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&failure]) return [self fail:failure error:error];
    NSURL *url=[self.directory URLByAppendingPathComponent:@"session.lock"];
    int fd=open(url.path.fileSystemRepresentation,O_RDWR|O_CREAT|O_NOFOLLOW,0600);
    if(fd<0)return [self fail:logError(@"无法打开操作记录的会话锁；尚未发送文件。") error:error];
    if(flock(fd,LOCK_EX|LOCK_NB)!=0){close(fd);return [self fail:logError(@"另一 NCX 实例正在使用这组操作记录；请先结束该实例，再重开文件交换窗口。") error:error];}
    self.lockFD=fd;return YES;
}
- (BOOL)save:(NSDictionary *)record error:(NSError **)error {
    if(![self acquire:error])return NO;
    NSError *failure=nil;NSURL *url=[self url:record[@"id"]];
    if (!url || ![NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES
                         attributes:@{NSFilePosixPermissions:@0700} error:&failure])
        return [self fail:failure?:logError(@"无法建立操作记录目录。") error:error];
    NSData *data=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:&failure];
    if (!data || ![data writeToURL:url options:NSDataWritingAtomic error:&failure]) return [self fail:failure error:error];
    // The containing directory is private even if an extractor changed modes.
    if (![NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:url.path error:&failure])
        return [self fail:failure error:error];
    self.lastError=nil;return YES;
}
- (NSArray<NSDictionary *> *)records {
    @synchronized(self) {
        self.lastError=nil;NSError *failure=nil;
        NSArray *urls=[NSFileManager.defaultManager contentsOfDirectoryAtURL:self.directory includingPropertiesForKeys:nil options:0 error:&failure];
        if (!urls && failure.code!=NSFileReadNoSuchFileError) self.lastError=failure;
        NSMutableArray *records=[NSMutableArray array];
        for (NSURL *url in urls) if ([url.pathExtension isEqual:@"json"]) {
            NSData *data=[NSData dataWithContentsOfURL:url options:0 error:&failure];
            id record=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:&failure]:nil;
            if (![record isKindOfClass:NSDictionary.class] || ![record[@"schema"] isEqual:@1] ||
                ![[self url:record[@"id"]].lastPathComponent isEqual:url.lastPathComponent] ||
                !validRecord(record)) {
                self.lastError=failure?:logError([@"操作记录损坏，已停止新交换：" stringByAppendingString:url.lastPathComponent]);continue;
            }
            [records addObject:record];
        }
        [records sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [b[@"created"] compare:a[@"created"]];}];
        return records;
    }
}
- (NSString *)beginJob:(NSDictionary *)job error:(NSError **)error {
    @synchronized(self) {
        // Historical onlineSync records remain readable for recovery, but no new sync job can be created.
        if(![@[@"import",@"export",@"standardExport"] containsObject:job[@"action"]]) {
            [self fail:logError(@"只支持 TXT／VCF／ICS 文件交换，不创建直接同步任务。") error:error];return nil;
        }
        if(![self acquire:error])return nil;
        [self records];if (self.lastError) { if(error)*error=self.lastError;return nil; }
        NSString *identifier=NSUUID.UUID.UUIDString;
        NSMutableDictionary *record=[@{@"schema":@1,@"id":identifier,@"created":@(NSDate.date.timeIntervalSince1970),
            @"updated":@(NSDate.date.timeIntervalSince1970),@"action":job[@"action"],@"kind":job[@"kind"],
            @"state":@"running",@"phase":@"prepared",@"payloadSent":@NO,@"reviewed":@NO} mutableCopy];
        for (NSString *key in @[@"name",@"sourceURL",@"targetURL",@"device",@"refs",@"inputBytes",@"fingerprintUnavailable"]) if(job[key])record[key]=job[key];
        if (job[@"data"]) record[@"fileSHA256"]=[UBXOperationLog fingerprint:job[@"data"]];
        record[@"events"]=@[@{@"phase":@"prepared",@"time":record[@"created"]}];
        return [self save:record error:error]?identifier:nil;
    }
}
- (BOOL)update:(NSString *)identifier fields:(NSDictionary *)fields error:(NSError **)error {
    @synchronized(self) {
        if(![self acquire:error])return NO;
        NSError *failure=nil;NSURL *url=[self url:identifier];
        NSData *data=url?[NSData dataWithContentsOfURL:url options:0 error:&failure]:nil;
        NSMutableDictionary *record=data?[[NSJSONSerialization JSONObjectWithData:data options:0 error:&failure] mutableCopy]:nil;
        if (![record isKindOfClass:NSMutableDictionary.class] || ![record[@"id"] isEqual:identifier])
            return [self fail:failure?:logError(@"找不到本次交换的持久记录。") error:error];
        [record addEntriesFromDictionary:fields];record[@"updated"]=@(NSDate.date.timeIntervalSince1970);
        NSMutableArray *events=[record[@"events"] mutableCopy];
        [events addObject:@{@"phase":record[@"phase"],@"state":record[@"state"],@"time":record[@"updated"]}];record[@"events"]=events;
        return [self save:record error:error];
    }
}
- (BOOL)recordRPC:(NSString *)identifier metadata:(NSDictionary *)metadata error:(NSError **)error {
    @synchronized(self) {
        if(![self acquire:error])return NO;
        NSError *failure=nil;NSURL *url=[self url:identifier];
        NSData *data=url?[NSData dataWithContentsOfURL:url options:0 error:&failure]:nil;
        NSMutableDictionary *record=data?[[NSJSONSerialization JSONObjectWithData:data options:0 error:&failure] mutableCopy]:nil;
        if(![record isKindOfClass:NSMutableDictionary.class])return [self fail:failure?:logError(@"找不到本次 RPC 的操作记录。") error:error];
        NSMutableDictionary *entry=[metadata mutableCopy];entry[@"time"]=@(NSDate.date.timeIntervalSince1970);
        record[@"currentRPC"]=entry;record[@"updated"]=entry[@"time"];
        if([entry[@"status"] isEqual:@"reply"] && [entry[@"ok"] boolValue]) {
            record[@"lastConfirmedRPC"]=entry;
            if([entry[@"command"] isEqual:@"start"]){record[@"clearConfirmed"]=@YES;if(entry[@"cleared"])record[@"clearedCount"]=entry[@"cleared"];}
        }
        // Save the confirmation boundary without adding an unbounded duplicate
        // phase history for every transport transition.
        if(![self save:record error:error])return NO;
        NSURL *trace=[self.directory URLByAppendingPathComponent:[identifier stringByAppendingPathExtension:@"rpc.jsonl"]];
        NSData *line=[NSJSONSerialization dataWithJSONObject:entry options:NSJSONWritingSortedKeys error:&failure];
        int fd=open(trace.path.fileSystemRepresentation,O_WRONLY|O_CREAT|O_APPEND|O_NOFOLLOW|O_CLOEXEC,0600);
        if(fd<0 || !line){if(fd>=0)close(fd);return [self fail:failure?:logError(@"无法保存 RPC 元数据记录。") error:error];}
        NSMutableData *bytes=[line mutableCopy];[bytes appendBytes:"\n" length:1];NSUInteger at=0;
        while(at<bytes.length){ssize_t n=write(fd,(const char *)bytes.bytes+at,bytes.length-at);if(n<0&&errno==EINTR)continue;if(n<=0)break;at+=n;}
        BOOL ok=at==bytes.length&&fsync(fd)==0;close(fd);
        if(!ok)return [self fail:logError(@"RPC 元数据记录未完整保存。") error:error];
        return YES;
    }
}
- (BOOL)recoverInterrupted:(NSError **)error {
    @synchronized(self) {
        if(![self acquire:error])return NO;
        NSArray *records=[self records];if (self.lastError) {if(error)*error=self.lastError;return NO;}
        for (NSDictionary *record in records) if ([record[@"state"] isEqual:@"running"]) {
            BOOL importing=[@[@"import",@"archiveImport",@"onlineSync"] containsObject:record[@"action"]];
            NSString *state=@"notSent",*message=@"程序中断于文件数据发送前；未自动重试。";
            if ([record[@"deviceSucceeded"] boolValue] && importing) {state=[record[@"unknownCount"] unsignedIntegerValue]?@"unknown":([record[@"partial"] boolValue]?@"partial":@"succeeded");message=@"已收到设备结果；逐条报告已保留，未再次导入。";}
            else if ([record[@"payloadSent"] boolValue] && importing) {state=@"unknown";message=@"文件数据可能已写入 Newton；请核对设备，未自动重试。";}
            else if (!importing) {
                state=@"failed";message=@"只读操作中断；未重新发送。";
                if (record[@"expectedSHA256"] && record[@"targetURL"]) {
                    NSString *hash=[UBXOperationLog fileFingerprint:[NSURL URLWithString:record[@"targetURL"]] error:NULL];
                    if ([hash isEqual:record[@"expectedSHA256"]]) {state=@"succeeded";message=@"目标文件已与导出指纹一致；恢复成功记录，未重新导出。";}
                    else message=@"未确认目标文件具有本次导出内容；未重新导出或替换文件。";
                }
            }
            if (![self update:record[@"id"] fields:@{@"state":state,@"phase":@"recovered",@"message":message} error:error]) return NO;
        }
        return YES;
    }
}
- (NSDictionary *)unreviewedImport:(NSDictionary *)job {
    NSString *hash=job[@"data"]?[UBXOperationLog fingerprint:job[@"data"]]:nil;
    for (NSDictionary *record in [self records])
        if ([record[@"state"] isEqual:@"unknown"] && ![record[@"reviewed"] boolValue] &&
            [record[@"action"] isEqual:job[@"action"]] &&
            ([job[@"action"] isEqual:@"archiveImport"] || [record[@"kind"] isEqual:job[@"kind"]]) &&
            [record[@"fileSHA256"] isEqual:hash]) return record;
    return nil;
}
@end
