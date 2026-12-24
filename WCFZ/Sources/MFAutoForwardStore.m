#import "MFAutoForwardStore.h"
#import "MFDataExtractor.h"

static NSString * const kMFAutoEnabledKey = @"local.momentsforward.autoforward.enabled";
static NSString * const kMFAutoEnabledSinceKey = @"local.momentsforward.autoforward.enabledSince";
static NSString * const kMFAutoTargetsKey = @"local.momentsforward.autoforward.targets";
static NSString * const kMFAutoTargetTimestampsKey = @"local.momentsforward.autoforward.targetTimestamps";
static NSString * const kMFAutoForwardedIDsKey = @"local.momentsforward.autoforward.forwardedIDs";
static NSString * const kMFAutoTotalCountKey = @"local.momentsforward.autoforward.totalCount";
static const NSUInteger kMFMaxStoredForwardedIDs = 500;

static NSUserDefaults *gMFAutoDefaultsOverride = nil;

static NSUserDefaults *MFAutoDefaults(void) {
    return gMFAutoDefaultsOverride ?: NSUserDefaults.standardUserDefaults;
}

void MFAutoForwardSetDefaultsSuiteForTesting(NSUserDefaults * _Nullable defaults) {
    gMFAutoDefaultsOverride = defaults;
}

BOOL MFIsAutoForwardEnabled(void) {
    return [MFAutoDefaults() boolForKey:kMFAutoEnabledKey];
}

void MFSetAutoForwardEnabled(BOOL enabled) {
    NSUserDefaults *ud = MFAutoDefaults();
    BOOL prev = [ud boolForKey:kMFAutoEnabledKey];
    [ud setBool:enabled forKey:kMFAutoEnabledKey];
    if (enabled && (!prev || [ud doubleForKey:kMFAutoEnabledSinceKey] <= 0)) {
        NSTimeInterval now = floor([NSDate.date timeIntervalSince1970]);
        [ud setDouble:now forKey:kMFAutoEnabledSinceKey];
    }
    [ud synchronize];
    MFDiagnosticLog(@"AutoForward enabled=%d since=%.0f", enabled ? 1 : 0, [ud doubleForKey:kMFAutoEnabledSinceKey]);
}

NSTimeInterval MFAutoForwardEnabledSince(void) {
    return [MFAutoDefaults() doubleForKey:kMFAutoEnabledSinceKey];
}

NSArray<NSDictionary<NSString *, NSString *> *> *MFAutoForwardTargets(void) {
    id raw = [MFAutoDefaults() objectForKey:kMFAutoTargetsKey];
    if (![raw isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *clean = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id item in (NSArray *)raw) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *u = item[@"username"];
        if (![u isKindOfClass:NSString.class] || u.length == 0 || [seen containsObject:u]) continue;
        NSString *d = item[@"displayName"];
        if (![d isKindOfClass:NSString.class] || d.length == 0) d = u;
        [seen addObject:u];
        [clean addObject:@{@"username": u, @"displayName": d}];
    }
    return [clean copy];
}

void MFSetAutoForwardTargets(NSArray<NSDictionary<NSString *, NSString *> *> *targets) {
    NSUserDefaults *ud = MFAutoDefaults();
    NSDictionary *oldTsRaw = [ud dictionaryForKey:kMFAutoTargetTimestampsKey];
    NSMutableDictionary<NSString *, NSNumber *> *newTs = [NSMutableDictionary dictionary];
    NSTimeInterval now = floor([NSDate.date timeIntervalSince1970]);

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *clean = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id item in targets ?: @[]) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *u = item[@"username"];
        if (![u isKindOfClass:NSString.class] || u.length == 0 || [seen containsObject:u]) continue;
        NSString *d = item[@"displayName"];
        if (![d isKindOfClass:NSString.class] || d.length == 0) d = u;
        [seen addObject:u];
        [clean addObject:@{@"username": u, @"displayName": d}];
        NSNumber *existingTs = [oldTsRaw[u] isKindOfClass:NSNumber.class] ? oldTsRaw[u] : nil;
        newTs[u] = (existingTs && existingTs.doubleValue > 0) ? existingTs : @(now);
    }

    [ud setObject:clean forKey:kMFAutoTargetsKey];
    [ud setObject:newTs forKey:kMFAutoTargetTimestampsKey];
    [ud synchronize];
    MFDiagnosticLog(@"AutoForward targets updated count=%lu", (unsigned long)clean.count);
}

void MFAutoForwardAddTargets(NSArray<NSDictionary<NSString *, NSString *> *> *newTargets) {
    if (newTargets.count == 0) return;
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *merged = [MFAutoForwardTargets() mutableCopy];
    NSMutableDictionary<NSString *, NSNumber *> *indexByUser = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < merged.count; i++) {
        NSString *u = merged[i][@"username"];
        if (u.length > 0) indexByUser[u] = @(i);
    }
    for (NSDictionary<NSString *, NSString *> *item in newTargets) {
        NSString *u = item[@"username"];
        if (![u isKindOfClass:NSString.class] || u.length == 0) continue;
        NSString *d = item[@"displayName"];
        if (![d isKindOfClass:NSString.class] || d.length == 0) d = u;
        NSNumber *idx = indexByUser[u];
        if (idx) {
            merged[idx.unsignedIntegerValue] = @{@"username": u, @"displayName": d};
        } else {
            indexByUser[u] = @(merged.count);
            [merged addObject:@{@"username": u, @"displayName": d}];
        }
    }
    MFSetAutoForwardTargets(merged);
}

void MFAutoForwardRemoveTargetUsername(NSString *username) {
    if (username.length == 0) return;
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *next = [NSMutableArray array];
    for (NSDictionary<NSString *, NSString *> *item in MFAutoForwardTargets()) {
        if (![item[@"username"] isEqualToString:username]) {
            [next addObject:item];
        }
    }
    MFSetAutoForwardTargets(next);
}

NSString *MFAutoForwardTargetSummary(void) {
    NSArray<NSDictionary<NSString *, NSString *> *> *targets = MFAutoForwardTargets();
    if (targets.count == 0) return @"未选择";
    NSString *first = targets.firstObject[@"displayName"] ?: targets.firstObject[@"username"] ?: @"好友";
    if (targets.count == 1) return first;
    return [NSString stringWithFormat:@"%@ 等 %lu 人", first, (unsigned long)targets.count];
}

NSString * _Nullable MFAutoForwardDisplayNameForUsername(NSString * _Nullable username) {
    if (username.length == 0) return nil;
    for (NSDictionary<NSString *, NSString *> *item in MFAutoForwardTargets()) {
        if ([item[@"username"] isEqualToString:username]) {
            return item[@"displayName"] ?: username;
        }
    }
    return nil;
}

NSTimeInterval MFAutoForwardAddedTimestampForUsername(NSString * _Nullable username) {
    if (username.length == 0) return 0;
    NSDictionary *tsMap = [MFAutoDefaults() dictionaryForKey:kMFAutoTargetTimestampsKey];
    NSNumber *n = [tsMap[username] isKindOfClass:NSNumber.class] ? tsMap[username] : nil;
    return n ? n.doubleValue : 0;
}

BOOL MFAutoForwardHasForwardedItemID(NSString * _Nullable itemID) {
    if (itemID.length == 0) return NO;
    NSArray *ids = [MFAutoDefaults() arrayForKey:kMFAutoForwardedIDsKey];
    return [ids isKindOfClass:NSArray.class] && [ids containsObject:itemID];
}

void MFAutoForwardMarkForwardedItemID(NSString * _Nullable itemID) {
    if (itemID.length == 0) return;
    NSUserDefaults *ud = MFAutoDefaults();
    NSArray *existing = [ud arrayForKey:kMFAutoForwardedIDsKey];
    NSMutableArray<NSString *> *list = [existing isKindOfClass:NSArray.class] ? [existing mutableCopy] : [NSMutableArray array];
    if ([list containsObject:itemID]) return;
    [list addObject:itemID];
    if (list.count > kMFMaxStoredForwardedIDs) {
        NSRange drop = NSMakeRange(0, list.count - kMFMaxStoredForwardedIDs);
        [list removeObjectsInRange:drop];
    }
    [ud setObject:list forKey:kMFAutoForwardedIDsKey];
    NSInteger total = [ud integerForKey:kMFAutoTotalCountKey] + 1;
    [ud setInteger:total forKey:kMFAutoTotalCountKey];
    [ud synchronize];
}

NSUInteger MFAutoForwardForwardedCount(void) {
    NSInteger total = [MFAutoDefaults() integerForKey:kMFAutoTotalCountKey];
    return total > 0 ? (NSUInteger)total : 0;
}

BOOL MFAutoForwardShouldForwardItem(NSString * _Nullable itemID,
                                    NSString * _Nullable authorUsername,
                                    NSString * _Nullable selfUsername,
                                    NSTimeInterval createTime) {
    if (!MFIsAutoForwardEnabled()) return NO;
    if (itemID.length == 0 || authorUsername.length == 0) return NO;
    if (selfUsername.length > 0 && [authorUsername isEqualToString:selfUsername]) return NO;
    if (MFAutoForwardDisplayNameForUsername(authorUsername) == nil) return NO;
    if (MFAutoForwardHasForwardedItemID(itemID)) return NO;

    NSTimeInterval enabledSince = MFAutoForwardEnabledSince();
    NSTimeInterval addedAt = MFAutoForwardAddedTimestampForUsername(authorUsername);
    NSTimeInterval cutoff = MAX(enabledSince, addedAt);
    if (createTime > 0 && cutoff > 0 && createTime < cutoff) {
        return NO;
    }
    return YES;
}

NSString *MFAutoForwardStatusSummary(void) {
    if (!MFIsAutoForwardEnabled()) {
        return @"已关闭";
    }
    NSUInteger targets = MFAutoForwardTargets().count;
    NSUInteger done = MFAutoForwardForwardedCount();
    return [NSString stringWithFormat:@"已开启 · 跟转 %lu 人 · 已自动发表 %lu 条",
            (unsigned long)targets, (unsigned long)done];
}
