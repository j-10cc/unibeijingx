#import "BackendTask.h"
static unsigned checks;
static void ck(BOOL ok,const char*s){if(!ok){fprintf(stderr,"FAIL %s\n",s);exit(1);}checks++;printf("PASS %s\n",s);}
int main(){@autoreleasepool{
 NSURL*helper=[NSURL fileURLWithPath:@"/tmp/中文 folder/UBXBackend"];NSArray*args=@[@"nativeStandard",@"/tmp/input file.json",@"/tmp/output file"];
 NSTask*t=[NSTask new];UBXConfigureBackendTaskForArchitecture(t,helper,args,NO);ck([t.executableURL isEqual:helper]&&[t.arguments isEqual:args],"Intel keeps direct helper invocation");
 t=[NSTask new];UBXConfigureBackendTaskForArchitecture(t,helper,args,YES);ck([t.executableURL.path isEqual:@"/usr/bin/arch"]&&[t.arguments[0]isEqual:@"-arm64"],"Apple Silicon explicitly selects native backend");ck([t.arguments[1]isEqual:helper.path]&&[[t.arguments subarrayWithRange:NSMakeRange(2,3)]isEqual:args],"Unicode and spaces remain separate argv values");
 t=[NSTask new];UBXConfigureBackendTask(t,[NSURL fileURLWithPath:@"/bin/sleep"],@[@"30"]);NSDate*start=NSDate.date;NSError*error=nil;ck([t launchAndReturnError:&error],"native process starts through production launcher");[t terminate];[t waitUntilExit];ck(!t.isRunning&&-start.timeIntervalSinceNow<3,"cancellation ends native process promptly");
 printf("BACKEND_TASK_CHECKS=%u PASS\n",checks);
}}
