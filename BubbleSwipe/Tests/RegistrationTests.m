#import <Foundation/Foundation.h>
#import "BSPluginRegistration.h"
#import "BSVersion.h"
#include <stdlib.h>
static NSUInteger checks;
#define CHECK(x) do {checks++;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
@interface FakeManager : NSObject
@property(nonatomic) NSUInteger calls;
@property(nonatomic,copy) NSString *title;
@property(nonatomic,copy) NSString *version;
@property(nonatomic,copy) NSString *controller;
@property(nonatomic) BOOL throws;
- (void)registerControllerWithTitle:(id)title version:(id)version controller:(id)controller;
@end
@implementation FakeManager
- (void)registerControllerWithTitle:(id)title version:(id)version controller:(id)controller {
    if (self.throws) @throw [NSException exceptionWithName:@"NotReady" reason:nil userInfo:nil];
    self.calls++;self.title=title;self.version=version;self.controller=controller;
}
@end
@interface WrongSignature : NSObject
@property(nonatomic) BOOL called;
- (void)registerControllerWithTitle:(id)title version:(id)version controller:(NSInteger)controller;
@end
@implementation WrongSignature
- (void)registerControllerWithTitle:(id)title version:(id)version controller:(NSInteger)controller {self.called=YES;}
@end
@interface WrongReturn : NSObject
- (BOOL)registerControllerWithTitle:(id)title version:(id)version controller:(id)controller;
@end
@implementation WrongReturn
- (BOOL)registerControllerWithTitle:(id)title version:(id)version controller:(id)controller {abort();}
@end
@interface WCPluginsMgr : FakeManager
+ (instancetype)sharedInstance;
@end
@implementation WCPluginsMgr
+ (instancetype)sharedInstance {static WCPluginsMgr *manager;static dispatch_once_t once;dispatch_once(&once,^{manager=[self new];});return manager;}
@end
int main(void) {@autoreleasepool {
    BSSPluginRegistration *r=[[BSSPluginRegistration alloc] initWithControllerName:@"BSSPanel"];
    CHECK(!r.registered);CHECK(![r registerWithManager:nil]);CHECK(![r registerWithManager:NSObject.new]);
    WrongSignature *wrong=[WrongSignature new];CHECK(![r registerWithManager:wrong]);CHECK(!wrong.called);
    CHECK(![r registerWithManager:WrongReturn.new]);
    FakeManager *m=[FakeManager new];m.throws=YES;CHECK(![r registerWithManager:m]);CHECK(!r.registered);CHECK(m.calls==0);
    m.throws=NO;CHECK([r registerWithManager:m]);CHECK(r.registered);CHECK(m.calls==1);
    CHECK([m.title isEqual:@"气泡滑动"]);CHECK([m.version isEqual:BSS_VERSION]);
    CHECK([m.controller isKindOfClass:NSString.class]);CHECK([m.controller isEqual:@"BSSPanel"]);
    for (NSUInteger i=0;i<10;i++) CHECK([r registerWithManager:m]);CHECK(m.calls==1);
    r=[[BSSPluginRegistration alloc] initWithControllerName:@"BSSPanel"];
    CHECK([r tryRegister]);CHECK([WCPluginsMgr sharedInstance].calls==1);
    CHECK([r tryRegister]);CHECK([WCPluginsMgr sharedInstance].calls==1);
    printf("PASS: %lu registration checks, including string controller names, repeated/late registration and incompatible interfaces\n",(unsigned long)checks);
}return 0;}
