#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Persistent toggle for Auto-Forward Moments ("自动转圈"), defaults to NO.
BOOL MFIsAutoForwardEnabled(void);
void MFSetAutoForwardEnabled(BOOL enabled);

/// Unix timestamp (seconds) recorded when auto-forward was enabled.
NSTimeInterval MFAutoForwardEnabledSince(void);

/// Watched friends list: each dictionary contains @"username" and @"displayName".
NSArray<NSDictionary<NSString *, NSString *> *> *MFAutoForwardTargets(void);
void MFSetAutoForwardTargets(NSArray<NSDictionary<NSString *, NSString *> *> *targets);

/// Convenience helpers to add/remove individual targets while preserving per-target addedAt timestamps.
void MFAutoForwardAddTargets(NSArray<NSDictionary<NSString *, NSString *> *> *newTargets);
void MFAutoForwardRemoveTargetUsername(NSString *username);

/// Human-readable summary of watched targets for settings row detail text.
NSString *MFAutoForwardTargetSummary(void);

/// Lookup display name for a watched username (nil if not watched).
NSString * _Nullable MFAutoForwardDisplayNameForUsername(NSString * _Nullable username);

/// Per-target added timestamp (seconds), 0 if unknown.
NSTimeInterval MFAutoForwardAddedTimestampForUsername(NSString * _Nullable username);

/// Deduplication store for already-forwarded Moments item IDs.
BOOL MFAutoForwardHasForwardedItemID(NSString * _Nullable itemID);
void MFAutoForwardMarkForwardedItemID(NSString * _Nullable itemID);
NSUInteger MFAutoForwardForwardedCount(void);

/// Core eligibility decision for an incoming Moments item.
/// Only returns YES when enabled, author is watched (and not self), item has not been forwarded,
/// and createTime is newer than or equal to the cutoff timestamp (when createTime > 0).
BOOL MFAutoForwardShouldForwardItem(NSString * _Nullable itemID,
                                    NSString * _Nullable authorUsername,
                                    NSString * _Nullable selfUsername,
                                    NSTimeInterval createTime);

/// Human-readable status summary for diagnostics.
NSString *MFAutoForwardStatusSummary(void);

/// Reset helper for unit tests (uses an isolated NSUserDefaults suite when provided).
void MFAutoForwardSetDefaultsSuiteForTesting(NSUserDefaults * _Nullable defaults);

NS_ASSUME_NONNULL_END
