// Online selection and complete-file handoff. No Dock protocol or source mapper here.
#import "OnlineWindow.h"
@interface UBXOnlineWindow ()
@property NSPanel *window;
@property NSTableView *sourcesTable;
@property NSTableView *collectionsTable;
@property NSTextField *status;
@property NSTextView *details;
@property NSMutableArray<NSMutableDictionary *> *sources;
@property NSMutableSet<NSString *> *enabled;
@property NSMutableArray<NSMutableDictionary *> *folders;
@property NSMutableDictionary<NSString *,NSTextField *> *fields;
@property NSMutableArray<NSControl *> *controls;
@property NSArray<NSButton *> *applications;
@property NSPopUpButton *provider;
@property NSPopUpButton *auth;
@property NSPopUpButton *cloud;
@property NSPopUpButton *birthday;
@property NSButton *consent;
@property NSTextField *zone;
@property NSButton *zoneConfirmed;
@property NSSecureTextField *secret;
@property NSButton *cancelButton;
@property NSInteger editing;
@property NSProgress *progress;
@property BOOL sourceBusy;
@property BOOL loading;
@property NSDictionary *report;
@property UBXOnlineHelper helper;
@property BOOL (^exchangeBusy)(void);
@end
@implementation UBXOnlineWindow
- (instancetype)initWithHelper:(UBXOnlineHelper)helper busy:(BOOL (^)(void))busy {
    if((self=[super init])){self.helper=helper;self.exchangeBusy=busy;self.sources=[NSMutableArray new];self.enabled=[NSMutableSet new];self.folders=[NSMutableArray new];self.fields=[NSMutableDictionary new];self.controls=[NSMutableArray new];self.editing=-1;}return self;
}
- (NSURL *)settingsURL {
    return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/UniBeijingX/Online/profile.json"]];
}
- (NSTextField *)label:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    NSTextField *v=[NSTextField labelWithString:text];v.frame=NSMakeRect(x,y,w,22);[self.window.contentView addSubview:v];return v;
}
- (NSButton *)button:(NSString *)title action:(SEL)action x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    NSButton *v=[NSButton buttonWithTitle:title target:self action:action];v.frame=NSMakeRect(x,y,w,30);[self.window.contentView addSubview:v];[self.controls addObject:v];return v;
}
- (NSTextField *)field:(NSString *)key label:(NSString *)label x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    [self label:label x:x y:y width:100];NSTextField *v=[[NSTextField alloc]initWithFrame:NSMakeRect(x+104,y,w-104,24)];v.delegate=self;[self.window.contentView addSubview:v];self.fields[key]=v;[self.controls addObject:v];return v;
}
- (NSPopUpButton *)popup:(NSArray *)items x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    NSPopUpButton *v=[[NSPopUpButton alloc]initWithFrame:NSMakeRect(x,y,w,26)];[v addItemsWithTitles:items];v.target=self;v.action=@selector(changed:);[self.window.contentView addSubview:v];[self.controls addObject:v];return v;
}
- (NSTableView *)table:(NSArray *)columns rect:(NSRect)rect {
    NSScrollView *scroll=[[NSScrollView alloc]initWithFrame:rect];scroll.hasVerticalScroller=YES;scroll.hasHorizontalScroller=YES;
    NSTableView *table=[[NSTableView alloc]initWithFrame:scroll.bounds];table.dataSource=self;table.delegate=self;
    for(NSArray *item in columns){NSTableColumn *c=[[NSTableColumn alloc]initWithIdentifier:item[0]];c.title=item[1];c.width=[item[2] doubleValue];c.editable=NO;if([item[0] isEqual:@"selected"]){NSButtonCell *cell=[NSButtonCell new];cell.buttonType=NSButtonTypeSwitch;cell.title=@"";c.dataCell=cell;c.editable=YES;}[table addTableColumn:c];}
    scroll.documentView=table;[self.window.contentView addSubview:scroll];return table;
}
- (void)show {
    if(!self.window){
        self.window=[[NSPanel alloc]initWithContentRect:NSMakeRect(0,0,940,760) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];self.window.title=@"UniBeijingX · 在线导出 VCF／ICS";self.window.delegate=self;self.window.releasedWhenClosed=NO;[self.window center];
        [self label:@"在线服务 → VCF／ICS 文件 → Newton Dock Import。读取所选集合的全部历史及未来条目。" x:18 y:724 width:785];
        self.zoneConfirmed=[NSButton checkboxWithTitle:@"时区已核对" target:self action:@selector(changed:)];self.zoneConfirmed.frame=NSMakeRect(810,719,112,26);[self.window.contentView addSubview:self.zoneConfirmed];[self.controls addObject:self.zoneConfirmed];
        NSMutableArray *apps=[NSMutableArray new];NSArray *titles=@[@"Names 联系人",@"Dates 日历",@"待办"];
        for(NSUInteger i=0;i<3;i++){NSButton *b=[NSButton checkboxWithTitle:titles[i] target:self action:@selector(changed:)];b.frame=NSMakeRect(18+i*148,687,145,26);b.state=NSControlStateValueOn;[self.window.contentView addSubview:b];[self.controls addObject:b];[apps addObject:b];}self.applications=apps;
        self.zone=[self field:@"zone" label:@"Newton 时区" x:460 y:687 width:300];self.zone.stringValue=NSTimeZone.localTimeZone.name;
        self.birthday=[self popup:@[@"生日来自联系人",@"生日来自所选日历"] x:770 y:687 width:152];
        self.sourcesTable=[self table:@[@[@"selected",@"使用",@42],@[@"name",@"来源配置",@220]] rect:NSMakeRect(18,367,270,305)];
        [self button:@"添加来源" action:@selector(addSource:) x:18 y:330 width:110];[self button:@"移除" action:@selector(removeSource:) x:136 y:330 width:90];
        self.provider=[self popup:@[@"Microsoft Graph",@"本地 Exchange EWS"] x:310 y:641 width:240];
        self.provider.action=@selector(providerChanged:);
        [self field:@"account" label:@"配置标识" x:310 y:609 width:608];
        [self field:@"clientId" label:@"Graph Client ID" x:310 y:576 width:608];
        [self field:@"tenant" label:@"Graph Tenant" x:310 y:543 width:330];
        self.cloud=[self popup:@[@"global",@"usgov",@"usgovdod",@"china"] x:650 y:543 width:268];
        [self field:@"endpoint" label:@"EWS HTTPS" x:310 y:510 width:608];
        [self field:@"mailbox" label:@"EWS 邮箱" x:310 y:477 width:608];
        [self field:@"username" label:@"EWS 登录名" x:310 y:444 width:350];
        self.auth=[self popup:@[@"basic",@"ntlm",@"kerberos",@"oauth"] x:670 y:444 width:248];
        self.consent=[NSButton checkboxWithTitle:@"允许 Tasks.ReadWrite 授权（仅用来读取任务扩展）" target:self action:@selector(changed:)];self.consent.frame=NSMakeRect(310,411,608,26);[self.window.contentView addSubview:self.consent];[self.controls addObject:self.consent];
        self.secret=[[NSSecureTextField alloc]initWithFrame:NSMakeRect(310,376,310,26)];self.secret.placeholderString=@"EWS 密码或 OAuth 访问令牌";[self.window.contentView addSubview:self.secret];[self.controls addObject:self.secret];
        [self button:@"登录／保存凭据" action:@selector(login:) x:626 y:374 width:155];[self button:@"退出登录" action:@selector(logout:) x:785 y:374 width:133];
        [self button:@"发现集合" action:@selector(discover:) x:310 y:330 width:130];
        [self button:@"载入配置…" action:@selector(loadFile:) x:460 y:330 width:130];
        [self button:@"保存配置" action:@selector(save:) x:600 y:330 width:130];
        [self label:@"选中要读取的集合；只修改本地配置，程序不写在线服务。" x:18 y:300 width:900];
        self.collectionsTable=[self table:@[@[@"selected",@"使用",@48],@[@"application",@"应用",@80],@[@"name",@"集合",@320],@[@"id",@"来源 ID",@420]] rect:NSMakeRect(18,183,904,117)];
        NSScrollView *scroll=[[NSScrollView alloc]initWithFrame:NSMakeRect(18,70,904,102)];scroll.hasVerticalScroller=YES;self.details=[[NSTextView alloc]initWithFrame:scroll.bounds];self.details.editable=NO;self.details.verticallyResizable=YES;self.details.textContainer.widthTracksTextView=YES;scroll.documentView=self.details;[self.window.contentView addSubview:scroll];
        [self button:@"读取并导出 VCF／ICS…" action:@selector(exportStandard:) x:18 y:32 width:245];
        self.cancelButton=[self button:@"停止" action:@selector(cancel:) x:275 y:32 width:80];[self.controls removeObject:self.cancelButton];
        self.status=[self label:@"选择来源、集合及目标应用；时区须与 Newton 一致。" x:495 y:32 width:425];self.status.maximumNumberOfLines=2;self.status.frame=NSMakeRect(495,15,425,44);
        self.details.string=@"日历不按日期筛选。无到期日待办放在导入日作为承载位置，并保留来源说明。\n照片转换为 96×96 黑白原生图片，显示在 Names 备注中。字段调整清单在抓取后显示。";
        NSData *saved=[NSData dataWithContentsOfURL:self.settingsURL];if(saved)[self readProfileData:saved];
        [self updateControls];
    }
    [self.window makeKeyAndOrderFront:nil];
}
- (NSArray *)apps {
    NSMutableArray *a=[NSMutableArray new];NSArray *keys=@[@"names",@"dates",@"todos"];for(NSUInteger i=0;i<3;i++)if(self.applications[i].state==NSControlStateValueOn)[a addObject:keys[i]];return a;
}
- (NSMutableDictionary *)current {return self.editing>=0&&self.editing<(NSInteger)self.sources.count?self.sources[self.editing]:nil;}
- (void)invalidate {self.report=nil;}
- (void)commit {
    NSMutableDictionary *s=self.current;if(!s)return;NSString *old=s[@"account"];
    s[@"account"]=[self.fields[@"account"].stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if([self.enabled containsObject:old]){[self.enabled removeObject:old];[self.enabled addObject:s[@"account"]];}
    if([s[@"provider"] isEqual:@"graph"]){s[@"clientId"]=self.fields[@"clientId"].stringValue;s[@"tenant"]=self.fields[@"tenant"].stringValue;s[@"cloud"]=self.cloud.titleOfSelectedItem;s[@"taskExtensionsReadConsent"]=@(self.consent.state==NSControlStateValueOn);}
    else{s[@"endpoint"]=self.fields[@"endpoint"].stringValue;s[@"mailbox"]=self.fields[@"mailbox"].stringValue;s[@"username"]=self.fields[@"username"].stringValue;s[@"auth"]=self.auth.titleOfSelectedItem;}
}
- (void)selectSource {
    self.loading=YES;NSMutableDictionary *s=self.current;for(NSString *key in @[@"account",@"clientId",@"tenant",@"endpoint",@"mailbox",@"username"])self.fields[key].stringValue=s[key]?:@"";
    [self.provider selectItemAtIndex:[s[@"provider"] isEqual:@"ews"]?1:0];[self.auth selectItemWithTitle:s[@"auth"]?:@"ntlm"];[self.cloud selectItemWithTitle:s[@"cloud"]?:@"global"];self.consent.state=[s[@"taskExtensionsReadConsent"] boolValue]?NSControlStateValueOn:NSControlStateValueOff;self.secret.stringValue=@"";
    [self.folders removeAllObjects];for(NSString *app in @[@"names",@"dates",@"todos"])for(NSString *fid in s[@"collections"][app])[self.folders addObject:[@{@"application":app,@"id":fid,@"name":fid,@"selected":@YES} mutableCopy]];
    [self.collectionsTable reloadData];self.loading=NO;[self updateControls];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {return tableView==self.sourcesTable?self.sources.count:self.folders.count;}
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if(table==self.sourcesTable){NSDictionary *s=self.sources[row];return [column.identifier isEqual:@"selected"]?@([self.enabled containsObject:s[@"account"]]):[NSString stringWithFormat:@"%@ · %@",s[@"provider"],s[@"account"]];}return self.folders[row][column.identifier];
}
- (BOOL)selectionShouldChangeInTableView:(NSTableView *)table {return !self.sourceBusy;}
- (BOOL)tableView:(NSTableView *)table shouldEditTableColumn:(NSTableColumn *)column row:(NSInteger)row {return !self.sourceBusy&&[column.identifier isEqual:@"selected"];}
- (void)tableViewSelectionDidChange:(NSNotification *)note {
    if(note.object!=self.sourcesTable||self.loading)return;[self commit];self.editing=self.sourcesTable.selectedRow;[self selectSource];
}
- (void)tableView:(NSTableView *)table setObjectValue:(id)value forTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if(self.sourceBusy||![column.identifier isEqual:@"selected"])return;
    if(table==self.sourcesTable){NSString *key=self.sources[row][@"account"];if([value boolValue])[self.enabled addObject:key];else[self.enabled removeObject:key];}
    else{self.folders[row][@"selected"]=@([value boolValue]);NSMutableDictionary *collections=[NSMutableDictionary new];for(NSString *app in @[@"names",@"dates",@"todos"]){NSMutableArray *ids=[NSMutableArray new];for(NSDictionary *f in self.folders)if([f[@"application"] isEqual:app]&&[f[@"selected"] boolValue])[ids addObject:f[@"id"]];collections[app]=ids;}self.current[@"collections"]=collections;}
    [self invalidate];[self updateControls];
}
- (void)controlTextDidChange:(NSNotification *)note {if(!self.loading){if(note.object==self.zone)self.zoneConfirmed.state=NSControlStateValueOff;[self changed:nil];}}
- (void)changed:(id)sender {if(self.loading)return;[self invalidate];[self commit];[self.sourcesTable reloadData];[self updateControls];}
- (void)providerChanged:(id)sender {
    if(!self.current)return;NSString *account=self.current[@"account"];self.sources[self.editing]=[self newSource:self.provider.indexOfSelectedItem==1?@"ews":@"graph" account:account];[self invalidate];[self selectSource];[self.sourcesTable reloadData];
}
- (NSMutableDictionary *)newSource:(NSString *)provider account:(NSString *)account {
    NSMutableDictionary *s=[@{@"provider":provider,@"account":account,@"collections":@{@"names":@[],@"dates":@[],@"todos":@[]}} mutableCopy];
    if([provider isEqual:@"graph"])[s addEntriesFromDictionary:@{@"cloud":@"global",@"clientId":@"",@"tenant":@"common",@"loginMode":@"device-code",@"fieldScope":@"declared",@"taskExtensionsReadConsent":@NO}];
    else[s addEntriesFromDictionary:@{@"endpoint":@"https://",@"mailbox":@"",@"username":@"",@"auth":@"ntlm",@"version":@"Exchange2010_SP2"}];return s;
}
- (void)addSource:(id)sender {
    [self commit];NSString *key=[@"source-" stringByAppendingString:NSUUID.UUID.UUIDString];[self.sources addObject:[self newSource:@"graph" account:key]];[self.enabled addObject:key];[self invalidate];[self.sourcesTable reloadData];[self.sourcesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:self.sources.count-1] byExtendingSelection:NO];
}
- (void)removeSource:(id)sender {
    if(!self.current)return;[self.enabled removeObject:self.current[@"account"]];[self.sources removeObjectAtIndex:self.editing];self.editing=-1;[self invalidate];[self.sourcesTable reloadData];[self.sourcesTable deselectAll:nil];[self selectSource];
}
- (NSDictionary *)profileSelected:(BOOL)selected {
    [self commit];NSArray *apps=self.apps;NSMutableArray *sources=[NSMutableArray new];
    for(NSDictionary *source in self.sources){if(selected&&![self.enabled containsObject:source[@"account"]])continue;NSMutableDictionary *s=[source mutableCopy];NSMutableDictionary *c=[NSMutableDictionary new];for(NSString *app in apps)c[app]=source[@"collections"][app]?:@[];s[@"collections"]=c;if([s[@"extensionIds"] isKindOfClass:NSDictionary.class]){NSMutableDictionary *ext=[NSMutableDictionary new];for(NSString *a in apps)if(s[@"extensionIds"][a])ext[a]=s[@"extensionIds"][a];s[@"extensionIds"]=ext;}[sources addObject:s];}
    return @{@"schema":@"ubx.online-profile/1",@"applications":apps,@"zone":self.zone.stringValue,@"zoneConfirmed":@(self.zoneConfirmed.state==NSControlStateValueOn),@"birthdayMode":self.birthday.indexOfSelectedItem?@"calendar":@"contacts",@"calendarScope":@"all",@"sources":sources};
}
- (void)updateControls {
    BOOL idle=!self.sourceBusy;for(NSControl *c in self.controls)c.enabled=idle;
    BOOL has=self.current!=nil,graph=[self.current[@"provider"] isEqual:@"graph"];
    self.provider.enabled=idle&&has;for(NSString *k in @[@"account",@"clientId",@"tenant",@"endpoint",@"mailbox",@"username"])self.fields[k].enabled=idle&&has&&([k isEqual:@"account"]||([@[@"clientId",@"tenant"] containsObject:k]?graph:!graph));
    self.cloud.enabled=self.consent.enabled=idle&&has&&graph;self.auth.enabled=self.secret.enabled=idle&&has&&!graph;
    self.cancelButton.enabled=!idle;
}
- (void)run:(NSDictionary *)request fetch:(BOOL)fetch completion:(void (^)(NSDictionary *))done {
    if(self.sourceBusy||self.exchangeBusy()){self.status.stringValue=@"请等待当前交换或在线操作完成。";return;}
    [self invalidate];self.sourceBusy=YES;self.progress=[NSProgress progressWithTotalUnitCount:1];[self updateControls];NSProgress *progress=self.progress;
    self.status.stringValue=fetch?@"正在完整读取在线来源；尚未发送 Newton 数据。":@"正在处理在线来源；尚未发送 Newton 数据。";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{NSDictionary *reply=self.helper(request,fetch,progress,^(NSDictionary *notice){
        if(self.progress==progress&&!progress.cancelled)self.details.string=[NSString stringWithFormat:@"请在系统浏览器完成微软登录：%@\n设备代码：%@\n此代码仅用于本轮登录，停止后失效。",notice[@"verificationUri"],notice[@"userCode"]];
    });dispatch_async(dispatch_get_main_queue(),^{
        self.sourceBusy=NO;self.progress=nil;
        if(progress.cancelled&&!reply[@"outputDirectory"]){self.status.stringValue=@"已停止；没有发送 Newton 数据。";self.details.string=@"本轮快照已失效，需重新抓取。";}
        else if(reply[@"error"]){self.status.stringValue=@"在线操作未完成；没有发送 Newton 数据。";self.details.string=reply[@"error"];}
        else done(reply);[self updateControls];
    });});
}
- (void)sourceAction:(NSString *)action secret:(NSString *)secret {
    NSDictionary *profile=[self profileSelected:NO];NSString *account=self.current[@"account"];if(!account){self.status.stringValue=@"先选择一个来源。";return;}
    // Validate/use only this source for login and discovery; another unfinished
    // source's form must not prevent configuring this one.
    NSMutableDictionary *one=[profile mutableCopy];one[@"sources"]=@[[self.current copy]];NSMutableDictionary *config=[one[@"sources"][0] mutableCopy];NSMutableDictionary *c=[NSMutableDictionary new];for(NSString *app in self.apps)c[app]=config[@"collections"][app]?:@[];config[@"collections"]=c;[config removeObjectForKey:@"extensionIds"];one[@"sources"]=@[config];
    NSMutableDictionary *request=[@{@"action":action,@"profile":one,@"account":account} mutableCopy];if(secret)request[@"secret"]=secret;
    [self run:request fetch:NO completion:^(NSDictionary *reply){
        NSDictionary *value=[NSJSONSerialization JSONObjectWithData:reply[@"data"] options:NSJSONReadingMutableContainers error:NULL];
        if([action isEqual:@"discover"]){
            [self.folders removeAllObjects];for(NSString *app in self.apps)for(NSDictionary *folder in value[@"collections"][app]){NSString *fid=folder[@"id"];if(![fid isKindOfClass:NSString.class])continue;BOOL selected=[config[@"collections"][app] containsObject:fid];[self.folders addObject:[@{@"application":app,@"id":fid,@"name":folder[@"displayName"]?:folder[@"name"]?:fid,@"selected":@(selected)} mutableCopy]];}[self.collectionsTable reloadData];self.status.stringValue=@"集合读取完成；请勾选要同步的集合。";self.details.string=@"未勾选的集合不会读取。每个选中应用至少要选择一个来源集合。";
        }else{self.status.stringValue=@"凭据操作已完成。";self.details.string=@"凭据保存在本机 Keychain；配置和交换文件不含密码／令牌。";}
    }];
}
- (void)login:(id)sender {[self commit];NSString *secret=self.secret.stringValue;self.secret.stringValue=@"";[self sourceAction:[self.current[@"provider"] isEqual:@"graph"]?@"login":@"credentials" secret:secret];}
- (void)logout:(id)sender {[self sourceAction:@"logout" secret:nil];}
- (void)discover:(id)sender {[self sourceAction:@"discover" secret:nil];}
- (void)exportStandard:(id)sender {
    if(self.sourceBusy||self.exchangeBusy())return;
    NSSavePanel *panel=[NSSavePanel savePanel];
    panel.title=@"保存 VCF／ICS 文件夹";
    panel.message=@"选择一个新文件夹名称。导出后从 Newton Dock 的 Import 选择其中的文件。";
    NSDateFormatter *date=[NSDateFormatter new];
    date.dateFormat=@"yyyyMMdd-HHmmss";
    panel.nameFieldStringValue=[@"Newton-Import-" stringByAppendingString:[date stringFromDate:NSDate.date]];
    panel.canCreateDirectories=YES;
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){
        if(response==NSModalResponseOK)[self exportToURL:panel.URL];
    }];
}
- (void)exportToURL:(NSURL *)destination {
    if(!destination.fileURL||self.sourceBusy||self.exchangeBusy())return;
    NSDictionary *profile=[self profileSelected:YES];
    [self run:@{@"action":@"exportStandard",@"profile":profile,
                @"destination":destination.path} fetch:YES completion:^(NSDictionary *reply){
        NSDictionary *report=reply[@"report"];
        NSMutableString *text=[NSMutableString stringWithFormat:
            @"已保存到 %@\n\n",reply[@"outputDirectory"]];
        for(NSDictionary *file in report[@"files"])
            [text appendFormat:@"%@  %@ 条\n",file[@"file"],file[@"records"]];
        [text appendString:@"\n在 Newton 打开 Dock → Import，选择这些文件。出现转换器选项时选择 GB2312 Standard Import，以导入待办及扩展字段。\n"];
        if(![report[@"complete"] boolValue])
            [text appendString:@"\n部分来源读取未完成，请查看 report.json 的失败和字段处理清单。\n"];
        self.details.string=text;
        self.status.stringValue=[report[@"complete"] boolValue]?@"VCF／ICS 已导出，可从 Dock Import 导入。":@"已导出可用条目，部分来源未完整读取。";
    }];
}
- (void)cancel:(id)sender {if(self.sourceBusy)[self.progress cancel];[self invalidate];}
- (BOOL)windowShouldClose:(NSWindow *)window {if(self.sourceBusy){[self cancel:nil];return NO;}return YES;}
- (BOOL)readProfileData:(NSData *)data {
    id parsed=data?[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL]:nil;
    if(![parsed isKindOfClass:NSDictionary.class])return NO;
    NSDictionary *value=parsed;NSDictionary *p=[value[@"schema"] isEqual:@"ubx.online-ui/1"]?value[@"profile"]:value;
    if(![p isKindOfClass:NSDictionary.class]||![p[@"schema"] isEqual:@"ubx.online-profile/1"]||![p[@"sources"] isKindOfClass:NSArray.class]){self.status.stringValue=@"配置格式无效。";return NO;}
    // Allow only the documented non-secret configuration keys before retaining
    // or persisting anything from an externally supplied JSON file.
    NSSet *profileKeys=[NSSet setWithArray:@[@"schema",@"applications",@"zone",@"zoneConfirmed",@"birthdayMode",@"calendarRange",@"calendarScope",@"sources"]];
    for(NSString *key in p)if(![profileKeys containsObject:key])return NO;
    for(NSDictionary *s in p[@"sources"]){if(![s isKindOfClass:NSDictionary.class]||![@[@"graph",@"ews"] containsObject:s[@"provider"]]||![s[@"account"] isKindOfClass:NSString.class])return NO;NSArray *allowed=[s[@"provider"] isEqual:@"graph"]?@[@"provider",@"account",@"collections",@"cloud",@"tenant",@"clientId",@"taskExtensionsReadConsent",@"loginMode",@"fieldScope",@"extensionIds"]:@[@"provider",@"account",@"collections",@"endpoint",@"mailbox",@"auth",@"username",@"version"];for(NSString *key in s)if(![allowed containsObject:key])return NO;}
    if(![p[@"zone"] isKindOfClass:NSString.class]||![p[@"applications"] isKindOfClass:NSArray.class])return NO;
    for(NSDictionary *s in p[@"sources"]){
        for(NSString *key in @[@"account",@"provider",@"clientId",@"tenant",@"cloud",@"loginMode",@"fieldScope",@"endpoint",@"mailbox",@"username",@"auth",@"version"])if(s[key]&&![s[key] isKindOfClass:NSString.class])return NO;
        if(s[@"collections"]){if(![s[@"collections"] isKindOfClass:NSDictionary.class])return NO;for(NSString *app in s[@"collections"]){id ids=s[@"collections"][app];if(![@[@"names",@"dates",@"todos"] containsObject:app]||![ids isKindOfClass:NSArray.class])return NO;for(id fid in ids)if(![fid isKindOfClass:NSString.class])return NO;}}
        if(s[@"extensionIds"]){if(![s[@"extensionIds"] isKindOfClass:NSDictionary.class])return NO;for(NSString *app in s[@"extensionIds"]){id ids=s[@"extensionIds"][app];if(![@[@"names",@"dates",@"todos"] containsObject:app]||![ids isKindOfClass:NSArray.class])return NO;for(id fid in ids)if(![fid isKindOfClass:NSString.class])return NO;}}
        if(s[@"taskExtensionsReadConsent"]&&![s[@"taskExtensionsReadConsent"] isKindOfClass:NSNumber.class])return NO;
    }
    id enabled=[value[@"schema"] isEqual:@"ubx.online-ui/1"]?value[@"enabledAccounts"]:nil;if(enabled&&![enabled isKindOfClass:NSArray.class])return NO;
    self.loading=YES;self.sources=[p[@"sources"] mutableCopy];[self.enabled removeAllObjects];for(NSDictionary *s in self.sources)if(!enabled||[enabled containsObject:s[@"account"]])[self.enabled addObject:s[@"account"]];
    NSArray *keys=@[@"names",@"dates",@"todos"];for(NSUInteger i=0;i<3;i++)self.applications[i].state=[p[@"applications"] containsObject:keys[i]]?NSControlStateValueOn:NSControlStateValueOff;
    self.zone.stringValue=p[@"zone"];self.zoneConfirmed.state=[p[@"zoneConfirmed"] isEqual:@YES]?NSControlStateValueOn:NSControlStateValueOff;[self.birthday selectItemAtIndex:[p[@"birthdayMode"] isEqual:@"calendar"]?1:0];self.editing=self.sources.count?0:-1;[self.sourcesTable reloadData];if(self.sources.count)[self.sourcesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];else[self.sourcesTable deselectAll:nil];self.loading=NO;[self selectSource];[self invalidate];self.status.stringValue=@"配置已载入；旧日期范围忽略，日历读取全时段。";return YES;
}
- (void)loadFile:(id)sender {NSOpenPanel *p=[NSOpenPanel openPanel];p.canChooseDirectories=NO;p.allowsMultipleSelection=NO;[p beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r){if(r==NSModalResponseOK){NSData *data=[NSData dataWithContentsOfURL:p.URL];if(data.length>1048576||![self readProfileData:data])self.status.stringValue=@"配置无效、过大或包含非配置字段；未保存。";[self updateControls];}}];}
- (void)save:(id)sender {
    NSDictionary *p=[self profileSelected:NO];[self run:@{@"action":@"check",@"profile":p} fetch:NO completion:^(NSDictionary *reply){
        NSError *error=nil;NSURL *url=self.settingsURL;NSFileManager *fm=NSFileManager.defaultManager;
        [fm createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error];
        NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"schema":@"ubx.online-ui/1",@"profile":p,@"enabledAccounts":self.enabled.allObjects} options:NSJSONWritingPrettyPrinted error:&error];
        if(!error&&[data writeToURL:url options:NSDataWritingAtomic error:&error])[fm setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:url.path error:&error];
        self.status.stringValue=error?@"配置保存失败。":@"已保存本机配置；不含密码或令牌。";
    }];
}
@end
