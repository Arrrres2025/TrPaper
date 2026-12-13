#import "QuickPanel.h"

// Keep the PDF window in its original Space. The floating panel alone takes
// keyboard focus, including when the originating app has a full-screen window.
@interface TPSelectionWindow : NSPanel
@end

@implementation TPSelectionWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id)sender { [self performClose:sender]; }

- (void)sendEvent:(NSEvent *)event {
    // Leave Esc to the input method while composing a Chinese character.
    if (event.type == NSEventTypeKeyDown && [event.charactersIgnoringModifiers isEqual:@"\e"] &&
        !([self.firstResponder isKindOfClass:NSTextView.class] && [(NSTextView *)self.firstResponder hasMarkedText])) {
        [self performClose:nil];
        return;
    }
    [super sendEvent:event];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((flags & ~NSEventModifierFlagCapsLock) == NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"w"]) { [self performClose:nil]; return YES; }
        // A nonactivating panel can't rely on TrPaper's Edit menu being active.
        if ([self.firstResponder isKindOfClass:NSTextView.class]) {
            NSTextView *view = (NSTextView *)self.firstResponder;
            if ([key isEqual:@"a"]) { [view selectAll:nil]; return YES; }
            if ([key isEqual:@"c"]) { [view copy:nil]; return YES; }
            if (view.editable && [key isEqual:@"v"]) { [view pasteAsPlainText:nil]; return YES; }
            if (view.editable && [key isEqual:@"x"]) { [view cut:nil]; return YES; }
        }
    }
    return [super performKeyEquivalent:event];
}
@end

@interface TPQuickPanel () <NSWindowDelegate, NSTextViewDelegate>
@property(nonatomic, strong) TPSelectionWindow *panel;
@property(nonatomic, strong) NSScrollView *scroll;
@property(nonatomic, strong) NSTextView *text;
@property(nonatomic, strong) NSTextField *notice;
@property(nonatomic, strong) NSProgressIndicator *spinner;
@property(nonatomic, strong) NSButton *settings;
@property(nonatomic, strong) NSButton *action;
@property(nonatomic, strong) id localClicks;
@property(nonatomic, strong) id externalClicks;
@property(nonatomic, strong) NSTimer *noticeTimer;
@property(nonatomic, copy) NSString *draft;
@property(nonatomic) BOOL manualInput;
@end

@implementation TPQuickPanel
- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskNonactivatingPanel;
    _panel = [[TPSelectionWindow alloc] initWithContentRect:NSMakeRect(0, 0, 404, 90)
                                                 styleMask:style backing:NSBackingStoreBuffered defer:NO];
    _panel.title = @"TrPaper";
    _panel.titlebarAppearsTransparent = YES;
    _panel.movableByWindowBackground = YES;
    _panel.releasedWhenClosed = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.floatingPanel = YES;
    _panel.level = NSFloatingWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    _panel.delegate = self;

    _spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _notice = [NSTextField wrappingLabelWithString:@""];
    _notice.font = [NSFont systemFontOfSize:13];
    _notice.textColor = NSColor.secondaryLabelColor;

    _scroll = [NSTextView scrollableTextView];
    _scroll.autohidesScrollers = YES;
    _scroll.hasVerticalScroller = YES;
    _scroll.hasHorizontalScroller = NO;
    _scroll.drawsBackground = NO;
    _text = _scroll.documentView;
    _text.delegate = self;
    _text.richText = NO;
    _text.font = [NSFont systemFontOfSize:15];
    _text.textColor = NSColor.labelColor;
    _text.backgroundColor = NSColor.controlBackgroundColor;
    _text.automaticQuoteSubstitutionEnabled = NO;
    _text.automaticDashSubstitutionEnabled = NO;
    _text.automaticSpellingCorrectionEnabled = NO;
    _text.automaticTextReplacementEnabled = NO;
    _text.continuousSpellCheckingEnabled = NO;
    _text.textContainer.lineFragmentPadding = 0;

    _settings = [NSButton buttonWithTitle:@"打开辅助功能设置" target:self action:@selector(openSettings:)];
    _action = [NSButton buttonWithTitle:@"" target:self action:NULL];
    for (NSView *view in @[_spinner, _notice, _scroll, _settings, _action]) {
        [_panel.contentView addSubview:view];
    }
    return self;
}

- (void)showLoadingAtPoint:(NSPoint)point {
    [self resetContent];
    self.notice.stringValue = @"正在翻译…";
    self.spinner.hidden = NO;
    [self.spinner startAnimation:nil];
    [self presentAtPoint:point];
}

- (void)setNoticeAppearance:(BOOL)compact {
    if (compact) self.panel.styleMask |= NSWindowStyleMaskFullSizeContentView;
    else self.panel.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
    self.panel.ignoresMouseEvents = compact;
    self.panel.titleVisibility = compact ? NSWindowTitleHidden : NSWindowTitleVisible;
    for (NSUInteger button = NSWindowCloseButton; button <= NSWindowZoomButton; button++) {
        [self.panel standardWindowButton:button].hidden = compact;
    }
}

- (void)showTransientNoticeAtPoint:(NSPoint)point message:(NSString *)message {
    if (self.panel.keyWindow) [self.panel orderOut:nil];
    [self resetContent];
    self.notice.stringValue = message;
    [self setNoticeAppearance:YES];
    __weak typeof(self) weakSelf = self;
    self.noticeTimer = [NSTimer scheduledTimerWithTimeInterval:2 repeats:NO block:^(NSTimer *timer) {
        if (weakSelf.noticeTimer == timer) [weakSelf.panel close];
    }];
    [self presentAtPoint:point];
}

- (void)showInputAtPoint:(NSPoint)point message:(NSString *)message settings:(BOOL)settings {
    [self resetContent];
    self.manualInput = YES;
    self.notice.stringValue = message;
    self.settings.hidden = !settings;
    self.scroll.hidden = NO;
    self.scroll.borderType = NSBezelBorder;
    self.text.editable = YES;
    self.text.drawsBackground = YES;
    self.text.textContainerInset = NSMakeSize(8, 6);
    self.text.accessibilityLabel = @"待翻译文本";
    [self setActionTitle:@"翻译" selector:@selector(submit:)];
    self.text.string = self.draft ?: @"";
    self.draft = nil;
    [self updateSubmitEnabled];
    self.action.keyEquivalent = @"\r";
    self.action.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [self presentAtPoint:point];
}

- (void)showTranslation:(NSString *)text {
    if (!self.panel.visible) return;
    [self resetContent];
    self.scroll.hidden = NO;
    self.scroll.borderType = NSNoBorder;
    self.text.drawsBackground = NO;
    self.text.textContainerInset = NSZeroSize;
    self.text.accessibilityLabel = @"译文";
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineSpacing = 4;
    [self.text.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:15],
        NSForegroundColorAttributeName: NSColor.labelColor,
        NSParagraphStyleAttributeName: style
    }]];
    [self setActionTitle:@"复制译文" selector:@selector(copyResult:)];
    [self updateFrame];
}

// A nonactivating panel may never receive a focus-loss event.
- (void)closeFromOutside {
    if (self.manualInput) self.draft = self.text.string;
    [self.panel close];
}

- (void)watchForOutsideClicks {
    if (self.localClicks || self.externalClicks) return;
    NSEventMask clicks = NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    __weak typeof(self) weakSelf = self;
    self.localClicks = [NSEvent addLocalMonitorForEventsMatchingMask:clicks handler:^NSEvent *(NSEvent *event) {
        NSPanel *panel = weakSelf.panel;
        if (event.window != panel && event.window.parentWindow != panel) [weakSelf closeFromOutside];
        return event; // The original click still goes to its intended control.
    }];
    // AppKit's global monitor receives only events directed to other apps.
    self.externalClicks = [NSEvent addGlobalMonitorForEventsMatchingMask:clicks handler:^(__unused NSEvent *event) {
        [weakSelf closeFromOutside];
    }];
}

- (void)stopWatchingClicks {
    if (_localClicks) [NSEvent removeMonitor:_localClicks];
    if (_externalClicks) [NSEvent removeMonitor:_externalClicks];
    _localClicks = _externalClicks = nil;
}

- (void)dealloc {
    [_noticeTimer invalidate];
    [self stopWatchingClicks];
}

- (void)showError:(NSString *)message retry:(BOOL)retry settings:(BOOL)settings {
    if (!self.panel.visible) return;
    [self resetContent];
    self.notice.stringValue = message;
    self.settings.hidden = !settings;
    if (retry) [self setActionTitle:@"重试" selector:@selector(retry:)];
    [self updateFrame];
}

- (void)setActionTitle:(NSString *)title selector:(SEL)selector {
    self.action.title = title;
    self.action.action = selector;
    self.action.hidden = NO;
    self.action.enabled = YES;
}

- (void)resetContent {
    if (self.manualInput) self.draft = self.text.string;
    self.manualInput = NO;
    if (self.noticeTimer) {
        [self.noticeTimer invalidate];
        self.noticeTimer = nil;
        [self setNoticeAppearance:NO];
    }
    [self.spinner stopAnimation:nil];
    self.spinner.hidden = self.settings.hidden = self.action.hidden = self.scroll.hidden = YES;
    self.action.keyEquivalent = @"";
    self.notice.stringValue = @"";
    self.text.editable = NO;
    self.text.string = @"";
}

// For each trigger, use the display containing the pointer, not the main PDF
// window's display. Keep the panel's top edge stable as its content grows.
- (void)presentAtPoint:(NSPoint)point {
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSPointInRect(point, candidate.frame)) { screen = candidate; break; }
    }
    [self layoutInScreen:screen topLeft:NSMakePoint(point.x + 12, point.y - 14)];
    [self watchForOutsideClicks];
    [self orderPanelFront];
}

- (void)orderPanelFront {
    [self.panel orderFrontRegardless];
    if (self.noticeTimer) return;
    [self.panel makeKeyWindow];
    [self.panel makeFirstResponder:self.text.editable ? self.text : nil];
}

- (void)updateFrame {
    NSRect frame = self.panel.frame;
    [self layoutInScreen:self.panel.screen ?: NSScreen.mainScreen topLeft:NSMakePoint(NSMinX(frame), NSMaxY(frame))];
}

- (void)layoutInScreen:(NSScreen *)screen topLeft:(NSPoint)origin {
    NSRect bounds = NSInsetRect(screen.visibleFrame, 10, 10);
    CGFloat width = MIN(404, NSWidth(bounds)), margin = 18;
    if (self.noticeTimer) width = MIN(width, ceil(self.notice.cell.cellSize.width) + 2 * margin);
    CGFloat y = 12;
    for (NSButton *button in @[self.settings, self.action]) {
        if (button.hidden) continue;
        [button sizeToFit];
        NSSize size = button.frame.size;
        CGFloat x = button == self.settings ? margin : width - margin - size.width;
        button.frame = NSMakeRect(x, 14, size.width, size.height);
        y = MAX(y, NSMaxY(button.frame) + 12);
    }
    if (!self.scroll.hidden) {
        CGFloat w = width - 2 * margin;
        CGFloat height = 100;
        if (!self.text.editable) {
            self.scroll.frame = NSMakeRect(margin, y, w, 60);
            [self.text.layoutManager ensureLayoutForTextContainer:self.text.textContainer];
            CGFloat needed = NSHeight([self.text.layoutManager usedRectForTextContainer:self.text.textContainer]);
            CGFloat maxHeight = MIN(280, NSHeight(bounds) * 0.56);
            height = MIN(MAX(ceil(needed) + 3, 26), maxHeight);
            if (needed > maxHeight) {
                // End the viewport on a full line, even with fallback fonts.
                NSLayoutManager *layout = self.text.layoutManager;
                NSUInteger glyph = [layout glyphIndexForPoint:NSMakePoint(0, maxHeight - 1)
                                             inTextContainer:self.text.textContainer];
                NSRect row = [layout lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];
                if (NSMinY(row) > 0 && NSMaxY(row) > maxHeight) height = NSMinY(row);
            }
        }
        self.scroll.frame = NSMakeRect(margin, y, w, height);
        [self.text setSelectedRange:NSMakeRange(0, 0)];
        [self.text scrollRangeToVisible:NSMakeRange(0, 0)];
        y = NSMaxY(self.scroll.frame);
    }
    self.notice.hidden = !self.notice.stringValue.length;
    if (!self.notice.hidden) {
        if (!self.noticeTimer) y += 10;
        CGFloat x = margin + (self.spinner.hidden ? 0 : 26);
        CGFloat w = width - margin - x;
        NSSize size = [self.notice.cell cellSizeForBounds:NSMakeRect(0, 0, w, CGFLOAT_MAX)];
        self.notice.frame = NSMakeRect(x, y, w, ceil(size.height));
        self.spinner.frameOrigin = NSMakePoint(margin, floor(NSMidY(self.notice.frame)) - 8);
        y = NSMaxY(self.notice.frame) + (self.noticeTimer ? 2 : 6);
    }
    NSRect frame = [self.panel frameRectForContentRect:NSMakeRect(0, 0, width, y + 10)];
    frame.origin.x = MAX(NSMinX(bounds), MIN(origin.x, NSMaxX(bounds) - NSWidth(frame)));
    frame.origin.y = MAX(NSMinY(bounds), MIN(origin.y, NSMaxY(bounds)) - NSHeight(frame));
    [self.panel setFrame:frame display:YES];
}

- (void)copyResult:(id)sender {
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    if ([pasteboard setString:self.text.string forType:NSPasteboardTypeString]) self.action.title = @"已复制";
}

- (void)openSettings:(id)sender { if (self.onOpenSettings) self.onOpenSettings(); }
- (void)retry:(id)sender { if (self.onRetry) self.onRetry(); }

- (void)textDidChange:(NSNotification *)notification {
    [self updateSubmitEnabled];
}

- (void)updateSubmitEnabled {
    self.action.enabled = [self.text.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}

- (void)submit:(id)sender {
    NSString *input = [self.text.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (input.length && self.onSubmit) {
        self.manualInput = NO;
        self.onSubmit(input);
    }
}

- (void)windowWillClose:(NSNotification *)notification {
    [self stopWatchingClicks];
    self.manualInput = NO; // Explicit close discards input. Outside clicks save it first.
    [self resetContent];
    if (self.onClose) self.onClose();
}

- (void)dismiss {
    [self stopWatchingClicks];
    [self.panel orderOut:nil];
    [self resetContent];
}
@end
