// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "ConnectionWindow.h"
#import "DeliveryConfig.h"
#include "SerialBridge.h"
#include <memory>
#include <unistd.h>
@interface UBXConnectionWindow () {
  std::shared_ptr<ubxdelivery::SerialBridge> _bridge;
}
@property NSPanel *window;
@property NSPopUpButton *mode;
@property NSTextField *serial;
@property NSTextField *ncx;
@property NSTextField *status;
@property NSButton *startButton;
@property NSButton *stopButton;
@property NSButton *saveButton;
@property NSButton *autoStart;
@property(copy) BOOL (^busy)(void);
@property BOOL stopping;
@property NSString *lastState;
@property NSString *settingsMessage;
@end
@implementation UBXConnectionWindow
- (instancetype)initWithBusy:(BOOL (^)(void))busy {
  if ((self = [super init])) {
    self.busy = busy;
    _lastState = @"桥未启动。";
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(terminating:)
               name:NSApplicationWillTerminateNotification
             object:nil];
    NSDictionary *c = UBXReadConnectionSettings(NULL);
    if ([NSBundle.mainBundle.infoDictionary[@"UBXManagedCopyRevision"]
            isEqual:@2] &&
        [c[@"mode"] isEqual:@"einstein"] && [c[@"autoStart"] boolValue])
      dispatch_async(dispatch_get_main_queue(), ^{
        [self start:nil];
      });
  }
  return self;
}
- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  if (_bridge)
    _bridge->stop();
}
- (void)terminating:(id)sender {
  if (_bridge)
    _bridge->stop();
}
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
  return b;
}
- (void)show {
  if (!self.window) {
    self.window = [[NSPanel alloc]
        initWithContentRect:NSMakeRect(0, 0, 640, 410)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.window.title = @"NCX GB2312 · 连接设置";
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;
    [self.window center];
    [self label:@"连接方式" rect:NSMakeRect(22, 354, 90, 24)];
    self.mode =
        [[NSPopUpButton alloc] initWithFrame:NSMakeRect(120, 350, 490, 30)];
    [self.mode addItemsWithTitles:@[
      @"Einstein 模拟器（本机 TCP 串口桥）", @"直接使用 NCX 的网络／串口连接"
    ]];
    self.mode.target = self;
    self.mode.action = @selector(modeChanged:);
    [self.window.contentView addSubview:self.mode];
    [self label:@"模拟器串口" rect:NSMakeRect(22, 303, 100, 24)];
    self.serial =
        [[NSTextField alloc] initWithFrame:NSMakeRect(120, 300, 100, 26)];
    [self.window.contentView addSubview:self.serial];
    [self label:@"NCX 网络端口" rect:NSMakeRect(262, 303, 120, 24)];
    self.ncx =
        [[NSTextField alloc] initWithFrame:NSMakeRect(390, 300, 100, 26)];
    [self.window.contentView addSubview:self.ncx];
    self.autoStart = [NSButton checkboxWithTitle:@"打开此副本时自动启动模拟器桥"
                                          target:nil
                                          action:nil];
    self.autoStart.frame = NSMakeRect(22, 254, 590, 28);
    [self.window.contentView addSubview:self.autoStart];
    [self label:@"模拟器串口须与 Einstein 的宿主设置一致。启动桥后，在 Newton "
                @"Dock 选择 Serial → Connect；串口接通后仍需完成 Dock "
                @"握手。直接连接沿用 NCX 原有端点。"
           rect:NSMakeRect(22, 178, 590, 66)];
    self.startButton = [self button:@"启动桥"
                             action:@selector(start:)
                               rect:NSMakeRect(22, 130, 110, 34)];
    self.stopButton = [self button:@"停止桥"
                            action:@selector(stop:)
                              rect:NSMakeRect(140, 130, 110, 34)];
    self.saveButton = [self button:@"保存并重新打开 NCX"
                            action:@selector(saveRestart:)
                              rect:NSMakeRect(270, 130, 225, 34)];
    self.status = [self label:@"" rect:NSMakeRect(22, 18, 590, 100)];
    self.status.selectable = YES;
    NSString *message = nil;
    NSDictionary *c = UBXReadConnectionSettings(&message);
    if (message)
      self.settingsMessage = message;
    [self.mode selectItemAtIndex:[c[@"mode"] isEqual:@"direct"] ? 1 : 0];
    self.serial.stringValue = [c[@"serialPort"] description];
    self.ncx.stringValue = [c[@"ncxPort"] description];
    self.autoStart.state = [c[@"autoStart"] boolValue] ? NSControlStateValueOn
                                                       : NSControlStateValueOff;
  }
  [self update];
  [self.window makeKeyAndOrderFront:nil];
}
- (void)modeChanged:(id)sender {
  if (!_bridge)
    self.ncx.stringValue = self.mode.indexOfSelectedItem ? @"3679" : @"13679";
  [self update];
}
- (void)update {
  BOOL running = bool(_bridge), einstein = self.mode.indexOfSelectedItem == 0;
  self.mode.enabled = self.serial.enabled = self.ncx.enabled =
      self.autoStart.enabled = !running;
  self.serial.enabled = !running && einstein;
  self.autoStart.enabled = !running && einstein;
  self.startButton.enabled = !running && einstein;
  self.stopButton.enabled = running && !self.stopping;
  self.saveButton.enabled = !running;
  NSInteger effective =
      [NSUserDefaults.standardUserDefaults integerForKey:@"TCPIPPort"] ?: 3679;
  self.status.stringValue = [NSString
      stringWithFormat:
          @"%@\n当前 NCX 网络端口：%ld；串口桥只监听 127.0.0.1。%@",
          self.settingsMessage ?: self.lastState, (long)effective,
          self.settingsMessage
              ? @""
              : @"\n停止桥不撤回已发送的数据；重新连接不会自动重发导入。"];
}
- (NSDictionary *)settings {
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterNoStyle;
  NSCharacterSet *bad = [[NSCharacterSet
      characterSetWithCharactersInString:@"0123456789"] invertedSet];
  for (NSTextField *v in @[ self.serial, self.ncx ])
    if (!v.stringValue.length ||
        [v.stringValue rangeOfCharacterFromSet:bad].location != NSNotFound)
      return nil;
  NSDictionary *c = @{
    @"schema" : @"ubx.connection/1",
    @"revision" : @1,
    @"mode" : self.mode.indexOfSelectedItem ? @"direct" : @"einstein",
    @"serialPort" : [f numberFromString:self.serial.stringValue] ?: @0,
    @"ncxPort" : [f numberFromString:self.ncx.stringValue] ?: @0,
    @"autoStart" : @(self.autoStart.state == NSControlStateValueOn)
  };
  return UBXValidConnectionSettings(c) ? c : nil;
}
- (void)start:(id)sender {
  if (_bridge)
    return;
  if (self.busy && self.busy()) {
    [self show];
    self.settingsMessage = @"请先完成当前文件交换或在线操作。";
    [self update];
    return;
  }
  NSDictionary *c =
      self.window ? [self settings] : UBXReadConnectionSettings(NULL);
  if (!c || ![c[@"mode"] isEqual:@"einstein"]) {
    self.settingsMessage =
        @"请选择有效的模拟器串口与不同的 NCX 网络端口（1024–65535）。";
    [self show];
    return;
  }
  NSInteger effective =
      [NSUserDefaults.standardUserDefaults integerForKey:@"TCPIPPort"] ?: 3679;
  if (effective != [c[@"ncxPort"] integerValue] ||
      effective == [c[@"serialPort"] integerValue]) {
    self.settingsMessage =
        @"当前 NCX 网络端口与设置不匹配；请先保存并重新打开 NCX。";
    [self show];
    return;
  }
  try {
    std::string directory = [[NSHomeDirectory()
        stringByAppendingPathComponent:
            @"Library/Application Support/Einstein Emulator"]
        fileSystemRepresentation];
    auto engine = std::make_shared<ubxdelivery::SerialBridge>(
        directory, [c[@"serialPort"] unsignedShortValue]);
    _bridge = engine;
    self.stopping = NO;
    self.settingsMessage = nil;
    self.lastState = @"桥正在启动。";
    [self update];
    __weak UBXConnectionWindow *owner = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      NSString *failure = nil;
      try {
        engine->serve([owner, engine](const ubxdelivery::BridgeState &state) {
          NSString *name = [NSString stringWithUTF8String:state.state.c_str()];
          NSString *text =
              [name isEqual:@"serial-client-connected"]
                  ? [NSString
                        stringWithFormat:
                            @"模拟器串口已接通；Dock 握手仍需在 Newton "
                            @"完成。\n已接收 Newton %llu 字节／NCX %llu 字节。",
                            (unsigned long long)state.newtonBytes,
                            (unsigned long long)state.ncxBytes]
              : [name isEqual:@"stopped"] ? @"桥已停止。"
                                          : @"桥正在等待模拟器串口连接。";
          dispatch_async(dispatch_get_main_queue(), ^{
            UBXConnectionWindow *s = owner;
            if (s && s->_bridge == engine) {
              s.lastState = text;
              [s update];
            }
          });
        });
      } catch (const std::exception &e) {
        failure = [NSString stringWithUTF8String:e.what()];
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        UBXConnectionWindow *s = owner;
        if (s && s->_bridge == engine) {
          s->_bridge.reset();
          s.stopping = NO;
          if (failure)
            s.lastState = [@"桥已停止：" stringByAppendingString:failure];
          [s update];
        }
      });
    });
  } catch (const std::exception &e) {
    self.settingsMessage =
        [NSString stringWithFormat:@"桥未启动：%@",
                                   [NSString stringWithUTF8String:e.what()]];
    [self show];
  }
}
- (void)stop:(id)sender {
  if (!_bridge || self.stopping)
    return;
  if (self.busy && self.busy()) {
    self.settingsMessage =
        @"请先停止当前交换的后续步骤，或等待操作结束，再停止桥。";
    [self update];
    return;
  }
  self.settingsMessage = nil;
  self.stopping = YES;
  _bridge->stop();
  [self update];
}
- (void)saveRestart:(id)sender {
  if (_bridge || (self.busy && self.busy()))
    return;
  NSDictionary *c = [self settings];
  NSError *e = nil;
  if (!c || !UBXWriteConnectionSettings(c, &e)) {
    self.settingsMessage =
        e.localizedDescription ?: @"请选择不同的有效端口（1024–65535）。";
    [self update];
    return;
  }
  NSURL *app = NSBundle.mainBundle.bundleURL,
        *helper =
            [app URLByAppendingPathComponent:@"Contents/Helpers/UBXRestart"];
  if (![NSBundle.mainBundle.infoDictionary[@"UBXManagedCopyRevision"]
          isEqual:@2]) {
    self.settingsMessage = @"设置已保存；请从原生安装器生成的副本重新打开。";
    [self update];
    return;
  }
  NSTask *t = [NSTask new];
  t.executableURL = helper;
  t.arguments = @[
    [NSString stringWithFormat:@"%d", getpid()], app.path, NSHomeDirectory()
  ];
  t.standardOutput = t.standardError = [NSFileHandle fileHandleWithNullDevice];
  if (![t launchAndReturnError:&e]) {
    self.settingsMessage = [@"设置已保存，重新打开未完成："
        stringByAppendingString:e.localizedDescription];
    [self update];
    return;
  }
  [NSApp terminate:nil];
}
@end
