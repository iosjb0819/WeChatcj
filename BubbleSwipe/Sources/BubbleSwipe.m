#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "BSSettings.h"
#import "BSPluginRegistration.h"
#import "BSGestureGate.h"
#import "BSMotion.h"
#import "BSVersion.h"
#import "BSReadingReturn.h"
#import "BSChatTitleProfile.h"
#import "BSChatSyncStatus.h"
#include <math.h>

// Signing tools can assign any bundle ID to a cloned WeChat. Identify the
// main app by its executable or the pair of native chat classes instead.
static BOOL BSIsWeChatHost(void) {
    NSBundle *bundle=NSBundle.mainBundle;
    if ([bundle.bundlePath.pathExtension isEqualToString:@"appex"]) return NO;
    return [bundle.infoDictionary[@"CFBundleExecutable"] isEqualToString:@"WeChat"] ||
        (NSClassFromString(@"CommonMessageCellView") && NSClassFromString(@"BaseMsgContentViewController"));
}

// Private entry points are checked at runtime before any call. No offsets into
// WeChat objects, copied implementation, Substrate, or entitlement bypasses.
static id BSGet(id target, NSString *name) {
    SEL sel=NSSelectorFromString(name);
    @try {
        NSMethodSignature *s=[target methodSignatureForSelector:sel];
        if (![target respondsToSelector:sel] || s.numberOfArguments!=2 || s.methodReturnType[0]!='@') return nil;
        return ((id(*)(id,SEL))objc_msgSend)(target,sel);
    } @catch (NSException *e) { [BSSSettings.shared record:[@"getter exception " stringByAppendingString:e.name]]; return nil; }
}
static BOOL BSBool(id target, NSString *name, BOOL *known) {
    *known=NO;
    @try {
        SEL sel=NSSelectorFromString(name); NSMethodSignature *s=[target methodSignatureForSelector:sel];
        if (![target respondsToSelector:sel] || s.numberOfArguments!=2 || (strcmp(s.methodReturnType,@encode(BOOL)) && strcmp(s.methodReturnType,"c"))) return NO;
        *known=YES; return ((BOOL(*)(id,SEL))objc_msgSend)(target,sel);
    } @catch (__unused NSException *e) { *known=NO; return NO; }
}
static BOOL BSInvoke(id target, NSString *name, id argument, BOOL hasArgument) {
    @try {
        SEL sel=NSSelectorFromString(name); NSMethodSignature *s=[target methodSignatureForSelector:sel];
        if (![target respondsToSelector:sel] || s.numberOfArguments!=(hasArgument?3:2) || strcmp(s.methodReturnType,"v")) return NO;
        if (hasArgument && [s getArgumentTypeAtIndex:2][0]!='@') return NO;
        if (hasArgument) ((void(*)(id,SEL,id))objc_msgSend)(target,sel,argument);
        else ((void(*)(id,SEL))objc_msgSend)(target,sel);
        return YES;
    } @catch (NSException *e) { [BSSSettings.shared record:[@"action exception " stringByAppendingString:e.name]]; return NO; }
}
static UIViewController *BSController(UIResponder *v) {
    for (NSUInteger i=0;v && i<40;i++,v=v.nextResponder)
        if ([v isKindOfClass:UIViewController.class]) return (UIViewController *)v;
    return nil;
}
static NSString *BSActionName(NSInteger action) {
    return action>=0 && action<4?@[@"不操作",@"引用",@"撤回",@"删除"][action]:@"不支持";
}
static void BSAlert(UIViewController *vc,NSString *message) {
    if (!vc || vc.presentedViewController) return;
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"气泡滑动" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}

// Use the same palette entry points as WeChat's MMTableView.
static UIColor *BSWeChatColor(NSString *name,UIColor *fallback) {
    id color=BSGet(NSClassFromString(@"WCColor"),name);
    return [color isKindOfClass:UIColor.class]?color:fallback;
}
static UITableViewCell *BSSettingsCell(void) {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor=BSWeChatColor(@"cellBackgroundColor",UIColor.secondarySystemGroupedBackgroundColor);
    cell.textLabel.textColor=BSWeChatColor(@"labelColor",UIColor.labelColor);
    cell.detailTextLabel.textColor=BSWeChatColor(@"secondaryLabelColor",UIColor.secondaryLabelColor);
    for (UILabel *label in @[cell.textLabel,cell.detailTextLabel]) {
        label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        label.adjustsFontForContentSizeCategory=YES;label.numberOfLines=0;
    }
    return cell;
}
@interface BSSBasePanel : UITableViewController
@end
@implementation BSSBasePanel
- (instancetype)init {return [super initWithStyle:UITableViewStyleInsetGrouped];}
- (void)applyTheme {
    self.tableView.backgroundColor=BSWeChatColor(@"backgroundColor",UIColor.systemGroupedBackgroundColor);
    self.tableView.separatorColor=BSWeChatColor(@"seperatorColor",UIColor.separatorColor);
}
- (void)viewDidLoad {
    [super viewDidLoad];self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight=UITableViewAutomaticDimension;self.tableView.estimatedRowHeight=48;
    [self applyTheme];
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification,UIApplicationProtectedDataDidBecomeAvailable])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:) name:name object:nil];
}
- (void)refresh:(NSNotification *)notification {
    [BSSSettings.shared reload];[self applyTheme];[self.tableView reloadData];
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];[self refresh:nil];}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (self.isViewLoaded && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous]) {
        [self applyTheme];[self.tableView reloadData];
    }
}
- (void)tableView:(UITableView *)tv willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) ((UITableViewHeaderFooterView *)view).textLabel.textColor=BSWeChatColor(@"secondaryLabelColor",UIColor.secondaryLabelColor);
}
- (void)tableView:(UITableView *)tv willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    [self tableView:tv willDisplayHeaderView:view forSection:section];
}
- (void)dealloc {[NSNotificationCenter.defaultCenter removeObserver:self];}
@end

@interface BSSDiagnosticsPanel : BSSBasePanel
@end
@implementation BSSDiagnosticsPanel
- (void)viewDidLoad {[super viewDidLoad];self.title=@"配置与诊断";}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {return 4;}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"%@\n日志仅记录配置和兼容性事件，不记录聊天内容。",BSSSettings.shared.status];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *c=BSSettingsCell();
    c.textLabel.text=@[@"配置状态",@"重新读取配置",@"导出诊断日志",@"版本"][p.row];
    if (p.row==0) {c.detailTextLabel.text=BSSSettings.shared.available?@"可用":@"读取异常";c.selectionStyle=UITableViewCellSelectionStyleNone;}
    else if (p.row==3) {c.detailTextLabel.text=BSS_VERSION_LABEL;c.selectionStyle=UITableViewCellSelectionStyleNone;}
    else c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tv deselectRowAtIndexPath:p animated:YES];
    if (p.row==1) {[BSSSettings.shared reload];[tv reloadData];}
    if (p.row==2) [self exportLog:p];
}
- (void)exportLog:(NSIndexPath *)p {
    NSString *folder=[NSTemporaryDirectory() stringByAppendingPathComponent:@"BubbleSwipe-Export"];
    NSFileManager *fm=NSFileManager.defaultManager;NSError *error=nil;
    if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error]) {BSAlert(self,@"暂时无法生成日志文件");return;}
    NSString *path=[folder stringByAppendingPathComponent:@"BubbleSwipe-diagnostics.txt"];
    if (![[BSSSettings.shared diagnosticReport] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {BSAlert(self,@"日志写入失败，请稍后重试");return;}
    UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView=self.tableView;share.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:p];
    [self presentViewController:share animated:YES completion:nil];
}
@end

@interface BSSPanel : BSSBasePanel
@end
@implementation BSSPanel
- (void)viewDidLoad {[super viewDidLoad];self.title=@"气泡滑动";}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {return 3;}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {return section==2?5:3;}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {return @[@"左滑",@"右滑",@""][section];}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    if (section!=2) return nil;
    return BSSSettings.shared.available?@"纵向拖动可滚动聊天，横向拖动执行气泡动作。单击聊天顶部标题打开详情页，长按展开原生搜索；收发同步时顶栏同步显示收取状态，支持液态玻璃的微信版本可为顶栏标题添加原生液态玻璃底。":BSSSettings.shared.status;
}
- (NSString *)key:(NSIndexPath *)p {
    if (p.section==2) return @[@"jump",@"titleProfile",@"chatSyncStatus",@"titleGlass"][p.row];
    return (p.section==0?@[@"left",@"ownLeft",@"peerLeft"]:@[@"right",@"ownRight",@"peerRight"])[p.row];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *c=BSSettingsCell();
    if (p.section==2 && p.row==4) {
        c.textLabel.text=@"配置与诊断";c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
        if (!BSSSettings.shared.available) c.detailTextLabel.text=@"读取异常";
        return c;
    }
    NSString *key=[self key:p];
    if (p.section==2 || p.row==0) {
        c.textLabel.text=p.section==2?(@[@"引用跳转与阅读返回",@"标题单击详情 / 长按搜索",@"聊天顶栏同步收取状态",@"聊天顶栏液态玻璃底"][p.row]):(p.section==0?@"启用左滑手势":@"启用右滑手势");
        UISwitch *sw=[UISwitch new];sw.on=[BSSSettings.shared.values[key] boolValue];sw.accessibilityIdentifier=key;sw.enabled=BSSSettings.shared.available;
        [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];c.accessoryView=sw;c.selectionStyle=UITableViewCellSelectionStyleNone;
    } else {
        c.textLabel.text=p.row==1?@"己方消息":@"对方消息";
        c.detailTextLabel.text=BSActionName([BSSSettings.shared.values[key] integerValue]);c.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
        c.userInteractionEnabled=BSSSettings.shared.available;c.textLabel.enabled=BSSSettings.shared.available;
    }
    return c;
}
- (void)toggle:(UISwitch *)sw {
    if (![BSSSettings.shared setNumber:@(sw.on) forKey:sw.accessibilityIdentifier]) BSAlert(self,BSSSettings.shared.status);
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tv deselectRowAtIndexPath:p animated:YES];
    if (p.section==2 && p.row==4) {
        [self.navigationController pushViewController:[BSSDiagnosticsPanel new] animated:YES];return;
    }
    if (p.section==2 || p.row==0 || !BSSSettings.shared.available) return;
    NSString *key=[self key:p];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"滑动后的动作" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *n in p.row==1?@[@0,@1,@2,@3]:@[@0,@1,@3]) {
        [a addAction:[UIAlertAction actionWithTitle:BSActionName(n.integerValue) style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            if (![BSSSettings.shared setNumber:n forKey:key]) BSAlert(self,BSSSettings.shared.status);
            [self.tableView reloadData];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView=tv;a.popoverPresentationController.sourceRect=[tv rectForRowAtIndexPath:p];
    [self presentViewController:a animated:YES completion:nil];
}
@end
static char BSHandlerKey,BSScrollHandlerKey,BSReturnMotionKey,BSGuardsScheduledKey;
@interface BSSMovingPart : NSObject
@property(nonatomic,strong) UIView *view;
@property(nonatomic) CGAffineTransform original;
@end
@implementation BSSMovingPart
@end
@interface BSSMotionGroup : NSObject
@property(nonatomic,copy) NSArray<BSSMovingPart *> *parts;
@property(nonatomic,strong) NSHashTable<UIView *> *cells;
- (void)setOffset:(CGFloat)offset;
- (void)restore;
@end
@implementation BSSMotionGroup
- (void)setOffset:(CGFloat)offset {
    for (BSSMovingPart *part in self.parts) part.view.transform=CGAffineTransformTranslate(part.original,offset,0);
}
- (void)restore {
    for (BSSMovingPart *part in self.parts) part.view.transform=part.original;
}
@end
static NSArray<UIView *> *BSMessageViews(UIView *cell,NSArray<NSString *> *getters) {
    NSMutableArray<UIView *> *views=[NSMutableArray new];
    for (NSString *name in getters) {
        id view=BSGet(cell,name);
        if ([view isKindOfClass:UIView.class] && view!=cell && [view isDescendantOfView:cell] && ![views containsObject:view]) [views addObject:view];
    }
    return views;
}
// TextMessageSubViewModel.parentModel is the native link between the rows
// of one long message. Never group by matching text or neighboring row numbers.
static id BSRootMessageModel(UIView *cell) {
    id model=BSGet(cell,@"viewModel");
    Class split=NSClassFromString(@"TextMessageSubViewModel");
    if (split && [model isKindOfClass:split]) return BSGet(model,@"parentModel")?:model;
    return model;
}
static NSArray<UIView *> *BSMessageCells(UIView *cell,UIScrollView *scroll) {
    id root=BSRootMessageModel(cell);if (!root || !scroll) return @[cell];
    Class messageCell=NSClassFromString(@"CommonMessageCellView");
    NSMutableArray<UIView *> *cells=[NSMutableArray arrayWithObject:cell];
    NSMutableArray<UIView *> *pending=[scroll.subviews mutableCopy];
    while (pending.count) {
        UIView *view=pending.lastObject;[pending removeLastObject];
        if (messageCell && [view isKindOfClass:messageCell]) {
            if (view!=cell && view.window==cell.window && BSRootMessageModel(view)==root) [cells addObject:view];
        } else if (![view isKindOfClass:UIScrollView.class]) [pending addObjectsFromArray:view.subviews];
    }
    return cells;
}
static void BSStopReturn(UIView *cell);
static BSSMotionGroup *BSMotionForCell(UIView *cell,UIScrollView *scroll) {
    NSArray<UIView *> *cells=BSMessageCells(cell,scroll);
    NSMutableArray<UIView *> *views=[NSMutableArray new];
    for (UIView *member in cells) {
        BSStopReturn(member);
        [views addObjectsFromArray:BSMessageViews(member,@[@"getContentView",@"getHeadImageView",@"getNameLabel",@"getBgImageView",@"getReferView",@"displayViewForRefer"])];
    }
    NSMutableArray<BSSMovingPart *> *parts=[NSMutableArray new];
    for (UIView *v in views) {
        BOOL nested=NO;
        for (UIView *other in views) if (other!=v && [v isDescendantOfView:other]) {nested=YES;break;}
        if (nested) continue; // A child must not inherit a second copy of the offset.
        BSSMovingPart *part=[BSSMovingPart new];part.view=v;part.original=v.transform;[parts addObject:part];
    }
    if (!parts.count) return nil;
    BSSMotionGroup *group=[BSSMotionGroup new];group.parts=parts;
    group.cells=[NSHashTable weakObjectsHashTable];for (UIView *member in cells) [group.cells addObject:member];
    return group;
}
@interface BSSReturnMotion : NSObject
@property(nonatomic,strong) BSSMotionGroup *group;
@property(nonatomic,strong) UIViewPropertyAnimator *animator;
@end
@implementation BSSReturnMotion
@end
static void BSStopReturn(UIView *cell) {
    BSSReturnMotion *motion=objc_getAssociatedObject(cell,&BSReturnMotionKey);
    if (!motion) return;
    [motion.animator stopAnimation:YES];
    [UIView performWithoutAnimation:^{[motion.group restore];}];
    for (UIView *member in motion.group.cells.allObjects)
        if (objc_getAssociatedObject(member,&BSReturnMotionKey)==motion) objc_setAssociatedObject(member,&BSReturnMotionKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void BSAnimateReturn(UIView *cell,BSSMotionGroup *group,CGFloat velocity,CGFloat offset) {
    BSStopReturn(cell);
    if (fabs(offset)<0.5) {[group restore];return;}
    BSSReturnMotion *motion=[BSSReturnMotion new];motion.group=group;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        motion.animator=[[UIViewPropertyAnimator alloc] initWithDuration:0.14 curve:UIViewAnimationCurveEaseOut animations:nil];
    } else {
        CGVector initial=CGVectorMake(BSSReturnVelocity(offset,velocity),0);
        UISpringTimingParameters *timing=[[UISpringTimingParameters alloc] initWithDampingRatio:0.86 initialVelocity:initial];
        motion.animator=[[UIViewPropertyAnimator alloc] initWithDuration:0.34 timingParameters:timing];
    }
    [motion.animator addAnimations:^{[group restore];}];
    __weak BSSReturnMotion *weakMotion=motion;
    [motion.animator addCompletion:^(__unused UIViewAnimatingPosition position) {
        BSSReturnMotion *current=weakMotion;
        for (UIView *member in current.group.cells.allObjects)
            if (objc_getAssociatedObject(member,&BSReturnMotionKey)==current) objc_setAssociatedObject(member,&BSReturnMotionKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }];
    for (UIView *member in group.cells.allObjects) objc_setAssociatedObject(member,&BSReturnMotionKey,motion,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [motion.animator startAnimation];
}

@interface BSSSwipe : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic,weak) UIView *cell;
@property(nonatomic,weak) UIScrollView *scroll;
@property(nonatomic,strong) UIPanGestureRecognizer *pan;
@property(nonatomic,strong) BSSMotionGroup *moving;
@property(nonatomic,strong) id model;
@property(nonatomic) NSInteger direction;
@property(nonatomic) CGPoint touchStart;
@property(nonatomic) CGFloat originWidth;
@property(nonatomic) CGFloat threshold;
@property(nonatomic) NSInteger action;
@property(nonatomic) BOOL crossed;
@property(nonatomic,strong) UIImpactFeedbackGenerator *feedback;
@property(nonatomic) NSUInteger guardedReturnCount;
- (void)cancel;
@end
static NSHashTable<BSSSwipe *> *BSLiveHandlers;
static UIView *BSMessageRegion(UITouch *touch,UIView *cell) {
    if (!cell) return nil;
    NSArray<UIView *> *references=BSMessageViews(cell,@[@"getReferView",@"displayViewForRefer"]);
    BOOL onReference=NO;
    for (UIView *v in references) if (!v.hidden && v.alpha>0.01 && [v pointInside:[touch locationInView:v] withEvent:nil]) {onReference=YES;break;}
    // A quote card may contain controls. Horizontal drags still belong to its
    // message; a tap keeps the native reference jump since our pan then fails.
    if (!onReference) for (UIView *v=touch.view;v && v!=cell;v=v.superview)
        if ([v isKindOfClass:UIControl.class]) return nil;
    NSArray<UIView *> *regions=BSMessageViews(cell,@[@"getReferView",@"displayViewForRefer",@"getBgImageView",@"getContentView"]);
    for (UIView *v in regions)
        if (!v.hidden && v.alpha>0.01 && [v pointInside:[touch locationInView:v] withEvent:nil]) return v;
    return nil;
}
// A shared hit test keeps bubble ownership identical for our recognizer and
// the navigation delegate compatibility gate. No host or WCPulse setting is changed.
static UIView *BSBubbleForTouch(UITouch *touch,UIScrollView *requiredScroll) {
    if (!BSSSettings.shared.available) return nil;
    NSDictionary *values=BSSSettings.shared.values;
    if (![values[@"left"] boolValue] && ![values[@"right"] boolValue]) return nil;
    Class cellClass=NSClassFromString(@"CommonMessageCellView");UIView *candidate=nil;
    for (UIView *v=touch.view;v && v!=requiredScroll;v=v.superview) {
        if ([v isKindOfClass:cellClass]) {candidate=v;break;}
    }
    if (!candidate.window || !BSMessageRegion(touch,candidate)) return nil;
    CGPoint p=[touch locationInView:candidate.window];
    if (p.x<28 || p.x>candidate.window.bounds.size.width-20) return nil;
    BSSSwipe *handler=objc_getAssociatedObject(candidate,&BSHandlerKey);
    if (!handler || !handler.pan.enabled) return nil;
    return candidate;
}
static UINavigationController *BSNavigationForView(UIView *view) {
    UIViewController *vc=BSController(view);
    return [vc isKindOfClass:UINavigationController.class]?(UINavigationController *)vc:vc.navigationController;
}
static BOOL BSIsBackGesture(UIGestureRecognizer *g) {
    if (![g isKindOfClass:UIPanGestureRecognizer.class]) return NO;
    UINavigationController *nav=BSNavigationForView(g.view);
    if (nav && g==nav.interactivePopGestureRecognizer) return YES;
    // Exact accessors confirmed in the supplied WCPulse 1.7-6 binary.
    for (id owner in @[g.view?:NSNull.null,nav?:NSNull.null]) {
        if (g==BSGet(owner,@"screenDismissPanGestureRecognizer") || g==BSGet(owner,@"dismissPanGestureRecognizer")) return YES;
    }
    return NO;
}
static BOOL BSBlockBackTouch(UIGestureRecognizer *g,UITouch *touch) {
    if (!BSIsBackGesture(g)) return NO;
    UIView *cell=BSBubbleForTouch(touch,nil);
    return cell && g.view && [cell isDescendantOfView:g.view];
}
static void BSInstallBackGuards(BSSSwipe *handler) {
    UIScrollView *scroll=handler.scroll;if (!scroll.window) return;
    NSMutableSet<UIGestureRecognizer *> *candidates=[NSMutableSet new];
    for (UIView *v=scroll;v;v=v.superview) [candidates addObjectsFromArray:v.gestureRecognizers?:@[]];
    UINavigationController *nav=BSNavigationForView(scroll);
    for (id owner in @[nav?:NSNull.null,nav.topViewController.viewIfLoaded?:NSNull.null]) {
        for (NSString *name in @[@"dismissPanGestureRecognizer",@"screenDismissPanGestureRecognizer"]) {
            id g=BSGet(owner,name);if ([g isKindOfClass:UIGestureRecognizer.class]) [candidates addObject:g];
        }
    }
    if (nav.interactivePopGestureRecognizer) [candidates addObject:nav.interactivePopGestureRecognizer];
    NSUInteger guarded=0;
    for (UIGestureRecognizer *g in candidates) {
        if (g==handler.pan || !BSIsBackGesture(g) || !g.delegate) continue;
        BOOL ok=[BSSGestureGate installOnDelegate:g.delegate shouldBlock:^BOOL(id recognizer,id touch) {
            return BSBlockBackTouch(recognizer,touch);
        }];
        if (ok) guarded++;
        else [BSSSettings.shared record:@"navigation touch guard: unsupported delegate signature"];
    }
    if (guarded!=handler.guardedReturnCount) {
        handler.guardedReturnCount=guarded;
        [BSSSettings.shared record:[NSString stringWithFormat:@"navigation touch guards=%lu",(unsigned long)guarded]];
    }
}
static void BSRefreshBackGuards(void) {
    for (BSSSwipe *handler in BSLiveHandlers.allObjects) BSInstallBackGuards(handler);
}
@implementation BSSSwipe
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g.state!=UIGestureRecognizerStatePossible) return NO;
    UIView *candidate=BSBubbleForTouch(touch,self.scroll);if (!candidate) return NO;
    self.cell=candidate;self.touchStart=[touch locationInView:candidate.window];
    self.originWidth=BSMessageRegion(touch,candidate).bounds.size.width;return YES;
}
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)pan {
    if (!self.cell.window || !BSSSettings.shared.available) return NO;
    NSDictionary *values=BSSSettings.shared.values;
    CGPoint translation=[pan translationInView:self.scroll];
    CGPoint velocity=[pan velocityInView:self.scroll];
    NSInteger direction=BSSHorizontalDirection(translation.x,translation.y);
    if (hypot(translation.x,translation.y)<4) direction=BSSHorizontalDirection(velocity.x,velocity.y);
    // Reject vertical starts so the chat list's waiting pan can begin immediately.
    if (!direction || ![values[direction<0?@"left":@"right"] boolValue]) return NO;
    id model=BSGet(self.cell,@"viewModel");BOOL known=NO;BOOL own=BSBool(model,@"isSender",&known);
    if (!known) {[BSSSettings.shared record:@"swipe rejected: isSender unavailable"];return NO;}
    NSString *key=direction<0?(own?@"ownLeft":@"peerLeft"):(own?@"ownRight":@"peerRight");
    NSInteger action=[values[key] integerValue];if (!action) return NO;
    BSStopReturn(self.cell);
    self.model=model;self.moving=BSMotionForCell(self.cell,self.scroll);
    if (!self.moving) {self.model=nil;return NO;}
    self.crossed=NO;self.action=action;self.direction=direction;
    CGFloat available=direction>0?self.cell.window.bounds.size.width-self.touchStart.x:self.touchStart.x;
    self.threshold=BSSSwipeThreshold(self.originWidth,available);
    // Eligibility is checked on release, not before animation. An expired revoke
    // still follows the finger and gets an explicit result instead of silence.
    self.feedback=[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];[self.feedback prepare];
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {return NO;}
- (void)cancel {
    [self.moving restore];
    self.moving=nil;self.model=nil;self.cell=nil;self.feedback=nil;self.crossed=NO;self.action=0;self.direction=0;
    self.pan.enabled=NO;self.pan.enabled=YES;
}
- (void)handle:(UIPanGestureRecognizer *)pan {
    if (!self.moving) return;
    UIView *cell=self.cell;
    if (self.model!=BSGet(cell,@"viewModel")) {[self cancel];return;}
    CGFloat dx=[pan translationInView:self.scroll].x;
    CGFloat distance=MAX(0,dx*self.direction);
    if (pan.state==UIGestureRecognizerStateBegan || pan.state==UIGestureRecognizerStateChanged) {
        if (!self.action || !self.direction) return;
        [self.moving setOffset:self.direction*BSSDragDistance(distance)];
        if (distance>=self.threshold && !self.crossed) {[self.feedback impactOccurred];self.crossed=YES;}
        return;
    }
    BOOL trigger=pan.state==UIGestureRecognizerStateEnded && self.action>0 && self.direction!=0 && distance>=self.threshold && BSSSettings.shared.available && [BSSSettings.shared.values[self.direction<0?@"left":@"right"] boolValue];
    NSInteger action=self.action;BSSMotionGroup *moving=self.moving;
    CGFloat offset=self.action?self.direction*BSSDragDistance(distance):0;
    CGFloat velocity=[pan velocityInView:self.scroll].x;
    self.moving=nil;self.model=nil;self.cell=nil;self.feedback=nil;self.action=0;self.direction=0;
    BSAnimateReturn(cell,moving,velocity,offset);
    if (trigger) {
        id currentModel=BSGet(cell,@"viewModel");BOOL known=NO;
        BOOL eligible=action==1?BSBool(currentModel,@"canShowMsgReplyMenuItem",&known):BSBool(cell,action==2?@"canShowRevokeMsgMenuItem":@"canShowDeleteMenuItem",&known);
        if (known && !eligible) {
            [BSSSettings.shared record:[NSString stringWithFormat:@"gesture action=%ld unavailable",(long)action]];
            BSAlert(BSController(cell),action==2?@"这条消息当前无法撤回，可能已超过微信允许的时限。若希望右滑引用，请在右滑设置中将己方消息改为引用。":action==1?@"这条消息暂不支持引用。":@"这条消息暂不支持删除。");
            return;
        }
        NSString *method=@[@"",@"onShowMsgReplyMenuItem:",@"onRevokeMsg:",@"onDelete:"][action];
        id host=BSGet(cell,@"getViewController");
        UIViewController *vc=[host isKindOfClass:UIViewController.class]?host:BSController(cell);
        // Use the same reply action as the native long-press menu. WeChat owns
        // keyboard focus, list positioning and animation for the whole action.
        BOOL ok=BSInvoke(cell,method,nil,YES);
        [BSSSettings.shared record:[NSString stringWithFormat:@"gesture action=%ld dispatched=%d",(long)action,ok]];
        if (!ok) BSAlert(vc,@"当前消息暂不支持此动作；请导出诊断日志");
    }
}
@end
static void BSCancelCell(UIView *cell) {
    BSStopReturn(cell);
    BSSSwipe *handler=objc_getAssociatedObject(cell,&BSHandlerKey);
    if (handler.cell==cell || [handler.moving.cells containsObject:cell]) [handler cancel];
}
static void BSAttach(UIView *cell) {
    if (!cell.window) {BSCancelCell(cell);return;}
    UIScrollView *scroll=nil;
    for (UIView *v=cell.superview;v;v=v.superview) if ([v isKindOfClass:UIScrollView.class]) {scroll=(UIScrollView *)v;break;}
    if (!scroll) return;
    BSSSwipe *handler=objc_getAssociatedObject(scroll,&BSScrollHandlerKey);
    if (!handler) {
        handler=[BSSSwipe new];handler.scroll=scroll;
        if (!BSLiveHandlers) BSLiveHandlers=[NSHashTable weakObjectsHashTable];
        [BSLiveHandlers addObject:handler];
        handler.pan=[[UIPanGestureRecognizer alloc] initWithTarget:handler action:@selector(handle:)];
        handler.pan.minimumNumberOfTouches=1;handler.pan.maximumNumberOfTouches=1;handler.pan.delegate=handler;
        handler.pan.cancelsTouchesInView=YES;handler.pan.delaysTouchesBegan=NO;
        [scroll addGestureRecognizer:handler.pan];
        // One dependency per list, rather than one per recycled message cell.
        [scroll.panGestureRecognizer requireGestureRecognizerToFail:handler.pan];
        objc_setAssociatedObject(scroll,&BSScrollHandlerKey,handler,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(cell,&BSHandlerKey,handler,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BSInstallBackGuards(handler);
    // WCPulse can attach its page-level recognizer after the first cell appears.
    if (!objc_getAssociatedObject(scroll,&BSGuardsScheduledKey)) {
        objc_setAssociatedObject(scroll,&BSGuardsScheduledKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak BSSSwipe *weakHandler=handler;
        dispatch_async(dispatch_get_main_queue(),^{BSInstallBackGuards(weakHandler);});
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/3),dispatch_get_main_queue(),^{BSInstallBackGuards(weakHandler);});
    }
}

// Install on the named class only, even if the original method is inherited.
static BOOL BSHook0(Class cls,NSString *name,BOOL before,void (^work)(id)) {
    SEL sel=NSSelectorFromString(name);Method method=class_getInstanceMethod(cls,sel);
    if (!method || method_getNumberOfArguments(method)!=2) return NO;
    char ret[16];method_getReturnType(method,ret,sizeof(ret));if (strcmp(ret,"v")) return NO;
    IMP old=method_getImplementation(method);
    IMP replacement=imp_implementationWithBlock(^(id obj) {
        if (before) work(obj);
        ((void(*)(id,SEL))old)(obj,sel);
        if (!before) work(obj);
    });
    class_replaceMethod(cls,sel,replacement,method_getTypeEncoding(method));return YES;
}
static BOOL BSHookTap(Class cls,NSString *name,BOOL (^intercept)(id,id)) {
    SEL sel=NSSelectorFromString(name);Method m=class_getInstanceMethod(cls,sel);
    if (!m || method_getNumberOfArguments(m)!=3) return NO;
    char ret[16],arg[16];method_getReturnType(m,ret,sizeof(ret));method_getArgumentType(m,2,arg,sizeof(arg));
    if (strcmp(ret,"v") || arg[0]!='@') return NO;
    IMP old=method_getImplementation(m);
    IMP replacement=imp_implementationWithBlock(^(id obj,id sender) {
        if (!intercept(obj,sender)) ((void(*)(id,SEL,id))old)(obj,sel,sender);
    });
    class_replaceMethod(cls,sel,replacement,method_getTypeEncoding(m));return YES;
}
static BOOL BSJumpEnabled(void) {return BSSSettings.shared.available && [BSSSettings.shared.values[@"jump"] boolValue];}
static BOOL BSTitleProfileEnabled(void) {return BSSSettings.shared.available && [BSSSettings.shared.values[@"titleProfile"] boolValue];}
static BOOL BSChatSyncStatusEnabled(void) {return BSSSettings.shared.available && [BSSSettings.shared.values[@"chatSyncStatus"] boolValue];}
static BOOL BSTitleGlassEnabled(void) {return BSSSettings.shared.available && [BSSSettings.shared.values[@"titleGlass"] boolValue];}
static BOOL BSJumpCell(UIView *cell) {
    id model=BSGet(cell,@"viewModel"),wrap=BSGet(model,@"messageWrap");
    id referred=BSGet(wrap,@"referingMessageWrap");
    id vc=BSGet(cell,@"getViewController")?:BSController(cell);
    BOOL ok=referred && BSInvoke(vc,@"locateToMsg:",referred,YES);
    [BSSSettings.shared record:[NSString stringWithFormat:@"reference jump dispatched=%d",ok]];
    return ok;
}
@interface BSSRuntime : NSObject
@property(nonatomic) BOOL installed;
@property(nonatomic) BOOL cellHook;
@property(nonatomic,strong) BSSPluginRegistration *registration;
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
@implementation BSSRuntime
+ (instancetype)shared {static BSSRuntime *r;static dispatch_once_t once;dispatch_once(&once,^{r=[self new];});return r;}
- (void)refresh:(NSNotification *)notification {[BSSSettings.shared reload];[self install];}
- (void)install {
    NSAssert(NSThread.isMainThread,@"Install hooks on main thread");
    if (!self.registration) self.registration=[[BSSPluginRegistration alloc] initWithControllerName:NSStringFromClass(BSSPanel.class)];
    BOOL registered=[self.registration tryRegister];
    BSRefreshBackGuards();
    BSSInstallReadingReturn(^BOOL{return BSJumpEnabled();});
    BSSInstallChatTitleProfile(^BOOL{return BSTitleProfileEnabled();});
    BSSInstallChatSyncStatus(^BOOL{return BSChatSyncStatusEnabled();}, ^BOOL{return BSTitleGlassEnabled();});
    if (!self.backInstallHook) {
        // WCPulse's UIView accessor is called when a new page-return pan is
        // installed. Refresh after its delegate and view have been configured.
        self.backInstallHook=BSHookTap(UIView.class,@"setScreenDismissPanGestureRecognizer:",^BOOL(id view,id gesture) {
            dispatch_async(dispatch_get_main_queue(),^{BSRefreshBackGuards();});
            return NO;
        });
    }
    if (!self.backInstallDismissHook) {
        self.backInstallDismissHook=BSHookTap(UIView.class,@"setDismissPanGestureRecognizer:",^BOOL(id view,id gesture) {
            dispatch_async(dispatch_get_main_queue(),^{BSRefreshBackGuards();});
            return NO;
        });
    }
    if (!self.managerHook) {
        Class managerPage=NSClassFromString(@"WCPluginsViewController");
        if (managerPage) self.managerHook=BSHook0(managerPage,@"viewDidLoad",YES,^(id page){[self.registration tryRegister];});
    }
    if (self.installed && registered) return;
    if (!BSIsWeChatHost()) return;
    Class cell=NSClassFromString(@"CommonMessageCellView"),input=NSClassFromString(@"MMInputToolView");
    if (!self.cellHook && cell) {
        self.cellHook=BSHook0(cell,@"didMoveToWindow",NO,^(UIView *v){BSAttach(v);});
        BSHook0(cell,@"prepareForReuse",YES,^(UIView *v){BSCancelCell(v);});
        // A cell may be rebound without prepareForReuse. Cancel before replacement.
        BSHookTap(cell,@"setViewModel:",^BOOL(UIView *v,id model){BSCancelCell(v);return NO;});
    }
    if (!self.tapHook && cell) {
        self.tapHook=BSHookTap(cell,@"onTapMsgReplyView:",^BOOL(UIView *obj,id sender){
            if (!BSJumpEnabled()) return NO;
            return BSJumpCell(obj);
        });
    }
    if (!self.inputHook && input) self.inputHook=BSHookTap(input,@"onTapMsgReplyView:",^BOOL(UIView *obj,id sender){
        if (!BSJumpEnabled()) return NO;
        id wrap=BSGet(obj,@"replyingMessage"),vc=BSGet(obj,@"baseMsgContentViewController");
        return wrap && BSInvoke(vc,@"locateToMsg:",wrap,YES);
    });
    self.installed=self.cellHook && self.tapHook && self.inputHook;
    [BSSSettings.shared record:[NSString stringWithFormat:@"hooks cell=%d registry=%d tap=%d input=%d",self.cellHook,registered,self.tapHook,self.inputHook]];
    if ((!self.installed || !registered || !self.managerHook) && self.attempts++<10) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{[self install];});
}
@end
__attribute__((constructor)) static void BSStart(void) {
    dispatch_async(dispatch_get_main_queue(),^{
        if (!BSIsWeChatHost()) return;
        BSSRuntime *r=BSSRuntime.shared;
        for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification,UIApplicationProtectedDataDidBecomeAvailable])
            [NSNotificationCenter.defaultCenter addObserver:r selector:@selector(refresh:) name:name object:nil];
        [r install];
    });
}
