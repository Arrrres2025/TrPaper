#import "QuickSelection.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

@implementation TPDoubleC {
    NSTimeInterval _firstTime;
    pid_t _firstPID;
}
- (void)reset { _firstPID = 0; }
- (BOOL)awaitingSecondCopy { return _firstPID != 0; }

- (BOOL)consume:(NSEvent *)event process:(pid_t)pid {
    NSEventModifierFlags mask = NSEventModifierFlagControl | NSEventModifierFlagShift |
                               NSEventModifierFlagOption | NSEventModifierFlagCommand | NSEventModifierFlagFunction;
    if ((event.modifierFlags & mask) != NSEventModifierFlagCommand || pid <= 0) {
        [self reset];
        return NO;
    }
    if (event.type != NSEventTypeKeyDown) return NO;
    if (event.keyCode != kVK_ANSI_C || event.isARepeat) {
        [self reset];
        return NO;
    }
    NSTimeInterval interval = event.timestamp - _firstTime;
    if (pid == _firstPID && interval > 0 && interval <= 0.55) {
        [self reset];
        return YES;
    }
    _firstTime = event.timestamp;
    _firstPID = pid;
    return NO;
}
@end

static id TPAttribute(AXUIElementRef element, CFStringRef name) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, name, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

static NSString *TPPlainText(id text) {
    if ([text isKindOfClass:NSAttributedString.class]) text = [text string];
    if (![text isKindOfClass:NSString.class]) return nil;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length ? trimmed : nil;
}

static NSString *TPRangeText(AXUIElementRef element, CFStringRef name, id range) {
    CFTypeRef result = NULL;
    if (AXUIElementCopyParameterizedAttributeValue(element, name, (__bridge CFTypeRef)range,
            &result) != kAXErrorSuccess) return nil;
    return TPPlainText(CFBridgingRelease(result));
}

static NSString *TPSelectionForElement(AXUIElementRef element) {
    NSString *text = TPPlainText(TPAttribute(element, kAXSelectedTextAttribute));
    if (text) return text;
    // A web selection spanning several DOM nodes may only have text markers.
    id markers = TPAttribute(element, CFSTR("AXSelectedTextMarkerRange"));
    if (markers && CFGetTypeID((__bridge CFTypeRef)markers) == AXTextMarkerRangeGetTypeID()) {
        text = TPRangeText(element, CFSTR("AXStringForTextMarkerRange"), markers)
            ?: TPRangeText(element, CFSTR("AXAttributedStringForTextMarkerRange"), markers);
        if (text) return text;
    }
    id value = TPAttribute(element, kAXSelectedTextRangeAttribute);
    if (!value || CFGetTypeID((__bridge CFTypeRef)value) != AXValueGetTypeID()) return nil;
    AXValueRef rangeValue = (__bridge AXValueRef)value;
    CFRange range;
    if (!AXValueGetValue(rangeValue, kAXValueCFRangeType, &range) ||
        range.location < 0 || range.length <= 0 || range.length > 6000) return nil;
    return TPRangeText(element, kAXStringForRangeParameterizedAttribute, value);
}

static NSString *TPSelectionFromNode(id focus, BOOL *canContinue, NSTimeInterval deadline) {
    // A deeply nested link can delegate the selection to its enclosing web area.
    for (int i = 0; i < 20 && focus && CFGetTypeID((__bridge CFTypeRef)focus) == AXUIElementGetTypeID(); ++i) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) return nil;
        AXUIElementRef element = (__bridge AXUIElementRef)focus;
        AXUIElementSetMessagingTimeout(element, 0.10);
        id role = TPAttribute(element, kAXRoleAttribute);
        if ([TPAttribute(element, kAXSubroleAttribute) isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole] ||
            [TPAttribute(element, CFSTR("AXProtectedContent")) isEqual:@YES]) {
            *canContinue = NO;
            return nil;
        }
        if (!role || [role isEqual:(__bridge NSString *)kAXWindowRole] ||
            [role isEqual:(__bridge NSString *)kAXApplicationRole]) return nil;
        NSString *selected = TPSelectionForElement(element);
        if (selected) return selected;
        if ([role isEqual:(__bridge NSString *)kAXTextFieldRole] ||
            [role isEqual:(__bridge NSString *)kAXTextAreaRole] ||
            [role isEqual:(__bridge NSString *)kAXComboBoxRole]) {
            *canContinue = NO;
            return nil;
        }
        focus = TPAttribute(element, kAXParentAttribute);
    }
    return nil;
}

NSString *TPReadSelection(pid_t pid, CGPoint pointer, BOOL *canUseBrowserCopy) {
    *canUseBrowserCopy = NO;
    if (pid <= 0 || pid == getpid() || !AXIsProcessTrusted()) return nil;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (!app) return nil;
    AXUIElementSetMessagingTimeout(app, 0.15);
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.65;
    id focus = TPAttribute(app, kAXFocusedUIElementAttribute);
    BOOL canContinue = YES;
    NSString *text = TPSelectionFromNode(focus, &canContinue, deadline);
    BOOL browser = isfinite(pointer.x) && isfinite(pointer.y);
    if (browser && !text && canContinue && NSProcessInfo.processInfo.systemUptime < deadline) {
        // Limit the hit-test to this application and its focused window. Never
        // search every tab or turn the contents of a web area into a selection.
        AXUIElementRef hit = NULL;
        if (AXUIElementCopyElementAtPosition(app, pointer.x, pointer.y, &hit) == kAXErrorSuccess && hit) {
            id window = TPAttribute(app, kAXFocusedWindowAttribute);
            id hitWindow = TPAttribute(hit, kAXWindowAttribute);
            if ((!window || [window isEqual:hitWindow]) && ![focus isEqual:(__bridge id)hit])
                text = TPSelectionFromNode((__bridge id)hit, &canContinue, deadline);
            CFRelease(hit);
        }
    }
    CFRelease(app);
    *canUseBrowserCopy = browser && !text && canContinue;
    return text;
}

BOOL TPIsBrowser(NSString *bundleID) {
    static NSSet<NSString *> *browsers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        browsers = [NSSet setWithArray:@[
            @"com.apple.Safari", @"com.apple.SafariTechnologyPreview",
            @"com.google.Chrome", @"com.google.Chrome.beta", @"com.google.Chrome.canary",
            @"org.chromium.Chromium", @"com.microsoft.edgemac", @"org.mozilla.firefox",
            @"com.brave.Browser", @"company.thebrowser.Browser", @"company.thebrowser.dia",
            @"com.operasoftware.Opera", @"com.vivaldi.Vivaldi", @"app.zen-browser.zen"
        ]];
    });
    return [browsers containsObject:bundleID];
}

// Accept only fresh text from the double-copy window. A change count is
// not proof of origin, so reject mismatched source tags and private items.
NSString *TPReadFreshBrowserCopy(NSPasteboard *board, NSString *bundleID, NSInteger first, NSInteger captured) {
    if (!TPIsBrowser(bundleID) || first < 0 || captured <= first || board.changeCount != captured) return nil;
    NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
    if (items.count != 1) return nil;
    NSPasteboardItem *item = items.firstObject;
    NSArray *types = item.types;
    if (![types containsObject:NSPasteboardTypeString]) return nil;
    for (NSString *type in @[NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF,
            @"org.nspasteboard.ConcealedType", @"org.nspasteboard.TransientType",
            @"org.nspasteboard.AutoGeneratedType", @"com.agilebits.onepassword"]) {
        if ([types containsObject:type]) return nil;
    }
    NSString *source = @"org.nspasteboard.source";
    if ([types containsObject:source] && ![[item stringForType:source] isEqual:bundleID]) return nil;
    NSString *text = TPPlainText([item stringForType:NSPasteboardTypeString]);
    return board.changeCount == captured ? text : nil;
}
