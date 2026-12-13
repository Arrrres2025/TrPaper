// Standalone AppKit test, link with QuickPanel.m. Never post system events.
#import "../QuickPanel.h"
#import <objc/runtime.h>

@interface TPQuickPanel (Testing)
@property(readonly) NSPanel *panel;
@property(readonly) NSTextView *text;
@property(readonly) NSTimer *noticeTimer;
@property(readonly) NSButton *action;
@property(readonly) NSScrollView *scroll;
@end

// Keep the window invisible and never take keyboard focus from the user.
@interface TestPanel : TPQuickPanel
@end
@implementation TestPanel
- (void)orderPanelFront {
    self.panel.alphaValue = 0;
    self.panel.ignoresMouseEvents = YES;
    [self.panel orderFrontRegardless];
}
@end

// Capture the exact callbacks in this test process instead of installing
// real local/global event monitors. Each copied block doubles as its token.
static NSEvent *(^localClick)(NSEvent *);
static void (^globalClick)(NSEvent *);

static void Intercept(SEL selector, id block) {
    method_setImplementation(class_getClassMethod(NSEvent.class, selector), imp_implementationWithBlock(block));
}

static NSEvent *Click(NSWindow *window) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(20, 20)
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
        context:nil eventNumber:1 clickCount:1 pressure:1];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        TestPanel *view = [TestPanel new];
        NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        Intercept(@selector(addLocalMonitorForEventsMatchingMask:handler:),
            ^id(__unused id cls, NSEventMask mask, NSEvent *(^handler)(NSEvent *)) {
                NSCAssert(!localClick && (mask & NSEventMaskLeftMouseDown), @"Bad local monitor");
                localClick = [handler copy];
                return localClick;
            });
        Intercept(@selector(addGlobalMonitorForEventsMatchingMask:handler:),
            ^id(__unused id cls, NSEventMask mask, void (^handler)(NSEvent *)) {
                NSCAssert(!globalClick && (mask & NSEventMaskLeftMouseDown), @"Bad global monitor");
                globalClick = [handler copy];
                return globalClick;
            });
        Intercept(@selector(removeMonitor:), ^(__unused id cls, id token) {
            if (token == localClick) localClick = nil;
            else if (token == globalClick) globalClick = nil;
        });

        __block int closes = 0;
        view.onClose = ^{ closes++; };
        for (int i = 0; i < 2; i++) {
            [view showLoadingAtPoint:NSZeroPoint];
            NSCAssert(localClick && globalClick, @"Missing click during translation");
            [view showTranslation:@"Result"];
            NSCAssert(localClick && globalClick, @"Missing click handler");
            NSEvent *inside = Click(view.panel);
            NSCAssert(localClick(inside) == inside && view.panel.visible &&
                      [view.text.string isEqual:@"Result"], @"Panel interaction interrupted");
            if (i == 0) {
                NSEvent *outside = Click(other);
                NSCAssert(localClick(outside) == outside, @"Outside click swallowed");
            } else {
                globalClick(Click(nil));
            }
            NSCAssert(closes == i + 1 && !view.panel.visible && !view.text.string.length &&
                      !localClick && !globalClick, @"Incomplete dismissal");
        }
        [view showLoadingAtPoint:NSZeroPoint];
        [view showTranslation:@"Result"];
        [view showLoadingAtPoint:NSZeroPoint];
        globalClick(Click(nil));
        [view showTranslation:@"Late"];
        NSCAssert(closes == 3 && !view.panel.visible && !view.text.string.length, @"Late result appeared");
        [view showLoadingAtPoint:NSZeroPoint];
        [view showError:@"Error" retry:YES settings:NO];
        globalClick(Click(nil));
        NSCAssert(closes == 4 && !view.panel.visible, @"Error stayed visible");
        [view showInputAtPoint:NSZeroPoint message:@"Input" settings:NO];
        view.text.string = @"Draft";
        localClick(Click(other));
        NSCAssert(closes == 5 && !view.panel.visible, @"Manual window stayed visible");
        [view showTransientNoticeAtPoint:NSZeroPoint message:@"未读到选区，请重新选择文字。"];
        NSTimer *timer = view.noticeTimer;
        NSCAssert(timer.valid && view.scroll.hidden && !view.panel.keyWindow &&
                  NSHeight(view.panel.frame) < 60 && NSWidth(view.panel.frame) < 400, @"Not a compact notice");
        [timer fire];
        NSCAssert(closes == 6 && !view.panel.visible && !localClick && !globalClick, @"Notice stayed visible");
        [view showTransientNoticeAtPoint:NSZeroPoint message:@"Notice"];
        timer = view.noticeTimer;
        globalClick(Click(nil));
        NSCAssert(closes == 7 && !view.panel.visible && !timer.valid, @"Click failed to cancel notice");
        [view showTransientNoticeAtPoint:NSZeroPoint message:@"Notice"];
        timer = view.noticeTimer;
        [view showLoadingAtPoint:NSZeroPoint];
        NSCAssert(!timer.valid && view.scroll.hidden && view.action.hidden, @"Loading should bypass input");
        [view showTranslation:@"Translated"];
        [timer fire];
        NSCAssert(view.panel.visible && !view.text.editable && !view.scroll.hidden &&
                  [view.text.string isEqual:@"Translated"] && view.panel.titleVisibility == NSWindowTitleVisible,
                  @"Old notice disrupted the translation");
        globalClick(Click(nil));
        [view showTransientNoticeAtPoint:NSZeroPoint message:@"Notice"];
        timer = view.noticeTimer;
        [view showInputAtPoint:NSZeroPoint message:@"Input" settings:NO];
        [timer fire];
        NSCAssert(!timer.valid && view.panel.visible && view.action.enabled && view.text.editable &&
                  [view.text.string isEqual:@"Draft"], @"Old notice disrupted the draft");
        __block NSString *submitted = nil;
        view.onSubmit = ^(NSString *text) { submitted = text; };
        [view.action sendAction:view.action.action to:view.action.target];
        NSCAssert([submitted isEqual:@"Draft"], @"Manual submission failed");
        [view showInputAtPoint:NSZeroPoint message:@"Input" settings:NO];
        NSCAssert(!view.text.string.length && !view.action.enabled, @"Submitted draft restored");
        view.text.string = @"Discard me";
        [view.panel performClose:nil];
        [view showInputAtPoint:NSZeroPoint message:@"Input" settings:NO];
        NSCAssert(!view.text.string.length && !view.action.enabled, @"Explicit close kept text");
        [view dismiss];
        NSCAssert(!localClick && !globalClick, @"Dismissal leaked handlers");
        puts("QuickPanel: offline checks passed");
    }
    return 0;
}
