#import "FEHooks.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
static BOOL installed;
static NSUInteger capacity(id self, SEL cmd) { return FECapacity(); }
static BOOL reached(id self, SEL cmd) {
    // Use the same native count as WeChat's original predicate; do not count
    // music/video state tasks as ordinary web/mini-program content tasks.
    return ((NSUInteger(*)(id,SEL))objc_msgSend)(self,NSSelectorFromString(@"getMultiContentTaskTaskCount")) >= FECapacity();
}
static BOOL signature(Method m, const char *type) {
    if (!m || method_getNumberOfArguments(m)!=2) return NO;
    char *ret=method_copyReturnType(m);
    BOOL ok=ret && strcmp(ret,type)==0; free(ret); return ok;
}
BOOL FEInstalled(void) { return installed; }
BOOL FEInstall(Class util, Class controller, NSString **error) {
    if(installed) return YES;
    Class meta=object_getClass(util);
    SEL cap=NSSelectorFromString(@"multiContentTaskMaxCount");
    SEL reach=NSSelectorFromString(@"isMultiContentTaskReachMaxCount");
    Method cm=class_getInstanceMethod(meta,cap);
    Method rm=class_getInstanceMethod(controller,reach);
    Method nm=class_getInstanceMethod(controller,NSSelectorFromString(@"getMultiContentTaskTaskCount"));
    if (!util || !controller || !signature(cm,"Q") || !signature(rm,"B") || !signature(nm,"Q")) {
        if(error)*error=@"原生浮窗接口不匹配，未启用扩容"; return NO;
    }
    // Refuse competing capacity modifications instead of chaining assumptions.
    if (((NSUInteger(*)(id,SEL))objc_msgSend)(util,cap)!=5) {
        if(error)*error=@"原生容量已被修改，未重复接管"; return NO;
    }
    // class_replaceMethod adds an override for inherited methods rather than
    // modifying their superclass implementation.
    class_replaceMethod(meta,cap,(IMP)capacity,method_getTypeEncoding(cm));
    class_replaceMethod(controller,reach,(IMP)reached,method_getTypeEncoding(rm));
    installed=YES; return YES;
}

// Only change the capacity text while WeChat builds its own full-window
// alert. Every button, handler, color and presentation remains native.
static _Thread_local unsigned alertDepth;
static void (*originalAlert)(id,SEL);
static id (*originalLocalized)(id,SEL,id);
static BOOL alertInstalled;
NSUInteger FECapacity(void) { return 8; }
static void showAlert(id self,SEL cmd) {
    alertDepth++;
    @try { originalAlert(self,cmd); }
    @finally { alertDepth--; }
}
static id localized(id self,SEL cmd,id key) {
    id text=originalLocalized(self,cmd,key);
    if(!alertDepth || ![key isKindOfClass:NSString.class] || ![key isEqualToString:@"Minimization_Max_Window_Alert"] || ![text isKindOfClass:NSString.class])return text;
    // Ignore literal %% escapes; only accept a single plain integer slot.
    NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:@"%%|%(?:[1-9][0-9]*\\$)?(?:ll|l|z)?[diu]" options:0 error:NULL];
    NSArray<NSTextCheckingResult *> *matches=[regex matchesInString:text options:0 range:NSMakeRange(0,[text length])];
    NSRange slot=NSMakeRange(NSNotFound,0);
    for(NSTextCheckingResult *m in matches) {
        if([[text substringWithRange:m.range] isEqualToString:@"%%"])continue;
        if(slot.location!=NSNotFound)return text;
        slot=m.range;
    }
    if(slot.location==NSNotFound) {
        // In the supplied 8.0.79 IPA, all 18 translations contain a literal
        // capacity, not a printf slot. Spanish spells it "cinco".
        NSRegularExpression *literal=[NSRegularExpression regularExpressionWithPattern:@"(?<![0-9])5(?![0-9])|\\bcinco\\b" options:0 error:NULL];
        NSArray<NSTextCheckingResult *> *numbers=[literal matchesInString:text options:0 range:NSMakeRange(0,[text length])];
        if(numbers.count!=1)return text;
        slot=numbers.firstObject.range;
    }
    return [text stringByReplacingCharactersInRange:slot withString:[NSString stringWithFormat:@"%lu",(unsigned long)FECapacity()]];
}
BOOL FEInstallAlert(Class language,Class controller) {
    if(alertInstalled)return YES;
    SEL show=NSSelectorFromString(@"showMultiContentMaxCountAlertTips");
    SEL lookup=NSSelectorFromString(@"getStringForCurLanguage:");
    Method sm=class_getInstanceMethod(controller,show),lm=class_getInstanceMethod(language,lookup);
    if(!installed || !signature(sm,"v") || !lm || method_getNumberOfArguments(lm)!=3)return NO;
    char *ret=method_copyReturnType(lm),*arg=method_copyArgumentType(lm,2);
    BOOL ok=ret && arg && ret[0]=='@' && arg[0]=='@';free(ret);free(arg);
    if(!ok)return NO;
    originalAlert=(void(*)(id,SEL))method_getImplementation(sm);
    originalLocalized=(id(*)(id,SEL,id))method_getImplementation(lm);
    class_replaceMethod(language,lookup,(IMP)localized,method_getTypeEncoding(lm));
    class_replaceMethod(controller,show,(IMP)showAlert,method_getTypeEncoding(sm));
    alertInstalled=YES;return YES;
}
