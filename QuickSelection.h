#import <Cocoa/Cocoa.h>

// State contains only a timestamp and process identifier, never typed text.
@interface TPDoubleC : NSObject
@property(nonatomic, readonly) BOOL awaitingSecondCopy;
- (BOOL)consume:(NSEvent *)event process:(pid_t)pid;
- (void)reset;
@end

// Synchronous AX call. Run on a worker queue and verify the frontmost PID
// again on the main thread before sending any selection.
// A finite pointer enables browser hit-testing in global AX coordinates.
// canUseBrowserCopy is NO for protected fields, empty inputs and untrusted apps.
NSString *TPReadSelection(pid_t pid, CGPoint pointer, BOOL *canUseBrowserCopy);
BOOL TPIsBrowser(NSString *bundleID);
NSString *TPReadFreshBrowserCopy(NSPasteboard *board, NSString *bundleID, NSInteger first, NSInteger captured);
