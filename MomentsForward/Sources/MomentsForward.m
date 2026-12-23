#import "MFDataExtractor.h"
#import "MFForwardPlugin.h"
#import "MFPluginRegistration.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>

@interface MFRuntime : NSObject
@property (nonatomic, strong) MFPluginRegistration *registration;
@property (nonatomic) BOOL managerHookInstalled;
@property (nonatomic) NSUInteger attempts;
+ (instancetype)shared;
- (void)install;
@end

@implementation MFRuntime

+ (instancetype)shared {
    static MFRuntime *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[MFRuntime alloc] init];
    });
    return instance;
}

- (void)hookPluginsViewController {
    if (self.managerHookInstalled) return;
    Class managerPage = NSClassFromString(@"WCPluginsViewController");
    if (!managerPage) return;
    SEL sel = @selector(viewDidLoad);
    Method m = class_getInstanceMethod(managerPage, sel);
    if (!m || method_getNumberOfArguments(m) != 2) return;
    char ret[16];
    method_getReturnType(m, ret, sizeof(ret));
    if (strcmp(ret, "v") != 0) return;
    IMP oldIMP = method_getImplementation(m);
    __weak MFRuntime *weakSelf = self;
    IMP replacement = imp_implementationWithBlock(^(id obj) {
        [weakSelf.registration tryRegister];
        ((void (*)(id, SEL))oldIMP)(obj, sel);
    });
    class_replaceMethod(managerPage, sel, replacement, method_getTypeEncoding(m));
    self.managerHookInstalled = YES;
}

- (void)install {
    if (!MFIsSupportedWeChatHost(NSBundle.mainBundle.infoDictionary)) {
        return;
    }
    if (!self.registration) {
        self.registration = [[MFPluginRegistration alloc] initWithControllerName:@"MFSettingsViewController"];
    }
    BOOL registered = [self.registration tryRegister];
    [self hookPluginsViewController];
    MFInstallMomentsForwardHooks();

    if ((!registered || !self.managerHookInstalled) && self.attempts < 10) {
        self.attempts++;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self install];
        });
    }
}

@end

__attribute__((constructor)) static void MFStart(void) {
    @autoreleasepool {
        dispatch_async(dispatch_get_main_queue(), ^{
            MFRuntime *runtime = MFRuntime.shared;
            [NSNotificationCenter.defaultCenter addObserver:runtime
                                                   selector:@selector(install)
                                                       name:UIApplicationDidBecomeActiveNotification
                                                     object:nil];
            [runtime install];
        });
    }
}
