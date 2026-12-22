#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BSSChatSyncState) {
    BSSChatSyncStateIdle = 0,
    BSSChatSyncStateConnecting = 1,
    BSSChatSyncStateReceiving = 2,
    BSSChatSyncStateDisconnected = 3,
};

@interface BSSChatSyncStatus : NSObject
+ (BSSChatSyncState)stateFromTitleText:(nullable NSString *)text;
+ (nullable NSString *)displayTextForState:(BSSChatSyncState)state;
+ (BOOL)showsSpinnerForState:(BSSChatSyncState)state;
+ (BSSChatSyncState)stateFromMainController:(nullable id)controller sourceUsed:(NSString * _Nullable * _Nullable)sourceUsed;
+ (nullable NSString *)primaryTitleFromController:(nullable id)controller;
+ (nullable id)findMainControllerFromChatController:(nullable id)chatController;
+ (BOOL)isLiquidGlassHostVersionSupported:(nullable NSString *)versionString;
@end

BOOL BSSInstallChatSyncStatus(BOOL (^syncEnabled)(void), BOOL (^glassEnabled)(void));

NS_ASSUME_NONNULL_END
