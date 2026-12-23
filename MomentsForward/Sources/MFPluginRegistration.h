#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MFPluginRegistration : NSObject
@property (nonatomic, readonly) BOOL registered;
@property (nonatomic, copy, readonly) NSString *status;
- (instancetype)initWithControllerName:(NSString *)name;
- (BOOL)tryRegister;
- (BOOL)registerWithManager:(id _Nullable)manager;
@end

NS_ASSUME_NONNULL_END
