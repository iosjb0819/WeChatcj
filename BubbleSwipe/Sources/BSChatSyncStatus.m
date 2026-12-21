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
static const void *chatSyncBindingKey = &chatSyncBindingKey;
static __weak UIViewController *BSCSWeakMainController = nil;
static NSHashTable<id> *BSCSLiveBindings = nil;
static BOOL BSCSRefreshScheduled = NO;

static UIColor *BSCSLabelColor(void) {
    id color = BSCSGetObject(NSClassFromString(@"WCColor"), @"labelColor");
    return [color isKindOfClass:UIColor.class] ? color : UIColor.labelColor;
}

static UIColor *BSCSSecondaryLabelColor(void) {
    id color = BSCSGetObject(NSClassFromString(@"WCColor"), @"secondaryLabelColor");
    return [color isKindOfClass:UIColor.class] ? color : UIColor.secondaryLabelColor;
}

// Sleek circular arc spinner matching modern WeChat's minimal ring loader.
@interface BSSWeChatSpinnerView : UIView
@property(nonatomic, strong) CAShapeLayer *trackLayer;
@property(nonatomic, strong) CAShapeLayer *arcLayer;
@property(nonatomic, strong) UIColor *ringColor;
@property(nonatomic) BOOL animating;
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
        track.lineWidth = 1.4;
        [self.layer addSublayer:track];
        _trackLayer = track;

        CAShapeLayer *arc = [CAShapeLayer layer];
        arc.fillColor = UIColor.clearColor.CGColor;
        arc.lineWidth = 1.4;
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
    self.animating = YES;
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
    self.animating = NO;
    [self.arcLayer removeAnimationForKey:@"bss.spin"];
    self.hidden = YES;
}

@end

static BOOL BSCSLoggedNativeSpinner = NO;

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

// Telegram-style two-row title view: centered peer name on top, centered
// WeChat 8.0.81 native spinner (cloned from main screen when available) + status text below.
@interface BSSSyncTitleView : UIView
@property(nonatomic, strong) UILabel *nameLabel;
@property(nonatomic, strong) UIView *spinnerHost;
@property(nonatomic, strong) BSSWeChatSpinnerView *fallbackSpinner;
@property(nonatomic, strong, nullable) UIImageView *clonedImageSpinner;
@property(nonatomic, strong, nullable) UIActivityIndicatorView *nativeActivitySpinner;
@property(nonatomic, copy, nullable) NSString *clonedSpinnerKind;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, copy, nullable) NSString *peerName;
@property(nonatomic) BSSChatSyncState currentState;
@property(nonatomic) CGFloat maxWidth;
@property(nonatomic) BOOL spinnerVisible;
- (void)syncNativeSpinnerFromMainController:(nullable UIViewController *)mainVC;
- (void)applyState:(BSSChatSyncState)state peerName:(nullable NSString *)peerName maxWidth:(CGFloat)maxWidth;
- (void)stopSpinner;
@end

@implementation BSSSyncTitleView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = YES;

        UILabel *nameLabel = [UILabel new];
        nameLabel.font = [UIFont systemFontOfSize:16.5 weight:UIFontWeightSemibold];
        nameLabel.textAlignment = NSTextAlignmentCenter;
        nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        nameLabel.numberOfLines = 1;
        [self addSubview:nameLabel];
        _nameLabel = nameLabel;

        UIView *spinnerHost = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12.0, 12.0)];
        spinnerHost.backgroundColor = UIColor.clearColor;
        spinnerHost.userInteractionEnabled = NO;
        [self addSubview:spinnerHost];
        _spinnerHost = spinnerHost;

        BSSWeChatSpinnerView *fallback = [[BSSWeChatSpinnerView alloc] initWithFrame:spinnerHost.bounds];
        fallback.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [spinnerHost addSubview:fallback];
        _fallbackSpinner = fallback;

        UILabel *statusLabel = [UILabel new];
        statusLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
        statusLabel.textAlignment = NSTextAlignmentCenter;
        statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        statusLabel.numberOfLines = 1;
        [self addSubview:statusLabel];
        _statusLabel = statusLabel;

        _maxWidth = 200.0;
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
    UIColor *primary = BSCSLabelColor();
    UIColor *secondary = BSCSSecondaryLabelColor();
    self.nameLabel.textColor = primary;
    BOOL hasName = self.peerName.length > 0;
    UIColor *statusColor = hasName ? secondary : primary;
    self.statusLabel.textColor = statusColor;
    self.fallbackSpinner.ringColor = statusColor;
    if (self.nativeActivitySpinner) {
        self.nativeActivitySpinner.color = statusColor;
    }
    if (self.clonedImageSpinner) {
        self.clonedImageSpinner.tintColor = statusColor;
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

- (void)applyState:(BSSChatSyncState)state peerName:(nullable NSString *)peerName maxWidth:(CGFloat)maxWidth {
    self.currentState = state;
    self.peerName = peerName.length > 0 ? peerName : nil;
    if (maxWidth > 80.0) self.maxWidth = maxWidth;

    BOOL hasName = self.peerName.length > 0;
    self.nameLabel.hidden = !hasName;
    self.nameLabel.text = self.peerName ?: @"";
    self.statusLabel.font = hasName
        ? [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
        : [UIFont systemFontOfSize:16.5 weight:UIFontWeightSemibold];
    self.statusLabel.text = [BSSChatSyncStatus displayTextForState:state] ?: @"";
    [self applyThemeColors];

    BOOL showSpinner = [BSSChatSyncStatus showsSpinnerForState:state];
    if (showSpinner) {
        [self startSpinner];
    } else {
        [self stopSpinner];
    }
    [self updateLayoutAndBounds];
}

- (void)updateLayoutAndBounds {
    BOOL hasName = !self.nameLabel.hidden && self.nameLabel.text.length > 0;
    BOOL showSpinner = self.spinnerVisible;
    CGFloat spinnerDim = hasName ? 12.0 : 15.0;
    CGFloat spacing = showSpinner ? (hasName ? 4.5 : 6.0) : 0.0;

    [self.statusLabel sizeToFit];
    CGSize rawStatusSize = self.statusLabel.bounds.size;
    CGFloat maxStatusLabelW = MAX(40.0, self.maxWidth - (showSpinner ? (spinnerDim + spacing) : 0.0));
    CGFloat statusLabelW = MIN(ceil(rawStatusSize.width), maxStatusLabelW);
    CGFloat statusLabelH = ceil(rawStatusSize.height);
    CGFloat statusRowW = (showSpinner ? (spinnerDim + spacing) : 0.0) + statusLabelW;
    CGFloat statusRowH = MAX(showSpinner ? spinnerDim : 0.0, statusLabelH);

    CGFloat nameW = 0.0;
    CGFloat nameH = 0.0;
    if (hasName) {
        [self.nameLabel sizeToFit];
        nameW = MIN(ceil(self.nameLabel.bounds.size.width), self.maxWidth);
        nameH = ceil(self.nameLabel.bounds.size.height);
    }

    CGFloat totalW = MAX(80.0, MIN(self.maxWidth, MAX(nameW, statusRowW)));
    CGFloat rowGap = hasName ? 1.5 : 0.0;
    CGFloat contentH = (hasName ? (nameH + rowGap) : 0.0) + statusRowH;
    CGFloat totalH = hasName ? MAX(36.0, contentH) : MAX(28.0, contentH);

    self.bounds = CGRectMake(0, 0, totalW, totalH);

    CGFloat startY = floor((totalH - contentH) / 2.0);
    if (hasName) {
        self.nameLabel.frame = CGRectMake(0, startY, totalW, nameH);
        startY += nameH + rowGap;
    }

    CGFloat statusStartX = floor((totalW - statusRowW) / 2.0);
    if (showSpinner) {
        self.spinnerHost.frame = CGRectMake(statusStartX, startY + floor((statusRowH - spinnerDim) / 2.0), spinnerDim, spinnerDim);
        [self layoutNativeActivitySpinnerInDim:spinnerDim];
        self.statusLabel.frame = CGRectMake(statusStartX + spinnerDim + spacing, startY + floor((statusRowH - statusLabelH) / 2.0), statusLabelW, statusLabelH);
    } else {
        self.statusLabel.frame = CGRectMake(statusStartX, startY + floor((statusRowH - statusLabelH) / 2.0), statusLabelW, statusLabelH);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat totalW = self.bounds.size.width;
    CGFloat totalH = self.bounds.size.height;
    if (totalW <= 0.0 || totalH <= 0.0) return;

    BOOL hasName = !self.nameLabel.hidden && self.nameLabel.text.length > 0;
    BOOL showSpinner = self.spinnerVisible;
    CGFloat spinnerDim = hasName ? 12.0 : 15.0;
    CGFloat spacing = showSpinner ? (hasName ? 4.5 : 6.0) : 0.0;

    CGSize rawStatusSize = [self.statusLabel sizeThatFits:CGSizeMake(totalW, 44.0)];
    CGFloat statusLabelW = MIN(ceil(rawStatusSize.width), MAX(40.0, totalW - (showSpinner ? (spinnerDim + spacing) : 0.0)));
    CGFloat statusLabelH = ceil(rawStatusSize.height);
    CGFloat statusRowW = (showSpinner ? (spinnerDim + spacing) : 0.0) + statusLabelW;
    CGFloat statusRowH = MAX(showSpinner ? spinnerDim : 0.0, statusLabelH);

    CGFloat nameH = hasName ? ceil([self.nameLabel sizeThatFits:CGSizeMake(totalW, 44.0)].height) : 0.0;
    CGFloat rowGap = hasName ? 1.5 : 0.0;
    CGFloat contentH = (hasName ? (nameH + rowGap) : 0.0) + statusRowH;
    CGFloat startY = floor((totalH - contentH) / 2.0);

    if (hasName) {
        self.nameLabel.frame = CGRectMake(0, startY, totalW, nameH);
        startY += nameH + rowGap;
    }
    CGFloat statusStartX = floor((totalW - statusRowW) / 2.0);
    if (showSpinner) {
        self.spinnerHost.frame = CGRectMake(statusStartX, startY + floor((statusRowH - spinnerDim) / 2.0), spinnerDim, spinnerDim);
        [self layoutNativeActivitySpinnerInDim:spinnerDim];
        self.statusLabel.frame = CGRectMake(statusStartX + spinnerDim + spacing, startY + floor((statusRowH - statusLabelH) / 2.0), statusLabelW, statusLabelH);
    } else {
        self.statusLabel.frame = CGRectMake(statusStartX, startY + floor((statusRowH - statusLabelH) / 2.0), statusLabelW, statusLabelH);
    }
}

- (CGSize)intrinsicContentSize {
    return self.bounds.size;
}

- (CGSize)sizeThatFits:(CGSize)size {
    (void)size;
    return self.bounds.size;
}

@end

@interface BSSChatSyncBinding : NSObject
@property(nonatomic, weak) UIViewController *controller;
@property(nonatomic, strong, nullable) UIView *savedTitleView;
@property(nonatomic, copy, nullable) NSString *savedTitle;
@property(nonatomic, copy, nullable) NSString *cachedPeerName;
@property(nonatomic, strong) BSSSyncTitleView *syncTitleView;
@property(nonatomic, strong, nullable) NSTimer *pollTimer;
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL visible;
@property(nonatomic) BSSChatSyncState lastState;
- (void)startMonitoring;
- (void)stopMonitoringAndRestore:(BOOL)restore;
- (void)refreshNow;
- (void)hostUpdatedTitleView;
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

- (BSSSyncTitleView *)syncTitleView {
    if (!_syncTitleView) {
        _syncTitleView = [[BSSSyncTitleView alloc] initWithFrame:CGRectMake(0, 0, 160, 36)];
    }
    return _syncTitleView;
}

- (CGFloat)availableTitleWidth {
    UIViewController *vc = self.controller;
    CGFloat barWidth = vc.navigationController.navigationBar.bounds.size.width;
    if (barWidth <= 0.0) barWidth = vc.view.window.bounds.size.width;
    if (barWidth <= 0.0) return 190.0;
    return MAX(120.0, MIN(220.0, barWidth - 160.0));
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

- (void)capturePeerNameFromController:(UIViewController *)vc {
    if (!vc) return;
    if (vc.navigationItem.titleView == self.syncTitleView) {
        if (self.savedTitleView) {
            NSString *fromSaved = BSCSPrimaryTitleFromViewTree(self.savedTitleView);
            if (fromSaved.length > 0) self.cachedPeerName = fromSaved;
        }
        return;
    }
    NSString *name = [BSSChatSyncStatus primaryTitleFromController:vc];
    if (name.length > 0) self.cachedPeerName = name;
}

- (void)startMonitoring {
    self.visible = YES;
    [self capturePeerNameFromController:self.controller];
    [self refreshNow];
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

- (void)stopMonitoringAndRestore:(BOOL)restore {
    self.visible = NO;
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    if (restore) {
        [self restoreOriginalTitle];
    }
}

- (void)hostUpdatedTitleView {
    UIViewController *vc = self.controller;
    if (!vc) return;
    if (!self.active) {
        [self capturePeerNameFromController:vc];
        return;
    }
    UIView *current = vc.navigationItem.titleView;
    if (current && current != self.syncTitleView) {
        self.savedTitleView = current;
        NSString *freshName = BSCSPrimaryTitleFromViewTree(current);
        if (freshName.length > 0) self.cachedPeerName = freshName;
        [self.syncTitleView applyState:self.lastState peerName:self.cachedPeerName maxWidth:[self availableTitleWidth]];
        vc.navigationItem.titleView = self.syncTitleView;
    }
}

- (void)applySyncState:(BSSChatSyncState)state source:(NSString *)source mainController:(UIViewController *)mainVC {
    UIViewController *vc = self.controller;
    if (!vc) return;
    if (!self.active) {
        UIView *current = vc.navigationItem.titleView;
        if (current != self.syncTitleView) {
            self.savedTitleView = current;
            self.savedTitle = vc.navigationItem.title;
        }
        [self capturePeerNameFromController:vc];
        self.active = YES;
    }
    if (self.lastState != state) {
        self.lastState = state;
        [BSSSettings.shared record:[NSString stringWithFormat:@"sync status state=%ld source=%@ hasName=%d", (long)state, source ?: @"unknown", self.cachedPeerName.length > 0]];
    }
    [self.syncTitleView syncNativeSpinnerFromMainController:mainVC];
    [self.syncTitleView applyState:state peerName:self.cachedPeerName maxWidth:[self availableTitleWidth]];
    if (vc.navigationItem.titleView != self.syncTitleView) {
        vc.navigationItem.titleView = self.syncTitleView;
        if (vc.isViewLoaded) [vc.view setNeedsLayout];
    }
}

- (void)restoreOriginalTitle {
    UIViewController *vc = self.controller;
    if (self.active) {
        [self.syncTitleView stopSpinner];
        if (vc && vc.navigationItem.titleView == self.syncTitleView) {
            vc.navigationItem.titleView = self.savedTitleView;
            if (!self.savedTitleView && self.savedTitle) {
                vc.navigationItem.title = self.savedTitle;
            }
            if (vc.isViewLoaded) {
                [vc.view setNeedsLayout];
            }
        }
        if (self.lastState != BSSChatSyncStateIdle) {
            [BSSSettings.shared record:@"sync status state=0 restored=1"];
        }
    }
    self.active = NO;
    self.lastState = BSSChatSyncStateIdle;
    self.savedTitleView = nil;
    self.savedTitle = nil;
}

- (void)refreshNow {
    UIViewController *vc = self.controller;
    if (!vc || !self.visible) return;
    if (!chatSyncStatusEnabled || !chatSyncStatusEnabled()) {
        if (self.active) [self restoreOriginalTitle];
        return;
    }
    UIViewController *mainVC = [self resolveMainController];
    NSString *source = nil;
    BSSChatSyncState state = [BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source];
    if (state != BSSChatSyncStateIdle) {
        [self applySyncState:state source:source mainController:mainVC];
    } else if (self.active) {
        [self restoreOriginalTitle];
    }
}

- (void)dealloc {
    [self.pollTimer invalidate];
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

BOOL BSSInstallChatSyncStatus(BOOL (^enabled)(void)) {
    static BOOL done = NO;
    if (done) return YES;
    Class chatCls = NSClassFromString(@"BaseMsgContentViewController");
    if (!chatCls) return NO;
    chatSyncStatusEnabled = [enabled copy];

    BOOL chatWillAppear = BSCSHookVoidBool(chatCls, @selector(viewWillAppear:), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) startMonitoring];
    });
    BOOL chatDidAppear = BSCSHookVoidBool(chatCls, @selector(viewDidAppear:), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) startMonitoring];
    });
    BSCSHookVoidBool(chatCls, @selector(viewWillDisappear:), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) stopMonitoringAndRestore:YES];
    });
    BSCSHookVoid0(chatCls, NSSelectorFromString(@"initTitleView"), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) hostUpdatedTitleView];
    });
    BSCSHookVoidObj(chatCls, NSSelectorFromString(@"updateTitleView:"), ^(UIViewController *vc) {
        [BSCSBindingFor(vc) hostUpdatedTitleView];
    });

    Class mainCls = NSClassFromString(@"NewMainFrameViewController") ?: NSClassFromString(@"MainFrameViewController");
    BOOL mainHooked = NO;
    if (mainCls) {
        void (^onMainUpdate)(UIViewController *) = ^(UIViewController *vc) {
            BSCSWeakMainController = vc;
            BSCSBroadcastRefresh();
        };
        mainHooked |= BSCSHookVoid0(mainCls, @selector(viewDidLoad), onMainUpdate);
        mainHooked |= BSCSHookVoidBool(mainCls, @selector(viewWillAppear:), onMainUpdate);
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
            BSCSBroadcastRefresh();
        }];
    }

    done = chatWillAppear || chatDidAppear;
    [BSSSettings.shared record:[NSString stringWithFormat:@"sync status hooks main=%d chat=%d", mainHooked, done]];
    return done;
}

#else

BOOL BSSInstallChatSyncStatus(BOOL (^enabled)(void)) {
    (void)enabled;
    return NO;
}

#endif
