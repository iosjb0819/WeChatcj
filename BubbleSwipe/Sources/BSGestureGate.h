#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface BSSGestureGate : NSObject
// Preserve the original delegate for all touches outside this policy.
+ (BOOL)installOnDelegate:(nullable id)delegate shouldBlock:(BOOL (^)(id recognizer,id touch))policy;
@end
NS_ASSUME_NONNULL_END
