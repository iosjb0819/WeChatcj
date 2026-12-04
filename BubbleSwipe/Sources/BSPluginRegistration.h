#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface BSSPluginRegistration : NSObject
@property(nonatomic, readonly) BOOL registered;
@property(nonatomic, readonly, copy) NSString *status;
- (instancetype)initWithControllerName:(NSString *)name;
- (BOOL)tryRegister;
- (BOOL)registerWithManager:(nullable id)manager;
@end
NS_ASSUME_NONNULL_END
