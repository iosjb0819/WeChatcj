#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BSSChatKind) {
    BSSChatKindUnknown = 0,
    BSSChatKindSingle = 1,
    BSSChatKindGroup = 2,
};

@interface BSSChatTitleProfile : NSObject
+ (nullable id)contactForController:(nullable id)controller;
+ (nullable id)logicDelegateForController:(nullable id)controller;
+ (BSSChatKind)chatKindForController:(nullable id)controller contact:(nullable id)contact;
+ (BOOL)openDetailForController:(nullable id)controller;
+ (BOOL)openDetailForController:(nullable id)controller routeUsed:(NSString * _Nullable * _Nullable)routeUsed;
+ (BOOL)openSearchForController:(nullable id)controller;
+ (BOOL)openSearchForController:(nullable id)controller routeUsed:(NSString * _Nullable * _Nullable)routeUsed;
@end

BOOL BSSInstallChatTitleProfile(BOOL (^enabled)(void));

NS_ASSUME_NONNULL_END
