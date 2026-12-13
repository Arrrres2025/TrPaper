#import <Cocoa/Cocoa.h>

@interface TPQuickPanel : NSObject
@property(nonatomic, copy) void (^onClose)(void);
@property(nonatomic, copy) void (^onRetry)(void);
@property(nonatomic, copy) void (^onOpenSettings)(void);
@property(nonatomic, copy) void (^onSubmit)(NSString *text);

- (void)showLoadingAtPoint:(NSPoint)point;
- (void)showTranslation:(NSString *)text;
- (void)showError:(NSString *)message retry:(BOOL)retry settings:(BOOL)settings;
- (void)showTransientNoticeAtPoint:(NSPoint)point message:(NSString *)message;
- (void)showInputAtPoint:(NSPoint)point message:(NSString *)message settings:(BOOL)settings;
- (void)dismiss;
@end
