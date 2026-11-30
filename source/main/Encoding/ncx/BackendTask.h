#pragma once
#import <Foundation/Foundation.h>
#include <sys/sysctl.h>
// NCX remains Intel. Its independent, universal backend can run natively on
// Apple Silicon; explicit selection avoids inheriting NCX's Rosetta preference.
static inline BOOL UBXBackendArm64(void) {
#if defined(__arm64__)
  return YES;
#else
  int value=0;size_t size=sizeof(value);
  if(sysctlbyname("hw.optional.arm64",&value,&size,NULL,0)==0&&value)return YES;
  value=0;size=sizeof(value);
  return sysctlbyname("sysctl.proc_translated",&value,&size,NULL,0)==0&&value==1;
#endif
}
static inline void UBXConfigureBackendTaskForArchitecture(NSTask *task,NSURL *helper,
                                                         NSArray *arguments,BOOL arm64) {
  task.executableURL=arm64?[NSURL fileURLWithPath:@"/usr/bin/arch"]:helper;
  task.arguments=arm64?[@[@"-arm64",helper.path] arrayByAddingObjectsFromArray:arguments]:arguments;
}
static inline void UBXConfigureBackendTask(NSTask *task,NSURL *helper,NSArray *arguments) {
  UBXConfigureBackendTaskForArchitecture(task,helper,arguments,UBXBackendArm64());
}
