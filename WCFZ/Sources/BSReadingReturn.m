#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "BSReadingReturn.h"
#import "BSReadingHistory.h"
static BOOL (^isEnabled)(void);
static const void *stateKey=&stateKey;
static id get(id obj,NSString *key) {
    SEL sel=NSSelectorFromString(key);NSMethodSignature *s=[obj methodSignatureForSelector:sel];
    if(s.numberOfArguments!=2 || s.methodReturnType[0]!='@')return nil;
    return ((id(*)(id,SEL))objc_msgSend)(obj,sel);
}
static unsigned long long number(id obj,NSString *key) {
    SEL sel=NSSelectorFromString(key);NSMethodSignature *s=[obj methodSignatureForSelector:sel];
    if(s.numberOfArguments!=2)return 0;
    if(!strcmp(s.methodReturnType,"I"))return ((unsigned int(*)(id,SEL))objc_msgSend)(obj,sel);
    if(!strcmp(s.methodReturnType,"q") || !strcmp(s.methodReturnType,"Q"))return ((unsigned long long(*)(id,SEL))objc_msgSend)(obj,sel);
    return 0;
}
static NSString *identity(id wrap) {
    if(!wrap)return nil;
    unsigned long long server=number(wrap,@"m_n64MesSvrID"),local=number(wrap,@"m_uiMesLocalID");
    return [NSString stringWithFormat:@"%@|%@|%llu|%llu|%@",get(wrap,@"m_nsFromUsr")?:@"",get(wrap,@"m_nsToUsr")?:@"",server,local,(server||local)?@"":[NSString stringWithFormat:@"%p",(__bridge void *)wrap]];
}
static id messageInView(UIView *v) {
    id wrap=get(get(v,@"viewModel"),@"messageWrap");if(wrap)return wrap;
    for(UIView *child in v.subviews){wrap=messageInView(child);if(wrap)return wrap;}return nil;
}
static UITableView *tableFor(id vc) {
    id table=get(vc,@"getMsgTableView");return [table isKindOfClass:UITableView.class]?table:nil;
}
@interface BSSReadingState : NSObject
@property(nonatomic,weak) UIViewController *controller;
@property(nonatomic,strong) BSSReadingHistory *history;
@property(nonatomic,strong) UIButton *button;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) NSUInteger nesting;
@property(nonatomic) BOOL returning;
@property(nonatomic) BOOL issuingReturn;
@property(nonatomic,strong) BSSReadingMark *searchOrigin;
- (void)update;
- (void)back;
@end
static BSSReadingState *stateFor(UIViewController *vc) {
    BSSReadingState *s=objc_getAssociatedObject(vc,stateKey);
    if(!s){s=BSSReadingState.new;s.controller=vc;s.history=BSSReadingHistory.new;objc_setAssociatedObject(vc,stateKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}return s;
}
static BSSReadingMark *capture(UIViewController *vc) {
    UITableView *table=tableFor(vc);if(!table.window)return nil;
    NSArray<NSIndexPath *> *paths=[table.indexPathsForVisibleRows sortedArrayUsingSelector:@selector(compare:)];
    for(NSIndexPath *path in paths){
        UITableViewCell *cell=[table cellForRowAtIndexPath:path];id wrap=messageInView(cell);if(!wrap)continue;
        CGRect rect=[table rectForRowAtIndexPath:path];if(CGRectGetMaxY(rect)<=table.contentOffset.y+table.adjustedContentInset.top)continue;
        BSSReadingMark *mark=BSSReadingMark.new;mark.message=wrap;mark.identity=identity(wrap);mark.viewportY=rect.origin.y-table.contentOffset.y;return mark;
    }return nil;
}
static UIColor *color(NSString *name,UIColor *fallback){id c=get(NSClassFromString(@"WCColor"),name);return [c isKindOfClass:UIColor.class]?c:fallback;}
@implementation BSSReadingState
- (void)update {
    UIViewController *vc=self.controller;if(!vc.isViewLoaded)return;
    if(!self.history.count || !isEnabled() || !vc.view.window){self.button.hidden=YES;return;}
    if(!self.button){
        UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];self.button=b;b.translatesAutoresizingMaskIntoConstraints=NO;
        b.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];b.titleLabel.adjustsFontForContentSizeCategory=YES;
        b.contentEdgeInsets=UIEdgeInsetsMake(10,14,10,14);b.layer.cornerRadius=18;b.layer.borderWidth=1.0/UIScreen.mainScreen.scale;
        [b addTarget:self action:@selector(back) forControlEvents:UIControlEventTouchUpInside];
        [vc.view addSubview:b];
        [NSLayoutConstraint activateConstraints:@[[b.trailingAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.trailingAnchor constant:-16],[b.bottomAnchor constraintEqualToAnchor:vc.view.keyboardLayoutGuide.topAnchor constant:-70],[b.leadingAnchor constraintGreaterThanOrEqualToAnchor:vc.view.safeAreaLayoutGuide.leadingAnchor constant:16]]];
    }
    self.button.hidden=NO;self.button.enabled=!self.returning;
    [self.button setTitle:self.history.count>1?[NSString stringWithFormat:@"返回阅读 · %lu",(unsigned long)self.history.count]:@"返回阅读位置" forState:UIControlStateNormal];
    self.button.backgroundColor=color(@"cellBackgroundColor",UIColor.secondarySystemBackgroundColor);
    [self.button setTitleColor:color(@"labelColor",UIColor.labelColor) forState:UIControlStateNormal];
    self.button.layer.borderColor=color(@"separatorColor",UIColor.separatorColor).CGColor;
    self.button.accessibilityHint=@"返回本聊天上一次跳转前的阅读位置";
    [vc.view bringSubviewToFront:self.button];
}
- (void)finish:(NSUInteger)token mark:(BSSReadingMark *)mark attempt:(NSUInteger)attempt {
    if(token!=self.generation || !self.returning)return;
    UIViewController *vc=self.controller;UITableView *table=tableFor(vc);
    if(!vc.view.window || !isEnabled()){self.returning=NO;[self update];return;}
    [table layoutIfNeeded];
    for(NSIndexPath *path in table.indexPathsForVisibleRows){
        id wrap=messageInView([table cellForRowAtIndexPath:path]);
        if(![identity(wrap) isEqual:mark.identity])continue;
        CGFloat y=[table rectForRowAtIndexPath:path].origin.y-mark.viewportY;
        CGFloat minY=-table.adjustedContentInset.top,maxY=MAX(minY,table.contentSize.height-table.bounds.size.height+table.adjustedContentInset.bottom);
        [table setContentOffset:CGPointMake(table.contentOffset.x,MIN(MAX(y,minY),maxY)) animated:NO];
        [self.history commitReturn:mark];self.returning=NO;[self update];return;
    }
    if(attempt>=8){self.returning=NO;[self.button setTitle:@"未能定位，点此重试" forState:UIControlStateNormal];self.button.enabled=YES;return;}
    __weak BSSReadingState *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,200*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[weak finish:token mark:mark attempt:attempt+1];});
}
- (void)back {
    if(self.returning || !isEnabled())return;
    BSSReadingMark *mark=self.history.peek;UIViewController *vc=self.controller;if(!mark || !vc.view.window)return;
    SEL sel=NSSelectorFromString(@"locateToMsg:");NSMethodSignature *sig=[vc methodSignatureForSelector:sel];
    if(sig.numberOfArguments!=3 || strcmp(sig.methodReturnType,"v") || [sig getArgumentTypeAtIndex:2][0]!='@')return;
    self.returning=YES;NSUInteger token=++self.generation;[self update];
    self.issuingReturn=YES;
    @try {((void(*)(id,SEL,id))objc_msgSend)(vc,sel,mark.message);}
    @catch(__unused NSException *e){self.returning=NO;[self update];return;}
    @finally {self.issuingReturn=NO;}
    __weak BSSReadingState *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,400*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[weak finish:token mark:mark attempt:0];});
}
@end
static void beginJump(UIViewController *vc,id destination,BOOL search) {
    BSSReadingState *s=stateFor(vc);
    if(s.nesting++ || s.issuingReturn || !isEnabled())return;
    s.generation++;s.returning=NO;
    BSSReadingMark *mark=search?(s.searchOrigin?:capture(vc)):capture(vc);
    if(mark && ![mark.identity isEqual:identity(destination)])[s.history push:mark];
    if(search)s.searchOrigin=nil;
}
static void endJump(UIViewController *vc){BSSReadingState *s=stateFor(vc);if(s.nesting)s.nesting--;[s update];}
static BOOL validMethod(Method m,NSUInteger argc,BOOL objectArguments) {
    if(!m || method_getNumberOfArguments(m)!=argc)return NO;
    char ret[8];method_getReturnType(m,ret,8);if(strcmp(ret,"v"))return NO;
    if(objectArguments)for(NSUInteger i=2;i<argc;i++){char arg[8];method_getArgumentType(m,(unsigned int)i,arg,8);if(arg[0]!='@')return NO;}
    return YES;
}
BOOL BSSInstallReadingReturn(BOOL (^enabled)(void)) {
    static BOOL done;if(done)return YES;
    Class cls=NSClassFromString(@"BaseMsgContentViewController");SEL locate=NSSelectorFromString(@"locateToMsg:");Method m=class_getInstanceMethod(cls,locate);
    if(!m || method_getNumberOfArguments(m)!=3)return NO;
    char ret[8],arg[8];method_getReturnType(m,ret,8);method_getArgumentType(m,2,arg,8);if(strcmp(ret,"v") || arg[0]!='@')return NO;
    isEnabled=[enabled copy];IMP old=method_getImplementation(m);
    class_replaceMethod(cls,locate,imp_implementationWithBlock(^(UIViewController *vc,id wrap){beginJump(vc,wrap,NO);@try{((void(*)(id,SEL,id))old)(vc,locate,wrap);}@finally{endJump(vc);}}),method_getTypeEncoding(m));
    SEL search=NSSelectorFromString(@"didSelectSearchResultForMessageWrap:indexPath:arrKeyword:");Method sm=class_getInstanceMethod(cls,search);
    if(validMethod(sm,5,YES)){
        IMP orig=method_getImplementation(sm);
        class_replaceMethod(cls,search,imp_implementationWithBlock(^(UIViewController *vc,id wrap,id path,id keywords){beginJump(vc,wrap,YES);@try{((void(*)(id,SEL,id,id,id))orig)(vc,search,wrap,path,keywords);}@finally{endJump(vc);}}),method_getTypeEncoding(sm));
    }
    // Capture before native search changes the visible chat viewport.
    SEL present=NSSelectorFromString(@"msgSearchDidPresent");Method pm=class_getInstanceMethod(cls,present);
    if(validMethod(pm,2,NO)){IMP orig=method_getImplementation(pm);class_replaceMethod(cls,present,imp_implementationWithBlock(^(UIViewController *vc){stateFor(vc).searchOrigin=capture(vc);((void(*)(id,SEL))orig)(vc,present);}),method_getTypeEncoding(pm));}
    SEL layout=@selector(viewDidLayoutSubviews);Method lm=class_getInstanceMethod(cls,layout);
    if(validMethod(lm,2,NO)){IMP orig=method_getImplementation(lm);class_replaceMethod(cls,layout,imp_implementationWithBlock(^(UIViewController *vc){((void(*)(id,SEL))orig)(vc,layout);BSSReadingState *s=objc_getAssociatedObject(vc,stateKey);[s update];}),method_getTypeEncoding(lm));}
    SEL drag=NSSelectorFromString(@"scrollViewWillBeginDragging:");Method dm=class_getInstanceMethod(cls,drag);
    if(validMethod(dm,3,YES)){IMP orig=method_getImplementation(dm);class_replaceMethod(cls,drag,imp_implementationWithBlock(^(UIViewController *vc,id scroll){BSSReadingState *s=objc_getAssociatedObject(vc,stateKey);s.generation++;s.returning=NO;[s update];((void(*)(id,SEL,id))orig)(vc,drag,scroll);}),method_getTypeEncoding(dm));}
    SEL disappear=@selector(viewDidDisappear:);Method vm=class_getInstanceMethod(cls,disappear);
    char boolArg[8]={0};if(vm)method_getArgumentType(vm,2,boolArg,8);
    if(vm && validMethod(vm,3,NO) && (!strcmp(boolArg,@encode(BOOL)) || !strcmp(boolArg,"c"))){
        IMP orig=method_getImplementation(vm);
        class_replaceMethod(cls,disappear,imp_implementationWithBlock(^(UIViewController *vc,BOOL animated){
            BSSReadingState *s=objc_getAssociatedObject(vc,stateKey);s.generation++;s.returning=NO;s.button.hidden=YES;s.searchOrigin=nil;
            ((void(*)(id,SEL,BOOL))orig)(vc,disappear,animated);
        }),method_getTypeEncoding(vm));
    }
    done=YES;return YES;
}
