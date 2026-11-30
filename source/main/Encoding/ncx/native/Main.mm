// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Support.h"
#ifdef UBX_NATIVE_TEST
#import "Source.h"
#endif
#include <cstdio>
using namespace ubx;
int main(int argc, const char **argv) {
  @autoreleasepool {
    @try {
      try {
        need(argc == 4, @"usage: UBXBackend operation source destination");
        NSString *op = [NSString stringWithUTF8String:argv[1]],
                 *source = [NSString stringWithUTF8String:argv[2]],
                 *destination = [NSString stringWithUTF8String:argv[3]];
        NSData *data = [NSData dataWithContentsOfFile:source];
        need(data && data.length <= 4194304, @"input byte limit");
        NSData *out = nil;
        if(eq(op,@"nativeStandard")) {
          atomicWrite(destination,nativeStandardPart(json(data)));return 0;
        }
        if(eq(op,@"standardFiles")||eq(op,@"onlineStandard")) {
          Obj snapshot=eq(op,@"onlineStandard")?fetchStandardSnapshot(json(data)):json(data);
          writeStandardFiles(snapshot,destination);return 0;
        }
        if(eq(op,@"onlineUI"))
          out=online(op,data,[source.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"notice"]);
        else throw Error(@"unknown backend operation");
        atomicWrite(destination, out);
        return 0;
      } catch (const Error &e) {
#ifdef UBX_NATIVE_TEST
        NSData *error = jsonData(
            @{
              @"error" : [NSString stringWithUTF8String:e.what()],
              @"code" : e.code,
              @"httpStatus" : @(e.httpStatus)
            },
            false, true);
        fwrite(error.bytes, 1, error.length, stderr);
        fputc('\n', stderr);
#else
        fprintf(stderr, "文件转换失败: %s\n", e.what());
#endif
        return 1;
      } catch (const std::exception &) {
        fprintf(stderr, "文件转换失败: invalid input\n");
        return 1;
      }
    } @catch (NSException *e) {
      fprintf(stderr, "文件转换失败: invalid input structure\n");
      return 1;
    }
  }
}
