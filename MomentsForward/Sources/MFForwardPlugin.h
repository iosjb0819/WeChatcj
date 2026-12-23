#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Install native Moments menu hooks and compose-page forwarding handlers.
/// Safe to call multiple times; each hook is installed at most once.
void MFInstallMomentsForwardHooks(void);

/// Forward a WCDataItem directly into WeChat's native Moments compose/edit page.
BOOL MFOpenNativeComposeForDataItem(id _Nullable dataItem);

NS_ASSUME_NONNULL_END
