// Link with QuickSelection.m, QuickTranslator.m and QuickPanel.m (not QuickTranslation.m).
// Exercise the real double-C handler without registering monitors or using a real API key.
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>
#import "../QuickSelection.h"
#import "../QuickPanel.h"
#import "../QuickTranslator.h"
#import "../QuickTranslation.h"

static BOOL allowCopy = YES;
static NSString *selection;
static NSString *MockSelection(pid_t pid, CGPoint point, BOOL *allowed) {
    NSCAssert(pid == 12345 && isfinite(point.x), @"Expected browser");
    *allowed = allowCopy;
    return selection;
}
#define AXIsProcessTrusted() YES
#define TPReadSelection MockSelection
#import "../QuickTranslation.m"

static void Intercept(Class cls, SEL selector, id block) {
    Method method = class_getClassMethod(cls, selector);
    method_setImplementation(method, imp_implementationWithBlock(block));
}

@interface TestBrowser : NSObject
@end
@implementation TestBrowser
- (pid_t)processIdentifier { return 12345; }
- (NSString *)bundleIdentifier { return @"com.google.Chrome"; }
@end

static int requests, loads, results, notices;
static NSString *sent;
@interface TestTranslator : TPQuickTranslator
@end
@implementation TestTranslator
- (void)translateText:(NSString *)text completion:(void (^)(NSString *, NSString *))completion {
    requests++;
    sent = text;
    completion(@"测试译文", nil);
}
@end

@interface TestPanel : TPQuickPanel
@end
@implementation TestPanel
- (void)showLoadingAtPoint:(NSPoint)point { loads++; }
- (void)showTranslation:(NSString *)text {
    NSCAssert([text isEqual:@"测试译文"], @"Wrong translation");
    results++;
}
- (void)showTransientNoticeAtPoint:(NSPoint)p message:(NSString *)message { notices++; }
- (void)showInputAtPoint:(NSPoint)p message:(NSString *)message settings:(BOOL)settings {
    NSCAssert(NO, @"Double copy must not ask a second time");
}
@end

static void (^keyHandler)(NSEvent *);
static void PressC(double time) {
    keyHandler([NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:time windowNumber:0 context:nil
        characters:@"c" charactersIgnoringModifiers:@"c" isARepeat:NO keyCode:kVK_ANSI_C]);
}

static void WaitForRead(TPQuickTranslation *controller) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while (controller.pendingClickMonitor && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    NSCAssert(!controller.pendingClickMonitor, @"Read did not complete");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
        Intercept(NSPasteboard.class, @selector(generalPasteboard), ^id(__unused id cls) { return board; });
        TestBrowser *browser = [TestBrowser new];
        method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(frontmostApplication)),
            imp_implementationWithBlock(^id(__unused id workspace) { return browser; }));
        Intercept(NSEvent.class, @selector(addGlobalMonitorForEventsMatchingMask:handler:),
            ^id(__unused id cls, NSEventMask mask, void (^handler)(NSEvent *)) {
                if (mask & NSEventMaskKeyDown) keyHandler = [handler copy];
                return [handler copy];
            });
        Intercept(NSEvent.class, @selector(removeMonitor:), ^(__unused id cls, __unused id token) {});
        TPQuickTranslation *controller = [TPQuickTranslation new];
        controller.panel = [TestPanel new];
        controller.translator = [[TestTranslator alloc] initWithAPIKey:@""];
        controller.shortcut = [TPDoubleC new];
        [controller refreshAccess];
        PressC(1);
        NSCAssert(!requests && !controller.pendingClickMonitor, @"A single copy must never send");
        PressC(1.2);
        [board clearContents];
        [board setString:@"A webpage paragraph" forType:NSPasteboardTypeString];
        WaitForRead(controller);
        NSCAssert(requests == 1 && loads == 1 && results == 1 && [sent isEqual:@"A webpage paragraph"],
                  @"Expected immediate translation without user interaction");
        PressC(2);
        PressC(2.2);
        WaitForRead(controller);
        NSCAssert(requests == 1 && notices == 1, @"Unchanged clipboard reused");
        allowCopy = NO;
        PressC(3);
        PressC(3.2);
        [board clearContents];
        [board setString:@"Do not send" forType:NSPasteboardTypeString];
        WaitForRead(controller);
        NSCAssert(requests == 1 && notices == 2, @"Protected selection sent");
        selection = @"Direct selection";
        allowCopy = YES;
        PressC(4);
        PressC(4.2);
        [board clearContents];
        [board setString:@"Changed by page" forType:NSPasteboardTypeString];
        WaitForRead(controller);
        NSCAssert(requests == 2 && results == 2 && [sent isEqual:selection], @"AX must win");
        [controller stop];
        [board releaseGlobally];
        puts("QuickTranslation: automatic browser translation checks passed");
    }
    return 0;
}
