// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "InstallerCore.h"
@interface UBXInstaller : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property NSWindow *window;
@property NSTextField *sourceLabel;
@property NSTextField *destinationLabel;
@property NSTextField *status;
@property NSButton *installButton;
@property NSButton *openButton;
@property NSButton *update;
@property NSMutableArray<NSControl *> *controls;
@property NSURL *source;
@property NSURL *destination;
@property BOOL busy;
@end
@implementation UBXInstaller
- (NSTextField *)label:(NSString *)text rect:(NSRect)rect {
  NSTextField *f = [NSTextField wrappingLabelWithString:text];
  f.frame = rect;
  [self.window.contentView addSubview:f];
  return f;
}
- (NSButton *)button:(NSString *)title action:(SEL)action rect:(NSRect)rect {
  NSButton *b = [NSButton buttonWithTitle:title target:self action:action];
  b.frame = rect;
  [self.window.contentView addSubview:b];
  [self.controls addObject:b];
  return b;
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
  self.controls = [NSMutableArray new];
  self.window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 680, 440)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  self.window.title = @"NCX GB2312 安装器";
  self.window.delegate = self;
  self.window.releasedWhenClosed = NO;
  [self.window center];
  [self label:@"使用已有 NCX 生成独立副本" rect:NSMakeRect(24, 385, 630, 30)]
      .font = [NSFont boldSystemFontOfSize:20];
  [self label:@"选择官方 NCX "
              @"3.0."
              @"2（67）。原版保留，生成的副本带有文件交换、在线同步与模拟器连接"
              @"入口，无需 Python 或终端。"
         rect:NSMakeRect(24, 324, 630, 54)];
  [self button:@"选择已有 NCX…"
        action:@selector(chooseSource:)
          rect:NSMakeRect(24, 274, 170, 32)];
  self.sourceLabel = [self label:@"尚未选择"
                            rect:NSMakeRect(205, 272, 450, 36)];
  self.sourceLabel.selectable = YES;
  [self button:@"选择副本位置…"
        action:@selector(chooseDestination:)
          rect:NSMakeRect(24, 220, 170, 32)];
  self.destinationLabel = [self label:@"默认：~/Applications/NCX GB2312.app"
                                 rect:NSMakeRect(205, 218, 450, 36)];
  self.destinationLabel.selectable = YES;
  self.destination = [NSURL
      fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:
                                             @"Applications/NCX GB2312.app"]];
  self.update =
      [NSButton checkboxWithTitle:
                    @"更新此安装器生成的已有副本（保留配置、日志和登录凭据）"
                           target:self
                           action:nil];
  self.update.frame = NSMakeRect(24, 176, 630, 28);
  [self.window.contentView addSubview:self.update];
  [self.controls addObject:self.update];
  [self label:@"设备组件可在副本的“GB2312 "
              @"文件交换…”窗口识别并按需安装。移除副本不会删除 Newton "
              @"数据、在线账户或本机配置。"
         rect:NSMakeRect(24, 118, 630, 50)];
  self.installButton = [self button:@"生成独立副本"
                             action:@selector(install:)
                               rect:NSMakeRect(24, 65, 160, 34)];
  self.installButton.enabled = NO;
  self.openButton = [self button:@"打开副本"
                          action:@selector(open:)
                            rect:NSMakeRect(192, 65, 130, 34)];
  self.openButton.enabled = NO;
  [self button:@"移除副本…"
        action:@selector(remove:)
          rect:NSMakeRect(330, 65, 130, 34)];
  self.status = [self
      label:@"尚未安装。请选择已有 NCX 生成独立副本。本地安装版未取得 Apple Developer ID 签名及公证。"
       rect:NSMakeRect(24, 12, 630, 44)];
  NSMenu *menu = [NSMenu new];
  NSMenuItem *root = [NSMenuItem new];
  NSMenu *app = [NSMenu new];
  [app addItemWithTitle:@"退出安装器"
                 action:@selector(terminate:)
          keyEquivalent:@"q"];
  root.submenu = app;
  [menu addItem:root];
  NSApp.mainMenu = menu;
  [self.window makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
  return YES;
}
- (BOOL)windowShouldClose:(NSWindow *)window {
  return !self.busy;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
  return self.busy ? NSTerminateCancel : NSTerminateNow;
}
- (void)chooseSource:(id)sender {
  NSOpenPanel *p = [NSOpenPanel openPanel];
  p.allowedFileTypes = @[ @"app" ];
  p.canChooseDirectories = NO;
  p.canChooseFiles = YES;
  p.allowsMultipleSelection = NO;
  p.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
  [p beginSheetModalForWindow:self.window
            completionHandler:^(NSModalResponse response) {
              if (response != NSModalResponseOK)
                return;
              NSError *e = nil;
              NSDictionary *i = UBXInspectNCX(p.URL, &e);
              self.source = i ? p.URL : nil;
              self.sourceLabel.stringValue = p.URL.path;
              self.installButton.enabled = i != nil;
              self.status.stringValue =
                  i ? @"原版版本、Intel 可执行文件及完整文件清单检查通过。"
                    : e.localizedDescription;
            }];
}
- (void)chooseDestination:(id)sender {
  NSSavePanel *p = [NSSavePanel savePanel];
  p.allowedFileTypes = @[ @"app" ];
  p.canCreateDirectories = YES;
  p.nameFieldStringValue = self.destination.lastPathComponent;
  p.directoryURL = self.destination.URLByDeletingLastPathComponent;
  [p beginSheetModalForWindow:self.window
            completionHandler:^(NSModalResponse response) {
              if (response == NSModalResponseOK) {
                self.destination = p.URL;
                self.destinationLabel.stringValue = p.URL.path;
                self.openButton.enabled = UBXManagedCopy(p.URL);
              }
            }];
}
- (void)install:(id)sender {
  if (self.busy || !self.source)
    return;
  self.busy = YES;
  self.status.stringValue = @"正在校验并生成副本；完成前不会替换目标。";
  for (NSControl *c in self.controls)
    c.enabled = NO;
  NSURL *source = self.source, *target = self.destination,
        *payload = [NSBundle.mainBundle.resourceURL
            URLByAppendingPathComponent:@"Payload"];
  BOOL updating = self.update.state == NSControlStateValueOn;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSError *error = nil;
    BOOL ok = UBXInstallNCX(source, target, payload, updating, &error);
    dispatch_async(dispatch_get_main_queue(), ^{
      self.busy = NO;
      for (NSControl *c in self.controls)
        c.enabled = YES;
      self.installButton.enabled = self.source != nil;
      self.openButton.enabled = ok || UBXManagedCopy(target);
      self.status.stringValue =
          ok ? @"副本已生成并通过本地签名校验。打开后在“文件 → "
               @"连接设置…”启动模拟器桥；原版保留。"
             : error.localizedDescription;
    });
  });
}
- (void)open:(id)sender {
  if (self.busy || !UBXManagedCopy(self.destination))
    return;
  [NSWorkspace.sharedWorkspace
      openApplicationAtURL:self.destination
             configuration:NSWorkspaceOpenConfiguration.configuration
         completionHandler:^(NSRunningApplication *a, NSError *e) {
           if (e)
             dispatch_async(dispatch_get_main_queue(), ^{
               self.status.stringValue = e.localizedDescription;
             });
         }];
}
- (void)remove:(id)sender {
  if (self.busy)
    return;
  NSOpenPanel *p = [NSOpenPanel openPanel];
  p.allowedFileTypes = @[ @"app" ];
  p.canChooseFiles = YES;
  p.canChooseDirectories = NO;
  p.allowsMultipleSelection = NO;
  [p beginSheetModalForWindow:self.window
            completionHandler:^(NSModalResponse response) {
              if (response != NSModalResponseOK)
                return;
              NSURL *url = p.URL;
              if (!UBXManagedCopy(url)) {
                self.status.stringValue =
                    @"只可移除本安装器生成的副本；原版不会被移除。";
                return;
              }
              for (NSRunningApplication *a in NSWorkspace.sharedWorkspace
                       .runningApplications)
                if ([a.bundleURL.URLByResolvingSymlinksInPath
                        isEqual:url.URLByResolvingSymlinksInPath]) {
                  self.status.stringValue = @"请先退出此副本。";
                  return;
                }
              NSAlert *alert = [NSAlert new];
              alert.messageText = @"将生成的副本移到废纸篓？";
              alert.informativeText = @"本机配置、操作记录、Keychain "
                                      @"登录凭据及 Newton 数据均保留。";
              [alert addButtonWithTitle:@"移到废纸篓"];
              [alert addButtonWithTitle:@"取消"];
              [alert beginSheetModalForWindow:self.window
                            completionHandler:^(NSModalResponse answer) {
                              if (answer != NSAlertFirstButtonReturn)
                                return;
                              [NSWorkspace.sharedWorkspace
                                        recycleURLs:@[ url ]
                                  completionHandler:^(NSDictionary *urls,
                                                      NSError *error) {
                                    dispatch_async(dispatch_get_main_queue(), ^{
                                      self.status.stringValue =
                                          error ? error.localizedDescription
                                                : @"副本已移到废纸篓，配置和凭"
                                                  @"据保留。";
                                      self.openButton.enabled =
                                          UBXManagedCopy(self.destination);
                                    });
                                  }];
                            }];
            }];
}
@end
int main(int argc, const char **argv) {
  @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];
    UBXInstaller *delegate = [UBXInstaller new];
    app.delegate = delegate;
    [app run];
  }
}
