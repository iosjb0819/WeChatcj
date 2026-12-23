#import "MFPluginRegistration.h"
#import "MFVersion.h"
#import "MFDataExtractor.h"
#import <objc/message.h>
#include <string.h>

@interface MFPluginRegistration ()
@property (nonatomic) BOOL registered;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, copy) NSString *controllerName;
@end

@implementation MFPluginRegistration

- (instancetype)initWithControllerName:(NSString *)name {
    if ((self = [super init])) {
        _controllerName = [name copy];
        _status = @"尚未注册";
    }
    return self;
}

- (BOOL)tryRegister {
    if (self.registered) return YES;
    Class cls = NSClassFromString(@"WCPluginsMgr");
    SEL sel = NSSelectorFromString(@"sharedInstance");
    if (!cls) {
        self.status = @"等待插件管理加载";
        return NO;
    }
    @try {
        NSMethodSignature *s = [cls methodSignatureForSelector:sel];
        if (![cls respondsToSelector:sel] || s.numberOfArguments != 2 || s.methodReturnType[0] != '@') {
            self.status = @"等待插件管理加载";
            return NO;
        }
        id manager = ((id (*)(id, SEL))objc_msgSend)(cls, sel);
        return [self registerWithManager:manager];
    } @catch (__unused NSException *e) {
        self.status = @"插件管理初始化失败，稍后重试";
        return NO;
    }
}

- (BOOL)registerWithManager:(id _Nullable)manager {
    if (self.registered) return YES;
    if (!manager) {
        self.status = @"等待插件管理加载";
        return NO;
    }
    SEL sel = NSSelectorFromString(@"registerControllerWithTitle:version:controller:");
    @try {
        NSMethodSignature *s = [manager methodSignatureForSelector:sel];
        if (![manager respondsToSelector:sel] || s.numberOfArguments != 5 || strcmp(s.methodReturnType, "v") != 0) {
            self.status = @"等待可用的插件管理接口";
            return NO;
        }
        for (NSUInteger i = 2; i < 5; i++) {
            if ([s getArgumentTypeAtIndex:i][0] != '@') {
                self.status = @"插件管理接口类型不兼容";
                return NO;
            }
        }
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(manager, sel, MF_PLUGIN_NAME_NS, MF_PLUGIN_VERSION_NS, self.controllerName);
        self.registered = YES;
        self.status = @"已注册到插件管理";
        MFDiagnosticLog(@"Registered %@ %@ into WCPluginsMgr", MF_PLUGIN_NAME_NS, MF_PLUGIN_VERSION_NS);
        return YES;
    } @catch (__unused NSException *e) {
        self.status = @"入口注册失败，稍后重试";
        return NO;
    }
}

@end
