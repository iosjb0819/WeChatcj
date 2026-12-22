#import "BSChatSyncStatus.h"
#import "BSSettings.h"
#import <TargetConditionals.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>
#if TARGET_OS_IPHONE
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#endif

static id BSCSGetObject(id target, NSString *name) {
    if (!target || !name.length) return nil;
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![target respondsToSelector:sel]) return nil;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
        return ((id (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static BOOL BSCSGetBool(id target, NSString *name, BOOL *known) {
    if (known) *known = NO;
    if (!target || !name.length) return NO;
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2) return NO;
        if (strcmp(sig.methodReturnType, @encode(BOOL)) && strcmp(sig.methodReturnType, "c")) return NO;
        if (known) *known = YES;
        return ((BOOL (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (__unused NSException *e) {
        if (known) *known = NO;
        return NO;
    }
}

static double BSCSGetDouble(id target, NSString *name, BOOL *known) {
    if (known) *known = NO;
    if (!target || !name.length) return 0.0;
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![target respondsToSelector:sel]) return 0.0;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2) return 0.0;
        const char *ret = sig.methodReturnType;
        if (!strcmp(ret, @encode(double))) {
            if (known) *known = YES;
            return ((double (*)(id, SEL))objc_msgSend)(target, sel);
        }
        if (!strcmp(ret, @encode(float))) {
            if (known) *known = YES;
            return (double)((float (*)(id, SEL))objc_msgSend)(target, sel);
        }
        return 0.0;
    } @catch (__unused NSException *e) {
        if (known) *known = NO;
        return 0.0;
    }
}

static BOOL BSCSContainsAny(NSString *text, NSArray<NSString *> *tokens) {
    for (NSString *token in tokens) {
        if ([text rangeOfString:token options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static BOOL BSCSIsMainFrameController(id obj) {
    if (!obj) return NO;
    NSString *name = NSStringFromClass([obj class]) ?: @"";
    return [name isEqualToString:@"NewMainFrameViewController"] ||
           [name isEqualToString:@"MainFrameViewController"] ||
           [name containsString:@"MainFrameViewController"];
}

static NSString *BSCSExtractTextFromNode(id node) {
    for (NSString *getter in @[@"text", @"title", @"m_nsTitle"]) {
        id raw = BSCSGetObject(node, getter);
        if ([raw isKindOfClass:NSString.class]) {
            NSString *trimmed = [(NSString *)raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (trimmed.length > 0) return trimmed;
        }
    }
    id attrText = BSCSGetObject(node, @"attributedText");
    if ([attrText isKindOfClass:NSAttributedString.class]) {
        NSString *trimmed = [[(NSAttributedString *)attrText string] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length > 0) return trimmed;
    }
    return nil;
}

static double BSCSFontPointSizeForNode(id node) {
    id font = BSCSGetObject(node, @"font");
    if (font) {
        BOOL known = NO;
        double pt = BSCSGetDouble(font, @"pointSize", &known);
        if (known && pt > 0.0) return pt;
    }
    BOOL directKnown = NO;
    double directPt = BSCSGetDouble(node, @"fontPointSize", &directKnown);
    if (directKnown && directPt > 0.0) return directPt;
    return 0.0;
}

static BSSChatSyncState BSCSStateFromViewTree(id rootView) {
    if (!rootView) return BSSChatSyncStateIdle;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:rootView];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 28) {
        id node = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;

        BOOL hiddenKnown = NO;
        BOOL isHidden = BSCSGetBool(node, @"isHidden", &hiddenKnown);
        if (hiddenKnown && isHidden) continue;

#if TARGET_OS_IPHONE
        if ([node isKindOfClass:UIView.class] && ((UIView *)node).alpha <= 0.01) continue;
#endif

        NSString *text = BSCSExtractTextFromNode(node);
        if (text.length > 0) {
            BSSChatSyncState st = [BSSChatSyncStatus stateFromTitleText:text];
            if (st != BSSChatSyncStateIdle) return st;
        }
        id titleLabel = BSCSGetObject(node, @"titleLabel");
        if (titleLabel && titleLabel != node) {
            [queue addObject:titleLabel];
        }
        id subviews = BSCSGetObject(node, @"subviews");
        if ([subviews isKindOfClass:NSArray.class]) {
            for (id child in (NSArray *)subviews) {
                if (child) [queue addObject:child];
            }
        }
    }
    return BSSChatSyncStateIdle;
}

static NSString *BSCSPrimaryTitleFromViewTree(id rootView) {
    if (!rootView) return nil;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:rootView];
    NSUInteger visited = 0;
    NSString *bestText = nil;
    double bestFontSize = -1.0;

    while (queue.count > 0 && visited < 28) {
        id node = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;

        BOOL hiddenKnown = NO;
        BOOL isHidden = BSCSGetBool(node, @"isHidden", &hiddenKnown);
        if (hiddenKnown && isHidden) continue;

#if TARGET_OS_IPHONE
        if ([node isKindOfClass:UIView.class] && ((UIView *)node).alpha <= 0.01) continue;
#endif

        NSString *text = BSCSExtractTextFromNode(node);
        if (text.length > 0 && [BSSChatSyncStatus stateFromTitleText:text] == BSSChatSyncStateIdle) {
            double pt = BSCSFontPointSizeForNode(node);
            if (!bestText || pt > bestFontSize) {
                bestText = text;
                bestFontSize = pt;
            }
        }
        id titleLabel = BSCSGetObject(node, @"titleLabel");
        if (titleLabel && titleLabel != node) {
            [queue addObject:titleLabel];
        }
        id subviews = BSCSGetObject(node, @"subviews");
        if ([subviews isKindOfClass:NSArray.class]) {
            for (id child in (NSArray *)subviews) {
                if (child) [queue addObject:child];
            }
        }
    }
    return bestText;
}

@implementation BSSChatSyncStatus

+ (BSSChatSyncState)stateFromTitleText:(nullable NSString *)text {
    if (![text isKindOfClass:NSString.class] || text.length == 0) return BSSChatSyncStateIdle;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return BSSChatSyncStateIdle;

    if (BSCSContainsAny(trimmed, @[@"收取中", @"接收中", @"正在收取", @"receiving"])) {
        return BSSChatSyncStateReceiving;
    }
    if (BSCSContainsAny(trimmed, @[@"连接中", @"連線中", @"正在连接", @"正在連線", @"connecting"])) {
        return BSSChatSyncStateConnecting;
    }
    if (BSCSContainsAny(trimmed, @[@"未连接", @"未連線", @"网络未连接", @"網路未連線", @"当前网络不可用", @"disconnected", @"not connected"])) {
        return BSSChatSyncStateDisconnected;
    }
    return BSSChatSyncStateIdle;
}

+ (nullable NSString *)displayTextForState:(BSSChatSyncState)state {
    switch (state) {
        case BSSChatSyncStateReceiving: return @"收取中";
        case BSSChatSyncStateConnecting: return @"连接中";
        case BSSChatSyncStateDisconnected: return @"未连接";
        case BSSChatSyncStateIdle:
        default:
            return nil;
    }
}

+ (BOOL)showsSpinnerForState:(BSSChatSyncState)state {
    return state == BSSChatSyncStateReceiving || state == BSSChatSyncStateConnecting;
}

+ (BOOL)isLiquidGlassHostVersionSupported:(nullable NSString *)versionString {
    if (![versionString isKindOfClass:NSString.class] || versionString.length == 0) return NO;
    NSArray<NSString *> *parts = [versionString componentsSeparatedByString:@"."];
    if (parts.count < 3) return NO;
    NSInteger nums[3] = {0, 0, 0};
    for (int i = 0; i < 3; i++) {
        NSString *p = parts[i];
        if (p.length == 0) return NO;
        NSScanner *scanner = [NSScanner scannerWithString:p];
        NSInteger val = -1;
        if (![scanner scanInteger:&val] || !scanner.isAtEnd || val < 0) return NO;
        nums[i] = val;
    }
    if (nums[0] > 8) return YES;
    if (nums[0] < 8) return NO;
    if (nums[1] > 0) return YES;
    if (nums[1] < 0) return NO;
    return nums[2] >= 80;
}

+ (BSSChatSyncState)stateFromMainController:(nullable id)controller sourceUsed:(NSString * _Nullable * _Nullable)sourceUsed {
    if (sourceUsed) *sourceUsed = nil;
    if (!controller) return BSSChatSyncStateIdle;

    id navItem = BSCSGetObject(controller, @"navigationItem");
    id navTitleView = BSCSGetObject(navItem, @"titleView");
    if (navTitleView) {
        BSSChatSyncState st = BSCSStateFromViewTree(navTitleView);
        if (st != BSSChatSyncStateIdle) {
            if (sourceUsed) *sourceUsed = @"nav.titleView";
            return st;
        }
    }

    for (NSString *getter in @[@"getTitleView", @"m_titleView"]) {
        id altTitleView = BSCSGetObject(controller, getter);
        if (altTitleView && altTitleView != navTitleView) {
            BSSChatSyncState st = BSCSStateFromViewTree(altTitleView);
            if (st != BSSChatSyncStateIdle) {
                if (sourceUsed) *sourceUsed = [@"vc." stringByAppendingString:getter];
                return st;
            }
        }
    }

    id navTitle = BSCSGetObject(navItem, @"title");
    if ([navTitle isKindOfClass:NSString.class]) {
        BSSChatSyncState st = [self stateFromTitleText:(NSString *)navTitle];
        if (st != BSSChatSyncStateIdle) {
            if (sourceUsed) *sourceUsed = @"nav.title";
            return st;
        }
    }

    for (NSString *getter in @[@"title", @"getMainFrameTitle", @"m_nsTitle"]) {
        id raw = BSCSGetObject(controller, getter);
        if ([raw isKindOfClass:NSString.class]) {
            BSSChatSyncState st = [self stateFromTitleText:(NSString *)raw];
            if (st != BSSChatSyncStateIdle) {
                if (sourceUsed) *sourceUsed = [@"vc." stringByAppendingString:getter];
                return st;
            }
        }
    }

    return BSSChatSyncStateIdle;
}

+ (nullable NSString *)primaryTitleFromController:(nullable id)controller {
    if (!controller) return nil;
    id navItem = BSCSGetObject(controller, @"navigationItem");
    id navTitleView = BSCSGetObject(navItem, @"titleView");
    if (navTitleView) {
        NSString *found = BSCSPrimaryTitleFromViewTree(navTitleView);
        if (found.length > 0) return found;
    }
    for (NSString *getter in @[@"getTitleView", @"m_titleView"]) {
        id altTitleView = BSCSGetObject(controller, getter);
        if (altTitleView && altTitleView != navTitleView) {
            NSString *found = BSCSPrimaryTitleFromViewTree(altTitleView);
            if (found.length > 0) return found;
        }
    }
    for (id candidate in @[BSCSGetObject(navItem, @"title") ?: NSNull.null,
                           BSCSGetObject(controller, @"title") ?: NSNull.null]) {
        if ([candidate isKindOfClass:NSString.class]) {
            NSString *trimmed = [(NSString *)candidate stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (trimmed.length > 0 && [self stateFromTitleText:trimmed] == BSSChatSyncStateIdle) {
                return trimmed;
            }
        }
    }
    return nil;
}

+ (nullable id)findMainControllerFromChatController:(nullable id)chatController {
    if (!chatController) return nil;
    id nav = BSCSGetObject(chatController, @"navigationController");
    id stack = BSCSGetObject(nav, @"viewControllers");
    if ([stack isKindOfClass:NSArray.class]) {
        for (id vc in (NSArray *)stack) {
            if (BSCSIsMainFrameController(vc)) return vc;
        }
    }
    id tab = BSCSGetObject(chatController, @"tabBarController") ?: BSCSGetObject(nav, @"tabBarController");
    id tabs = BSCSGetObject(tab, @"viewControllers");
    if ([tabs isKindOfClass:NSArray.class]) {
        for (id tabVC in (NSArray *)tabs) {
            if (BSCSIsMainFrameController(tabVC)) return tabVC;
            id tabStack = BSCSGetObject(tabVC, @"viewControllers");
            if ([tabStack isKindOfClass:NSArray.class]) {
                for (id child in (NSArray *)tabStack) {
                    if (BSCSIsMainFrameController(child)) return child;
                }
            }
        }
    }
    return nil;
}

@end

#if TARGET_OS_IPHONE

static BOOL (^chatSyncStatusEnabled)(void);
static BOOL (^chatTitleGlassEnabled)(void);
static const void *chatSyncBindingKey = &chatSyncBindingKey;
static __weak UIViewController *BSCSWeakMainController = nil;
static NSHashTable<id> *BSCSLiveBindings = nil;
static BOOL BSCSRefreshScheduled = NO;
static BOOL BSCSLoggedNativeSpinner = NO;
static BOOL BSCSLoggedGlassStatus = NO;

static UIColor *BSCSSecondaryLabelColor(void) {
    id color = BSCSGetObject(NSClassFromString(@"WCColor"), @"secondaryLabelColor");
    return [color isKindOfClass:UIColor.class] ? color : UIColor.secondaryLabelColor;
}

static BOOL BSCSRuntimeSupportsNativeLiquidGlass(void) {
    NSString *hostVer = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
    if (![BSSChatSyncStatus isLiquidGlassHostVersionSupported:hostVer]) return NO;
    return NSClassFromString(@"UIGlassEffect") != nil;
}

// Strict 100% native iOS 26/27 UIGlassEffect — no fake blur fallback on older systems/WeChat.
static UIVisualEffect *BSCSCreateNativeLiquidGlassEffect(void) {
    if (!BSCSRuntimeSupportsNativeLiquidGlass()) return nil;
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (!glassClass) return nil;

    id effect = nil;
    SEL styleSel = NSSelectorFromString(@"effectWithStyle:");
    if ([glassClass respondsToSelector:styleSel]) {
        NSMethodSignature *sig = [glassClass methodSignatureForSelector:styleSel];
        if (sig && sig.numberOfArguments == 3 && sig.methodReturnType[0] == '@') {
            @try {
                // 0 == UIGlassEffectStyleRegular (matches native Liquid Glass nav pills)
                effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassClass, styleSel, 0);
            } @catch (__unused NSException *e) {
                effect = nil;
            }
        }
    }
    if (!effect) {
        SEL plainSel = NSSelectorFromString(@"effect");
        if ([glassClass respondsToSelector:plainSel]) {
            @try {
                effect = ((id (*)(id, SEL))objc_msgSend)(glassClass, plainSel);
            } @catch (__unused NSException *e) {
                effect = nil;
            }
        }
    }
    if (!effect) {
        @try {
            effect = [[glassClass alloc] init];
        } @catch (__unused NSException *e) {
            effect = nil;
        }
    }
    if (![effect isKindOfClass:UIVisualEffect.class]) return nil;

    SEL interactiveSel = NSSelectorFromString(@"setInteractive:");
    if ([effect respondsToSelector:interactiveSel]) {
        NSMethodSignature *sig = [effect methodSignatureForSelector:interactiveSel];
        if (sig && sig.numberOfArguments == 3 && !strcmp(sig.methodReturnType, "v")) {
            @try {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactiveSel, YES);
            } @catch (__unused NSException *e) {}
        }
    }
    return (UIVisualEffect *)effect;
}

static BOOL BSCSLooksLikeMemberCountText(NSString *txt) {
    if (txt.length < 3 || txt.length > 14) return NO;
    BOOL parens = ([txt hasPrefix:@"("] && [txt hasSuffix:@")"]) ||
                  ([txt hasPrefix:@"（"] && [txt hasSuffix:@"）"]);
    if (!parens) return NO;
    return [txt rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound;
}

static NSString *BSCSTruncateTextTightToFitWidth(NSString *text, UIFont *font, CGFloat maxWidth, CGFloat *outWidth) {
    if (!text.length || !font) {
        if (outWidth) *outWidth = 0.0;
        return @"";
    }
    NSDictionary *attrs = @{NSFontAttributeName: font};
    CGFloat fullW = ceil([text sizeWithAttributes:attrs].width);
    if (fullW <= maxWidth) {
        if (outWidth) *outWidth = fullW;
        return text;
    }
    NSString *ellipsis = @"...";
    CGFloat ellipsisW = ceil([ellipsis sizeWithAttributes:attrs].width);
    if (maxWidth <= ellipsisW) {
        if (outWidth) *outWidth = ellipsisW;
        return ellipsis;
    }
    NSMutableArray<NSNumber *> *ends = [NSMutableArray array];
    NSUInteger idx = 0;
    while (idx < text.length) {
        NSRange r = [text rangeOfComposedCharacterSequenceAtIndex:idx];
        idx = NSMaxRange(r);
        [ends addObject:@(idx)];
    }
    NSInteger lo = 0;
    NSInteger hi = (NSInteger)ends.count - 1;
    NSString *bestStr = ellipsis;
    CGFloat bestW = ellipsisW;
    while (lo <= hi) {
        NSInteger mid = (lo + hi) / 2;
        NSUInteger cutLen = ends[mid].unsignedIntegerValue;
        NSString *candidate = [[text substringToIndex:cutLen] stringByAppendingString:ellipsis];
        CGFloat w = ceil([candidate sizeWithAttributes:attrs].width);
        if (w <= maxWidth) {
            bestStr = candidate;
            bestW = w;
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    if (outWidth) *outWidth = bestW;
    return bestStr;
}

static UILabel *BSCSFindPrimaryNameLabelInView(UIView *rootView, UIView *ignoreSubtree, NSMapTable<UIView *, NSNumber *> *knownHiddenViews) {
    if (![rootView isKindOfClass:UIView.class]) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    NSUInteger visited = 0;
    UILabel *bestLabel = nil;
    CGFloat bestFontSize = -1.0;
    UILabel *fallbackCountLabel = nil;

    while (queue.count > 0 && visited < 36) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if (v == ignoreSubtree || v.hidden) continue;
        BOOL managedHidden = (knownHiddenViews && [knownHiddenViews objectForKey:v] != nil);
        if (v.alpha <= 0.01 && !managedHidden) continue;
        if ([v isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)v;
            NSString *rawText = label.text.length > 0 ? label.text : label.attributedText.string;
            NSString *txt = [rawText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (txt.length > 0 && [BSSChatSyncStatus stateFromTitleText:txt] == BSSChatSyncStateIdle) {
                if (BSCSLooksLikeMemberCountText(txt)) {
                    if (!fallbackCountLabel) fallbackCountLabel = label;
                } else {
                    CGFloat pt = label.font ? label.font.pointSize : 0.0;
                    if (!bestLabel || pt > bestFontSize) {
                        bestLabel = label;
                        bestFontSize = pt;
                    }
                }
            }
        }
        for (UIView *child in v.subviews) {
            [queue addObject:child];
        }
    }
    return bestLabel ?: fallbackCountLabel;
}

static void BSCSCollectSameRowCompanions(UIView *titleView,
                                         UIView *ignoreSubtree,
                                         UILabel *nameLabel,
                                         NSMapTable<UIView *, NSNumber *> *knownHiddenViews,
                                         UILabel **outCountLabel,
                                         UIImageView **outIconView,
                                         NSMutableArray<UIView *> *outRowViews) {
    if (outCountLabel) *outCountLabel = nil;
    if (outIconView) *outIconView = nil;
    if (!titleView || !nameLabel) return;

    CGRect nameRect = [nameLabel convertRect:nameLabel.bounds toView:titleView];
    CGFloat nameMidY = CGRectGetMidY(nameRect);
    CGFloat rowTol = MAX(14.0, nameRect.size.height * 0.85);

    UILabel *bestCountLabel = nil;
    UIImageView *bestIconView = nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:titleView];
    NSUInteger visited = 0;

    while (queue.count > 0 && visited < 48) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if (v == titleView) {
            for (UIView *child in v.subviews) [queue addObject:child];
            continue;
        }
        if (v == ignoreSubtree || v == nameLabel || v.hidden) continue;
        BOOL managedHidden = (knownHiddenViews && [knownHiddenViews objectForKey:v] != nil);
        if (v.alpha <= 0.01 && !managedHidden) continue;

        CGRect r = [v convertRect:v.bounds toView:titleView];
        BOOL sameRow = (r.size.height > 1.0 && fabs(CGRectGetMidY(r) - nameMidY) <= rowTol);

        if (sameRow && [v isKindOfClass:UILabel.class]) {
            UILabel *lbl = (UILabel *)v;
            NSString *raw = lbl.text.length > 0 ? lbl.text : lbl.attributedText.string;
            NSString *txt = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (txt.length > 0 && [BSSChatSyncStatus stateFromTitleText:txt] == BSSChatSyncStateIdle) {
                [outRowViews addObject:lbl];
                if (!bestCountLabel || BSCSLooksLikeMemberCountText(txt)) {
                    bestCountLabel = lbl;
                }
            }
        } else if (sameRow && [v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            if (iv.image && r.size.width >= 8.0 && r.size.width <= 26.0 && r.size.height >= 8.0 && r.size.height <= 26.0) {
                [outRowViews addObject:iv];
                if (!bestIconView) bestIconView = iv;
            }
        }

        for (UIView *child in v.subviews) {
            [queue addObject:child];
        }
    }

    if (outCountLabel) *outCountLabel = bestCountLabel;
    if (outIconView) *outIconView = bestIconView;
}

typedef struct {
    CGFloat leftMaxX;
    CGFloat rightMinX;
    CGFloat pillHeight;
    CGFloat pillMidY;
} BSCSNavBarSidePillMetrics;

static BSCSNavBarSidePillMetrics BSCSMeasureNavBarSidePills(UINavigationBar *navBar, UIView *titleView, UIView *ignoreView1, UIView *ignoreView2, NSUInteger rightItemCount) {
    CGFloat navW = navBar.bounds.size.width;
    CGFloat fallbackRightInset = (rightItemCount >= 2) ? 124.0 : ((rightItemCount == 1) ? 64.0 : 16.0);
    BSCSNavBarSidePillMetrics m;
    m.leftMaxX = 60.0;
    m.rightMinX = MAX(navW - fallbackRightInset, 120.0);
    m.pillHeight = 44.0;
    m.pillMidY = CGRectGetMidY(navBar.bounds);

    if (!navBar || navW < 200.0) return m;

    BOOL foundLeft = NO;
    BOOL foundRight = NO;
    CGFloat measuredLeftMaxX = 0.0;
    CGFloat measuredRightMinX = navW;

    // Prefer genuine glass / rounded pill subviews for exact height & centerline.
    CGFloat glassHeightSum = 0.0;
    CGFloat glassMidYSum = 0.0;
    NSInteger glassCount = 0;
    CGFloat anyHeightSum = 0.0;
    CGFloat anyMidYSum = 0.0;
    NSInteger anyCount = 0;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:navBar.subviews];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 120) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;

        if (v.hidden || v.alpha <= 0.01) continue;
        if (v == titleView || (titleView && [v isDescendantOfView:titleView])) continue;
        if (v == ignoreView1 || (ignoreView1 && [v isDescendantOfView:ignoreView1])) continue;
        if (v == ignoreView2 || (ignoreView2 && [v isDescendantOfView:ignoreView2])) continue;

        CGRect r = [v convertRect:v.bounds toView:navBar];
        BOOL reasonablePillSize = (r.size.height >= 36.0 && r.size.height <= 52.0 && r.size.width >= 34.0 && r.size.width <= navW * 0.42);
        if (reasonablePillSize) {
            BOOL isLeft = (CGRectGetMinX(r) >= -2.0 && CGRectGetMaxX(r) <= navW * 0.42 && CGRectGetMidX(r) < navW * 0.35);
            BOOL isRight = (CGRectGetMinX(r) >= navW * 0.58 && CGRectGetMaxX(r) <= navW + 2.0 && CGRectGetMidX(r) > navW * 0.65);
            if (isLeft || isRight) {
                if (isLeft) {
                    foundLeft = YES;
                    if (CGRectGetMaxX(r) > measuredLeftMaxX) measuredLeftMaxX = CGRectGetMaxX(r);
                } else {
                    foundRight = YES;
                    if (CGRectGetMinX(r) < measuredRightMinX) measuredRightMinX = CGRectGetMinX(r);
                }
                BOOL isGlassOrRounded = [v isKindOfClass:UIVisualEffectView.class] || (v.layer.cornerRadius >= 16.0);
                if (isGlassOrRounded) {
                    glassHeightSum += r.size.height;
                    glassMidYSum += CGRectGetMidY(r);
                    glassCount++;
                } else {
                    anyHeightSum += r.size.height;
                    anyMidYSum += CGRectGetMidY(r);
                    anyCount++;
                }
            }
        }
        for (UIView *child in v.subviews) {
            [queue addObject:child];
        }
    }

    if (foundLeft && measuredLeftMaxX >= 36.0 && measuredLeftMaxX <= navW * 0.42) {
        m.leftMaxX = measuredLeftMaxX;
    }
    if (foundRight && measuredRightMinX >= navW * 0.55 && measuredRightMinX <= navW - 36.0) {
        m.rightMinX = measuredRightMinX;
    }
    if (glassCount > 0) {
        m.pillHeight = round(glassHeightSum / glassCount);
        m.pillMidY = glassMidYSum / glassCount;
    } else if (anyCount > 0) {
        m.pillHeight = round(anyHeightSum / anyCount);
        m.pillMidY = anyMidYSum / anyCount;
    }
    m.pillHeight = MIN(48.0, MAX(42.0, m.pillHeight));
    return m;
}

// Cache settled side-pill metrics per (navWidth, rightItemCount) so push/pop transitions NEVER
// measure moving or outgoing buttons from the previous page (root cause of the 3-step jitter).
static NSMutableDictionary<NSString *, NSValue *> *BSCSCachedSideMetrics = nil;

static BSCSNavBarSidePillMetrics BSCSResolveStableSidePillMetrics(UINavigationBar *navBar,
                                                                  UIView *titleView,
                                                                  UIView *ignoreView1,
                                                                  UIView *ignoreView2,
                                                                  NSUInteger rightItemCount,
                                                                  BOOL inTransition) {
    CGFloat navW = navBar.bounds.size.width;
    NSUInteger bucket = (rightItemCount >= 2) ? 2 : rightItemCount;
    NSString *key = [NSString stringWithFormat:@"%.0f_%lu", round(navW), (unsigned long)bucket];
    if (!BSCSCachedSideMetrics) BSCSCachedSideMetrics = [NSMutableDictionary dictionary];

    if (inTransition) {
        NSValue *cached = BSCSCachedSideMetrics[key];
        if (cached) {
            BSCSNavBarSidePillMetrics m;
            [cached getValue:&m];
            return m;
        }
        CGFloat fallbackRightInset = (rightItemCount >= 2) ? 120.0 : ((rightItemCount == 1) ? 62.0 : 16.0);
        BSCSNavBarSidePillMetrics m;
        m.leftMaxX = 60.0;
        m.rightMinX = MAX(navW - fallbackRightInset, 120.0);
        m.pillHeight = 44.0;
        m.pillMidY = CGRectGetMidY(navBar.bounds);
        return m;
    }

    BSCSNavBarSidePillMetrics measured = BSCSMeasureNavBarSidePills(navBar, titleView, ignoreView1, ignoreView2, rightItemCount);
    BSCSCachedSideMetrics[key] = [NSValue valueWithBytes:&measured objCType:@encode(BSCSNavBarSidePillMetrics)];
    return measured;
}

static UIView *BSCSFindNativeSpinnerInView(UIView *rootView) {
    if (![rootView isKindOfClass:UIView.class]) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    NSUInteger visited = 0;
    UIView *imageCandidate = nil;
    UIView *customCandidate = nil;

    while (queue.count > 0 && visited < 28) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if (v.hidden || v.alpha <= 0.01) continue;
        if ([v isKindOfClass:UIActivityIndicatorView.class]) {
            return v;
        }
        if ([v isKindOfClass:UIImageView.class]) {
            UIImageView *iv = (UIImageView *)v;
            CGSize sz = iv.bounds.size;
            BOOL smallSquare = sz.width >= 6.0 && sz.width <= 32.0 && sz.height >= 6.0 && sz.height <= 32.0;
            if ((iv.image || iv.animationImages.count > 0) && smallSquare && !imageCandidate) {
                imageCandidate = iv;
            }
        } else if (![v isKindOfClass:UILabel.class]) {
            NSString *clsName = NSStringFromClass(v.class) ?: @"";
            if (BSCSContainsAny(clsName, @[@"loading", @"spinner", @"activityindicator", @"refresh"]) &&
                ([v respondsToSelector:@selector(startAnimating)] || [v respondsToSelector:NSSelectorFromString(@"startLoading")])) {
                if (!customCandidate) customCandidate = v;
            }
        }
        for (UIView *child in v.subviews) {
            [queue addObject:child];
        }
    }
    return imageCandidate ?: customCandidate;
}

static UIView *BSCSFindNativeSpinnerFromMainController(UIViewController *mainVC) {
    if (!mainVC) return nil;
    UIView *tv = mainVC.navigationItem.titleView;
    UIView *found = BSCSFindNativeSpinnerInView(tv);
    if (found) return found;
    for (NSString *getter in @[@"getTitleView", @"m_titleView"]) {
        id alt = BSCSGetObject(mainVC, getter);
        if ([alt isKindOfClass:UIView.class] && alt != tv) {
            found = BSCSFindNativeSpinnerInView((UIView *)alt);
            if (found) return found;
        }
    }
    return nil;
}

// Fallback minimal ring spinner if native spinner view isn't exposed on main screen.
@interface BSSWeChatSpinnerView : UIView
@property(nonatomic, strong) CAShapeLayer *trackLayer;
@property(nonatomic, strong) CAShapeLayer *arcLayer;
@property(nonatomic, strong) UIColor *ringColor;
- (void)startAnimating;
- (void)stopAnimating;
@end

@implementation BSSWeChatSpinnerView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;

        CAShapeLayer *track = [CAShapeLayer layer];
        track.fillColor = UIColor.clearColor.CGColor;
        track.lineWidth = 1.35;
        [self.layer addSublayer:track];
        _trackLayer = track;

        CAShapeLayer *arc = [CAShapeLayer layer];
        arc.fillColor = UIColor.clearColor.CGColor;
        arc.lineWidth = 1.35;
        arc.lineCap = kCALineCapRound;
        arc.strokeStart = 0.0;
        arc.strokeEnd = 0.72;
        [self.layer addSublayer:arc];
        _arcLayer = arc;

        _ringColor = BSCSSecondaryLabelColor();
        [self updateColors];
    }
    return self;
}

- (void)setRingColor:(UIColor *)ringColor {
    _ringColor = ringColor ?: BSCSSecondaryLabelColor();
    [self updateColors];
}

- (void)updateColors {
    UIColor *resolved = [self.ringColor resolvedColorWithTraitCollection:self.traitCollection];
    self.trackLayer.strokeColor = [resolved colorWithAlphaComponent:0.22].CGColor;
    self.arcLayer.strokeColor = resolved.CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    CGFloat radius = MAX(2.0, (MIN(bounds.size.width, bounds.size.height) - 1.6) / 2.0);
    CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:center
                                                        radius:radius
                                                    startAngle:(CGFloat)(-M_PI_2)
                                                      endAngle:(CGFloat)(M_PI_2 * 3.0)
                                                     clockwise:YES];
    self.trackLayer.frame = bounds;
    self.trackLayer.path = path.CGPath;
    self.arcLayer.frame = bounds;
    self.arcLayer.path = path.CGPath;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self updateColors];
    }
}

- (void)startAnimating {
    self.hidden = NO;
    if (![self.arcLayer animationForKey:@"bss.spin"]) {
        CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        spin.fromValue = @(0.0);
        spin.toValue = @(M_PI * 2.0);
        spin.duration = 0.85;
        spin.repeatCount = HUGE_VALF;
        spin.removedOnCompletion = NO;
        [self.arcLayer addAnimation:spin forKey:@"bss.spin"];
    }
}

- (void)stopAnimating {
    [self.arcLayer removeAnimationForKey:@"bss.spin"];
    self.hidden = YES;
}

@end

@interface BSSSyncSubtitleView : UIView
@property(nonatomic, strong) UIView *spinnerHost;
@property(nonatomic, strong) BSSWeChatSpinnerView *fallbackSpinner;
@property(nonatomic, strong, nullable) UIImageView *clonedImageSpinner;
@property(nonatomic, strong, nullable) UIActivityIndicatorView *nativeActivitySpinner;
@property(nonatomic, copy, nullable) NSString *clonedSpinnerKind;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic) BOOL spinnerVisible;
- (void)syncNativeSpinnerFromMainController:(nullable UIViewController *)mainVC;
- (void)applyState:(BSSChatSyncState)state;
- (void)stopSpinner;
@end

@implementation BSSSyncSubtitleView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;

        UIView *spinnerHost = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 11.5, 11.5)];
        spinnerHost.backgroundColor = UIColor.clearColor;
        spinnerHost.userInteractionEnabled = NO;
        [self addSubview:spinnerHost];
        _spinnerHost = spinnerHost;

        BSSWeChatSpinnerView *fallback = [[BSSWeChatSpinnerView alloc] initWithFrame:spinnerHost.bounds];
        fallback.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [spinnerHost addSubview:fallback];
        _fallbackSpinner = fallback;

        UILabel *statusLabel = [UILabel new];
        statusLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        statusLabel.textAlignment = NSTextAlignmentCenter;
        statusLabel.numberOfLines = 1;
        [self addSubview:statusLabel];
        _statusLabel = statusLabel;

        [self applyThemeColors];
    }
    return self;
}

- (void)syncNativeSpinnerFromMainController:(nullable UIViewController *)mainVC {
    UIView *source = BSCSFindNativeSpinnerFromMainController(mainVC);
    if (!source) return;

    if (!BSCSLoggedNativeSpinner) {
        BSCSLoggedNativeSpinner = YES;
        [BSSSettings.shared record:[NSString stringWithFormat:@"sync native spinner class=%@ size=%.0fx%.0f", NSStringFromClass(source.class) ?: @"?", source.bounds.size.width, source.bounds.size.height]];
    }

    if ([source isKindOfClass:UIImageView.class]) {
        UIImageView *srcIV = (UIImageView *)source;
        if (!self.clonedImageSpinner) {
            UIImageView *iv = [[UIImageView alloc] initWithFrame:self.spinnerHost.bounds];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [self.spinnerHost addSubview:iv];
            self.clonedImageSpinner = iv;
        }
        if (srcIV.animationImages.count > 0) {
            self.clonedImageSpinner.animationImages = srcIV.animationImages;
            self.clonedImageSpinner.animationDuration = srcIV.animationDuration > 0 ? srcIV.animationDuration : 0.85;
            self.clonedImageSpinner.image = srcIV.image ?: srcIV.animationImages.firstObject;
        } else if (srcIV.image) {
            self.clonedImageSpinner.animationImages = nil;
            self.clonedImageSpinner.image = srcIV.image;
        }
        self.clonedSpinnerKind = @"image";
        self.fallbackSpinner.hidden = YES;
        [self.fallbackSpinner stopAnimating];
        if (self.nativeActivitySpinner) {
            [self.nativeActivitySpinner stopAnimating];
            self.nativeActivitySpinner.hidden = YES;
        }
        self.clonedImageSpinner.hidden = NO;
    } else if ([source isKindOfClass:UIActivityIndicatorView.class]) {
        if (!self.nativeActivitySpinner) {
            UIActivityIndicatorView *ai = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            ai.hidesWhenStopped = YES;
            [self.spinnerHost addSubview:ai];
            self.nativeActivitySpinner = ai;
        }
        self.clonedSpinnerKind = @"activity";
        self.fallbackSpinner.hidden = YES;
        [self.fallbackSpinner stopAnimating];
        if (self.clonedImageSpinner) {
            [self.clonedImageSpinner stopAnimating];
            [self.clonedImageSpinner.layer removeAnimationForKey:@"bss.spin"];
            self.clonedImageSpinner.hidden = YES;
        }
        self.nativeActivitySpinner.hidden = NO;
    }
}

- (void)applyThemeColors {
    UIColor *secondary = BSCSSecondaryLabelColor();
    self.statusLabel.textColor = secondary;
    self.fallbackSpinner.ringColor = secondary;
    if (self.nativeActivitySpinner) {
        self.nativeActivitySpinner.color = secondary;
    }
    if (self.clonedImageSpinner) {
        self.clonedImageSpinner.tintColor = secondary;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyThemeColors];
    }
}

- (void)startSpinner {
    self.spinnerVisible = YES;
    self.spinnerHost.hidden = NO;
    if ([self.clonedSpinnerKind isEqualToString:@"image"] && self.clonedImageSpinner) {
        self.clonedImageSpinner.hidden = NO;
        if (self.clonedImageSpinner.animationImages.count > 0) {
            if (!self.clonedImageSpinner.isAnimating) [self.clonedImageSpinner startAnimating];
        } else if (![self.clonedImageSpinner.layer animationForKey:@"bss.spin"]) {
            CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
            spin.fromValue = @(0.0);
            spin.toValue = @(M_PI * 2.0);
            spin.duration = 0.85;
            spin.repeatCount = HUGE_VALF;
            spin.removedOnCompletion = NO;
            [self.clonedImageSpinner.layer addAnimation:spin forKey:@"bss.spin"];
        }
    } else if ([self.clonedSpinnerKind isEqualToString:@"activity"] && self.nativeActivitySpinner) {
        self.nativeActivitySpinner.hidden = NO;
        if (!self.nativeActivitySpinner.isAnimating) [self.nativeActivitySpinner startAnimating];
    } else {
        [self.fallbackSpinner startAnimating];
    }
}

- (void)stopSpinner {
    self.spinnerVisible = NO;
    self.spinnerHost.hidden = YES;
    [self.fallbackSpinner stopAnimating];
    if (self.clonedImageSpinner) {
        [self.clonedImageSpinner stopAnimating];
        [self.clonedImageSpinner.layer removeAnimationForKey:@"bss.spin"];
    }
    if (self.nativeActivitySpinner) {
        [self.nativeActivitySpinner stopAnimating];
    }
}

- (void)layoutNativeActivitySpinnerInDim:(CGFloat)dim {
    if (!self.nativeActivitySpinner) return;
    self.nativeActivitySpinner.transform = CGAffineTransformIdentity;
    [self.nativeActivitySpinner sizeToFit];
    CGFloat natural = MAX(16.0, MAX(self.nativeActivitySpinner.bounds.size.width, self.nativeActivitySpinner.bounds.size.height));
    CGFloat scale = dim / natural;
    self.nativeActivitySpinner.center = CGPointMake(dim / 2.0, dim / 2.0);
    self.nativeActivitySpinner.transform = CGAffineTransformMakeScale(scale, scale);
}

- (void)applyState:(BSSChatSyncState)state {
    self.statusLabel.text = [BSSChatSyncStatus displayTextForState:state] ?: @"";
    [self applyThemeColors];
    BOOL showSpinner = [BSSChatSyncStatus showsSpinnerForState:state];
    if (showSpinner) {
        [self startSpinner];
    } else {
        [self stopSpinner];
    }

    CGFloat spinnerDim = 11.5;
    CGFloat spacing = showSpinner ? 4.0 : 0.0;
    [self.statusLabel sizeToFit];
    CGFloat labelW = ceil(self.statusLabel.bounds.size.width);
    CGFloat labelH = ceil(self.statusLabel.bounds.size.height);
    CGFloat totalW = (showSpinner ? (spinnerDim + spacing) : 0.0) + labelW;
    CGFloat totalH = MAX(showSpinner ? spinnerDim : 0.0, labelH);

    self.bounds = CGRectMake(0, 0, totalW, totalH);
    if (showSpinner) {
        self.spinnerHost.frame = CGRectMake(0, floor((totalH - spinnerDim) / 2.0), spinnerDim, spinnerDim);
        [self layoutNativeActivitySpinnerInDim:spinnerDim];
        self.statusLabel.frame = CGRectMake(spinnerDim + spacing, floor((totalH - labelH) / 2.0), labelW, labelH);
    } else {
        self.statusLabel.frame = CGRectMake(0, floor((totalH - labelH) / 2.0), labelW, labelH);
    }
}

@end

@interface BSSGlassPillView : UIVisualEffectView
@end

@implementation BSSGlassPillView

- (void)animatePressed:(BOOL)pressed {
    CGAffineTransform target = pressed ? CGAffineTransformMakeScale(1.045, 1.045) : CGAffineTransformIdentity;
    [UIView animateWithDuration:(pressed ? 0.16 : 0.40)
                          delay:0.0
         usingSpringWithDamping:(pressed ? 0.80 : 0.56)
          initialSpringVelocity:(pressed ? 0.35 : 0.55)
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = target;
    } completion:nil];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self animatePressed:YES];
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self animatePressed:NO];
    [super touchesEnded:touches withEvent:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self animatePressed:NO];
    [super touchesCancelled:touches withEvent:event];
}

@end

@interface BSSChatSyncBinding : NSObject
@property(nonatomic, weak) UIViewController *controller;
@property(nonatomic, strong) BSSSyncSubtitleView *subtitleView;
@property(nonatomic, strong, nullable) BSSGlassPillView *glassPillView;
@property(nonatomic, strong, nullable) UILabel *pillNameLabel;
@property(nonatomic, strong, nullable) UILabel *pillCountLabel;
@property(nonatomic, strong, nullable) UIImageView *pillIconView;
@property(nonatomic, strong, nullable) NSMapTable<UIView *, NSNumber *> *hiddenNativeRowViews;
@property(nonatomic, strong, nullable) NSMapTable<UIView *, NSNumber *> *fadedSecondaryViews;
@property(nonatomic, strong, nullable) NSTimer *pollTimer;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL visible;
@property(nonatomic) BSSChatSyncState lastState;
- (void)startMonitoring;
- (void)stopMonitoringAndHide:(BOOL)hide;
- (void)refreshNow;
- (void)repositionIfNeeded;
@end

static BSSChatSyncBinding *BSCSBindingFor(UIViewController *vc) {
    BSSChatSyncBinding *b = objc_getAssociatedObject(vc, chatSyncBindingKey);
    if (!b) {
        b = [BSSChatSyncBinding new];
        b.controller = vc;
        if (!BSCSLiveBindings) BSCSLiveBindings = [NSHashTable weakObjectsHashTable];
        [BSCSLiveBindings addObject:b];
        objc_setAssociatedObject(vc, chatSyncBindingKey, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return b;
}

static void BSCSBroadcastRefresh(void) {
    if (BSCSRefreshScheduled) return;
    BSCSRefreshScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        BSCSRefreshScheduled = NO;
        for (BSSChatSyncBinding *binding in BSCSLiveBindings.allObjects) {
            if (binding.visible) [binding refreshNow];
        }
    });
}

@implementation BSSChatSyncBinding

- (BSSSyncSubtitleView *)subtitleView {
    if (!_subtitleView) {
        _subtitleView = [[BSSSyncSubtitleView alloc] initWithFrame:CGRectZero];
    }
    return _subtitleView;
}

- (BOOL)shouldShowLiquidGlass {
    if (!chatTitleGlassEnabled || !chatTitleGlassEnabled()) return NO;
    return BSCSRuntimeSupportsNativeLiquidGlass();
}

- (BSSGlassPillView *)ensureGlassPillView {
    if (self.glassPillView) return self.glassPillView;
    UIVisualEffect *effect = BSCSCreateNativeLiquidGlassEffect();
    if (!effect) return nil;
    BSSGlassPillView *pill = [[BSSGlassPillView alloc] initWithEffect:effect];
    pill.userInteractionEnabled = YES;
    pill.clipsToBounds = YES;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    self.glassPillView = pill;

    UILabel *nameLabel = [UILabel new];
    nameLabel.textAlignment = NSTextAlignmentCenter;
    nameLabel.lineBreakMode = NSLineBreakByClipping;
    nameLabel.numberOfLines = 1;
    nameLabel.userInteractionEnabled = NO;
    [pill.contentView addSubview:nameLabel];
    self.pillNameLabel = nameLabel;

    UILabel *countLabel = [UILabel new];
    countLabel.textAlignment = NSTextAlignmentLeft;
    countLabel.lineBreakMode = NSLineBreakByClipping;
    countLabel.numberOfLines = 1;
    countLabel.userInteractionEnabled = NO;
    countLabel.hidden = YES;
    [pill.contentView addSubview:countLabel];
    self.pillCountLabel = countLabel;

    UIImageView *iconView = [UIImageView new];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.userInteractionEnabled = NO;
    iconView.hidden = YES;
    [pill.contentView addSubview:iconView];
    self.pillIconView = iconView;

    if (!BSCSLoggedGlassStatus) {
        BSCSLoggedGlassStatus = YES;
        [BSSSettings.shared record:@"title glass native UIGlassEffect active=1"];
    }
    return pill;
}

- (void)restoreAllHiddenNativeRowViews {
    if (!self.hiddenNativeRowViews) return;
    for (UIView *v in self.hiddenNativeRowViews.keyEnumerator) {
        NSNumber *origAlpha = [self.hiddenNativeRowViews objectForKey:v];
        if (origAlpha) v.alpha = origAlpha.doubleValue > 0.01 ? origAlpha.doubleValue : 1.0;
    }
    [self.hiddenNativeRowViews removeAllObjects];
}

- (void)syncHiddenNativeRowViews:(NSArray<UIView *> *)viewsToHide {
    if (!self.hiddenNativeRowViews) {
        self.hiddenNativeRowViews = [NSMapTable weakToStrongObjectsMapTable];
    }
    NSHashTable<UIView *> *keep = [NSHashTable weakObjectsHashTable];
    for (UIView *v in viewsToHide) {
        [keep addObject:v];
    }
    NSMutableArray<UIView *> *toRestore = [NSMutableArray array];
    for (UIView *existing in self.hiddenNativeRowViews.keyEnumerator) {
        if (![keep containsObject:existing]) [toRestore addObject:existing];
    }
    for (UIView *v in toRestore) {
        NSNumber *origAlpha = [self.hiddenNativeRowViews objectForKey:v];
        if (origAlpha) v.alpha = origAlpha.doubleValue > 0.01 ? origAlpha.doubleValue : 1.0;
        [self.hiddenNativeRowViews removeObjectForKey:v];
    }
    for (UIView *v in viewsToHide) {
        if (![self.hiddenNativeRowViews objectForKey:v]) {
            CGFloat orig = v.alpha > 0.01 ? v.alpha : 1.0;
            [self.hiddenNativeRowViews setObject:@(orig) forKey:v];
        }
        if (v.alpha > 0.01) v.alpha = 0.0;
    }
}

- (void)removeGlassPillIfPresent {
    [self restoreAllHiddenNativeRowViews];
    if (self.glassPillView) {
        [self.glassPillView removeFromSuperview];
        self.glassPillView = nil;
        self.pillNameLabel = nil;
        self.pillCountLabel = nil;
        self.pillIconView = nil;
    }
}

- (UIViewController *)resolveMainController {
    UIViewController *vc = self.controller;
    UIViewController *found = [BSSChatSyncStatus findMainControllerFromChatController:vc];
    if ([found isKindOfClass:UIViewController.class]) {
        BSCSWeakMainController = found;
        return found;
    }
    return BSCSWeakMainController;
}

- (void)fadeLowerSecondarySubviewsInTitleView:(UIView *)titleView nameLabel:(UILabel *)nameLabel {
    if (!titleView || !nameLabel) return;
    CGRect nameRect = [nameLabel convertRect:nameLabel.bounds toView:titleView];
    CGFloat thresholdY = CGRectGetMidY(nameRect) + 2.0;
    for (UIView *sub in titleView.subviews) {
        if (sub == self.glassPillView || sub == nameLabel || [nameLabel isDescendantOfView:sub] || sub.hidden || sub.alpha <= 0.01) continue;
        if (CGRectGetMinY(sub.frame) >= thresholdY) {
            if (!self.fadedSecondaryViews) {
                self.fadedSecondaryViews = [NSMapTable weakToStrongObjectsMapTable];
            }
            if (![self.fadedSecondaryViews objectForKey:sub]) {
                [self.fadedSecondaryViews setObject:@(sub.alpha) forKey:sub];
                sub.alpha = 0.0;
            }
        }
    }
}

- (void)restoreFadedSecondarySubviews {
    if (!self.fadedSecondaryViews) return;
    for (UIView *sub in self.fadedSecondaryViews.keyEnumerator) {
        NSNumber *origAlpha = [self.fadedSecondaryViews objectForKey:sub];
        if (origAlpha) sub.alpha = origAlpha.doubleValue;
    }
    [self.fadedSecondaryViews removeAllObjects];
}

- (void)updateGlassAndSubtitleLayout {
    UIViewController *vc = self.controller;
    if (!vc) return;
    UINavigationBar *navBar = vc.navigationController.navigationBar;
    UIView *titleView = vc.navigationItem.titleView;
    BOOL wantGlass = [self shouldShowLiquidGlass] && [titleView isKindOfClass:UIView.class];

    if (!wantGlass) {
        [self removeGlassPillIfPresent];
    }

    UILabel *nameLabel = BSCSFindPrimaryNameLabelInView(titleView, self.glassPillView, self.hiddenNativeRowViews);

    if (wantGlass && nameLabel) {
        BSSGlassPillView *pill = [self ensureGlassPillView];
        if (pill && self.pillNameLabel && self.pillCountLabel && self.pillIconView) {
            titleView.clipsToBounds = NO;
            if (pill.superview != titleView) {
                [titleView insertSubview:pill atIndex:0];
            } else if (titleView.subviews.firstObject != pill) {
                [titleView sendSubviewToBack:pill];
            }

            NSString *rawTitle = nameLabel.text.length > 0 ? nameLabel.text : nameLabel.attributedText.string;
            NSString *cleanTitle = [rawTitle stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
            if (cleanTitle.length == 0) {
                [self restoreAllHiddenNativeRowViews];
                pill.hidden = YES;
                return;
            }
            pill.hidden = NO;

            // Collect same-row native companions (e.g. group member count "(371)" and mute bell icon)
            // and hide them immediately from frame 0 so bare text never flashes before the glass pill.
            UILabel *nativeCountLabel = nil;
            UIImageView *nativeIconView = nil;
            NSMutableArray<UIView *> *rowViewsToHide = [NSMutableArray arrayWithObject:nameLabel];
            BSCSCollectSameRowCompanions(titleView, pill, nameLabel, self.hiddenNativeRowViews, &nativeCountLabel, &nativeIconView, rowViewsToHide);
            [self syncHiddenNativeRowViews:rowViewsToHide];

            UIFont *titleFont = self.active
                ? [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold]
                : [UIFont systemFontOfSize:16.5 weight:UIFontWeightSemibold];
            UIColor *titleColor = nameLabel.textColor ?: UIColor.labelColor;

            NSString *countText = nil;
            if (nativeCountLabel) {
                NSString *rawCount = nativeCountLabel.text.length > 0 ? nativeCountLabel.text : nativeCountLabel.attributedText.string;
                countText = [rawCount stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (countText.length == 0) countText = nil;
            }
            if (countText) {
                self.pillCountLabel.hidden = NO;
                self.pillCountLabel.text = countText;
                self.pillCountLabel.textColor = nativeCountLabel.textColor ?: titleColor;
                self.pillCountLabel.font = titleFont;
            } else {
                self.pillCountLabel.hidden = YES;
                self.pillCountLabel.text = nil;
            }

            BOOL hasIcon = (nativeIconView && nativeIconView.image != nil);
            if (hasIcon) {
                self.pillIconView.hidden = NO;
                self.pillIconView.image = nativeIconView.image;
                self.pillIconView.tintColor = nativeIconView.tintColor ?: BSCSSecondaryLabelColor();
            } else {
                self.pillIconView.hidden = YES;
                self.pillIconView.image = nil;
            }

            BOOL inNavWindow = (navBar && navBar.window && titleView.window == navBar.window);
            if (!inNavWindow) {
                // Keep native bare text hidden and wait for frame-0 UINavigationBar layoutSubviews
                // so the glass pill never renders at a guessed width or twitches on push.
                pill.hidden = YES;
                return;
            }
            pill.hidden = NO;

            NSUInteger rightItemCount = vc.navigationItem.rightBarButtonItems.count;
            if (rightItemCount == 0 && vc.navigationItem.rightBarButtonItem != nil) {
                rightItemCount = 1;
            }
            BOOL inTransition = (vc.transitionCoordinator != nil);
            BSCSNavBarSidePillMetrics metrics = BSCSResolveStableSidePillMetrics(navBar, titleView, pill, self.subtitleView, rightItemCount, inTransition);

            // Symmetric centering: always lock capsule center to true screen center and expand
            // evenly to both sides using the larger occupied side margin (adapts automatically
            // whether right side has 1 button "•••" or 2 buttons "🔍 •••").
            CGFloat navW = navBar.bounds.size.width;
            CGFloat sideGap = 8.0;
            CGFloat leftOccupied = metrics.leftMaxX + sideGap;
            CGFloat rightOccupied = (navW - metrics.rightMinX) + sideGap;
            CGFloat symmetricMargin = MAX(leftOccupied, rightOccupied);
            CGFloat maxPillWidth = MAX(80.0, navW - symmetricMargin * 2.0);
            CGFloat pillHeight = metrics.pillHeight;

            CGFloat innerPadX = 15.0;
            CGFloat countW = countText ? ceil([self.pillCountLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, pillHeight)].width) : 0.0;
            CGFloat countGap = countText ? 1.0 : 0.0;
            CGFloat iconDim = hasIcon ? (self.active ? 13.0 : 14.5) : 0.0;
            CGFloat iconGap = hasIcon ? 3.5 : 0.0;
            CGFloat fixedSuffixW = countGap + countW + iconGap + iconDim;

            // Compute exact tight drawn width of name (with grapheme-safe "..." truncation when needed)
            // so "(371)" sits right next to "..." with zero empty gap even when wide emoji are truncated.
            CGFloat maxPossibleNameW = MAX(24.0, (maxPillWidth - innerPadX * 2.0) - fixedSuffixW);
            CGFloat tightNameW = 0.0;
            NSString *displayTitle = BSCSTruncateTextTightToFitWidth(cleanTitle, titleFont, maxPossibleNameW, &tightNameW);

            self.pillNameLabel.text = displayTitle;
            self.pillNameLabel.textColor = titleColor;
            self.pillNameLabel.font = titleFont;

            CGFloat actualRowW = tightNameW + fixedSuffixW;
            CGFloat contentWidth = actualRowW;
            if (self.active) {
                contentWidth = MAX(contentWidth, ceil(self.subtitleView.bounds.size.width));
            }
            CGFloat desiredWidth = MIN(maxPillWidth, MAX(76.0, contentWidth + innerPadX * 2.0));

            CGFloat pillMidXInNav = CGRectGetMidX(navBar.bounds);
            CGPoint centerInNav = CGPointMake(pillMidXInNav, metrics.pillMidY);
            CGPoint centerInTitle = [navBar convertPoint:centerInNav toView:titleView];
            CGRect targetFrame = CGRectMake(floor(centerInTitle.x - desiredWidth / 2.0),
                                            floor(centerInTitle.y - pillHeight / 2.0),
                                            desiredWidth,
                                            pillHeight);

            if (fabs(pill.frame.origin.x - targetFrame.origin.x) >= 1.0 ||
                fabs(pill.frame.origin.y - targetFrame.origin.y) >= 1.0 ||
                fabs(pill.frame.size.width - targetFrame.size.width) >= 1.0 ||
                fabs(pill.frame.size.height - targetFrame.size.height) >= 1.0) {
                [UIView performWithoutAnimation:^{
                    CGAffineTransform savedTransform = pill.transform;
                    BOOL hasTransform = !CGAffineTransformIsIdentity(savedTransform);
                    if (hasTransform) pill.transform = CGAffineTransformIdentity;
                    pill.frame = targetFrame;
                    pill.layer.cornerRadius = pillHeight / 2.0;
                    if (hasTransform) pill.transform = savedTransform;
                }];
            }

            CGFloat rowStartX = floor((desiredWidth - actualRowW) / 2.0);
            CGFloat nameH = ceil(titleFont.lineHeight);

            CGFloat rowY = 0.0;
            if (self.active) {
                [self fadeLowerSecondarySubviewsInTitleView:titleView nameLabel:nameLabel];
                if (self.subtitleView.superview != pill.contentView) {
                    [pill.contentView addSubview:self.subtitleView];
                }
                self.subtitleView.hidden = NO;
                CGSize subSz = self.subtitleView.bounds.size;
                CGFloat rowGap = 1.5;
                CGFloat totalStackH = nameH + rowGap + subSz.height;
                rowY = floor((pillHeight - totalStackH) / 2.0);
                self.subtitleView.frame = CGRectMake(floor((desiredWidth - subSz.width) / 2.0), rowY + nameH + rowGap, subSz.width, subSz.height);
            } else {
                if (self.subtitleView.superview == pill.contentView) {
                    [self.subtitleView removeFromSuperview];
                }
                rowY = floor((pillHeight - nameH) / 2.0);
            }

            self.pillNameLabel.textAlignment = (countText || hasIcon) ? NSTextAlignmentLeft : NSTextAlignmentCenter;
            self.pillNameLabel.frame = CGRectMake(rowStartX, rowY, tightNameW, nameH);
            CGFloat curX = rowStartX + tightNameW;
            if (countText) {
                curX += countGap;
                self.pillCountLabel.frame = CGRectMake(curX, rowY, countW, nameH);
                curX += countW;
            }
            if (hasIcon) {
                curX += iconGap;
                CGFloat iconY = floor(rowY + (nameH - iconDim) / 2.0);
                self.pillIconView.frame = CGRectMake(curX, iconY, iconDim, iconDim);
            }
            return;
        }
    }

    // Non-Liquid-Glass path (WeChat < 8.0.80, iOS < 26, or user turned off glass):
    // Zero glass added; sync subtitle stays locked to true screen center below name.
    if (!self.active) return;

    if (self.subtitleView.superview != navBar) {
        [navBar addSubview:self.subtitleView];
    }
    [navBar bringSubviewToFront:self.subtitleView];

    CGFloat centerX = CGRectGetMidX(navBar.bounds);
    CGFloat topY = navBar.bounds.size.height - self.subtitleView.bounds.size.height - 2.0;

    if (nameLabel && nameLabel.window == navBar.window) {
        CGRect nameRect = [nameLabel convertRect:nameLabel.bounds toView:navBar];
        if (!CGRectIsEmpty(nameRect) && nameRect.size.width > 1.0 && nameRect.size.height > 1.0) {
            topY = CGRectGetMaxY(nameRect) + 1.5;
        }
        [self fadeLowerSecondarySubviewsInTitleView:titleView nameLabel:nameLabel];
    }

    CGSize sz = self.subtitleView.bounds.size;
    self.subtitleView.frame = CGRectMake(floor(centerX - sz.width / 2.0), floor(topY), sz.width, sz.height);
}

- (void)repositionIfNeeded {
    [self updateGlassAndSubtitleLayout];
}

- (void)startMonitoring {
    self.visible = YES;
    [self refreshNow];
    [self updateGlassAndSubtitleLayout];
    if (!self.pollTimer) {
        __weak typeof(self) weakSelf = self;
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.35 repeats:YES block:^(__unused NSTimer *t) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.controller || !strongSelf.visible) {
                [t invalidate];
                return;
            }
            [strongSelf refreshNow];
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        self.pollTimer = timer;
    }
}

- (void)stopMonitoringAndHide:(BOOL)hide {
    self.visible = NO;
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    if (hide) {
        [self hideSubtitle];
    }
}

- (void)applySyncState:(BSSChatSyncState)state source:(NSString *)source mainController:(UIViewController *)mainVC {
    UIViewController *vc = self.controller;
    if (!vc || !vc.navigationController.navigationBar) return;
    self.active = YES;
    if (self.lastState != state) {
        self.lastState = state;
        [BSSSettings.shared record:[NSString stringWithFormat:@"sync status state=%ld source=%@", (long)state, source ?: @"unknown"]];
    }
    [self.subtitleView syncNativeSpinnerFromMainController:mainVC];
    [self.subtitleView applyState:state];
    self.subtitleView.hidden = NO;
    [self updateGlassAndSubtitleLayout];
}

- (void)hideSubtitle {
    if (self.active) {
        [self.subtitleView stopSpinner];
        self.subtitleView.hidden = YES;
        [self.subtitleView removeFromSuperview];
        [self restoreFadedSecondarySubviews];
        if (self.lastState != BSSChatSyncStateIdle) {
            [BSSSettings.shared record:@"sync status state=0 restored=1"];
        }
    }
    self.active = NO;
    self.lastState = BSSChatSyncStateIdle;
    [self updateGlassAndSubtitleLayout];
}

- (void)refreshNow {
    UIViewController *vc = self.controller;
    if (!vc || !self.visible) return;
    if (!chatSyncStatusEnabled || !chatSyncStatusEnabled()) {
        if (self.active) [self hideSubtitle];
        else [self updateGlassAndSubtitleLayout];
        return;
    }
    UIViewController *mainVC = [self resolveMainController];
    NSString *source = nil;
    BSSChatSyncState state = [BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source];
    if (state != BSSChatSyncStateIdle) {
        [self applySyncState:state source:source mainController:mainVC];
    } else if (self.active) {
        [self hideSubtitle];
    } else {
        [self updateGlassAndSubtitleLayout];
    }
}

- (void)dealloc {
    [self.pollTimer invalidate];
    [self.subtitleView removeFromSuperview];
    [self restoreFadedSecondarySubviews];
    [self removeGlassPillIfPresent];
}

@end

static BOOL BSCSValidVoidMethod(Method m, NSUInteger argc, BOOL objectArg) {
    if (!m || method_getNumberOfArguments(m) != argc) return NO;
    char ret[8] = {0};
    method_getReturnType(m, ret, sizeof(ret));
    if (strcmp(ret, "v")) return NO;
    if (objectArg && argc == 3) {
        char arg[8] = {0};
        method_getArgumentType(m, 2, arg, sizeof(arg));
        if (arg[0] != '@') return NO;
    }
    return YES;
}

static BOOL BSCSHookVoid0(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCSValidVoidMethod(m, 2, NO)) return NO;
    IMP orig = method_getImplementation(m);
    class_replaceMethod(cls, sel, imp_implementationWithBlock(^(UIViewController *vc) {
        ((void (*)(id, SEL))orig)(vc, sel);
        after(vc);
    }), method_getTypeEncoding(m));
    return YES;
}

static BOOL BSCSHookVoidBool(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCSValidVoidMethod(m, 3, NO)) return NO;
    char arg[8] = {0};
    method_getArgumentType(m, 2, arg, sizeof(arg));
    if (strcmp(arg, @encode(BOOL)) && strcmp(arg, "c")) return NO;
    IMP orig = method_getImplementation(m);
    class_replaceMethod(cls, sel, imp_implementationWithBlock(^(UIViewController *vc, BOOL flag) {
        ((void (*)(id, SEL, BOOL))orig)(vc, sel, flag);
        after(vc);
    }), method_getTypeEncoding(m));
    return YES;
}

static BOOL BSCSHookVoidObj(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCSValidVoidMethod(m, 3, YES)) return NO;
    IMP orig = method_getImplementation(m);
    class_replaceMethod(cls, sel, imp_implementationWithBlock(^(UIViewController *vc, id arg) {
        ((void (*)(id, SEL, id))orig)(vc, sel, arg);
        after(vc);
    }), method_getTypeEncoding(m));
    return YES;
}

static BOOL BSCSHookVoidInt(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCSValidVoidMethod(m, 3, NO)) return NO;
    char arg[8] = {0};
    method_getArgumentType(m, 2, arg, sizeof(arg));
    if (strcmp(arg, @encode(int)) && strcmp(arg, @encode(unsigned int)) &&
        strcmp(arg, @encode(NSInteger)) && strcmp(arg, @encode(NSUInteger))) {
        return NO;
    }
    IMP orig = method_getImplementation(m);
    class_replaceMethod(cls, sel, imp_implementationWithBlock(^(UIViewController *vc, int val) {
        ((void (*)(id, SEL, int))orig)(vc, sel, val);
        after(vc);
    }), method_getTypeEncoding(m));
    return YES;
}

static const void *mainGlassPillKey = &mainGlassPillKey;

static void BSCSUpdateMainFrameGlassPill(UIViewController *mainVC) {
    if (![mainVC isKindOfClass:UIViewController.class]) return;
    BSSGlassPillView *pill = objc_getAssociatedObject(mainVC, mainGlassPillKey);
    BOOL wantGlass = (chatTitleGlassEnabled && chatTitleGlassEnabled() && BSCSRuntimeSupportsNativeLiquidGlass());
    UIView *titleView = mainVC.navigationItem.titleView;
    UINavigationBar *navBar = mainVC.navigationController.navigationBar;

    if (!wantGlass || ![titleView isKindOfClass:UIView.class]) {
        if (pill) {
            [pill removeFromSuperview];
            objc_setAssociatedObject(mainVC, mainGlassPillKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if (!navBar || !navBar.window || titleView.window != navBar.window) {
        if (pill) pill.hidden = YES;
        return;
    }

    // Never re-measure or move the home pill mid-push/pop transition.
    if (mainVC.transitionCoordinator != nil && pill && pill.superview == titleView && !pill.hidden) {
        return;
    }

    if (!pill) {
        UIVisualEffect *effect = BSCSCreateNativeLiquidGlassEffect();
        if (!effect) return;
        pill = [[BSSGlassPillView alloc] initWithEffect:effect];
        pill.userInteractionEnabled = YES;
        pill.clipsToBounds = YES;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(mainVC, mainGlassPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    titleView.clipsToBounds = NO;
    if (pill.superview != titleView) {
        [titleView insertSubview:pill atIndex:0];
    } else if (titleView.subviews.firstObject != pill) {
        [titleView sendSubviewToBack:pill];
    }

    // Measure visible native title content ("微信", "微信(71)", or spinner + "收取中") without hiding it.
    CGRect contentUnion = CGRectNull;
    for (UIView *sub in titleView.subviews) {
        if (sub == pill || sub.hidden || sub.alpha <= 0.01) continue;
        if (CGRectIsEmpty(sub.frame) || sub.frame.size.width < 1.0 || sub.frame.size.height < 1.0) continue;
        contentUnion = CGRectIsNull(contentUnion) ? sub.frame : CGRectUnion(contentUnion, sub.frame);
    }
    CGFloat contentW = CGRectIsNull(contentUnion) ? ceil(titleView.bounds.size.width) : ceil(contentUnion.size.width);
    if (contentW < 10.0) {
        pill.hidden = YES;
        return;
    }
    pill.hidden = NO;

    NSUInteger rightItemCount = mainVC.navigationItem.rightBarButtonItems.count;
    if (rightItemCount == 0 && mainVC.navigationItem.rightBarButtonItem != nil) rightItemCount = 1;
    BOOL inTransition = (mainVC.transitionCoordinator != nil);
    BSCSNavBarSidePillMetrics metrics = BSCSResolveStableSidePillMetrics(navBar, titleView, pill, nil, rightItemCount, inTransition);

    CGFloat navW = navBar.bounds.size.width;
    CGFloat sideGap = 8.0;
    CGFloat leftOccupied = metrics.leftMaxX + sideGap;
    CGFloat rightOccupied = (navW - metrics.rightMinX) + sideGap;
    CGFloat symmetricMargin = MAX(leftOccupied, rightOccupied);
    CGFloat maxPillWidth = MAX(80.0, navW - symmetricMargin * 2.0);
    CGFloat pillHeight = metrics.pillHeight;
    CGFloat desiredWidth = MIN(maxPillWidth, MAX(76.0, contentW + 32.0));

    CGPoint centerInNav = CGPointMake(CGRectGetMidX(navBar.bounds), metrics.pillMidY);
    CGPoint centerInTitle = [navBar convertPoint:centerInNav toView:titleView];
    CGRect targetFrame = CGRectMake(floor(centerInTitle.x - desiredWidth / 2.0),
                                    floor(centerInTitle.y - pillHeight / 2.0),
                                    desiredWidth,
                                    pillHeight);

    if (fabs(pill.frame.origin.x - targetFrame.origin.x) >= 1.0 ||
        fabs(pill.frame.origin.y - targetFrame.origin.y) >= 1.0 ||
        fabs(pill.frame.size.width - targetFrame.size.width) >= 1.0 ||
        fabs(pill.frame.size.height - targetFrame.size.height) >= 1.0) {
        [UIView performWithoutAnimation:^{
            CGAffineTransform savedTransform = pill.transform;
            BOOL hasTransform = !CGAffineTransformIsIdentity(savedTransform);
            if (hasTransform) pill.transform = CGAffineTransformIdentity;
            pill.frame = targetFrame;
            pill.layer.cornerRadius = pillHeight / 2.0;
            if (hasTransform) pill.transform = savedTransform;
        }];
    }
}

BOOL BSSInstallChatSyncStatus(BOOL (^syncEnabled)(void), BOOL (^glassEnabled)(void)) {
    static BOOL done = NO;
    if (done) return YES;
    Class chatCls = NSClassFromString(@"BaseMsgContentViewController");
    if (!chatCls) return NO;
    chatSyncStatusEnabled = [syncEnabled copy];
    chatTitleGlassEnabled = [glassEnabled copy];

    BSCSHookVoid0(chatCls, @selector(viewDidLoad), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) repositionIfNeeded];
    });
    BOOL chatWillAppear = BSCSHookVoidBool(chatCls, @selector(viewWillAppear:), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) startMonitoring];
    });
    BOOL chatDidAppear = BSCSHookVoidBool(chatCls, @selector(viewDidAppear:), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) startMonitoring];
    });
    BSCSHookVoidBool(chatCls, @selector(viewWillDisappear:), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) stopMonitoringAndHide:YES];
    });
    BSCSHookVoid0(chatCls, @selector(viewDidLayoutSubviews), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) repositionIfNeeded];
    });
    BSCSHookVoid0(chatCls, NSSelectorFromString(@"initTitleView"), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) repositionIfNeeded];
    });
    BSCSHookVoidObj(chatCls, NSSelectorFromString(@"updateTitleView:"), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) repositionIfNeeded];
    });

    Class mainCls = NSClassFromString(@"NewMainFrameViewController") ?: NSClassFromString(@"MainFrameViewController");
    BOOL mainHooked = NO;
    if (mainCls) {
        void (^onMainUpdate)(UIViewController *) = ^(UIViewController *vc) {
            BSCSWeakMainController = vc;
            BSCSUpdateMainFrameGlassPill(vc);
            BSCSBroadcastRefresh();
        };
        mainHooked |= BSCSHookVoid0(mainCls, @selector(viewDidLoad), onMainUpdate);
        mainHooked |= BSCSHookVoidBool(mainCls, @selector(viewWillAppear:), onMainUpdate);
        mainHooked |= BSCSHookVoidBool(mainCls, @selector(viewDidAppear:), onMainUpdate);
        mainHooked |= BSCSHookVoid0(mainCls, @selector(viewDidLayoutSubviews), onMainUpdate);
        mainHooked |= BSCSHookVoidObj(mainCls, @selector(setTitle:), onMainUpdate);
        for (NSString *selName in @[@"updateTitle", @"updateTitleView", @"onSyncEnd", @"onNewSyncEnd", @"onNewSyncBegin", @"onAuthOK"]) {
            mainHooked |= BSCSHookVoid0(mainCls, NSSelectorFromString(selName), onMainUpdate);
        }
        for (NSString *selName in @[@"updateTitleView:", @"changeNetworkStatus:", @"onNetworkStatusChange:"]) {
            mainHooked |= BSCSHookVoidObj(mainCls, NSSelectorFromString(selName), onMainUpdate);
            mainHooked |= BSCSHookVoidInt(mainCls, NSSelectorFromString(selName), onMainUpdate);
        }
    }

    for (NSNotificationName name in @[UIApplicationWillEnterForegroundNotification, UIApplicationDidBecomeActiveNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            if (BSCSWeakMainController) BSCSUpdateMainFrameGlassPill(BSCSWeakMainController);
            BSCSBroadcastRefresh();
        }];
    }

    // Hook UINavigationBar layoutSubviews so both home & chat glass capsules adapt synchronously
    // in the exact same render frame whenever native side buttons lay out.
    Method navLayoutMethod = class_getInstanceMethod(UINavigationBar.class, @selector(layoutSubviews));
    if (BSCSValidVoidMethod(navLayoutMethod, 2, NO)) {
        IMP origNavLayout = method_getImplementation(navLayoutMethod);
        class_replaceMethod(UINavigationBar.class, @selector(layoutSubviews), imp_implementationWithBlock(^(UINavigationBar *bar) {
            ((void (*)(id, SEL))origNavLayout)(bar, @selector(layoutSubviews));
            UIViewController *mainVC = BSCSWeakMainController;
            if (mainVC && mainVC.navigationController.navigationBar == bar && mainVC.navigationItem.titleView.window == bar.window) {
                BSCSUpdateMainFrameGlassPill(mainVC);
            }
            if (!BSCSLiveBindings.count) return;
            for (BSSChatSyncBinding *binding in BSCSLiveBindings.allObjects) {
                UIViewController *bvc = binding.controller;
                if (bvc && bvc.navigationController.navigationBar == bar && bvc.navigationItem.titleView.window == bar.window) {
                    [binding repositionIfNeeded];
                }
            }
        }), method_getTypeEncoding(navLayoutMethod));
    }

    done = chatWillAppear || chatDidAppear;
    [BSSSettings.shared record:[NSString stringWithFormat:@"sync status hooks main=%d chat=%d glassSupported=%d", mainHooked, done, BSCSRuntimeSupportsNativeLiquidGlass()]];
    return done;
}

#else

BOOL BSSInstallChatSyncStatus(BOOL (^syncEnabled)(void), BOOL (^glassEnabled)(void)) {
    (void)syncEnabled;
    (void)glassEnabled;
    return NO;
}

#endif
