// Standalone test: compile this file alone with AppKit and ApplicationServices.
// Each dictionary represents one AX node. No queries reach running applications.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

static NSDictionary *focus, *hit;
static BOOL trusted = YES;
static const pid_t browser = 987654;

static AXError Attribute(AXUIElementRef element, CFStringRef name, CFTypeRef *result) {
    id value = ((__bridge NSDictionary *)element)[(__bridge NSString *)name];
    if (!value) return kAXErrorAttributeUnsupported;
    *result = CFBridgingRetain(value);
    return kAXErrorSuccess;
}

static AXError Parameterized(AXUIElementRef element, CFStringRef name, CFTypeRef range, CFTypeRef *result) {
    NSDictionary *node = (__bridge NSDictionary *)element;
    NSString *key = CFEqual(name, CFSTR("AXStringForRange")) ? @"AXSelectedTextRange" : @"AXSelectedTextMarkerRange";
    NSCAssert(node[key] == (__bridge id)range, @"Only resolve the selected range");
    return Attribute(element, name, result);
}

static AXError HitTest(AXUIElementRef app, float x, float y, AXUIElementRef *result) {
    NSCAssert(app && x == 32 && y == 48, @"Hit test the supplied position");
    if (!hit) return kAXErrorNoValue;
    *result = (AXUIElementRef)CFBridgingRetain(hit);
    return kAXErrorSuccess;
}

#define AXIsProcessTrusted() trusted
#define AXUIElementCreateApplication(pid) ((AXUIElementRef)CFBridgingRetain(\
    @{@"AXFocusedUIElement": focus, @"AXFocusedWindow": @"front"}))
#define AXUIElementGetTypeID CFDictionaryGetTypeID
#define AXUIElementSetMessagingTimeout(element, timeout) ((void)0)
#define AXUIElementCopyAttributeValue Attribute
#define AXUIElementCopyParameterizedAttributeValue Parameterized
#define AXUIElementCopyElementAtPosition HitTest
#import "../QuickSelection.m"

static NSString *Read(NSDictionary *node, BOOL *canUseBrowserCopy) {
    focus = node;
    return TPReadSelection(browser, CGPointMake(32, 48), canUseBrowserCopy);
}

int main(void) {
    @autoreleasepool {
        BOOL fallback = NO;
        NSDictionary *plain = @{@"AXRole": @"AXTextArea", @"AXSelectedText": @"  Hello\n"};
        NSCAssert([Read(plain, &fallback) isEqual:@"Hello"], @"Ordinary selected text");
        CFRange range = CFRangeMake(10, 4);
        NSDictionary *field = @{@"AXRole": @"AXTextField", @"AXStringForRange": @"text",
            @"AXSelectedTextRange": CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &range))};
        NSCAssert([Read(field, &fallback) isEqual:@"text"], @"Ordinary selected range");

        UInt8 start = 1, end = 5;
        id markers = CFBridgingRelease(AXTextMarkerRangeCreateWithBytes(NULL, &start, 1, &end, 1));
        NSDictionary *page = @{@"AXRole": @"AXWebArea", @"AXSelectedTextMarkerRange": markers,
            @"AXStringForTextMarkerRange": @"Web selection"};
        NSDictionary *nested = page;
        for (int i = 0; i < 6; ++i) nested = @{@"AXRole": @"AXGroup", @"AXParent": nested};
        NSCAssert([Read(nested, &fallback) isEqual:@"Web selection"], @"Deep page selection");
        NSDictionary *styled = @{@"AXRole": @"AXWebArea", @"AXSelectedTextMarkerRange": markers,
            @"AXAttributedStringForTextMarkerRange": [[NSAttributedString alloc] initWithString:@"跨段文字"]};
        NSCAssert([Read(styled, &fallback) isEqual:@"跨段文字"], @"Styled marker selection");
        NSCAssert(!Read(@{@"AXRole": @"AXWebArea"}, &fallback) && fallback, @"No web selection");

        NSDictionary *window = @{@"AXRole": @"AXWindow"};
        hit = @{@"AXRole": @"AXStaticText", @"AXParent": page, @"AXWindow": @"back"};
        NSCAssert(!Read(window, &fallback), @"Ignore the selection in another window");
        hit = @{@"AXRole": @"AXStaticText", @"AXParent": page, @"AXWindow": @"front"};
        NSCAssert([Read(window, &fallback) isEqual:@"Web selection"], @"Browser window focus");
        NSCAssert(!TPReadSelection(browser, CGPointMake(NAN, NAN), &fallback) && !fallback, @"Non-browser");
        for (NSDictionary *blocked in @[
            @{@"AXRole": @"AXTextField", @"AXSubrole": @"AXSecureTextField", @"AXSelectedText": @"secret"},
            @{@"AXRole": @"AXWebArea", @"AXProtectedContent": @YES, @"AXSelectedText": @"secret"},
            @{@"AXRole": @"AXTextField", @"AXParent": page}
        ]) {
            fallback = YES;
            NSCAssert(!Read(blocked, &fallback) && !fallback, @"No parent, pointer or copy fallback");
        }
        trusted = NO;
        fallback = YES;
        NSCAssert(!Read(plain, &fallback) && !fallback, @"Untrusted");
        puts("QuickSelection: web AX checks passed");
    }
    return 0;
}
