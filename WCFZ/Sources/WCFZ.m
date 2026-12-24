#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "WCFZSettings.h"
#import "WCFZRegistration.h"
#import "WCFZVersion.h"
#import "BSGestureGate.h"
#import "BSMotion.h"
#import "BSReadingReturn.h"
#import "BSChatTitleProfile.h"
#import "BSChatSyncStatus.h"
#import "FEHooks.h"
#import "FESwipeFloat.h"
#import "MFDataExtractor.h"
#import "MFAutoForwardStore.h"
#import "MFForwardPlugin.h"
#include <math.h>

static BOOL WCFZIsWeChatHost(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    if ([bundle.bundlePath.pathExtension isEqualToString:@"appex"]) return NO;
    return [bundle.infoDictionary[@"CFBundleExecutable"] isEqualToString:@"WeChat"] ||
           [bundle.bundleIdentifier isEqualToString:@"com.tencent.xin"] ||
           (NSClassFromString(@"CommonMessageCellView") && NSClassFromString(@"BaseMsgContentViewController")) ||
           NSClassFromString(@"WCTimeLineViewController") != Nil;
}

static id WCFZGet(id target, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    @try {
        NSMethodSignature *s = [target methodSignatureForSelector:sel];
        if (![target respondsToSelector:sel] || s.numberOfArguments != 2 || s.methodReturnType[0] != '@') return nil;
        return ((id(*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (NSException *e) {
        [WCFZSettings.shared record:[@"getter exception " stringByAppendingString:e.name]];
        return nil;
    }
}

static BOOL WCFZBool(id target, NSString *name, BOOL *known) {
    *known = NO;
    @try {
        SEL sel = NSSelectorFromString(name);
        NSMethodSignature *s = [target methodSignatureForSelector:sel];
        if (![target respondsToSelector:sel] || s.numberOfArguments != 2 || (strcmp(s.methodReturnType, @encode(BOOL)) && strcmp(s.methodReturnType, "c"))) return NO;
        *known = YES;
        return ((BOOL(*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (__unused NSException *e) {
        *known = NO;
        return NO;
    }
}

static BOOL WCFZInvoke(id target, NSString *name, id argument, BOOL hasArgument) {
    @try {
        SEL sel = NSSelectorFromString(name);
        NSMethodSignature *s = [target methodSignatureForSelector:sel];
        if (![target respondsToSelector:sel] || s.numberOfArguments != (hasArgument ? 3 : 2) || strcmp(s.methodReturnType, "v")) return NO;
        if (hasArgument && [s getArgumentTypeAtIndex:2][0] != '@') return NO;
        if (hasArgument) ((void(*)(id, SEL, id))objc_msgSend)(target, sel, argument);
        else ((void(*)(id, SEL))objc_msgSend)(target, sel);
        return YES;
    } @catch (NSException *e) {
        [WCFZSettings.shared record:[@"action exception " stringByAppendingString:e.name]];
        return NO;
    }
}

static UIViewController *WCFZController(UIResponder *v) {
    for (NSUInteger i = 0; v && i < 40; i++, v = v.nextResponder) {
        if ([v isKindOfClass:UIViewController.class]) return (UIViewController *)v;
    }
    return nil;
}

static NSString *WCFZActionName(NSInteger action) {
    return action >= 0 && action < 4 ? @[@"不操作", @"引用", @"撤回", @"删除"][action] : @"不支持";
}

static void WCFZAlert(UIViewController *vc, NSString *message) {
    if (!vc || vc.presentedViewController) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:WCFZ_NAME message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}

#pragma mark - Native WeChat 8.0.81 Settings UI

static UIColor *WCFZWeChatColor(NSString *name, UIColor *fallback) {
    id color = WCFZGet(NSClassFromString(@"WCColor"), name);
    return [color isKindOfClass:UIColor.class] ? (UIColor *)color : fallback;
}

static UIColor *WCFZWeChatGreen(void) {
    return [UIColor colorWithRed:7.0 / 255.0 green:193.0 / 255.0 blue:96.0 / 255.0 alpha:1.0];
}

static UITableViewCell *WCFZSettingsCell(void) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = WCFZWeChatColor(@"cellBackgroundColor", UIColor.secondarySystemGroupedBackgroundColor);
    cell.textLabel.textColor = WCFZWeChatColor(@"labelColor", UIColor.labelColor);
    cell.detailTextLabel.textColor = WCFZWeChatColor(@"secondaryLabelColor", UIColor.secondaryLabelColor);
    for (UILabel *label in @[cell.textLabel, cell.detailTextLabel]) {
        label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        label.adjustsFontForContentSizeCategory = YES;
        label.numberOfLines = 0;
    }
    return cell;
}

static UISwitch *WCFZNativeSwitch(BOOL on, NSString *key, BOOL enabled, id target, SEL action) {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.onTintColor = WCFZWeChatGreen();
    sw.on = on;
    sw.accessibilityIdentifier = key;
    sw.enabled = enabled;
    [sw addTarget:target action:action forControlEvents:UIControlEventValueChanged];
    return sw;
}

@interface WCFZBasePanel : UITableViewController
@end

@implementation WCFZBasePanel
- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)applyTheme {
    self.tableView.backgroundColor = WCFZWeChatColor(@"backgroundColor", UIColor.systemGroupedBackgroundColor);
    self.tableView.separatorColor = WCFZWeChatColor(@"seperatorColor", UIColor.separatorColor);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 52;
    self.tableView.sectionFooterHeight = 0.01;
    [self applyTheme];
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationProtectedDataDidBecomeAvailable]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:) name:name object:nil];
    }
}

- (void)refresh:(NSNotification *)notification {
    [WCFZSettings.shared reload];
    [self applyTheme];
    [self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh:nil];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (self.isViewLoaded && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) {
        [self applyTheme];
        [self.tableView reloadData];
    }
}

- (void)tableView:(UITableView *)tv willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
        header.textLabel.textColor = WCFZWeChatColor(@"secondaryLabelColor", UIColor.secondaryLabelColor);
        header.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end

@interface WCFZDiagnosticsPanel : WCFZBasePanel
@end

@implementation WCFZDiagnosticsPanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"诊断与版本";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return 7; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *c = WCFZSettingsCell();
    c.textLabel.text = @[@"配置状态", @"浮窗模块", @"朋友圈模块", @"自动转圈", @"重新读取配置", @"导出诊断日志", @"版本"][p.row];
    if (p.row == 0) {
        c.detailTextLabel.text = WCFZSettings.shared.available ? @"正常" : @"读取异常";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (p.row == 1) {
        c.detailTextLabel.text = [NSString stringWithFormat:@"上限 %lu · 手势%@", (unsigned long)FECapacity(), FESwipeFloatInstalled() ? @"就绪" : @"待机"];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (p.row == 2) {
        c.detailTextLabel.text = MFCurrentHookStatusSummary();
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (p.row == 3) {
        c.detailTextLabel.text = MFAutoForwardStatusSummary();
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (p.row == 6) {
        c.detailTextLabel.text = WCFZ_VERSION_LABEL;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tv deselectRowAtIndexPath:p animated:YES];
    if (p.row == 4) {
        [WCFZSettings.shared reload];
        [tv reloadData];
    } else if (p.row == 5) {
        [self exportLog:p];
    }
}

- (void)exportLog:(NSIndexPath *)p {
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:@"WCFZ-Export"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error]) {
        WCFZAlert(self, @"暂时无法生成日志文件");
        return;
    }
    NSString *path = [folder stringByAppendingPathComponent:@"WCFZ-diagnostics.txt"];
    if (![[WCFZSettings.shared diagnosticReport] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        WCFZAlert(self, @"日志写入失败，请稍后重试");
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.tableView;
    share.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:p];
    [self presentViewController:share animated:YES completion:nil];
}
@end

@interface WCFZPanel : WCFZBasePanel
@end

@implementation WCFZPanel

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = WCFZ_NAME;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 10; // 聊天
        case 1: return 2;  // 浮窗
        case 2: return 3;  // 朋友圈
        default: return 1; // 诊断与版本
    }
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"聊天";
        case 1: return @"浮窗";
        case 2: return @"朋友圈";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)section {
    return 8.0;
}

- (NSString *)keyForIndexPath:(NSIndexPath *)p {
    if (p.section == 0) {
        return @[@"left", @"ownLeft", @"peerLeft", @"right", @"ownRight", @"peerRight",
                 @"jump", @"titleProfile", @"chatSyncStatus", @"titleGlass"][p.row];
    }
    if (p.section == 1) {
        return @[@"floatCapacity", @"floatSwipe"][p.row];
    }
    if (p.section == 2 && p.row == 0) {
        return @"momentsForward";
    }
    return nil;
}

- (BOOL)isActionPickerRow:(NSIndexPath *)p {
    return p.section == 0 && (p.row == 1 || p.row == 2 || p.row == 4 || p.row == 5);
}

- (BOOL)isOwnMessageRow:(NSIndexPath *)p {
    return p.section == 0 && (p.row == 1 || p.row == 4);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *c = WCFZSettingsCell();
    BOOL available = WCFZSettings.shared.available;
    NSDictionary<NSString *, NSNumber *> *values = WCFZSettings.shared.values;

    if (p.section == 3) {
        c.textLabel.text = @"诊断与版本";
        c.detailTextLabel.text = available ? WCFZ_VERSION_LABEL : @"读取异常";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    if (p.section == 2 && p.row == 1) {
        c.textLabel.text = @"自动转圈";
        c.accessoryView = WCFZNativeSwitch(MFIsAutoForwardEnabled(), @"autoForward", YES, self, @selector(toggleAutoForward:));
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (p.section == 2 && p.row == 2) {
        c.textLabel.text = @"跟转好友";
        c.detailTextLabel.text = MFAutoForwardTargetSummary();
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }

    NSString *key = [self keyForIndexPath:p];
    if ([self isActionPickerRow:p]) {
        c.textLabel.text = @[@"", @"左滑 · 己方消息", @"左滑 · 对方消息", @"", @"右滑 · 己方消息", @"右滑 · 对方消息"][p.row];
        c.detailTextLabel.text = WCFZActionName([values[key] integerValue]);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.userInteractionEnabled = available;
        c.textLabel.enabled = available;
        return c;
    }

    if (p.section == 0) {
        c.textLabel.text = @[@"左滑手势", @"", @"", @"右滑手势", @"", @"",
                             @"引用跳转与阅读返回", @"标题单击详情 / 长按搜索",
                             @"聊天顶栏同步收取状态", @"聊天顶栏液态玻璃底"][p.row];
    } else if (p.section == 1) {
        c.textLabel.text = @[@"浮窗上限 8 个", @"小程序角落滑入浮窗"][p.row];
    } else {
        c.textLabel.text = @"原生菜单转发";
    }

    c.accessoryView = WCFZNativeSwitch([values[key] boolValue], key, available, self, @selector(toggle:));
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}

- (void)toggle:(UISwitch *)sw {
    if (![WCFZSettings.shared setNumber:@(sw.on) forKey:sw.accessibilityIdentifier]) {
        WCFZAlert(self, WCFZSettings.shared.status);
    }
    [self.tableView reloadData];
}

- (void)toggleAutoForward:(UISwitch *)sw {
    MFSetAutoForwardEnabled(sw.on);
    MFAutoForwardRefreshSchedule();
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tv deselectRowAtIndexPath:p animated:YES];
    if (p.section == 2 && p.row == 2) {
        [self.navigationController pushViewController:MFCreateAutoForwardTargetsViewController() animated:YES];
        return;
    }
    if (p.section == 3) {
        [self.navigationController pushViewController:[WCFZDiagnosticsPanel new] animated:YES];
        return;
    }
    if (![self isActionPickerRow:p] || !WCFZSettings.shared.available) return;
    NSString *key = [self keyForIndexPath:p];
    BOOL own = [self isOwnMessageRow:p];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"滑动后的动作" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *n in own ? @[@0, @1, @2, @3] : @[@0, @1, @3]) {
        [a addAction:[UIAlertAction actionWithTitle:WCFZActionName(n.integerValue) style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            if (![WCFZSettings.shared setNumber:n forKey:key]) {
                WCFZAlert(self, WCFZSettings.shared.status);
            }
            [self.tableView reloadData];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = tv;
    a.popoverPresentationController.sourceRect = [tv rectForRowAtIndexPath:p];
    [self presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - Chat Bubble Swipe Engine (Verified BubbleSwipe 0.4.8)

static char BSHandlerKey, BSScrollHandlerKey, BSReturnMotionKey, BSGuardsScheduledKey;

@interface WCFZMovingPart : NSObject
@property(nonatomic, strong) UIView *view;
@property(nonatomic) CGAffineTransform original;
@end
@implementation WCFZMovingPart
@end

@interface WCFZMotionGroup : NSObject
@property(nonatomic, copy) NSArray<WCFZMovingPart *> *parts;
@property(nonatomic, strong) NSHashTable<UIView *> *cells;
- (void)setOffset:(CGFloat)offset;
- (void)restore;
@end
@implementation WCFZMotionGroup
- (void)setOffset:(CGFloat)offset {
    for (WCFZMovingPart *part in self.parts) part.view.transform = CGAffineTransformTranslate(part.original, offset, 0);
}
- (void)restore {
    for (WCFZMovingPart *part in self.parts) part.view.transform = part.original;
}
@end

static NSArray<UIView *> *WCFZMessageViews(UIView *cell, NSArray<NSString *> *getters) {
    NSMutableArray<UIView *> *views = [NSMutableArray new];
    for (NSString *name in getters) {
        id view = WCFZGet(cell, name);
        if ([view isKindOfClass:UIView.class] && view != cell && [view isDescendantOfView:cell] && ![views containsObject:view]) {
            [views addObject:view];
        }
    }
    return views;
}

static id WCFZRootMessageModel(UIView *cell) {
    id model = WCFZGet(cell, @"viewModel");
    Class split = NSClassFromString(@"TextMessageSubViewModel");
    if (split && [model isKindOfClass:split]) return WCFZGet(model, @"parentModel") ?: model;
    return model;
}

static NSArray<UIView *> *WCFZMessageCells(UIView *cell, UIScrollView *scroll) {
    id root = WCFZRootMessageModel(cell);
    if (!root || !scroll) return @[cell];
    Class messageCell = NSClassFromString(@"CommonMessageCellView");
    NSMutableArray<UIView *> *cells = [NSMutableArray arrayWithObject:cell];
    NSMutableArray<UIView *> *pending = [scroll.subviews mutableCopy];
    while (pending.count) {
        UIView *view = pending.lastObject;
        [pending removeLastObject];
        if (messageCell && [view isKindOfClass:messageCell]) {
            if (view != cell && view.window == cell.window && WCFZRootMessageModel(view) == root) [cells addObject:view];
        } else if (![view isKindOfClass:UIScrollView.class]) {
            [pending addObjectsFromArray:view.subviews];
        }
    }
    return cells;
}

static void WCFZStopReturn(UIView *cell);

static WCFZMotionGroup *WCFZMotionForCell(UIView *cell, UIScrollView *scroll) {
    NSArray<UIView *> *cells = WCFZMessageCells(cell, scroll);
    NSMutableArray<UIView *> *views = [NSMutableArray new];
    for (UIView *member in cells) {
        WCFZStopReturn(member);
        [views addObjectsFromArray:WCFZMessageViews(member, @[@"getContentView", @"getHeadImageView", @"getNameLabel", @"getBgImageView", @"getReferView", @"displayViewForRefer"])];
    }
    NSMutableArray<WCFZMovingPart *> *parts = [NSMutableArray new];
    for (UIView *v in views) {
        BOOL nested = NO;
        for (UIView *other in views) if (other != v && [v isDescendantOfView:other]) { nested = YES; break; }
        if (nested) continue;
        WCFZMovingPart *part = [WCFZMovingPart new];
        part.view = v;
        part.original = v.transform;
        [parts addObject:part];
    }
    if (!parts.count) return nil;
    WCFZMotionGroup *group = [WCFZMotionGroup new];
    group.parts = parts;
    group.cells = [NSHashTable weakObjectsHashTable];
    for (UIView *member in cells) [group.cells addObject:member];
    return group;
}

@interface WCFZReturnMotion : NSObject
@property(nonatomic, strong) WCFZMotionGroup *group;
@property(nonatomic, strong) UIViewPropertyAnimator *animator;
@end
@implementation WCFZReturnMotion
@end

static void WCFZStopReturn(UIView *cell) {
    WCFZReturnMotion *motion = objc_getAssociatedObject(cell, &BSReturnMotionKey);
    if (!motion) return;
    [motion.animator stopAnimation:YES];
    [UIView performWithoutAnimation:^{ [motion.group restore]; }];
    for (UIView *member in motion.group.cells.allObjects) {
        if (objc_getAssociatedObject(member, &BSReturnMotionKey) == motion) {
            objc_setAssociatedObject(member, &BSReturnMotionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void WCFZAnimateReturn(UIView *cell, WCFZMotionGroup *group, CGFloat velocity, CGFloat offset) {
    WCFZStopReturn(cell);
    if (fabs(offset) < 0.5) { [group restore]; return; }
    WCFZReturnMotion *motion = [WCFZReturnMotion new];
    motion.group = group;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        motion.animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.14 curve:UIViewAnimationCurveEaseOut animations:nil];
    } else {
        CGVector initial = CGVectorMake(BSSReturnVelocity(offset, velocity), 0);
        UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithDampingRatio:0.86 initialVelocity:initial];
        motion.animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.34 timingParameters:timing];
    }
    [motion.animator addAnimations:^{ [group restore]; }];
    __weak WCFZReturnMotion *weakMotion = motion;
    [motion.animator addCompletion:^(__unused UIViewAnimatingPosition position) {
        WCFZReturnMotion *current = weakMotion;
        for (UIView *member in current.group.cells.allObjects) {
            if (objc_getAssociatedObject(member, &BSReturnMotionKey) == current) {
                objc_setAssociatedObject(member, &BSReturnMotionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }];
    for (UIView *member in group.cells.allObjects) {
        objc_setAssociatedObject(member, &BSReturnMotionKey, motion, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [motion.animator startAnimation];
}

@interface WCFZSwipe : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, weak) UIView *cell;
@property(nonatomic, weak) UIScrollView *scroll;
@property(nonatomic, strong) UIPanGestureRecognizer *pan;
@property(nonatomic, strong) WCFZMotionGroup *moving;
@property(nonatomic, strong) id model;
@property(nonatomic) NSInteger direction;
@property(nonatomic) CGPoint touchStart;
@property(nonatomic) CGFloat originWidth;
@property(nonatomic) CGFloat threshold;
@property(nonatomic) NSInteger action;
@property(nonatomic) BOOL crossed;
@property(nonatomic, strong) UIImpactFeedbackGenerator *feedback;
@property(nonatomic) NSUInteger guardedReturnCount;
- (void)cancel;
@end

static NSHashTable<WCFZSwipe *> *WCFZLiveHandlers;

static UIView *WCFZMessageRegion(UITouch *touch, UIView *cell) {
    if (!cell) return nil;
    NSArray<UIView *> *references = WCFZMessageViews(cell, @[@"getReferView", @"displayViewForRefer"]);
    BOOL onReference = NO;
    for (UIView *v in references) {
        if (!v.hidden && v.alpha > 0.01 && [v pointInside:[touch locationInView:v] withEvent:nil]) { onReference = YES; break; }
    }
    if (!onReference) {
        for (UIView *v = touch.view; v && v != cell; v = v.superview) {
            if ([v isKindOfClass:UIControl.class]) return nil;
        }
    }
    NSArray<UIView *> *regions = WCFZMessageViews(cell, @[@"getReferView", @"displayViewForRefer", @"getBgImageView", @"getContentView"]);
    for (UIView *v in regions) {
        if (!v.hidden && v.alpha > 0.01 && [v pointInside:[touch locationInView:v] withEvent:nil]) return v;
    }
    return nil;
}

static UIView *WCFZBubbleForTouch(UITouch *touch, UIScrollView *requiredScroll) {
    if (!WCFZSettings.shared.available) return nil;
    NSDictionary *values = WCFZSettings.shared.values;
    if (![values[@"left"] boolValue] && ![values[@"right"] boolValue]) return nil;
    Class cellClass = NSClassFromString(@"CommonMessageCellView");
    UIView *candidate = nil;
    for (UIView *v = touch.view; v && v != requiredScroll; v = v.superview) {
        if ([v isKindOfClass:cellClass]) { candidate = v; break; }
    }
    if (!candidate.window || !WCFZMessageRegion(touch, candidate)) return nil;
    CGPoint p = [touch locationInView:candidate.window];
    if (p.x < 28 || p.x > candidate.window.bounds.size.width - 20) return nil;
    WCFZSwipe *handler = objc_getAssociatedObject(candidate, &BSHandlerKey);
    if (!handler || !handler.pan.enabled) return nil;
    return candidate;
}

static UINavigationController *WCFZNavigationForView(UIView *view) {
    UIViewController *vc = WCFZController(view);
    return [vc isKindOfClass:UINavigationController.class] ? (UINavigationController *)vc : vc.navigationController;
}

static BOOL WCFZIsBackGesture(UIGestureRecognizer *g) {
    if (![g isKindOfClass:UIPanGestureRecognizer.class]) return NO;
    UINavigationController *nav = WCFZNavigationForView(g.view);
    if (nav && g == nav.interactivePopGestureRecognizer) return YES;
    for (id owner in @[g.view ?: NSNull.null, nav ?: NSNull.null]) {
        if (g == WCFZGet(owner, @"screenDismissPanGestureRecognizer") || g == WCFZGet(owner, @"dismissPanGestureRecognizer")) return YES;
    }
    return NO;
}

static BOOL WCFZBlockBackTouch(UIGestureRecognizer *g, UITouch *touch) {
    if (!WCFZIsBackGesture(g)) return NO;
    UIView *cell = WCFZBubbleForTouch(touch, nil);
    return cell && g.view && [cell isDescendantOfView:g.view];
}

static void WCFZInstallBackGuards(WCFZSwipe *handler) {
    UIScrollView *scroll = handler.scroll;
    if (!scroll.window) return;
    NSMutableSet<UIGestureRecognizer *> *candidates = [NSMutableSet new];
    for (UIView *v = scroll; v; v = v.superview) [candidates addObjectsFromArray:v.gestureRecognizers ?: @[]];
    UINavigationController *nav = WCFZNavigationForView(scroll);
    for (id owner in @[nav ?: NSNull.null, nav.topViewController.viewIfLoaded ?: NSNull.null]) {
        for (NSString *name in @[@"dismissPanGestureRecognizer", @"screenDismissPanGestureRecognizer"]) {
            id g = WCFZGet(owner, name);
            if ([g isKindOfClass:UIGestureRecognizer.class]) [candidates addObject:g];
        }
    }
    if (nav.interactivePopGestureRecognizer) [candidates addObject:nav.interactivePopGestureRecognizer];
    NSUInteger guarded = 0;
    for (UIGestureRecognizer *g in candidates) {
        if (g == handler.pan || !WCFZIsBackGesture(g) || !g.delegate) continue;
        BOOL ok = [BSSGestureGate installOnDelegate:g.delegate shouldBlock:^BOOL(id recognizer, id touch) {
            return WCFZBlockBackTouch(recognizer, touch);
        }];
        if (ok) guarded++;
        else [WCFZSettings.shared record:@"navigation touch guard: unsupported delegate signature"];
    }
    if (guarded != handler.guardedReturnCount) {
        handler.guardedReturnCount = guarded;
        [WCFZSettings.shared record:[NSString stringWithFormat:@"navigation touch guards=%lu", (unsigned long)guarded]];
    }
}

static void WCFZRefreshBackGuards(void) {
    for (WCFZSwipe *handler in WCFZLiveHandlers.allObjects) WCFZInstallBackGuards(handler);
}

@implementation WCFZSwipe
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g.state != UIGestureRecognizerStatePossible) return NO;
    UIView *candidate = WCFZBubbleForTouch(touch, self.scroll);
    if (!candidate) return NO;
    self.cell = candidate;
    self.touchStart = [touch locationInView:candidate.window];
    self.originWidth = WCFZMessageRegion(touch, candidate).bounds.size.width;
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)pan {
    if (!self.cell.window || !WCFZSettings.shared.available) return NO;
    NSDictionary *values = WCFZSettings.shared.values;
    CGPoint translation = [pan translationInView:self.scroll];
    CGPoint velocity = [pan velocityInView:self.scroll];
    NSInteger direction = BSSHorizontalDirection(translation.x, translation.y);
    if (hypot(translation.x, translation.y) < 4) direction = BSSHorizontalDirection(velocity.x, velocity.y);
    if (!direction || ![values[direction < 0 ? @"left" : @"right"] boolValue]) return NO;
    id model = WCFZGet(self.cell, @"viewModel");
    BOOL known = NO;
    BOOL own = WCFZBool(model, @"isSender", &known);
    if (!known) { [WCFZSettings.shared record:@"swipe rejected: isSender unavailable"]; return NO; }
    NSString *key = direction < 0 ? (own ? @"ownLeft" : @"peerLeft") : (own ? @"ownRight" : @"peerRight");
    NSInteger action = [values[key] integerValue];
    if (!action) return NO;
    WCFZStopReturn(self.cell);
    self.model = model;
    self.moving = WCFZMotionForCell(self.cell, self.scroll);
    if (!self.moving) { self.model = nil; return NO; }
    self.crossed = NO;
    self.action = action;
    self.direction = direction;
    CGFloat available = direction > 0 ? self.cell.window.bounds.size.width - self.touchStart.x : self.touchStart.x;
    self.threshold = BSSSwipeThreshold(self.originWidth, available);
    self.feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [self.feedback prepare];
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

- (void)cancel {
    [self.moving restore];
    self.moving = nil;
    self.model = nil;
    self.cell = nil;
    self.feedback = nil;
    self.crossed = NO;
    self.action = 0;
    self.direction = 0;
    self.pan.enabled = NO;
    self.pan.enabled = YES;
}

- (void)handle:(UIPanGestureRecognizer *)pan {
    if (!self.moving) return;
    UIView *cell = self.cell;
    if (self.model != WCFZGet(cell, @"viewModel")) { [self cancel]; return; }
    CGFloat dx = [pan translationInView:self.scroll].x;
    CGFloat distance = MAX(0, dx * self.direction);
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        if (!self.action || !self.direction) return;
        [self.moving setOffset:self.direction * BSSDragDistance(distance)];
        if (distance >= self.threshold && !self.crossed) { [self.feedback impactOccurred]; self.crossed = YES; }
        return;
    }
    BOOL trigger = pan.state == UIGestureRecognizerStateEnded && self.action > 0 && self.direction != 0 &&
                   distance >= self.threshold && WCFZSettings.shared.available &&
                   [WCFZSettings.shared.values[self.direction < 0 ? @"left" : @"right"] boolValue];
    NSInteger action = self.action;
    WCFZMotionGroup *moving = self.moving;
    CGFloat offset = self.action ? self.direction * BSSDragDistance(distance) : 0;
    CGFloat velocity = [pan velocityInView:self.scroll].x;
    self.moving = nil;
    self.model = nil;
    self.cell = nil;
    self.feedback = nil;
    self.action = 0;
    self.direction = 0;
    WCFZAnimateReturn(cell, moving, velocity, offset);
    if (trigger) {
        id currentModel = WCFZGet(cell, @"viewModel");
        BOOL known = NO;
        BOOL eligible = action == 1
            ? WCFZBool(currentModel, @"canShowMsgReplyMenuItem", &known)
            : WCFZBool(cell, action == 2 ? @"canShowRevokeMsgMenuItem" : @"canShowDeleteMenuItem", &known);
        if (known && !eligible) {
            [WCFZSettings.shared record:[NSString stringWithFormat:@"gesture action=%ld unavailable", (long)action]];
            WCFZAlert(WCFZController(cell), action == 2
                      ? @"这条消息当前无法撤回，可能已超过微信允许的时限。"
                      : (action == 1 ? @"这条消息暂不支持引用。" : @"这条消息暂不支持删除。"));
            return;
        }
        NSString *method = @[@"", @"onShowMsgReplyMenuItem:", @"onRevokeMsg:", @"onDelete:"][action];
        id host = WCFZGet(cell, @"getViewController");
        UIViewController *vc = [host isKindOfClass:UIViewController.class] ? host : WCFZController(cell);
        BOOL ok = WCFZInvoke(cell, method, nil, YES);
        [WCFZSettings.shared record:[NSString stringWithFormat:@"gesture action=%ld dispatched=%d", (long)action, ok]];
        if (!ok) WCFZAlert(vc, @"当前消息暂不支持此动作；请导出诊断日志");
    }
}
@end

static void WCFZCancelCell(UIView *cell) {
    WCFZStopReturn(cell);
    WCFZSwipe *handler = objc_getAssociatedObject(cell, &BSHandlerKey);
    if (handler.cell == cell || [handler.moving.cells containsObject:cell]) [handler cancel];
}

static void WCFZAttach(UIView *cell) {
    if (!cell.window) { WCFZCancelCell(cell); return; }
    UIScrollView *scroll = nil;
    for (UIView *v = cell.superview; v; v = v.superview) {
        if ([v isKindOfClass:UIScrollView.class]) { scroll = (UIScrollView *)v; break; }
    }
    if (!scroll) return;
    WCFZSwipe *handler = objc_getAssociatedObject(scroll, &BSScrollHandlerKey);
    if (!handler) {
        handler = [WCFZSwipe new];
        handler.scroll = scroll;
        if (!WCFZLiveHandlers) WCFZLiveHandlers = [NSHashTable weakObjectsHashTable];
        [WCFZLiveHandlers addObject:handler];
        handler.pan = [[UIPanGestureRecognizer alloc] initWithTarget:handler action:@selector(handle:)];
        handler.pan.minimumNumberOfTouches = 1;
        handler.pan.maximumNumberOfTouches = 1;
        handler.pan.delegate = handler;
        handler.pan.cancelsTouchesInView = YES;
        handler.pan.delaysTouchesBegan = NO;
        [scroll addGestureRecognizer:handler.pan];
        [scroll.panGestureRecognizer requireGestureRecognizerToFail:handler.pan];
        objc_setAssociatedObject(scroll, &BSScrollHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(cell, &BSHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    WCFZInstallBackGuards(handler);
    if (!objc_getAssociatedObject(scroll, &BSGuardsScheduledKey)) {
        objc_setAssociatedObject(scroll, &BSGuardsScheduledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak WCFZSwipe *weakHandler = handler;
        dispatch_async(dispatch_get_main_queue(), ^{ WCFZInstallBackGuards(weakHandler); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{ WCFZInstallBackGuards(weakHandler); });
    }
}

static BOOL WCFZHook0(Class cls, NSString *name, BOOL before, void (^work)(id)) {
    SEL sel = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(cls, sel);
    if (!method || method_getNumberOfArguments(method) != 2) return NO;
    char ret[16];
    method_getReturnType(method, ret, sizeof(ret));
    if (strcmp(ret, "v")) return NO;
    IMP old = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(id obj) {
        if (before) work(obj);
        ((void(*)(id, SEL))old)(obj, sel);
        if (!before) work(obj);
    });
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(method));
    return YES;
}

static BOOL WCFZHookTap(Class cls, NSString *name, BOOL (^intercept)(id, id)) {
    SEL sel = NSSelectorFromString(name);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char ret[16], arg[16];
    method_getReturnType(m, ret, sizeof(ret));
    method_getArgumentType(m, 2, arg, sizeof(arg));
    if (strcmp(ret, "v") || arg[0] != '@') return NO;
    IMP old = method_getImplementation(m);
    IMP replacement = imp_implementationWithBlock(^(id obj, id sender) {
        if (!intercept(obj, sender)) ((void(*)(id, SEL, id))old)(obj, sel, sender);
    });
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(m));
    return YES;
}

static BOOL WCFZFlagEnabled(NSString *key) {
    return WCFZSettings.shared.available && [WCFZSettings.shared.values[key] boolValue];
}

static BOOL WCFZJumpCell(UIView *cell) {
    id model = WCFZGet(cell, @"viewModel"), wrap = WCFZGet(model, @"messageWrap");
    id referred = WCFZGet(wrap, @"referingMessageWrap");
    id vc = WCFZGet(cell, @"getViewController") ?: WCFZController(cell);
    BOOL ok = referred && WCFZInvoke(vc, @"locateToMsg:", referred, YES);
    [WCFZSettings.shared record:[NSString stringWithFormat:@"reference jump dispatched=%d", ok]];
    return ok;
}

#pragma mark - Unified WCFZ Runtime

@interface WCFZRuntime : NSObject
@property(nonatomic) BOOL installed;
@property(nonatomic) BOOL cellHook;
@property(nonatomic, strong) WCFZRegistration *registration;
@property(nonatomic) BOOL managerHook;
@property(nonatomic) BOOL backInstallHook;
@property(nonatomic) BOOL backInstallDismissHook;
@property(nonatomic) BOOL inputHook;
@property(nonatomic) BOOL tapHook;
@property(nonatomic) NSUInteger attempts;
+ (instancetype)shared;
- (void)install;
- (void)refresh:(NSNotification *)notification;
@end

@implementation WCFZRuntime

+ (instancetype)shared {
    static WCFZRuntime *r;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [self new]; });
    return r;
}

- (void)refresh:(NSNotification *)notification {
    [WCFZSettings.shared reload];
    [self install];
}

- (void)installFloatModules {
    FESetCapacityEnabledProvider(^BOOL { return WCFZFlagEnabled(@"floatCapacity"); });
    FESetSwipeFloatEnabledProvider(^BOOL { return WCFZFlagEnabled(@"floatSwipe"); });
    FEInstallSwipeFloat(NSClassFromString(@"WAAppTask"),
                        NSClassFromString(@"WAAppTaskMgr"),
                        NSClassFromString(@"MinimizeTaskUtil"),
                        NSClassFromString(@"MiniTaskConfigUtil"),
                        NSClassFromString(@"MinimizeGestureCircleView"));
    Class controller = NSClassFromString(@"MinimizeViewController");
    if (FEInstall(NSClassFromString(@"MinimizeTaskUtil"), controller, NULL)) {
        FEInstallAlert(NSClassFromString(@"MMLanguageMgr"), controller);
    }
}

- (void)install {
    NSAssert(NSThread.isMainThread, @"Install hooks on main thread");
    if (!WCFZIsWeChatHost()) return;

    if (!self.registration) {
        self.registration = [[WCFZRegistration alloc] initWithControllerName:NSStringFromClass(WCFZPanel.class)];
    }
    BOOL registered = [self.registration tryRegister];

    // 1. Float modules (FloatEight)
    [self installFloatModules];

    // 2. Moments Forward module (MomentsForward)
    MFSetForwardEnabled(WCFZFlagEnabled(@"momentsForward"));
    MFInstallMomentsForwardHooks();

    // 3. Chat modules (BubbleSwipe)
    WCFZRefreshBackGuards();
    BSSInstallReadingReturn(^BOOL { return WCFZFlagEnabled(@"jump"); });
    BSSInstallChatTitleProfile(^BOOL { return WCFZFlagEnabled(@"titleProfile"); });
    BSSInstallChatSyncStatus(^BOOL { return WCFZFlagEnabled(@"chatSyncStatus"); },
                             ^BOOL { return WCFZFlagEnabled(@"titleGlass"); });

    if (!self.backInstallHook) {
        self.backInstallHook = WCFZHookTap(UIView.class, @"setScreenDismissPanGestureRecognizer:", ^BOOL(id view, id gesture) {
            dispatch_async(dispatch_get_main_queue(), ^{ WCFZRefreshBackGuards(); });
            return NO;
        });
    }
    if (!self.backInstallDismissHook) {
        self.backInstallDismissHook = WCFZHookTap(UIView.class, @"setDismissPanGestureRecognizer:", ^BOOL(id view, id gesture) {
            dispatch_async(dispatch_get_main_queue(), ^{ WCFZRefreshBackGuards(); });
            return NO;
        });
    }
    if (!self.managerHook) {
        Class managerPage = NSClassFromString(@"WCPluginsViewController");
        if (managerPage) {
            self.managerHook = WCFZHook0(managerPage, @"viewDidLoad", YES, ^(id page) {
                [self.registration tryRegister];
            });
        }
    }

    Class cell = NSClassFromString(@"CommonMessageCellView"), input = NSClassFromString(@"MMInputToolView");
    if (!self.cellHook && cell) {
        self.cellHook = WCFZHook0(cell, @"didMoveToWindow", NO, ^(UIView *v) { WCFZAttach(v); });
        WCFZHook0(cell, @"prepareForReuse", YES, ^(UIView *v) { WCFZCancelCell(v); });
        WCFZHookTap(cell, @"setViewModel:", ^BOOL(UIView *v, id model) { WCFZCancelCell(v); return NO; });
    }
    if (!self.tapHook && cell) {
        self.tapHook = WCFZHookTap(cell, @"onTapMsgReplyView:", ^BOOL(UIView *obj, id sender) {
            if (!WCFZFlagEnabled(@"jump")) return NO;
            return WCFZJumpCell(obj);
        });
    }
    if (!self.inputHook && input) {
        self.inputHook = WCFZHookTap(input, @"onTapMsgReplyView:", ^BOOL(UIView *obj, id sender) {
            if (!WCFZFlagEnabled(@"jump")) return NO;
            id wrap = WCFZGet(obj, @"replyingMessage"), vc = WCFZGet(obj, @"baseMsgContentViewController");
            return wrap && WCFZInvoke(vc, @"locateToMsg:", wrap, YES);
        });
    }

    self.installed = self.cellHook && self.tapHook && self.inputHook;
    [WCFZSettings.shared record:[NSString stringWithFormat:@"wcfz hooks cell=%d registry=%d floatCap=%d floatSwipe=%d",
                                 self.cellHook, registered, FEInstalled(), FESwipeFloatInstalled()]];
    if ((!self.installed || !registered || !self.managerHook || !FEInstalled() || !FESwipeFloatInstalled()) && self.attempts++ < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self install]; });
    }
}

@end

__attribute__((constructor)) static void WCFZStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!WCFZIsWeChatHost()) return;
        WCFZRuntime *r = WCFZRuntime.shared;
        for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationProtectedDataDidBecomeAvailable]) {
            [NSNotificationCenter.defaultCenter addObserver:r selector:@selector(refresh:) name:name object:nil];
        }
        [r install];
    });
}
