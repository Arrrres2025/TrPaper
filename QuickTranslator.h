#import <Foundation/Foundation.h>

// Main-thread API. Starting another translation or calling cancel suppresses
// the previous callback. Exactly one of the two callback arguments is non-nil.
@interface TPQuickTranslator : NSObject
- (instancetype)initWithAPIKey:(NSString *)apiKey;
- (void)translateText:(NSString *)text
           completion:(void (^)(NSString *translation, NSString *errorMessage))completion;
- (void)cancel;
@end
