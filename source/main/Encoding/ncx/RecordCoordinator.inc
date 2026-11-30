// Included in UBXDockExchange: one bounded unit per native protocol event.
- (NSDictionary*)recordStep:(NSDictionary*)job more:(BOOL*)more {
 UBXRecordFile *file=job[@"recordFile"];UBXExchangeOperation *op=job[@"operation"];NSError *error=nil;
 @try {
  if(op.cancelRequested&&self.wireCall&&![self.wireCall.request[@"rpcCleanup"] boolValue]){
   if(self.wireCall.executed)return @{@"error":@"已停止等候设备确认，请先核对记录。",@"cancelled":@YES,@"writeOutcome":@"unknown"};
   self.wireCall=nil;
  }
  if(op.cancelRequested&&!self.fileStarted)return @{@"error":@"已取消；没有清空或写入。",@"cancelled":@YES,@"writeOutcome":@"notWritten"};
  if(!self.fileChecked&&self.recordIndex>=file.records.count){self.fileChecked=YES;self.recordIndex=0;}
  NSString *command=op.cancelRequested?@"abort":(!self.fileChecked?@"check":(!self.fileStarted?@"start":(!self.fileCleared?@"clear":(self.recordIndex<file.records.count?@"apply":@"finish"))));
  if([command isEqual:@"apply"]&&file.records[self.recordIndex][@"error"])command=@"skip";
  BOOL starting=[command isEqual:@"start"],clearing=[command isEqual:@"clear"];
  BOOL writing=[@[@"apply",@"skip"]containsObject:command];
  NSString *phase=[command isEqual:@"check"]?@"recordChecking":(starting||clearing?@"recordClearing":@"recordImporting");
  NSDictionary *request=self.wireCall.request;
  if(!request){
   // Build/verify the private spool before recording intent or sending.
   NSUInteger index=clearing?self.clearStep:self.recordIndex;
   NSData *body=job[@"targetSignature"]?[file bodyForCommand:command index:index target:job[@"targetSignature"]]:[file bodyForCommand:command index:index];
   if(![op phase:phase fields:@{@"recordResults":[self.recordResults copy],@"snapshotCommand":command,@"recordIndex":@(self.recordIndex)} error:&error])
    return @{@"error":error.localizedDescription,@"writeOutcome":self.batchMayWrite?@"unknown":@"notWritten"};
   request=@{@"snapshotCall":body,@"rpcCommand":command,@"rpcIndex":@(index),@"rpcStep":@(self.batchStep),@"rpcCleanup":@([command isEqual:@"abort"]),@"kind":self.recordIndex<file.records.count?file.records[self.recordIndex][@"kind"]:job[@"kind"]};
  }
  __weak UBXDockExchange *owner=self;
  NSMutableDictionary *reply=[[self exchangeStep:request operation:op beforeExecute:^BOOL{
   UBXDockExchange *target=owner;if(!target)return NO;
   if(starting){if(![op beginPayload:NULL])return NO;target.batchMayWrite=YES;}
   if(writing){
    NSMutableDictionary *row=[target.recordResults[target.recordIndex]mutableCopy];
    row[@"status"]=@"unknown";row[@"message"]=@"正在发送；等待设备确认。";
    target.recordResults[target.recordIndex]=row;
    if(![op phase:phase fields:@{@"recordResults":[target.recordResults copy]} error:NULL])return NO;
   }
   return YES;
  }]mutableCopy];
  if(!reply){*more=YES;return @{@"ok":@YES};}
  if([command isEqual:@"check"]){if(reply[@"error"]){reply[@"writeOutcome"]=@"notWritten";return reply;}self.recordIndex++;*more=YES;return reply;}
  if(starting||clearing){
   if(reply[@"error"])return reply;
   self.fileStarted=YES;if(clearing)self.clearStep++;
   if([reply[@"clearMutated"]boolValue])self.fileClearMutated=YES;
   if(![reply[@"pendingClear"] boolValue]){
    self.fileCleared=YES;
    if(![op phase:@"recordClearing" fields:@{@"clearConfirmed":@YES,@"clearedCount":reply[@"cleared"]?:@0} error:&error])
     return @{@"error":error.localizedDescription?:@"未能保存清空回执。"};
   }else if(clearing&&reply[@"cleared"]&&![op phase:@"recordClearing" fields:@{@"clearProgress":reply[@"cleared"]} error:&error]){
    return @{@"error":error.localizedDescription?:@"未能保存清空进度。"};
   }
   *more=YES;return reply;
  }
  if([command isEqual:@"abort"]){reply[@"error"]=reply[@"error"]?:@"已停止；已确认写入的记录保留。";reply[@"cancelled"]=@YES;reply[@"cleanupConfirmed"]=@(!op.rpcInterrupted&&[reply[@"ok"]boolValue]);if([reply[@"cleanupConfirmed"]boolValue])reply[@"writeOutcome"]=@"notWritten";return reply;}
  if(writing){
   if([command isEqual:@"skip"]&&!reply[@"error"]){reply[@"error"]=file.records[self.recordIndex][@"error"];reply[@"recordFailure"]=@YES;reply[@"writeOutcome"]=@"notWritten";}
   BOOL failed=reply[@"error"]!=nil,known=failed&&[reply[@"writeOutcome"]isEqual:@"notWritten"]&&!op.rpcInterrupted;
   NSMutableDictionary *row=[self.recordResults[self.recordIndex]mutableCopy];row[@"status"]=failed?(known?@"failed":@"unknown"):@"succeeded";row[@"message"]=reply[@"error"]?:@"设备已确认应用保存。";
   if(!failed){row[@"refs"]=reply[@"refs"]?:@[];[self.batchRefs addObjectsFromArray:row[@"refs"]];self.batchCount+=[reply[@"count"]unsignedIntegerValue];self.batchTasks+=[reply[@"taskCount"]unsignedIntegerValue];self.batchDependencies+=[reply[@"dependencies"]unsignedIntegerValue];}
   self.recordResults[self.recordIndex]=row;
   if(![op phase:@"recordImporting" fields:@{@"recordResults":[self.recordResults copy],@"refs":[self.batchRefs copy],@"count":@(self.batchCount)} error:&error])return @{@"error":error.localizedDescription};
   if(failed&&(!known||![reply[@"recordFailure"]boolValue]))return reply;self.recordIndex++;*more=YES;return @{@"ok":@YES};
  }
  if(reply[@"error"])return reply;
  NSUInteger failures=0;for(NSDictionary*row in self.recordResults)failures+=[row[@"status"]isEqual:@"failed"];
  [reply addEntriesFromDictionary:@{@"refs":[self.batchRefs copy],@"count":@(self.batchCount),@"taskCount":@(self.batchTasks),@"dependencies":@(self.batchDependencies),@"recordResults":[self.recordResults copy],@"failedCount":@(failures),@"unknownCount":@0,@"partial":@(failures>0),@"componentVersion":self.batchInfo[@"componentVersion"]?:@""}];
  NSMutableDictionary *fields=[reply mutableCopy];fields[@"deviceSucceeded"]=@YES;fields[@"state"]=failures?@"partial":@"succeeded";
  if(![op phase:@"deviceReply" fields:fields error:&error])reply[@"journalWarning"]=error.localizedDescription;
  op.deviceSucceeded=YES;op.deviceResult=[reply copy];return reply;
 }@catch(NSException*e){return @{@"error":e.reason?:e.name,@"writeOutcome":self.fileStarted?@"unknown":@"notWritten"};}
}
- (NSDictionary*)exportStep:(NSDictionary*)job more:(BOOL*)more {
 UBXExchangeOperation *op=job[@"operation"];NSArray *refs=job[@"refs"];
 @try {
  if(!refs.count||refs.count>100||self.recordIndex>=refs.count)return @{@"error":@"导出选择或进度无效。"};
  if(op.cancelRequested)return @{@"error":@"已取消，目标文件未替换。",@"cancelled":@YES};
  if(!self.exportParts){
   NSMutableSet *seen=[NSMutableSet new];for(NSDictionary*r in refs){
    if(![r[@"soup"]isKindOfClass:NSString.class]||![r[@"id"]isKindOfClass:NSNumber.class]||[r[@"id"]longLongValue]<0)return @{@"error":@"导出引用无效。"};
    NSString *key=[NSString stringWithFormat:@"%@/%@/%@/%@",r[@"storeSignature"]?:@"legacy",r[@"soup"],r[@"id"],r[@"topic"]?:@"entry"];
    if([seen containsObject:key])return @{@"error":@"不能重复导出相同条目。"};[seen addObject:key];
   }
  }
  if(!self.exportParts)self.exportParts=[[UBXRecordExport alloc]initWithKind:job[@"kind"] encoder:self.standardEncoder?:^NSData *(NSDictionary *request){
   NSDictionary *encoded=archiveTool([NSJSONSerialization dataWithJSONObject:request options:0 error:NULL],@"nativeStandard");
   if(encoded[@"error"])@throw [NSException exceptionWithName:@"UBXStandardExport" reason:encoded[@"error"] userInfo:nil];return encoded[@"data"];
  }];
  NSError *error=nil;if(!op.payloadSent&&![op beginPayload:&error])return @{@"error":error.localizedDescription?:@"已取消。"};
  NSDictionary *part=@{@"action":[job[@"kind"]isEqual:@"notes"]?@"export":@"standardPart",@"kind":job[@"kind"],@"refs":@[refs[self.recordIndex]]};
  NSDictionary *reply=[self exchangeStep:part operation:op beforeExecute:nil];
  if(!reply){*more=YES;return @{@"ok":@YES};}
  if(reply[@"error"]){if(!self.exportRetried&&[reply[@"error"]containsString:@"source changed while exporting"]){self.exportRetried=YES;*more=YES;return @{@"ok":@YES};}return reply;}
  self.exportRetried=NO;
  [self.exportParts appendReply:reply reference:refs[self.recordIndex]];self.recordIndex++;
  if(![op phase:@"deviceReply" fields:@{@"exportedParts":@(self.recordIndex)} error:&error])return @{@"error":error.localizedDescription};
  *more=self.recordIndex<refs.count;
  return *more?@{@"ok":@YES}:@{@"ok":@YES,@"data":[self.exportParts finish],@"count":@(refs.count),@"componentVersion":self.batchInfo[@"componentVersion"]?:@""};
 }@catch(NSException*e){return @{@"error":e.reason?:e.name};}
}
