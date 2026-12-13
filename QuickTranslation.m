#import "QuickTranslation.h"
#import "QuickPanel.h"
#import "QuickSelection.h"
#import "QuickTranslator.h"
#import <ApplicationServices/ApplicationServices.h>

@interface TPQuickTranslation ()
@property(nonatomic, strong) TPDoubleC *shortcut;
@property(nonatomic, strong) TPQuickPanel *panel;
@property(nonatomic, strong) TPQuickTranslator *translator;
@property(nonatomic, strong) id globalMonitor;
@property(nonatomic, strong) id localMonitor;
@property(nonatomic, copy) NSString *retryText;
@property(nonatomic) NSPoint anchor;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSInteger firstCopyCount;
@property(nonatomic, strong) id pendingClickMonitor;
@end

@implementation TPQuickTranslation
- (instancetype)initWithAPIKey:(NSString *)key {
    if (!(self = [super init])) return nil;
    _shortcut = [TPDoubleC new];
    _panel = [TPQuickPanel new];
    _translator = [[TPQuickTranslator alloc] initWithAPIKey:key];
    __weak typeof(self) weakSelf = self;
    _panel.onClose = ^{ [weakSelf cancel]; };
    _panel.onRetry = ^{ [weakSelf translate:weakSelf.retryText]; };
    _panel.onSubmit = ^(NSString *text) { [weakSelf translate:text]; };
    _panel.onOpenSettings = ^{ [weakSelf openSettings]; };
    _localMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskFlagsChanged
        handler:^NSEvent *(NSEvent *event) {
            // Copying inside the input/result panel must never reset its text.
            if ([event.window.firstResponder isKindOfClass:NSTextView.class]) {
                [weakSelf.shortcut reset];
                return event;
            }
            if ([weakSelf.shortcut consume:event process:getpid()]) {
                [weakSelf openInput:nil];
                return nil;
            }
            return event;
        }];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(frontAppChanged:)
        name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [self refreshAccess];
    return self;
}

- (void)frontAppChanged:(NSNotification *)notification {
    // Also picks up authorization if the user moves straight from System
    // Settings to a document without activating TrPaper again.
    if (self.pendingClickMonitor) [self cancel];
    [self.shortcut reset];
    [self refreshAccess];
}

- (void)refreshAccess {
    if (!AXIsProcessTrusted()) {
        if (self.globalMonitor) {
            [NSEvent removeMonitor:self.globalMonitor];
            self.globalMonitor = nil;
            [self.shortcut reset];
        }
        return;
    }
    if (!self.globalMonitor) {
        __weak typeof(self) weakSelf = self;
        self.globalMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskFlagsChanged
            handler:^(NSEvent *event) {
                // Observe only the shortcut; leave both copy events with the source app.
                NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
                if ([weakSelf.shortcut consume:event process:app.processIdentifier]) {
                    [weakSelf readFromApp:app firstCopy:weakSelf.firstCopyCount];
                } else if (event.type == NSEventTypeKeyDown && weakSelf.shortcut.awaitingSecondCopy) {
                    // On a single copy, remember only a version number, never the content.
                    weakSelf.firstCopyCount = TPIsBrowser(app.bundleIdentifier)
                        ? NSPasteboard.generalPasteboard.changeCount : -1;
                }
            }];
    }
}

- (void)openSettings {
    [self.panel dismiss];
    [self cancel];
    if (!AXIsProcessTrusted()) {
        // Request only when the user clicks the explicit settings button.
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    }
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (void)stopWatchingPendingRead {
    if (self.pendingClickMonitor) [NSEvent removeMonitor:self.pendingClickMonitor];
    self.pendingClickMonitor = nil;
}

- (void)cancel {
    [self stopWatchingPendingRead];
    self.generation++;
    self.firstCopyCount = -1;
    self.retryText = nil;
    [self.translator cancel];
    [self.shortcut reset];
}

- (void)stop {
    [self cancel];
    if (self.globalMonitor) [NSEvent removeMonitor:self.globalMonitor];
    if (self.localMonitor) [NSEvent removeMonitor:self.localMonitor];
    self.globalMonitor = self.localMonitor = nil;
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [self.panel dismiss];
}

- (void)openInput:(id)sender {
    [self cancel];
    [self refreshAccess];
    self.anchor = NSEvent.mouseLocation;
    BOOL settings = !AXIsProcessTrusted();
    NSString *message = settings
        ? @"请允许 TrPaper 使用辅助功能。若已允许，请移除旧条目后重新添加。也可以直接粘贴："
        : @"选中文字后按住 ⌘ 连按两次 C，或在下方粘贴文字。";
    [self.panel showInputAtPoint:self.anchor message:message settings:settings];
}

- (void)readFromApp:(NSRunningApplication *)app firstCopy:(NSInteger)first {
    [self cancel];
    [self.panel dismiss];
    self.anchor = NSEvent.mouseLocation;
    NSUInteger generation = self.generation;
    pid_t pid = app.processIdentifier;
    NSString *bundleID = app.bundleIdentifier;
    BOOL browser = TPIsBrowser(bundleID);
    CGPoint pointer = browser ? CGPointMake(self.anchor.x, NSMaxY(NSScreen.screens.firstObject.frame) - self.anchor.y)
                              : CGPointMake(NAN, NAN);
    // A click while AX is busy means the user has already moved on.
    __weak typeof(self) weakSelf = self;
    self.pendingClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:
        NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
        handler:^(__unused NSEvent *event) { [weakSelf cancel]; }];

    // Copy events reach the browser asynchronously. Pin the board version
    // shortly after the second key, not when a potentially slow AX call ends.
    dispatch_group_t pending = dispatch_group_create();
    __block NSInteger captured = -1;
    if (browser && first >= 0) {
        NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
        dispatch_group_enter(pending);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (self.generation == generation && NSProcessInfo.processInfo.systemUptime - started < 0.25 &&
                NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid)
                captured = NSPasteboard.generalPasteboard.changeCount;
            dispatch_group_leave(pending);
        });
    }
    __block BOOL canUseBrowserCopy = NO;
    __block NSString *text;
    dispatch_group_async(pending, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        text = TPReadSelection(pid, pointer, &canUseBrowserCopy);
    });
    dispatch_group_notify(pending, dispatch_get_main_queue(), ^{
        if (self.generation != generation) return;
        if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid) {
            [self cancel];
            return;
        }
        if (!AXIsProcessTrusted()) {
            [self stopWatchingPendingRead];
            [self.panel showTransientNoticeAtPoint:self.anchor message:@"请在系统设置中允许 TrPaper 使用辅助功能"];
            return;
        }
        if (!text.length && canUseBrowserCopy && first >= 0 && captured > first) {
            text = TPReadFreshBrowserCopy(NSPasteboard.generalPasteboard, bundleID, first, captured);
            // Reading the pasteboard can prompt for permission and reenter the run loop.
            if (self.generation != generation) return;
            if (!AXIsProcessTrusted() || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != pid) {
                [self cancel];
                return;
            }
        }
        [self stopWatchingPendingRead];
        if (text.length) [self translate:text];
        else [self.panel showTransientNoticeAtPoint:self.anchor message:@"未读到选区，请重新选中文字后按 ⌘C C"];
    });
}

- (void)translate:(NSString *)text {
    if (!text.length) return;
    [self cancel];
    [self.panel showLoadingAtPoint:self.anchor];
    if (text.length > 6000) {
        [self.panel showError:@"选区过长，请每次选择不超过 6000 个字符。" retry:NO settings:NO];
        return;
    }
    self.retryText = text;
    __weak typeof(self) weakSelf = self;
    [self.translator translateText:text completion:^(NSString *result, NSString *error) {
        if (error) {
            [weakSelf.panel showError:error retry:YES settings:NO];
        } else {
            weakSelf.retryText = nil;
            [weakSelf.panel showTranslation:result];
        }
    }];
}
@end
