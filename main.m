#import <Cocoa/Cocoa.h>
#import <Security/Security.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "QuickTranslation.h"

static NSString *const TrPaperVersion = @"3.3.4";
static NSString *const TrPaperKeychainService = @"com.essaypod.trpaper.deepseek";

static NSString *LoadDeepSeekAPIKey(void) {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: TrPaperKeychainService,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status == errSecSuccess && result) {
        NSData *data = CFBridgingRelease(result);
        NSString *key = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (key.length) return [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    NSString *environmentKey = NSProcessInfo.processInfo.environment[@"DEEPSEEK_API_KEY"];
    return [environmentKey stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

@protocol TrPaperDropDelegate <NSObject>
- (void)didDropPDFAtURL:(NSURL *)url;
- (void)choosePDF:(id)sender;
@end

@interface DropZoneView : NSView <NSDraggingDestination>
@property(nonatomic, weak) id<TrPaperDropDelegate> dropDelegate;
@property(nonatomic, assign) BOOL acceptsFiles;
@property(nonatomic, assign) BOOL highlighted;
@end

@implementation DropZoneView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (!self) return nil;
    [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    return self;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1)
                                                            xRadius:16 yRadius:16];
    [NSColor.controlBackgroundColor setFill];
    [outline fill];
    if (self.highlighted) {
        [[NSColor.controlAccentColor colorWithAlphaComponent:0.09] setFill];
        [outline fill];
    }
    [(self.highlighted ? NSColor.controlAccentColor : NSColor.separatorColor) setStroke];
    outline.lineWidth = self.highlighted ? 2 : 1;
    [outline stroke];
}

// Let native buttons keep their own click handling, including keyboard focus.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    if (!hit || !self.acceptsFiles) return hit;
    for (NSView *view = hit; view && view != self; view = view.superview) {
        if ([view isKindOfClass:NSButton.class]) return hit;
    }
    return self;
}

- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)mouseDown:(NSEvent *)event {
    if (self.acceptsFiles) [self.dropDelegate choosePDF:self];
}

- (NSURL *)droppedPDF:(id<NSDraggingInfo>)sender {
    if (!self.acceptsFiles) return nil;
    NSArray<NSURL *> *files = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
                                                                       options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (files.count != 1 || ![files.firstObject.pathExtension.lowercaseString isEqualToString:@"pdf"]) return nil;
    return files.firstObject;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (![self droppedPDF:sender]) return NSDragOperationNone;
    self.highlighted = YES;
    self.needsDisplay = YES;
    return NSDragOperationCopy;
}

- (void)draggingExited:(nullable id<NSDraggingInfo>)sender {
    self.highlighted = NO;
    self.needsDisplay = YES;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSURL *url = [self droppedPDF:sender];
    [self draggingExited:nil];
    if (!url) return NO;
    [self.dropDelegate didDropPDFAtURL:url];
    return YES;
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate, TrPaperDropDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) DropZoneView *dropZone;
@property(nonatomic, strong) NSButton *chooseButton;
@property(nonatomic, strong) NSButton *translateButton;
@property(nonatomic, strong) NSButton *revealButton;
@property(nonatomic, strong) NSButton *resetButton;
@property(nonatomic, strong) NSTextField *fileLabel;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSImageView *fileIcon;
@property(nonatomic, strong) NSStackView *actions;
@property(nonatomic, strong) NSProgressIndicator *progress;
@property(nonatomic, strong) NSURLSession *session;
@property(nonatomic, strong) NSURL *selectedPDF;
@property(nonatomic, strong) NSURL *outputPDF;
@property(nonatomic, copy) NSString *apiKey;
@property(nonatomic, strong) NSTask *workerTask;
@property(nonatomic, strong) NSMutableData *workerBuffer;
@property(nonatomic, copy) NSString *pendingWorkerError;
@property(nonatomic, assign) BOOL working;
@property(nonatomic, strong) TPQuickTranslation *quick;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self buildWindow];
    self.apiKey = LoadDeepSeekAPIKey();
    self.quick = [[TPQuickTranslation alloc] initWithAPIKey:self.apiKey];
    [self installMenu];
    [self reset:nil];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    if (self.apiKey.length) [self checkConnection];
}

- (void)installMenu {
    NSMenu *bar = [NSMenu new];
    NSMenuItem *app = [bar addItemWithTitle:@"TrPaper" action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"TrPaper"];
    app.submenu = menu;
    [menu addItemWithTitle:@"显示 PDF 翻译窗口" action:@selector(showPDF:) keyEquivalent:@"1"].target = self;
    [menu addItemWithTitle:@"划词翻译…  ⌘C C" action:@selector(openInput:) keyEquivalent:@"2"].target = self.quick;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"隐藏 TrPaper" action:@selector(hide:) keyEquivalent:@"h"];
    [menu addItemWithTitle:@"关闭窗口" action:@selector(performClose:) keyEquivalent:@"w"];
    [menu addItemWithTitle:@"退出 TrPaper" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu = bar;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification { [self.quick refreshAccess]; }
- (void)applicationWillTerminate:(NSNotification *)notification { [self.quick stop]; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return NO; }
- (void)showPDF:(id)sender {
    if (self.window.miniaturized) [self.window deminiaturize:nil];
    [self.window makeKeyAndOrderFront:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    [self showPDF:nil];
    return NO;
}
- (void)showQuick:(id)sender { [self.quick openInput:sender]; }

- (NSTextField *)labelWithSize:(CGFloat)size weight:(NSFontWeight)weight {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.alignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [label.widthAnchor constraintEqualToConstant:424].active = YES;
    return label;
}

- (NSButton *)button:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.bezelStyle = NSBezelStyleRounded;
    button.controlSize = NSControlSizeLarge;
    [button.widthAnchor constraintGreaterThanOrEqualToConstant:114].active = YES;
    return button;
}

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 536, 294);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"TrPaper";
    self.window.releasedWhenClosed = NO;
    NSButton *quick = [NSButton buttonWithTitle:@"划词翻译" target:self action:@selector(showQuick:)];
    quick.bordered = NO;
    quick.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    quick.contentTintColor = NSColor.controlAccentColor;
    quick.toolTip = @"选中文字，按住 Command（⌘）连按两次 C";
    quick.frame = NSMakeRect(0, 0, 80, 25);
    NSTitlebarAccessoryViewController *accessory = [NSTitlebarAccessoryViewController new];
    accessory.layoutAttribute = NSLayoutAttributeRight;
    accessory.view = quick;
    [self.window addTitlebarAccessoryViewController:accessory];
    self.window.titlebarAppearsTransparent = YES;
    self.window.movableByWindowBackground = YES;
    [self.window center];

    NSView *content = self.window.contentView;
    self.dropZone = [[DropZoneView alloc] initWithFrame:NSInsetRect(content.bounds, 20, 20)];
    self.dropZone.dropDelegate = self;
    [content addSubview:self.dropZone];

    self.fileIcon = [[NSImageView alloc] init];
    self.fileIcon.imageScaling = NSImageScaleProportionallyDown;
    self.fileLabel = [self labelWithSize:17 weight:NSFontWeightSemibold];
    self.statusLabel = [self labelWithSize:13 weight:NSFontWeightRegular];
    self.statusLabel.maximumNumberOfLines = 2;
    self.statusLabel.cell.wraps = YES;
    self.statusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.statusLabel.preferredMaxLayoutWidth = 424;

    self.progress = [[NSProgressIndicator alloc] init];
    self.progress.style = NSProgressIndicatorStyleBar;
    self.progress.indeterminate = NO;
    self.progress.minValue = 0;
    self.progress.maxValue = 100;

    self.chooseButton = [self button:@"选择 PDF…" action:@selector(choosePDF:)];
    self.translateButton = [self button:@"开始翻译" action:@selector(startTranslation:)];
    self.resetButton = [self button:@"翻译另一篇" action:@selector(reset:)];
    self.revealButton = [self button:@"在 Finder 中显示" action:@selector(revealOutput:)];
    self.actions = [NSStackView stackViewWithViews:@[self.chooseButton, self.translateButton, self.resetButton, self.revealButton]];
    self.actions.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.actions.distribution = NSStackViewDistributionFill;
    [self.actions setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.actions.spacing = 10;
    self.actions.detachesHiddenViews = YES;

    NSStackView *stack = [NSStackView stackViewWithViews:@[self.fileIcon, self.fileLabel, self.statusLabel, self.progress, self.actions]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.detachesHiddenViews = YES;
    stack.spacing = 8;
    [stack setCustomSpacing:16 afterView:self.fileIcon];
    [stack setCustomSpacing:20 afterView:self.statusLabel];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dropZone addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.dropZone.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.dropZone.centerYAnchor],
        [self.fileIcon.widthAnchor constraintEqualToConstant:56],
        [self.fileIcon.heightAnchor constraintEqualToConstant:48],
        [self.progress.widthAnchor constraintEqualToConstant:310],
    ]];
}

- (void)setSymbol:(NSString *)symbol color:(NSColor *)color {
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    self.fileIcon.image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:38 weight:NSFontWeightRegular]];
    self.fileIcon.contentTintColor = color;
}

- (void)updateActions {
    BOOL completed = !self.working && self.outputPDF != nil;
    BOOL canChoose = !self.working && self.apiKey.length > 0;
    self.dropZone.acceptsFiles = canChoose;
    self.actions.hidden = self.working;
    self.progress.hidden = !self.working;
    self.chooseButton.hidden = completed;
    self.chooseButton.enabled = canChoose;
    self.chooseButton.title = self.selectedPDF ? @"更换文件…" : @"选择 PDF…";
    self.translateButton.hidden = !self.selectedPDF || completed;
    self.translateButton.enabled = canChoose && self.selectedPDF && !completed;
    self.revealButton.hidden = !completed;
    self.resetButton.hidden = !completed;
    // Only the current primary action handles Return, even if other controls are detached.
    self.chooseButton.keyEquivalent = !self.selectedPDF && canChoose ? @"\r" : @"";
    self.translateButton.keyEquivalent = self.translateButton.enabled ? @"\r" : @"";
    self.revealButton.keyEquivalent = completed ? @"\r" : @"";
}

- (void)checkConnection {
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 15;
    configuration.HTTPAdditionalHeaders = @{@"User-Agent": [NSString stringWithFormat:@"TrPaper/%@", TrPaperVersion]};
    self.session = [NSURLSession sessionWithConfiguration:configuration delegate:nil delegateQueue:NSOperationQueue.mainQueue];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.deepseek.com/models"]];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", self.apiKey] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(__unused NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *HTTP = (NSHTTPURLResponse *)response;
        // A late connectivity response must never overwrite a file error or a running task.
        if (self.selectedPDF || !self.statusLabel.hidden || (!error && HTTP.statusCode == 200)) return;
        NSString *message = HTTP.statusCode == 401 ? @"DeepSeek 密钥无效，请检查密钥。" : @"无法连接 DeepSeek，请检查网络。";
        [self setStatus:message error:YES];
    }] resume];
}

- (void)choosePDF:(id)sender {
    if (self.working || !self.apiKey.length || self.window.attachedSheet) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowsMultipleSelection = NO;
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowedContentTypes = @[UTTypePDF];
    panel.prompt = @"选择论文";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK && panel.URL) [self selectPDF:panel.URL];
    }];
}

- (void)didDropPDFAtURL:(NSURL *)url { [self selectPDF:url]; }

- (void)selectPDF:(NSURL *)url {
    if (self.working || !self.apiKey.length) return;
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    if (!url.isFileURL || ![url.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
        [self setStatus:@"请选择 PDF 文件。" error:YES];
        return;
    }
    NSUInteger maxBytes = 200 * 1024 * 1024;
    if (size.unsignedIntegerValue > maxBytes) {
        [self setStatus:@"请选择不超过 200 MB 的 PDF。" error:YES];
        return;
    }
    if (![self isValidPDF:url]) {
        [self setStatus:@"这个文件不是有效的 PDF。" error:YES];
        return;
    }
    self.selectedPDF = url;
    self.outputPDF = nil;
    self.fileLabel.stringValue = url.lastPathComponent;
    self.fileLabel.toolTip = url.path;
    self.translateButton.title = @"开始翻译";
    self.progress.doubleValue = 0;
    [self setSymbol:@"doc.text" color:NSColor.controlAccentColor];
    [self setStatus:[NSByteCountFormatter stringFromByteCount:size.longLongValue countStyle:NSByteCountFormatterCountStyleFile] error:NO];
    [self updateActions];
}

- (void)startTranslation:(id)sender {
    if (!self.selectedPDF || self.working || self.outputPDF || !self.apiKey.length) return;
    self.working = YES;
    [self updateActions];
    self.progress.doubleValue = 2;
    self.workerBuffer = [NSMutableData data];
    self.pendingWorkerError = nil;
    [self setSymbol:@"doc.text" color:NSColor.controlAccentColor];
    [self setStatus:@"正在准备…" error:NO];

    NSString *resources = NSBundle.mainBundle.resourcePath;
    NSString *worker = [resources stringByAppendingPathComponent:@"TrPaperWorker/TrPaperWorker"];
    NSString *model = [resources stringByAppendingPathComponent:@"TranslationResources/doclayout.onnx"];
    NSString *font = [resources stringByAppendingPathComponent:@"TranslationResources/SourceHanSerifCN-Regular.ttf"];
    if (![NSFileManager.defaultManager isExecutableFileAtPath:worker] ||
        ![NSFileManager.defaultManager fileExistsAtPath:model] ||
        ![NSFileManager.defaultManager fileExistsAtPath:font]) {
        [self finishWithError:@"翻译引擎资源不完整，请重新安装 TrPaper。"];
        return;
    }

    NSURL *downloads = [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject;
    NSString *stem = self.selectedPDF.lastPathComponent.stringByDeletingPathExtension;
    NSString *name = [NSString stringWithFormat:@"%@-deepseek-layout-zh.pdf", stem];
    NSURL *destination = [downloads URLByAppendingPathComponent:name];
    NSInteger suffix = 2;
    while ([NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
        name = [NSString stringWithFormat:@"%@-deepseek-layout-zh-%ld.pdf", stem, (long)suffix++];
        destination = [downloads URLByAppendingPathComponent:name];
    }
    self.outputPDF = destination;

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:worker];
    task.arguments = @[@"--input", self.selectedPDF.path,
                       @"--output", destination.path,
                       @"--model", model,
                       @"--font", font,
                       @"--threads", @"3"];
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    environment[@"DEEPSEEK_API_KEY"] = self.apiKey;
    task.environment = environment;

    NSPipe *outputPipe = [NSPipe pipe];
    NSPipe *errorPipe = [NSPipe pipe];
    task.standardOutput = outputPipe;
    task.standardError = errorPipe;
    __weak typeof(self) weakSelf = self;
    outputPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        if (data.length == 0) return;
        [weakSelf consumeWorkerData:data];
    };
    errorPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        if (data.length == 0) return;
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (text.length) NSLog(@"TrPaper worker: %@", text);
    };
    task.terminationHandler = ^(NSTask *finishedTask) {
        outputPipe.fileHandleForReading.readabilityHandler = nil;
        errorPipe.fileHandleForReading.readabilityHandler = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf flushWorkerBuffer];
            strongSelf.workerTask = nil;
            if (finishedTask.terminationStatus == 0 && [strongSelf isValidPDF:strongSelf.outputPDF]) {
                [strongSelf finishWorkerSuccess];
            } else {
                NSString *message = strongSelf.pendingWorkerError ?: [NSString stringWithFormat:@"原版式翻译失败（代码 %d）。", finishedTask.terminationStatus];
                [strongSelf finishWithError:message];
            }
        });
    };
    self.workerTask = task;
    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        self.workerTask = nil;
        [self finishWithError:[NSString stringWithFormat:@"无法启动翻译引擎：%@", launchError.localizedDescription]];
    }
}

- (void)consumeWorkerData:(NSData *)data {
    @synchronized (self.workerBuffer) {
        [self.workerBuffer appendData:data];
        while (YES) {
            const void *bytes = self.workerBuffer.bytes;
            NSUInteger length = self.workerBuffer.length;
            const void *newline = memchr(bytes, '\n', length);
            if (!newline) break;
            NSUInteger lineLength = (const uint8_t *)newline - (const uint8_t *)bytes;
            NSData *lineData = [self.workerBuffer subdataWithRange:NSMakeRange(0, lineLength)];
            [self.workerBuffer replaceBytesInRange:NSMakeRange(0, lineLength + 1) withBytes:NULL length:0];
            NSString *line = [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
            if (line.length) dispatch_async(dispatch_get_main_queue(), ^{ [self processWorkerLine:line]; });
        }
    }
}

- (void)flushWorkerBuffer {
    @synchronized (self.workerBuffer) {
        if (self.workerBuffer.length == 0) return;
        NSString *line = [[NSString alloc] initWithData:self.workerBuffer encoding:NSUTF8StringEncoding];
        [self.workerBuffer setLength:0];
        if (line.length) [self processWorkerLine:line];
    }
}

- (void)processWorkerLine:(NSString *)line {
    if (!self.working || ![line hasPrefix:@"TRPAPER_EVENT "]) return;
    NSData *data = [[line substringFromIndex:14] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *event = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![event isKindOfClass:NSDictionary.class]) return;
    NSString *kind = event[@"kind"];
    NSString *message = event[@"message"];
    NSNumber *progress = event[@"progress"];
    if (progress) self.progress.doubleValue = progress.doubleValue;
    if ([kind isEqualToString:@"progress"] && event[@"current"] && event[@"total"]) {
        [self setStatus:[NSString stringWithFormat:@"正在翻译 · 第 %@ / %@ 页", event[@"current"], event[@"total"]] error:NO];
    } else if ([kind isEqualToString:@"stage"] || [kind isEqualToString:@"progress"]) {
        [self setStatus:message ?: @"正在翻译…" error:NO];
    } else if ([kind isEqualToString:@"error"]) {
        self.pendingWorkerError = message ?: @"原版式翻译失败。";
    }
}

- (BOOL)isValidPDF:(NSURL *)URL {
    if (!URL) return NO;
    NSFileHandle *file = [NSFileHandle fileHandleForReadingFromURL:URL error:nil];
    NSData *prefix = [file readDataUpToLength:5 error:nil];
    [file closeAndReturnError:nil];
    return prefix.length >= 5 && memcmp(prefix.bytes, "%PDF-", 5) == 0;
}

- (void)finishWorkerSuccess {
    self.working = NO;
    self.progress.doubleValue = 100;
    self.fileLabel.stringValue = self.outputPDF.lastPathComponent;
    self.fileLabel.toolTip = self.outputPDF.path;
    [self setSymbol:@"checkmark.circle" color:NSColor.systemGreenColor];
    [self setStatus:@"已保存到“下载”" error:NO];
    [self updateActions];
}

- (void)finishWithError:(NSString *)message {
    self.working = NO;
    self.outputPDF = nil;
    self.progress.doubleValue = 0;
    self.translateButton.title = @"重试";
    [self setSymbol:@"exclamationmark.circle" color:NSColor.systemOrangeColor];
    [self setStatus:message error:YES];
    [self updateActions];
}

- (void)setStatus:(NSString *)message error:(BOOL)error {
    self.statusLabel.stringValue = message ?: @"";
    self.statusLabel.toolTip = error ? message : nil;
    self.statusLabel.textColor = error ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
    self.statusLabel.hidden = !message.length;
}

- (void)revealOutput:(id)sender {
    if (self.outputPDF) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[self.outputPDF]];
}

- (void)reset:(id)sender {
    if (self.working) return;
    self.selectedPDF = nil;
    self.outputPDF = nil;
    self.pendingWorkerError = nil;
    self.workerBuffer = nil;
    self.fileLabel.stringValue = @"将 PDF 拖到这里";
    self.fileLabel.toolTip = nil;
    self.progress.doubleValue = 0;
    [self setSymbol:@"doc.badge.plus" color:NSColor.controlAccentColor];
    [self setStatus:self.apiKey.length ? @"" : @"未找到 DeepSeek 密钥，请配置密钥后重新打开。" error:!self.apiKey.length];
    [self updateActions];
}
@end

static int RunSelfTest(void) {
    NSString *key = LoadDeepSeekAPIKey();
    if (key.length == 0) {
        fprintf(stderr, "TrPaper self-test: missing API key\n");
        return 2;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.deepseek.com/models"]];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", key] forHTTPHeaderField:@"Authorization"];
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block int result = 1;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *HTTP = (NSHTTPURLResponse *)response;
        if (!error && HTTP.statusCode == 200 && data.length > 0) {
            NSDictionary *JSON = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            BOOL found = NO;
            for (NSDictionary *model in JSON[@"data"]) if ([model[@"id"] isEqualToString:@"deepseek-flash"]) found = YES;
            printf("TrPaper self-test: DeepSeek connected, deepseek-flash %s\n", found ? "available" : "not listed");
            result = found ? 0 : 3;
        } else {
            fprintf(stderr, "TrPaper self-test: DeepSeek connection failed (%ld)\n", (long)HTTP.statusCode);
        }
        dispatch_semaphore_signal(semaphore);
    }] resume];
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    return result;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--self-test") == 0) return RunSelfTest();
        NSApplication *application = NSApplication.sharedApplication;
        application.activationPolicy = NSApplicationActivationPolicyRegular;
        AppDelegate *delegate = [[AppDelegate alloc] init];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}

