#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Install native Moments menu hooks (operate bar + long-press menus) and compose handlers.
/// Safe to call multiple times; each hook is installed at most once.
void MFInstallMomentsForwardHooks(void);

/// Forward a WCDataItem directly into WeChat's native Moments compose/edit page.
BOOL MFOpenNativeComposeForDataItem(id _Nullable dataItem);

/// Human-readable hook status summary shown on the plugin settings page.
NSString *MFCurrentHookStatusSummary(void);

NS_ASSUME_NONNULL_END
