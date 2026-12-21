#import "BSChatSyncStatus.h"
#import "BSSettings.h"
#import <TargetConditionals.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <math.h>
#if TARGET_OS_IPHONE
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

        for (NSString *getter in @[@"text", @"title", @"m_nsTitle"]) {
            id raw = BSCSGetObject(node, getter);
            if ([raw isKindOfClass:NSString.class]) {
                BSSChatSyncState st = [BSSChatSyncStatus stateFromTitleText:(NSString *)raw];
                if (st != BSSChatSyncStateIdle) return st;
            }
        }
        id attrText = BSCSGetObject(node, @"attributedText");
        if ([attrText isKindOfClass:NSAttributedString.class]) {
            BSSChatSyncState st = [BSSChatSyncStatus stateFromTitleText:[(NSAttributedString *)attrText string]];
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
        case BSSChatSyncStateReceiving: return @"收取中...";
        case BSSChatSyncStateConnecting: return @"连接中...";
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

@interface BSSSyncTitleView : UIView
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic) BSSChatSyncState currentState;
- (void)applyState:(BSSChatSyncState)state;
@end

@implementation BSSSyncTitleView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;

        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spinner.hidesWhenStopped = YES;
        [self addSubview:spinner];
        _spinner = spinner;

        UILabel *label = [UILabel new];
        label.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
        label.textAlignment = NSTextAlignmentCenter;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:label];
        _label = label;

        [self applyThemeColors];
    }
    return self;
}

- (void)applyThemeColors {
    UIColor *fg = BSCSLabelColor();
    self.label.textColor = fg;
    self.spinner.color = fg;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyThemeColors];
    }
}

- (void)applyState:(BSSChatSyncState)state {
    self.currentState = state;
    [self applyThemeColors];
    NSString *text = [BSSChatSyncStatus displayTextForState:state] ?: @"";
    BOOL showSpinner = [BSSChatSyncStatus showsSpinnerForState:state];
    self.label.text = text;
    if (showSpinner) {
        self.spinner.hidden = NO;
        if (!self.spinner.isAnimating) [self.spinner startAnimating];
    } else {
        if (self.spinner.isAnimating) [self.spinner stopAnimating];
        self.spinner.hidden = YES;
    }
    [self updateLayoutAndBounds];
}

- (void)updateLayoutAndBounds {
    [self.label sizeToFit];
    CGSize labelSize = self.label.bounds.size;
    BOOL showSpinner = !self.spinner.hidden;
    CGSize spinnerSize = showSpinner ? [self.spinner sizeThatFits:CGSizeZero] : CGSizeZero;
    CGFloat spacing = showSpinner ? 6.0 : 0.0;
    CGFloat totalWidth = ceil(spinnerSize.width + spacing + labelSize.width);
    CGFloat totalHeight = MAX(28.0, ceil(MAX(spinnerSize.height, labelSize.height)));

    CGRect bounds = CGRectMake(0, 0, MAX(totalWidth, 44.0), totalHeight);
    self.bounds = bounds;

    CGFloat startX = floor((bounds.size.width - totalWidth) / 2.0);
    if (showSpinner) {
        self.spinner.frame = CGRectMake(startX, floor((totalHeight - spinnerSize.height) / 2.0), spinnerSize.width, spinnerSize.height);
        self.label.frame = CGRectMake(startX + spinnerSize.width + spacing, floor((totalHeight - labelSize.height) / 2.0), labelSize.width, labelSize.height);
    } else {
        self.label.frame = CGRectMake(startX, floor((totalHeight - labelSize.height) / 2.0), labelSize.width, labelSize.height);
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
        _syncTitleView = [[BSSSyncTitleView alloc] initWithFrame:CGRectMake(0, 0, 120, 28)];
    }
    return _syncTitleView;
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

- (void)startMonitoring {
    self.visible = YES;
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
    if (!vc || !self.active) return;
    UIView *current = vc.navigationItem.titleView;
    if (current && current != self.syncTitleView) {
        // Capture WeChat's latest native title view so we restore it cleanly when syncing finishes.
        self.savedTitleView = current;
        vc.navigationItem.titleView = self.syncTitleView;
    }
}

- (void)applySyncState:(BSSChatSyncState)state source:(NSString *)source {
    UIViewController *vc = self.controller;
    if (!vc) return;
    if (!self.active) {
        UIView *current = vc.navigationItem.titleView;
        if (current != self.syncTitleView) {
            self.savedTitleView = current;
            self.savedTitle = vc.navigationItem.title;
        }
        self.active = YES;
    }
    if (self.lastState != state) {
        self.lastState = state;
        [BSSSettings.shared record:[NSString stringWithFormat:@"sync status state=%ld source=%@", (long)state, source ?: @"unknown"]];
    }
    [self.syncTitleView applyState:state];
    if (vc.navigationItem.titleView != self.syncTitleView) {
        vc.navigationItem.titleView = self.syncTitleView;
    }
}

- (void)restoreOriginalTitle {
    UIViewController *vc = self.controller;
    if (self.active) {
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
        [self applySyncState:state source:source];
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
