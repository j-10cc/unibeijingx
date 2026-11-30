// Process-restart and file-outcome tests using the production journal.
#import "OperationLog.h"
#include <sys/stat.h>
static unsigned checks=0;
static void check(BOOL ok,NSString *label) {
    if(!ok){fprintf(stderr,"FAIL %s\n",label.UTF8String);exit(1);}checks++;printf("PASS %s\n",label.UTF8String);
}
static NSDictionary *find(UBXOperationLog *log,NSString *identifier) {
    for(NSDictionary *record in [log records])if([record[@"id"] isEqual:identifier])return record;return nil;
}
int main(int argc,const char **argv) { @autoreleasepool {
    if(argc==3 && strcmp(argv[1],"--crash-writer")==0) {
        UBXOperationLog *child=[[UBXOperationLog alloc] initWithDirectory:[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]];
        NSDictionary *base=@{@"action":@"import",@"kind":@"notes",@"data":[@"child" dataUsingEncoding:NSUTF8StringEncoding]};
        for(NSString *name in @[@"child-prepared",@"child-sent",@"child-confirmed"]) {
            NSMutableDictionary *job=[base mutableCopy];job[@"name"]=name;
            NSString *identifier=[child beginJob:job error:NULL];if(!identifier)return 2;
            if(![name isEqual:@"child-prepared"] && ![child update:identifier fields:@{@"phase":@"sending",@"payloadSent":@YES} error:NULL])return 3;
            if([name isEqual:@"child-confirmed"] && ![child update:identifier fields:@{@"phase":@"deviceReply",@"deviceSucceeded":@YES,@"refs":@[@{@"soup":@"Names",@"id":@72}]} error:NULL])return 4;
        }
        _exit(23); // No deallocation: prove crash releases the OS session lock.
    }
    NSURL *root=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *directory=[root URLByAppendingPathComponent:@"operations" isDirectory:YES];
    NSURL *crashed=[root URLByAppendingPathComponent:@"crashed-process" isDirectory:YES];
    NSTask *writer=[NSTask new];writer.executableURL=[NSURL fileURLWithPath:@(argv[0])];writer.arguments=@[@"--crash-writer",crashed.path];
    [writer launch];[writer waitUntilExit];check(writer.terminationStatus==23,@"separate writer process exits abruptly with persistent in-flight records");
    UBXOperationLog *restarted=[[UBXOperationLog alloc] initWithDirectory:crashed];
    check([restarted recoverInterrupted:NULL],@"crashed process lock is released and another process can recover");
    for(NSDictionary *record in restarted.records) {
        NSString *expected=[record[@"name"] isEqual:@"child-prepared"]?@"notSent":([record[@"name"] isEqual:@"child-sent"]?@"unknown":@"succeeded");
        check([record[@"state"] isEqual:expected],[@"real crash recovery: " stringByAppendingString:record[@"name"]]);
    }
    UBXOperationLog *log=[[UBXOperationLog alloc] initWithDirectory:directory];NSError *error=nil;
    NSDictionary *job=@{@"action":@"import",@"kind":@"notes",@"name":@"中文.txt",@"data":[@"abc" dataUsingEncoding:NSUTF8StringEncoding]};
    check([[UBXOperationLog fingerprint:job[@"data"]] isEqual:@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"],@"SHA256 fingerprint is content based");
    NSString *prepared=[log beginJob:job error:&error];check(prepared!=nil && error==nil,@"prepared operation durable before a device request");
    check(find(log,prepared)[@"data"]==nil,@"imported bytes are not stored in operation metadata");
    UBXOperationLog *other=[[UBXOperationLog alloc] initWithDirectory:directory];
    check(![other recoverInterrupted:&error] && [other beginJob:job error:&error]==nil,@"another live NCX cannot recover or overwrite this session's operation results");
    check([find(other,prepared)[@"state"] isEqual:@"running"],@"another session can inspect local history without marking a live request interrupted");other=nil;error=nil;
    NSString *probing=[log beginJob:job error:&error];[log update:probing fields:@{@"phase":@"probing"} error:&error];
    NSString *sent=[log beginJob:job error:&error];[log update:sent fields:@{@"phase":@"sending",@"payloadSent":@YES} error:&error];
    NSString *success=[log beginJob:job error:&error];NSArray *refs=@[@{@"soup":@"Notes",@"id":@12}];
    [log update:success fields:@{@"phase":@"deviceReply",@"payloadSent":@YES,@"deviceSucceeded":@YES,@"refs":refs} error:&error];
    log=[[UBXOperationLog alloc] initWithDirectory:directory];check([log recoverInterrupted:&error],@"new process recovers persisted operations without RPC");
    check([find(log,prepared)[@"state"] isEqual:@"notSent"] && [find(log,probing)[@"state"] isEqual:@"notSent"],@"prepared and probe-only interruption remains not sent");
    check([find(log,sent)[@"state"] isEqual:@"unknown"],@"possibly delivered import becomes unknown");
    check([find(log,success)[@"state"] isEqual:@"succeeded"] && [find(log,success)[@"refs"] isEqual:refs],@"confirmed import preserves success and stable references");
    check([[log unreviewedImport:job][@"id"] isEqual:sent],@"unknown content blocks manual replay until reviewed");
    NSMutableDictionary *renamed=[job mutableCopy];renamed[@"name"]=@"other.txt";
    check([log unreviewedImport:renamed]!=nil,@"renaming identical input does not bypass unknown-outcome guard");
    renamed[@"data"]=[@"xyz" dataUsingEncoding:NSUTF8StringEncoding];check([log unreviewedImport:renamed]==nil,@"different content has an independent outcome");
    [log update:sent fields:@{@"reviewed":@YES,@"phase":@"reviewed"} error:&error];
    check([log unreviewedImport:job]==nil && [find(log,sent)[@"state"] isEqual:@"unknown"],@"human review permits an explicit new attempt without inventing success");
    NSArray *once=[log records];[log recoverInterrupted:&error];check([[log records] isEqual:once],@"recovery is idempotent and never replays a completed operation");
    NSURL *target=[root URLByAppendingPathComponent:@"export.txt"];
    NSData *old=[@"old" dataUsingEncoding:NSUTF8StringEncoding],*fresh=[@"new" dataUsingEncoding:NSUTF8StringEncoding];[old writeToURL:target atomically:YES];
    NSDictionary *exportJob=@{@"action":@"standardExport",@"kind":@"names",@"targetURL":target.absoluteString,@"refs":refs};
    NSString *unsaved=[log beginJob:exportJob error:&error];
    [log update:unsaved fields:@{@"phase":@"saving",@"payloadSent":@YES,@"expectedSHA256":[UBXOperationLog fingerprint:fresh]} error:&error];
    log=[[UBXOperationLog alloc] initWithDirectory:directory];[log recoverInterrupted:&error];
    check([find(log,unsaved)[@"state"] isEqual:@"failed"] && [[NSData dataWithContentsOfURL:target] isEqual:old],@"interrupted export preserves the old target and reports no confirmed new file");
    NSString *renamedOutput=[log beginJob:exportJob error:&error];
    [log update:renamedOutput fields:@{@"phase":@"saving",@"payloadSent":@YES,@"expectedSHA256":[UBXOperationLog fingerprint:fresh]} error:&error];
    [fresh writeToURL:target options:NSDataWritingAtomic error:&error];
    log=[[UBXOperationLog alloc] initWithDirectory:directory];[log recoverInterrupted:&error];
    check([find(log,renamedOutput)[@"state"] isEqual:@"succeeded"],@"restart after atomic rename confirms actual target bytes without exporting again");
    NSString *cancelled=[log beginJob:exportJob error:&error];[log update:cancelled fields:@{@"phase":@"finished",@"state":@"cancelled"} error:&error];[log recoverInterrupted:&error];
    check([find(log,cancelled)[@"state"] isEqual:@"cancelled"] && [[NSData dataWithContentsOfURL:target] isEqual:fresh],@"cancelled export stays cancelled without changing its target");
    NSURL *missing=[root URLByAppendingPathComponent:@"missing"];check([UBXOperationLog fileFingerprint:missing error:&error]==nil,@"missing target cannot be mistaken for an empty successful export");
    struct stat mode;stat([[directory URLByAppendingPathComponent:[prepared stringByAppendingPathExtension:@"json"]].path fileSystemRepresentation],&mode);
    check((mode.st_mode&0777)==0600,@"journal files use private permissions");
    NSURL *blocked=[root URLByAppendingPathComponent:@"blocked"];[old writeToURL:blocked atomically:YES];
    UBXOperationLog *broken=[[UBXOperationLog alloc] initWithDirectory:[blocked URLByAppendingPathComponent:@"child"]];
    check([broken beginJob:job error:&error]==nil,@"unavailable journal refuses to begin a mutating operation");
    NSURL *corrupt=[directory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"json"]];
    [old writeToURL:corrupt atomically:YES];
    check(![log recoverInterrupted:&error] && [log beginJob:job error:&error]==nil,@"corrupt journal fails closed instead of forgetting an unknown import");
    check(![log update:@"../escape" fields:@{@"phase":@"finished"} error:&error],@"operation IDs cannot escape the private journal directory");
    NSURL *typedDirectory=[root URLByAppendingPathComponent:@"typed-corruption" isDirectory:YES];
    UBXOperationLog *typed=[[UBXOperationLog alloc] initWithDirectory:typedDirectory];NSString *typedID=[typed beginJob:job error:NULL];
    NSMutableDictionary *typedRecord=[find(typed,typedID) mutableCopy];typedRecord[@"created"]=@{};
    [[NSJSONSerialization dataWithJSONObject:typedRecord options:0 error:NULL] writeToURL:[typedDirectory URLByAppendingPathComponent:[typedID stringByAppendingPathExtension:@"json"]] atomically:YES];
    check(![typed recoverInterrupted:NULL],@"valid JSON with corrupted field types fails closed without a sorting or history crash");
    NSURL *policyURL=[root URLByAppendingPathComponent:@"append-policy"];
    UBXOperationLog *policy=[[UBXOperationLog alloc]initWithDirectory:policyURL];
    check(![policy beginJob:@{@"action":@"onlineSync",@"kind":@"names"} error:&error]&&policy.records.count==0,@"retired direct-sync jobs cannot create a new operation");
    NSString *legacyID=[policy beginJob:job error:&error];
    NSMutableDictionary *legacy=[find(policy,legacyID)mutableCopy];legacy[@"action"]=@"onlineSync";legacy[@"payloadSent"]=@YES;
    [[NSJSONSerialization dataWithJSONObject:legacy options:0 error:NULL]writeToURL:[policyURL URLByAppendingPathComponent:[legacyID stringByAppendingPathExtension:@"json"]] atomically:YES];
    check([policy recoverInterrupted:&error]&&[find(policy,legacyID)[@"state"]isEqual:@"unknown"],@"old direct-sync receipts recover as unknown without replay or database access");
    printf("%u operation-log checks passed\n",checks);
}return 0;}
