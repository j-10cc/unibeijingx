// One logical exchange, advanced once per native Dock event.
static const NSUInteger kWireChunk = 1024;
static const NSUInteger kWireLimit = 278528;

static NSData *wireFlatten(RefArg value) {
    long length=FlattenRefSize(value);
    if(length<2||(NSUInteger)length>kWireLimit)
        @throw [NSException exceptionWithName:@"UBXWire" reason:@"单条交换数据超过传输上限。" userInfo:nil];
    NSMutableData *data=[NSMutableData dataWithLength:length];
    CPtrPipe pipe;pipe.init(data.mutableBytes,length,false,NULL);FlattenRef(value,pipe);
    if(pipe.writePosition()!=length)
        @throw [NSException exceptionWithName:@"UBXWire" reason:@"交换数据序列化长度不一致。" userInfo:nil];
    return data;
}

@interface UBXWireCall : NSObject
@property(readonly) NSDictionary *request;
@property(readonly,getter=hasExecuted) BOOL executed;
- (instancetype)initWithRequest:(NSDictionary*)request beforeExecute:(BOOL (^)(void))beforeExecute;
- (NSDictionary*)advance:(NCDockProtocolController*)dock operation:(UBXExchangeOperation*)op;
@end

@implementation UBXWireCall {
    NSString *_token;
    NSData *_input;
    NSMutableData *_output;
    NSUInteger _uploaded,_total;
    BOOL _executed;
    BOOL (^_beforeExecute)(void);
}
- (BOOL)hasExecuted {return _executed;}
- (instancetype)initWithRequest:(NSDictionary*)request beforeExecute:(BOOL (^)(void))beforeExecute {
    if((self=[super init])){
        _request=[request copy];
        _beforeExecute=[beforeExecute copy];
        _token=NSUUID.UUID.UUIDString;
        NSData *body=request[@"snapshotCall"];
        if(body){
            RefVar name(MakeSymbol("UBXFileExchange:UBX"));
            NSUInteger prefix=FlattenRefSize(name);
            if(body.length<=prefix+1||body.length-prefix>kWireLimit)
                @throw [NSException exceptionWithName:@"UBXWire" reason:@"单条交换数据超过传输上限。" userInfo:nil];
            _input=[body subdataWithRange:NSMakeRange(prefix,body.length-prefix)];
        }else{
            RefVar args(MakeArray(1)),value(requestRef(request));
            SetArraySlot(args,0,value);
            _input=wireFlatten(args);
        }
    }
    return self;
}
- (NSDictionary*)advance:(NCDockProtocolController*)dock operation:(UBXExchangeOperation*)op {
    NSString *command;
    NSUInteger offset=_uploaded;
    if(_output){command=@"pull";offset=_output.length;}
    else if(_input.length<=kWireChunk)command=@"inline";
    else command=_uploaded<_input.length?@"push":@"commit";
    BOOL dispatch=[command isEqual:@"inline"]||[command isEqual:@"commit"];
    NSMutableDictionary *packet=[@{
        @"action":@"wire",@"command":command,@"token":_token,@"offset":@(offset),
        @"kind":self.request[@"kind"]?:@"names",
        @"rpcCleanup":self.request[@"rpcCleanup"]?:@NO,
        @"rpcCommand":[NSString stringWithFormat:@"wire.%@.%@",command,self.request[@"rpcCommand"]?:self.request[@"action"]]
    } mutableCopy];
    NSUInteger size=0;
    if([command isEqual:@"push"]||[command isEqual:@"inline"]){
        size=MIN(kWireChunk,_input.length-offset);
        NSData *data=[_input subdataWithRange:NSMakeRange(offset,size)];
        uint32_t sum=(uint32_t)adler32(1,(const Bytef *)data.bytes,(uInt)data.length);
        [packet addEntriesFromDictionary:@{@"data":data,@"wireTotal":@(_input.length),@"wireA":@(sum&65535),@"wireB":@(sum>>16)}];
    }
    if(dispatch){
        if(_beforeExecute&&!_beforeExecute())return @{@"error":@"请求未发送。",@"writeOutcome":@"notWritten"};
        _executed=YES;
        // Preserve the logical command in the durable journal. A clear is
        // confirmed only by its completed logical reply, after validation.
        packet[@"rpcCommand"]=[@"wire.execute." stringByAppendingString:self.request[@"rpcCommand"]?:self.request[@"action"]];
    }
    NSDictionary *reply=callExchange(dock,packet,op);
    if(reply[@"error"]){
        NSMutableDictionary *failure=[reply mutableCopy];
        BOOL deviceRejection=[reply[@"replyTag"]isEqual:@"cres"];
        BOOL beforeDispatch=dispatch&&deviceRejection&&[reply[@"wirePreDispatch"]boolValue]&&
            [reply[@"wireToken"]isEqual:_token]&&[reply[@"writeOutcome"]isEqual:@"notWritten"];
        failure[@"writeOutcome"]=(!_executed||beforeDispatch)?@"notWritten":@"unknown";
        if(deviceRejection&&(!_executed||beforeDispatch)&&[self.request[@"rpcCommand"]isEqual:@"apply"])failure[@"recordFailure"]=@YES;
        return failure;
    }
    BOOL pushing=[command isEqual:@"push"];
    NSUInteger replyOffset=pushing?offset+size:(_output?_output.length:0);
    BOOL valid=[reply[@"wireToken"] isEqual:_token]&&[reply[@"wireOffset"] isEqual:@(replyOffset)];
    if(pushing&&valid){_uploaded=replyOffset;return nil;}
    if(!pushing&&valid){
        NSData *data=reply[@"data"];
        NSUInteger total=[reply[@"wireTotal"] unsignedIntegerValue];
        if(total>=2&&total<=kWireLimit&&replyOffset<total&&(!_output||total==_total)&&
           data.length==MIN(kWireChunk,total-replyOffset)){
            uint32_t sum=(uint32_t)adler32(1,(const Bytef *)data.bytes,(uInt)data.length);
            if([reply[@"wireA"] isEqual:@(sum&65535)]&&[reply[@"wireB"] isEqual:@(sum>>16)]){
                if(!_output){_total=total;_output=[NSMutableData dataWithCapacity:total];_input=nil;}
                [_output appendData:data];
                if(_output.length<_total)return nil;
                RefVar decoded;BOOL parsed=NO;
                newton_try {
                    CPtrPipe pipe;pipe.init(_output.mutableBytes,_output.length,false,NULL);
                    decoded=UnflattenRef(pipe);parsed=IsFrame(decoded)&&pipe.readPosition()==(long)_output.length;
                } newton_catch_all {} end_try;
                if(parsed){
                    NSMutableDictionary *result=[replyDictionary(decoded) mutableCopy];result[@"replyTag"]=@"cres";
                    return result;
                }
            }
        }
    }
    return @{@"error":@"Dock 交换数据校验失败。请重新连接后核对记录。",@"writeOutcome":_executed?@"unknown":@"notWritten"};
}
@end
