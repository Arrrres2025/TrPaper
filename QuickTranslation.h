#import <Cocoa/Cocoa.h>

@interface TPQuickTranslation : NSObject
- (instancetype)initWithAPIKey:(NSString *)key;
- (void)openInput:(id)sender;
- (void)refreshAccess;
- (void)stop;
@end
