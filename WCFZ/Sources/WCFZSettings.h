#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WCFZSettings : NSObject
@property(nonatomic, readonly) BOOL available;
@property(nonatomic, readonly, copy) NSString *status;
@property(nonatomic, readonly, copy) NSDictionary<NSString *, NSNumber *> *values;
@property(nonatomic, readonly, copy) NSString *directory;
+ (instancetype)shared;
- (instancetype)initWithDirectory:(NSString *)directory;
- (void)reload;
- (BOOL)setNumber:(NSNumber *)value forKey:(NSString *)key;
- (void)record:(NSString *)event;
- (NSString *)diagnosticReport;
@end

NS_ASSUME_NONNULL_END
