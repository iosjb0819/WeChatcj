#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Install native Moments menu hooks (operate bar + long-press menus), compose handlers,
/// and the foreground auto-forward scheduler. Safe to call multiple times.
void MFInstallMomentsForwardHooks(void);

/// Forward a WCDataItem directly into WeChat's native Moments compose/edit page.
BOOL MFOpenNativeComposeForDataItem(id _Nullable dataItem);

/// Human-readable hook status summary shown on the plugin settings page.
NSString *MFCurrentHookStatusSummary(void);

/// Create the native WeChat-styled watched-friends management controller
/// (uses WeChat's native MultiSelectContactsViewController to pick friends).
UIViewController *MFCreateAutoForwardTargetsViewController(void);

/// Refresh or stop the foreground periodic auto-forward timer after toggle/target changes.
void MFAutoForwardRefreshSchedule(void);

NS_ASSUME_NONNULL_END
