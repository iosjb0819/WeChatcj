#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "FESwipeFloat.h"

// Checked in the supplied 8.0.79.35 and 8.0.80.34 binaries (same selector
// sequence in both). -[WAAppTask onMinimizeInteractiveTransitionWillEnd:
// isComplete:panGesture:percent:] (8.0.80 0x115420378) only minimizes when
// +[MiniTaskConfigUtil isOpenStarSwitch] is on. With the corner reached
// (_hasActivateMinimizeArea, set from updatePopBackGesture:... in the Change
// handler) its block calls handleGestureStarAfterMigration:isFirstPage: (星标)
// or the manual task path. For a task already floated by the "..." menu
// (-[WAWebViewController windowMimize]) another block runs the native window
// branch: processMinimizeWindowTaskIfNeeded:1 = updateTaskMinimizedMode:2,
// windowMinimizedCurTaskWithGenerateType:1, internalTryMinimizeCurStateTaskIfNeeded,
// then beginFirstPageMinimizationTansitionAnimationWithGesture:percent:taskBizKey:
// with +[WAAppTaskMgr getWindowTaskKeyWithAppId:username:debbugMode:].
// The corner now runs that window branch whether or not the task was floated
// before. DidEnd and the corner circle's end animation stay native.
static BOOL installed;
BOOL FESwipeFloatInstalled(void) {return installed;}
static Class taskMgrClass, configClass;
static Ivar areaIvar, cancelIvar;
static char floatStyleKey;
// Main thread only: WeChat drives the gesture and the circle on the main thread.
static NSInteger starOffDepth, beginDepth;
static BOOL (*originalUtilStar)(id,SEL);
static void (*originalBegin)(id,SEL,id,id);
static void (*originalWillEnd)(id,SEL,id,BOOL,id,double);
static void (*originalCanAdd)(id,SEL,BOOL,BOOL);
static void (*originalSelected)(id,SEL);
static void (*originalNormal)(id,SEL);
static void (*originalLayout)(id,SEL);
static double (*originalIconSize)(id,SEL);
static double (*originalSelectIconSize)(id,SEL);
static double (*originalRadius)(id,SEL);

static id get(id obj,NSString *name) {
    return ((id(*)(id,SEL))objc_msgSend)(obj,NSSelectorFromString(name));
}
static BOOL flag(id obj,Ivar ivar) {
    return *(BOOL *)((char *)(__bridge void *)obj+ivar_getOffset(ivar));
}

#pragma mark Corner circle: native 浮窗 icon, title and sizes
// MinimizeGestureCircleView reads +[MinimizeTaskUtil isOpenStarSwitch] for its
// sizes, +starFilledIconSvgName (star_regular / icons_outlined_multitask) for
// its icons and -[MMLanguageMgr keyMapping:] (PreviewAction_SmallWebPage_Circle
// → …_Star, 浮窗 → 星标) for its title. A circle prepared during a mini-program
// swipe answers those reads with the switch off, so it shows WeChat's own 浮窗
// look. Other swipes (articles, videos) reset it to native.
static BOOL utilStar(id self,SEL cmd) {
    if(starOffDepth>0 && NSThread.isMainThread)return NO;
    return originalUtilStar(self,cmd);
}
static BOOL enter(id circle) {
    if(![objc_getAssociatedObject(circle,&floatStyleKey) boolValue])return NO;
    starOffDepth++;return YES;
}
static void leave(BOOL entered) {if(entered)starOffDepth--;}
static void canAdd(id self,SEL cmd,BOOL can,BOOL voice) {
    // Called once per swipe from -[MinimizeViewController beginPopBackGesture:
    // GestureMode:], synchronously inside the WAAppTask Begin handler.
    objc_setAssociatedObject(self,&floatStyleKey,beginDepth>0 ? @YES : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL e=enter(self);originalCanAdd(self,cmd,can,voice);leave(e);
}
static void selected(id self,SEL cmd) {BOOL e=enter(self);originalSelected(self,cmd);leave(e);}
static void normalState(id self,SEL cmd) {BOOL e=enter(self);originalNormal(self,cmd);leave(e);}
static void circleLayout(id self,SEL cmd) {BOOL e=enter(self);originalLayout(self,cmd);leave(e);}
static double iconSize(id self,SEL cmd) {BOOL e=enter(self);double v=originalIconSize(self,cmd);leave(e);return v;}
static double selectIconSize(id self,SEL cmd) {BOOL e=enter(self);double v=originalSelectIconSize(self,cmd);leave(e);return v;}
static double radius(id self,SEL cmd) {BOOL e=enter(self);double v=originalRadius(self,cmd);leave(e);return v;}

#pragma mark Swipe end: native window floating
static void begin(id self,SEL cmd,id page,id gesture) {
    beginDepth++;originalBegin(self,cmd,page,gesture);beginDepth--;
}
static void floatTask(id task,BOOL firstPage,id gesture,double percent) {
    ((void(*)(id,SEL,NSUInteger))objc_msgSend)(task,NSSelectorFromString(@"updateTaskMinimizedMode:"),2);
    ((BOOL(*)(id,SEL,NSUInteger))objc_msgSend)(task,NSSelectorFromString(@"windowMinimizedCurTaskWithGenerateType:"),1);
    ((void(*)(id,SEL))objc_msgSend)(task,NSSelectorFromString(@"internalTryMinimizeCurStateTaskIfNeeded"));
    id contact=get(task,@"contact");
    NSString *user=[contact respondsToSelector:NSSelectorFromString(@"m_nsUsrName")] ? get(contact,@"m_nsUsrName") : nil;
    unsigned mode=((unsigned(*)(id,SEL))objc_msgSend)(task,NSSelectorFromString(@"debugModeType"));
    id key=((id(*)(id,SEL,id,id,unsigned))objc_msgSend)(taskMgrClass,NSSelectorFromString(@"getWindowTaskKeyWithAppId:username:debbugMode:"),get(task,@"appID"),user,mode);
    if(firstPage) {
        ((void(*)(id,SEL,id,double,id))objc_msgSend)(task,NSSelectorFromString(@"beginFirstPageMinimizationTansitionAnimationWithGesture:percent:taskBizKey:"),gesture,percent,key);
        return;
    }
    // -[WAAppTask beginOtherPageMinimizationTansitionAnimation:WithGesture:percent:]
    // without its manual task call: snapshot the gesture view, offset it by
    // percent × window height, and keep the view visible.
    UIView *view=[gesture isKindOfClass:UIGestureRecognizer.class] ? ((UIGestureRecognizer *)gesture).view : nil;
    UIView *snapshot=[view snapshotViewAfterScreenUpdates:NO];
    CGRect frame=snapshot.frame;frame.origin.y=percent*view.window.frame.size.height;snapshot.frame=frame;
    ((void(*)(id,SEL,id,id,id,double,id))objc_msgSend)(task,NSSelectorFromString(@"beginMinimizationTansitionAnimationWithGesture:fromView:snapshot:percent:taskBizKey:"),gesture,view,snapshot,percent,key);
}
static void willEnd(id self,SEL cmd,id page,BOOL complete,id gesture,double percent) {
    SEL first=NSSelectorFromString(@"isFirstPage");
    if(complete && flag(self,areaIvar) && !flag(self,cancelIvar) && [page respondsToSelector:first] &&
       ((BOOL(*)(id,SEL))objc_msgSend)(configClass,NSSelectorFromString(@"isOpenStarSwitch")) &&
       ((BOOL(*)(id,SEL))objc_msgSend)(self,NSSelectorFromString(@"isCurTaskSupportMinimization"))) {
        floatTask(self,((BOOL(*)(id,SEL))objc_msgSend)(page,first),gesture,percent);
        return;
    }
    originalWillEnd(self,cmd,page,complete,gesture,percent);
}

#pragma mark Install
static BOOL matches(Class cls,NSString *name,const char *ret,NSArray<NSString *> *args) {
    Method m=class_getInstanceMethod(cls,NSSelectorFromString(name));
    if(!m || method_getNumberOfArguments(m)!=args.count+2)return NO;
    char *type=method_copyReturnType(m);BOOL ok=type && strcmp(type,ret)==0;free(type);
    for(NSUInteger i=0;ok && i<args.count;i++) {
        type=method_copyArgumentType(m,(unsigned)i+2);
        ok=type && strcmp(type,args[i].UTF8String)==0;free(type);
    }
    return ok;
}
static IMP replace(Class cls,NSString *name,IMP implementation) {
    SEL sel=NSSelectorFromString(name);Method m=class_getInstanceMethod(cls,sel);
    IMP old=method_getImplementation(m);
    class_replaceMethod(cls,sel,implementation,method_getTypeEncoding(m));return old;
}
static Ivar boolIvar(Class cls,const char *name) {
    Ivar ivar=class_getInstanceVariable(cls,name);
    const char *type=ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return type && strcmp(type,@encode(BOOL))==0 ? ivar : NULL;
}
BOOL FEInstallSwipeFloat(Class task,Class taskMgr,Class util,Class config,Class circle) {
    if(installed)return YES;
    if(!task || !taskMgr || !util || !config || ![circle isSubclassOfClass:UIView.class])return NO;
    NSString *b=[NSString stringWithUTF8String:@encode(BOOL)],*d=[NSString stringWithUTF8String:@encode(double)];
    NSString *q=[NSString stringWithUTF8String:@encode(NSUInteger)];
    Class utilMeta=object_getClass(util),configMeta=object_getClass(config),mgrMeta=object_getClass(taskMgr);
    if(!matches(task,@"onMinimizeInteractiveTransitionBegin:panGesture:",@encode(void),@[@"@",@"@"]) ||
       !matches(task,@"onMinimizeInteractiveTransitionWillEnd:isComplete:panGesture:percent:",@encode(void),@[@"@",b,@"@",d]) ||
       !matches(task,@"isCurTaskSupportMinimization",@encode(BOOL),@[]) ||
       !matches(task,@"updateTaskMinimizedMode:",@encode(void),@[q]) ||
       !matches(task,@"windowMinimizedCurTaskWithGenerateType:",@encode(BOOL),@[q]) ||
       !matches(task,@"internalTryMinimizeCurStateTaskIfNeeded",@encode(void),@[]) ||
       !matches(task,@"beginFirstPageMinimizationTansitionAnimationWithGesture:percent:taskBizKey:",@encode(void),@[@"@",d,@"@"]) ||
       !matches(task,@"beginMinimizationTansitionAnimationWithGesture:fromView:snapshot:percent:taskBizKey:",@encode(void),@[@"@",@"@",@"@",d,@"@"]) ||
       !matches(task,@"appID",@encode(id),@[]) || !matches(task,@"contact",@encode(id),@[]) ||
       !matches(task,@"debugModeType",@encode(unsigned),@[]) ||
       !matches(mgrMeta,@"getWindowTaskKeyWithAppId:username:debbugMode:",@encode(id),@[@"@",@"@",@"I"]) ||
       !matches(utilMeta,@"isOpenStarSwitch",@encode(BOOL),@[]) ||
       !matches(configMeta,@"isOpenStarSwitch",@encode(BOOL),@[]) ||
       !matches(circle,@"changeToCanAddTaskState:forVoiceMsg:",@encode(void),@[b,b]) ||
       !matches(circle,@"changeToSelectedState",@encode(void),@[]) ||
       !matches(circle,@"resertNormalState",@encode(void),@[]) ||
       !matches(circle,@"circleIconSize",@encode(double),@[]) ||
       !matches(circle,@"circleSelectIconSize",@encode(double),@[]) ||
       !matches(circle,@"circleRadius",@encode(double),@[]))return NO;
    // layoutSubviews must be the circle's own, not UIView's.
    Method layout=class_getInstanceMethod(circle,@selector(layoutSubviews));
    if(layout==class_getInstanceMethod(UIView.class,@selector(layoutSubviews)))return NO;
    areaIvar=boolIvar(task,"_hasActivateMinimizeArea");cancelIvar=boolIvar(task,"_forceCancelMinimize");
    if(!areaIvar || !cancelIvar)return NO;
    taskMgrClass=taskMgr;configClass=config;
    originalUtilStar=(BOOL(*)(id,SEL))replace(utilMeta,@"isOpenStarSwitch",(IMP)utilStar);
    originalCanAdd=(void(*)(id,SEL,BOOL,BOOL))replace(circle,@"changeToCanAddTaskState:forVoiceMsg:",(IMP)canAdd);
    originalSelected=(void(*)(id,SEL))replace(circle,@"changeToSelectedState",(IMP)selected);
    originalNormal=(void(*)(id,SEL))replace(circle,@"resertNormalState",(IMP)normalState);
    originalLayout=(void(*)(id,SEL))replace(circle,@"layoutSubviews",(IMP)circleLayout);
    originalIconSize=(double(*)(id,SEL))replace(circle,@"circleIconSize",(IMP)iconSize);
    originalSelectIconSize=(double(*)(id,SEL))replace(circle,@"circleSelectIconSize",(IMP)selectIconSize);
    originalRadius=(double(*)(id,SEL))replace(circle,@"circleRadius",(IMP)radius);
    originalBegin=(void(*)(id,SEL,id,id))replace(task,@"onMinimizeInteractiveTransitionBegin:panGesture:",(IMP)begin);
    originalWillEnd=(void(*)(id,SEL,id,BOOL,id,double))replace(task,@"onMinimizeInteractiveTransitionWillEnd:isComplete:panGesture:percent:",(IMP)willEnd);
    installed=YES;return YES;
}
