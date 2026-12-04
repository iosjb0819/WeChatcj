#import "BSChatTitleProfile.h"
#import "BSSettings.h"
#import <TargetConditionals.h>
#import <objc/message.h>
#import <objc/runtime.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif

static id BSCTGetObject(id target, NSString *name) {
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

static BOOL BSCTGetBool(id target, NSString *name, BOOL *known) {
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

static BOOL BSCTInvokeVoid0(id target, NSString *name) {
    if (!target || !name.length) return NO;
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2 || strcmp(sig.methodReturnType, "v")) return NO;
        ((void (*)(id, SEL))objc_msgSend)(target, sel);
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static BOOL BSCTInvokeVoid1(id target, NSString *name, id arg) {
    if (!target || !name.length) return NO;
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3 || strcmp(sig.methodReturnType, "v")) return NO;
        if ([sig getArgumentTypeAtIndex:2][0] != '@') return NO;
        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static BOOL BSCTInvokeVoidInt(id target, NSString *name, int arg) {
    if (!target || !name.length) return NO;
    SEL sel = NSSelectorFromString(name);
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3 || strcmp(sig.methodReturnType, "v")) return NO;
        const char *argType = [sig getArgumentTypeAtIndex:2];
        if (strcmp(argType, @encode(int)) && strcmp(argType, @encode(unsigned int)) &&
            strcmp(argType, @encode(NSInteger)) && strcmp(argType, @encode(NSUInteger))) {
            return NO;
        }
        ((void (*)(id, SEL, int))objc_msgSend)(target, sel, arg);
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static BOOL BSCTPushController(id nav, id targetVC) {
    if (!nav || !targetVC) return NO;
    SEL sel = NSSelectorFromString(@"pushViewController:animated:");
    @try {
        if (![nav respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [nav methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 4 || strcmp(sig.methodReturnType, "v")) return NO;
        if ([sig getArgumentTypeAtIndex:2][0] != '@') return NO;
        const char *boolArg = [sig getArgumentTypeAtIndex:3];
        if (strcmp(boolArg, @encode(BOOL)) && strcmp(boolArg, "c")) return NO;
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(nav, sel, targetVC, YES);
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static const void *BSCTOwnedSearchHelperKey = &BSCTOwnedSearchHelperKey;

static id BSCTSearchHelperForController(id controller) {
    for (NSString *getter in @[@"getMsgSearchHelper", @"m_msgSearchHelper", @"msgSearchHelper"]) {
        id helper = BSCTGetObject(controller, getter);
        if (helper) return helper;
    }
    for (NSString *ivarName in @[@"m_msgSearchHelper", @"_m_msgSearchHelper", @"msgSearchHelper"]) {
        Ivar ivar = class_getInstanceVariable([controller class], ivarName.UTF8String);
        if (ivar) {
            const char *encoding = ivar_getTypeEncoding(ivar);
            if (encoding && encoding[0] == '@') {
                id helper = object_getIvar(controller, ivar);
                if (helper) return helper;
            }
        }
    }
    return objc_getAssociatedObject(controller, BSCTOwnedSearchHelperKey);
}

static id BSCTCreateMsgSearchHelper(id controller) {
    Class cls = NSClassFromString(@"MsgSearchHelper");
    if (!cls || !controller) return nil;
    SEL initSel = NSSelectorFromString(@"initWithContentsController:");
    @try {
        if (![cls instancesRespondToSelector:initSel]) return nil;
        NSMethodSignature *sig = [cls instanceMethodSignatureForSelector:initSel];
        if (!sig || sig.numberOfArguments != 3 || sig.methodReturnType[0] != '@' || [sig getArgumentTypeAtIndex:2][0] != '@') return nil;
        void *rawObj = ((void *(*)(Class, SEL))objc_msgSend)(cls, @selector(alloc));
        if (!rawObj) return nil;
        void *rawHelper = ((void *(*)(void *, SEL, id))objc_msgSend)(rawObj, initSel, controller);
        id helper = rawHelper ? (__bridge_transfer id)rawHelper : nil;
        if (!helper) return nil;
        if (!BSCTInvokeVoid1(helper, @"setM_delegate:", controller)) {
            BSCTInvokeVoid1(helper, @"setDelegate:", controller);
        }
        objc_setAssociatedObject(controller, BSCTOwnedSearchHelperKey, helper, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return helper;
    } @catch (__unused NSException *e) {
        return nil;
    }
}

#if TARGET_OS_IPHONE
static NSString *BSCTSearchSelectorHint(id target) {
    if (!target) return @"";
    NSMutableArray<NSString *> *matches = [NSMutableArray new];
    Class cls = [target class];
    for (int depth = 0; cls && depth < 3 && matches.count < 8; depth++, cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        for (unsigned int i = 0; i < count && matches.count < 8; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            if ([name rangeOfString:@"search" options:NSCaseInsensitiveSearch].location != NSNotFound &&
                ![matches containsObject:name]) {
                [matches addObject:name];
            }
        }
        free(methods);
    }
    return [matches componentsJoinedByString:@","];
}
#endif

@implementation BSSChatTitleProfile

+ (nullable id)logicDelegateForController:(nullable id)controller {
    if (!controller) return nil;
    for (NSString *getter in @[@"m_delegate", @"delegate", @"getLogicController"]) {
        id candidate = BSCTGetObject(controller, getter);
        if (candidate && candidate != controller) return candidate;
    }
    return nil;
}

+ (nullable id)contactForController:(nullable id)controller {
    if (!controller) return nil;
    for (NSString *getter in @[@"GetContact", @"getContact", @"getChatContact", @"m_contact"]) {
        id contact = BSCTGetObject(controller, getter);
        if (contact) return contact;
    }
    id delegate = [self logicDelegateForController:controller];
    if (delegate) {
        for (NSString *getter in @[@"GetContact", @"getContact", @"m_contact"]) {
            id contact = BSCTGetObject(delegate, getter);
            if (contact) return contact;
        }
    }
    return nil;
}

+ (BSSChatKind)chatKindForController:(nullable id)controller contact:(nullable id)contact {
    if (!controller && !contact) return BSSChatKindUnknown;
    id resolvedContact = contact ?: [self contactForController:controller];
    if (resolvedContact) {
        for (NSString *flag in @[@"isChatroom", @"isChatRoom"]) {
            BOOL known = NO;
            BOOL isRoom = BSCTGetBool(resolvedContact, flag, &known);
            if (known) return isRoom ? BSSChatKindGroup : BSSChatKindSingle;
        }
        id usrName = BSCTGetObject(resolvedContact, @"m_nsUsrName");
        if ([usrName isKindOfClass:NSString.class] && [(NSString *)usrName length] > 0) {
            NSString *u = (NSString *)usrName;
            if ([u hasSuffix:@"@chatroom"] || [u hasSuffix:@"@im.chatroom"]) {
                return BSSChatKindGroup;
            }
            return BSSChatKindSingle;
        }
    }
    id delegate = [self logicDelegateForController:controller];
    if (delegate) {
        NSString *clsName = NSStringFromClass([delegate class]) ?: @"";
        if ([clsName containsString:@"RoomContentLogic"] || [clsName containsString:@"ChatRoom"]) {
            return BSSChatKindGroup;
        }
    }
    return resolvedContact ? BSSChatKindSingle : BSSChatKindUnknown;
}

+ (BOOL)openDetailForController:(nullable id)controller {
    return [self openDetailForController:controller routeUsed:nil];
}

+ (BOOL)openDetailForController:(nullable id)controller routeUsed:(NSString * _Nullable * _Nullable)routeUsed {
    if (routeUsed) *routeUsed = nil;
    if (!controller) return NO;

    id contact = [self contactForController:controller];
    id delegate = [self logicDelegateForController:controller];
    BSSChatKind kind = [self chatKindForController:controller contact:contact];

    BOOL ok = NO;
    NSString *route = nil;

    if (kind == BSSChatKindGroup) {
        if (BSCTInvokeVoid1(controller, @"openChatInfo:", nil)) {
            ok = YES; route = @"vc.openChatInfo:";
        } else if (BSCTInvokeVoid1(controller, @"showChatInfo:", nil)) {
            ok = YES; route = @"vc.showChatInfo:";
        } else if (BSCTInvokeVoid0(delegate, @"OpenDetailInfo")) {
            ok = YES; route = @"delegate.OpenDetailInfo";
        } else if (BSCTInvokeVoid0(delegate, @"openDetailInfo")) {
            ok = YES; route = @"delegate.openDetailInfo";
        } else if (BSCTInvokeVoid0(controller, @"OpenDetailInfo")) {
            ok = YES; route = @"vc.OpenDetailInfo";
        }
    } else if (kind == BSSChatKindSingle && contact) {
        if (BSCTInvokeVoid1(controller, @"OpenContactInfo:", contact)) {
            ok = YES; route = @"vc.OpenContactInfo:";
        } else if (BSCTInvokeVoid1(controller, @"openContactInfo:", contact)) {
            ok = YES; route = @"vc.openContactInfo:";
        } else if (BSCTInvokeVoid1(delegate, @"OpenContactInfo:", contact)) {
            ok = YES; route = @"delegate.OpenContactInfo:";
        } else if (BSCTInvokeVoid1(delegate, @"openContactInfo:", contact)) {
            ok = YES; route = @"delegate.openContactInfo:";
        } else {
            Class infoClass = NSClassFromString(@"ContactInfoViewController");
            id nav = BSCTGetObject(controller, @"navigationController");
            if (infoClass && nav) {
                id infoVC = [[infoClass alloc] init];
                if (infoVC && BSCTInvokeVoid1(infoVC, @"setM_contact:", contact)) {
                    if (BSCTPushController(nav, infoVC)) {
                        ok = YES; route = @"push.ContactInfoViewController";
                    }
                }
            }
        }
    }

    if (routeUsed) *routeUsed = route;
    return ok;
}

+ (BOOL)openSearchForController:(nullable id)controller {
    return [self openSearchForController:controller routeUsed:nil];
}

+ (BOOL)openSearchForController:(nullable id)controller routeUsed:(NSString * _Nullable * _Nullable)routeUsed {
    if (routeUsed) *routeUsed = nil;
    if (!controller) return NO;

    BOOL ok = NO;
    NSString *route = nil;

    // 1. Primary native "查找聊天内容" (date/media/files/links) via MsgSearchHelper.
    id helper = BSCTSearchHelperForController(controller);
    BOOL createdHelper = NO;
    if (!helper) {
        if (BSCTInvokeVoidInt(controller, @"initMsgSearchHelper:", 1) ||
            BSCTInvokeVoid0(controller, @"initMsgSearchHelper")) {
            helper = BSCTSearchHelperForController(controller);
        }
    }
    if (!helper) {
        helper = BSCTCreateMsgSearchHelper(controller);
        createdHelper = (helper != nil);
    }
    if (helper) {
        if (BSCTInvokeVoid0(helper, @"startSearch")) {
            ok = YES; route = createdHelper ? @"createdHelper.startSearch" : @"helper.startSearch";
        } else if (BSCTInvokeVoid1(helper, @"startSearch:", nil)) {
            ok = YES; route = createdHelper ? @"createdHelper.startSearch:" : @"helper.startSearch:";
        }
    }

    // 2. Fallback to BaseMsgContentLogicController search history entry points.
    if (!ok) {
        id delegate = [self logicDelegateForController:controller];
        for (NSString *selName in @[@"OpenSearchChatHistory", @"openSearchChatHistory", @"openMsgSearch", @"onSearchMsg"]) {
            if (BSCTInvokeVoid0(delegate, selName)) {
                ok = YES; route = [@"delegate." stringByAppendingString:selName];
                break;
            }
        }
    }

    // 3. Last-resort direct VC search selectors.
    if (!ok) {
        for (NSString *selName in @[@"openMsgSearch", @"onSearchMsg", @"startMsgSearch", @"startSearch", @"showMsgSearch", @"onSearchItem"]) {
            if (BSCTInvokeVoid0(controller, selName)) {
                ok = YES; route = [@"vc." stringByAppendingString:selName];
                break;
            }
        }
    }
    if (!ok) {
        for (NSString *selName in @[@"openMsgSearch:", @"onSearchMsg:", @"onClickSearch:", @"onSearchButton:"]) {
            if (BSCTInvokeVoid1(controller, selName, nil)) {
                ok = YES; route = [@"vc." stringByAppendingString:selName];
                break;
            }
        }
    }

    if (routeUsed) *routeUsed = route;
    return ok;
}

@end

#if TARGET_OS_IPHONE

static BOOL (^titleProfileEnabled)(void);
static const void *titleStateKey = &titleStateKey;

@interface BSSChatTitleState : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, weak) UIViewController *controller;
@property(nonatomic, weak) UIView *titleView;
@property(nonatomic, strong) UITapGestureRecognizer *tap;
@property(nonatomic, strong) UILongPressGestureRecognizer *longPress;
- (void)attachIfNeeded;
@end

static BSSChatTitleState *titleStateFor(UIViewController *vc) {
    BSSChatTitleState *s = objc_getAssociatedObject(vc, titleStateKey);
    if (!s) {
        s = [BSSChatTitleState new];
        s.controller = vc;
        objc_setAssociatedObject(vc, titleStateKey, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return s;
}

@implementation BSSChatTitleState

- (UIView *)resolveTitleView:(UIViewController *)vc {
    UIView *tv = vc.navigationItem.titleView;
    if ([tv isKindOfClass:UIView.class]) return tv;
    for (NSString *getter in @[@"getTitleView", @"m_titleView"]) {
        id alt = BSCTGetObject(vc, getter);
        if ([alt isKindOfClass:UIView.class]) return (UIView *)alt;
    }
    return nil;
}

- (void)attachIfNeeded {
    UIViewController *vc = self.controller;
    if (!vc || !vc.isViewLoaded) return;
    UIView *tv = [self resolveTitleView:vc];
    if (!tv) return;
    tv.userInteractionEnabled = YES;
    if (self.titleView == tv && self.tap && self.tap.view == tv && self.longPress && self.longPress.view == tv) return;
    if (self.tap && self.tap.view) {
        [self.tap.view removeGestureRecognizer:self.tap];
    }
    if (self.longPress && self.longPress.view) {
        [self.longPress.view removeGestureRecognizer:self.longPress];
    }
    if (!self.longPress) {
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        // Telegram-style snappy long-press duration (~0.40s).
        lp.minimumPressDuration = 0.40;
        lp.allowableMovement = 14.0;
        lp.cancelsTouchesInView = YES;
        lp.delegate = self;
        self.longPress = lp;
    }
    if (!self.tap) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.numberOfTapsRequired = 1;
        tap.numberOfTouchesRequired = 1;
        tap.cancelsTouchesInView = YES;
        tap.delegate = self;
        [tap requireGestureRecognizerToFail:self.longPress];
        self.tap = tap;
    }
    [tv addGestureRecognizer:self.longPress];
    [tv addGestureRecognizer:self.tap];
    self.titleView = tv;
}

- (BOOL)canTriggerOnController:(UIViewController *)vc {
    if (!titleProfileEnabled || !titleProfileEnabled()) return NO;
    if (!vc || !vc.view.window || vc.presentedViewController) return NO;
    if (vc.navigationController && vc.navigationController.topViewController != vc) return NO;
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return [self canTriggerOnController:self.controller];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

- (void)handleTap:(UITapGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded) return;
    UIViewController *vc = self.controller;
    if (![self canTriggerOnController:vc]) return;
    NSString *route = nil;
    BSSChatKind kind = [BSSChatTitleProfile chatKindForController:vc contact:nil];
    BOOL ok = [BSSChatTitleProfile openDetailForController:vc routeUsed:&route];
    [BSSSettings.shared record:[NSString stringWithFormat:@"title tap kind=%ld dispatched=%d route=%@", (long)kind, ok, route ?: @"none"]];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIViewController *vc = self.controller;
    if (![self canTriggerOnController:vc]) return;
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback prepare];
    NSString *route = nil;
    BOOL ok = [BSSChatTitleProfile openSearchForController:vc routeUsed:&route];
    if (ok) {
        [feedback impactOccurred];
        [BSSSettings.shared record:[NSString stringWithFormat:@"title long-press search dispatched=1 route=%@", route ?: @"unknown"]];
    } else {
        NSString *hint = BSCTSearchSelectorHint(vc);
        [BSSSettings.shared record:[NSString stringWithFormat:@"title long-press search dispatched=0 hints=%@", hint]];
    }
}

@end

static BOOL BSCTValidVoidMethod(Method m, NSUInteger argc, BOOL objectArg) {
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

static BOOL BSCTHookVoid0(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCTValidVoidMethod(m, 2, NO)) return NO;
    IMP orig = method_getImplementation(m);
    class_replaceMethod(cls, sel, imp_implementationWithBlock(^(UIViewController *vc) {
        ((void (*)(id, SEL))orig)(vc, sel);
        after(vc);
    }), method_getTypeEncoding(m));
    return YES;
}

static BOOL BSCTHookVoidBool(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCTValidVoidMethod(m, 3, NO)) return NO;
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

static BOOL BSCTHookVoidObj(Class cls, SEL sel, void (^after)(UIViewController *)) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!BSCTValidVoidMethod(m, 3, YES)) return NO;
    IMP orig = method_getImplementation(m);
    class_replaceMethod(cls, sel, imp_implementationWithBlock(^(UIViewController *vc, id arg) {
        ((void (*)(id, SEL, id))orig)(vc, sel, arg);
        after(vc);
    }), method_getTypeEncoding(m));
    return YES;
}

BOOL BSSInstallChatTitleProfile(BOOL (^enabled)(void)) {
    static BOOL done = NO;
    if (done) return YES;
    Class cls = NSClassFromString(@"BaseMsgContentViewController");
    if (!cls) return NO;
    titleProfileEnabled = [enabled copy];
    void (^attach)(UIViewController *) = ^(UIViewController *vc) {
        [titleStateFor(vc) attachIfNeeded];
    };
    BOOL hookedAppear = BSCTHookVoidBool(cls, @selector(viewDidAppear:), attach);
    BOOL hookedLayout = BSCTHookVoid0(cls, @selector(viewDidLayoutSubviews), attach);
    BSCTHookVoid0(cls, NSSelectorFromString(@"initTitleView"), attach);
    BSCTHookVoidObj(cls, NSSelectorFromString(@"updateTitleView:"), attach);
    done = hookedAppear || hookedLayout;
    return done;
}

#else

BOOL BSSInstallChatTitleProfile(BOOL (^enabled)(void)) {
    (void)enabled;
    return NO;
}

#endif
