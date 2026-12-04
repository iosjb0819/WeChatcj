#import <UIKit/UIKit.h>
#import "FESwipeFloat.h"
// Mock host shaped like 8.0.79 / 8.0.80 WAAppTask(Minimization) and
// MinimizeGestureCircleView; not on-device WeChat.
static int checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
static BOOL configStar=YES, utilStar=YES;
static NSMutableArray<NSString *> *calls;
static UIView *circleView;

@interface MockConfig : NSObject @end
@implementation MockConfig
+ (BOOL)isOpenStarSwitch {return configStar;}
@end
@interface MockUtil : NSObject @end
@implementation MockUtil
+ (BOOL)isOpenStarSwitch {return utilStar;}
// +[MinimizeTaskUtil starFilledIconSvgName] and -[MMLanguageMgr keyMapping:].
+ (NSString *)iconName {return [self isOpenStarSwitch] ? @"star_regular" : @"icons_outlined_multitask";}
+ (NSString *)title:(NSString *)key {return [self isOpenStarSwitch] ? [key stringByAppendingString:@"_Star"] : key;}
@end
@interface MockCircle : UIView
@property(nonatomic,copy) NSString *title, *icon;
@property(nonatomic) double laidOutRadius;
@end
@implementation MockCircle
- (void)changeToCanAddTaskState:(BOOL)can forVoiceMsg:(BOOL)voice {
    self.title=[MockUtil title:@"PreviewAction_SmallWebPage_Circle"];self.icon=MockUtil.iconName;
}
- (void)changeToSelectedState {self.icon=[@"selected:" stringByAppendingString:MockUtil.iconName];}
- (void)resertNormalState {self.icon=MockUtil.iconName;}
- (double)circleIconSize {return MockUtil.isOpenStarSwitch ? 32 : 24;}
- (double)circleSelectIconSize {return MockUtil.isOpenStarSwitch ? 36 : 28;}
- (double)circleRadius {return MockUtil.isOpenStarSwitch ? 80 : 70;}
- (void)layoutSubviews {[super layoutSubviews];self.laidOutRadius=self.circleRadius;}
@end
@interface MockWrongCircle : UIView
- (void)changeToCanAddTaskState:(NSInteger)can forVoiceMsg:(BOOL)voice;
@end
@implementation MockWrongCircle
- (void)changeToCanAddTaskState:(NSInteger)can forVoiceMsg:(BOOL)voice {}
@end
@interface MockMgr : NSObject @end
@implementation MockMgr
+ (id)getWindowTaskKeyWithAppId:(NSString *)app username:(NSString *)user debbugMode:(unsigned)mode {
    return [NSString stringWithFormat:@"window:%@:%@:%u",app,user,mode];
}
@end
@interface MockContact : NSObject @property(nonatomic,copy) NSString *m_nsUsrName; @end
@implementation MockContact @end
@interface MockPage : NSObject @property(nonatomic) BOOL isFirstPage; @end
@implementation MockPage @end
@interface MockTask : NSObject {
@public
    BOOL _hasActivateMinimizeArea;
    BOOL _forceCancelMinimize;
}
@property(nonatomic) BOOL supported;
@end
@implementation MockTask
- (void)onMinimizeInteractiveTransitionBegin:(id)page panGesture:(id)gesture {
    // beginPopBackGesture:TaskBizKey: → resetGestureCircleViewToCanAddTaskState:taskKey:
    if(configStar)[(MockCircle *)circleView changeToCanAddTaskState:YES forVoiceMsg:NO];
}
- (void)onMinimizeInteractiveTransitionWillEnd:(id)page isComplete:(BOOL)complete panGesture:(id)gesture percent:(double)percent {
    [calls addObject:@"native"];
}
- (BOOL)isCurTaskSupportMinimization {return self.supported;}
- (void)updateTaskMinimizedMode:(NSUInteger)mode {[calls addObject:[NSString stringWithFormat:@"mode:%lu",(unsigned long)mode]];}
- (BOOL)windowMinimizedCurTaskWithGenerateType:(NSUInteger)type {[calls addObject:[NSString stringWithFormat:@"window:%lu",(unsigned long)type]];return YES;}
- (void)internalTryMinimizeCurStateTaskIfNeeded {[calls addObject:@"state"];}
- (void)beginFirstPageMinimizationTansitionAnimationWithGesture:(id)gesture percent:(double)percent taskBizKey:(id)key {
    [calls addObject:[NSString stringWithFormat:@"first:%p:%.2f:%@",gesture,percent,key]];
}
- (void)beginMinimizationTansitionAnimationWithGesture:(id)gesture fromView:(UIView *)view snapshot:(UIView *)snapshot percent:(double)percent taskBizKey:(id)key {
    [calls addObject:[NSString stringWithFormat:@"other:%p:%p:%.2f:%@",gesture,view,percent,key]];
}
- (NSString *)appID {return @"wxapp";}
- (id)contact {MockContact *c=MockContact.new;c.m_nsUsrName=@"gh_1@app";return c;}
- (unsigned)debugModeType {return 0;}
@end

int main(void){@autoreleasepool{
    calls=NSMutableArray.new;
    UIWindow *window=[[UIWindow alloc] initWithFrame:CGRectMake(0,0,400,800)];
    UIView *page=[[UIView alloc] initWithFrame:window.bounds];[window addSubview:page];
    UIPanGestureRecognizer *gesture=UIPanGestureRecognizer.new;[page addGestureRecognizer:gesture];
    circleView=[[MockCircle alloc] initWithFrame:CGRectMake(0,0,160,160)];
    MockCircle *circle=(MockCircle *)circleView;

    CHECK(!FEInstallSwipeFloat(Nil,MockMgr.class,MockUtil.class,MockConfig.class,MockCircle.class));
    CHECK(!FEInstallSwipeFloat(MockTask.class,MockMgr.class,MockUtil.class,MockConfig.class,MockWrongCircle.class));
    CHECK(!FEInstallSwipeFloat(MockTask.class,MockMgr.class,MockUtil.class,MockConfig.class,NSObject.class));
    CHECK(!FESwipeFloatInstalled());
    // Native before installing: the corner adds to 星标.
    MockTask *task=MockTask.new;task.supported=YES;
    [task onMinimizeInteractiveTransitionBegin:nil panGesture:gesture];
    CHECK([circle.title isEqual:@"PreviewAction_SmallWebPage_Circle_Star"]);
    CHECK(FEInstallSwipeFloat(MockTask.class,MockMgr.class,MockUtil.class,MockConfig.class,MockCircle.class));
    CHECK(FESwipeFloatInstalled());
    CHECK(FEInstallSwipeFloat(MockTask.class,MockMgr.class,MockUtil.class,MockConfig.class,MockCircle.class));

    // Corner during a mini-program swipe shows native 浮窗 look.
    [task onMinimizeInteractiveTransitionBegin:nil panGesture:gesture];
    CHECK([circle.title isEqual:@"PreviewAction_SmallWebPage_Circle"]);
    CHECK([circle.icon isEqual:@"icons_outlined_multitask"]);
    CHECK(circle.circleIconSize==24 && circle.circleSelectIconSize==28 && circle.circleRadius==70);
    [circle changeToSelectedState];CHECK([circle.icon isEqual:@"selected:icons_outlined_multitask"]);
    [circle resertNormalState];CHECK([circle.icon isEqual:@"icons_outlined_multitask"]);
    [circle setNeedsLayout];[circle layoutIfNeeded];CHECK(circle.laidOutRadius==70);
    // Outside the circle the switch is unchanged.
    CHECK(MockUtil.isOpenStarSwitch && [MockUtil.iconName isEqual:@"star_regular"]);

    MockPage *first=MockPage.new;first.isFirstPage=YES;
    NSString *key=@"window:wxapp:gh_1@app:0";
    // Corner reached, complete: native window floating branch, no 星标 path.
    task->_hasActivateMinimizeArea=YES;
    [task onMinimizeInteractiveTransitionWillEnd:first isComplete:YES panGesture:gesture percent:0.4];
    NSArray *expected=@[@"mode:2",@"window:1",@"state",[NSString stringWithFormat:@"first:%p:0.40:%@",gesture,key]];
    CHECK([calls isEqual:expected]);
    // A later page: same floating calls, animation from the gesture view.
    [calls removeAllObjects];
    MockPage *other=MockPage.new;
    [task onMinimizeInteractiveTransitionWillEnd:other isComplete:YES panGesture:gesture percent:0.25];
    expected=@[@"mode:2",@"window:1",@"state",[NSString stringWithFormat:@"other:%p:%p:0.25:%@",gesture,page,key]];
    CHECK([calls isEqual:expected]);
    // Every other case stays native.
    struct {BOOL complete,area,cancel,star,supported;} cases[]={
        {NO,YES,NO,YES,YES},{YES,NO,NO,YES,YES},{YES,YES,YES,YES,YES},{YES,YES,NO,NO,YES},{YES,YES,NO,YES,NO}};
    for(size_t i=0;i<sizeof(cases)/sizeof(cases[0]);i++) {
        [calls removeAllObjects];
        task->_hasActivateMinimizeArea=cases[i].area;task->_forceCancelMinimize=cases[i].cancel;
        configStar=cases[i].star;task.supported=cases[i].supported;
        [task onMinimizeInteractiveTransitionWillEnd:first isComplete:cases[i].complete panGesture:gesture percent:0.5];
        CHECK([calls isEqual:@[@"native"]]);
    }
    [calls removeAllObjects];configStar=YES;task.supported=YES;task->_hasActivateMinimizeArea=YES;task->_forceCancelMinimize=NO;
    [task onMinimizeInteractiveTransitionWillEnd:NSObject.new isComplete:YES panGesture:gesture percent:0.5];
    CHECK([calls isEqual:@[@"native"]]);

    // Another swipe kind (article/video) prepares the circle outside WAAppTask: native 星标 look.
    [circle changeToCanAddTaskState:YES forVoiceMsg:NO];
    CHECK([circle.title isEqual:@"PreviewAction_SmallWebPage_Circle_Star"]);
    CHECK([circle.icon isEqual:@"star_regular"] && circle.circleRadius==80);
    [circle changeToSelectedState];CHECK([circle.icon isEqual:@"selected:star_regular"]);
    // Star switch off: native Begin shows no circle; nothing is restyled.
    configStar=NO;[task onMinimizeInteractiveTransitionBegin:nil panGesture:gesture];
    CHECK([circle.title isEqual:@"PreviewAction_SmallWebPage_Circle_Star"]);
    printf("PASS: %d swipe-float checks (mock host, not on-device WeChat)\n",checks);
}}
