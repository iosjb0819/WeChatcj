#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "BSGestureGate.h"
#include <stdlib.h>
static NSUInteger checks;
#define CHECK(x) do {checks++;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
@interface GateDelegate : NSObject
@property(nonatomic) NSUInteger calls;
@property(nonatomic) BOOL allows;
- (BOOL)gestureRecognizer:(id)g shouldReceiveTouch:(id)touch;
@end
@implementation GateDelegate
- (BOOL)gestureRecognizer:(id)g shouldReceiveTouch:(id)touch {self.calls++;return self.allows;}
@end
@interface GateParent : GateDelegate
@end
@implementation GateParent
@end
@interface GateChild : GateParent
@end
@implementation GateChild
@end
@interface GateNoMethod : NSObject
@end
@implementation GateNoMethod
@end
@interface GateBadTypes : NSObject
@property(nonatomic) BOOL called;
- (BOOL)gestureRecognizer:(id)g shouldReceiveTouch:(NSInteger)touch;
@end
@implementation GateBadTypes
- (BOOL)gestureRecognizer:(id)g shouldReceiveTouch:(NSInteger)touch {self.called=YES;return YES;}
@end
int main(void) {@autoreleasepool {
    BOOL (^blockBubble)(id,id)=^BOOL(id g,id t){return [g isEqual:@"pageBack"] && [t isEqual:@"bubble"];};
    CHECK(![BSSGestureGate installOnDelegate:nil shouldBlock:blockBubble]);
    GateDelegate *d=[GateDelegate new];d.allows=YES;
    CHECK([BSSGestureGate installOnDelegate:d shouldBlock:blockBubble]);
    CHECK(![d gestureRecognizer:@"pageBack" shouldReceiveTouch:@"bubble"]);CHECK(d.calls==0);
    CHECK([d gestureRecognizer:@"pageBack" shouldReceiveTouch:@"background"]);CHECK(d.calls==1);
    CHECK([d gestureRecognizer:@"otherGesture" shouldReceiveTouch:@"bubble"]);CHECK(d.calls==2);
    d.allows=NO;CHECK(![d gestureRecognizer:@"pageBack" shouldReceiveTouch:@"background"]);CHECK(d.calls==3);
    IMP first=class_getMethodImplementation(d.class,@selector(gestureRecognizer:shouldReceiveTouch:));
    CHECK([BSSGestureGate installOnDelegate:d shouldBlock:blockBubble]);
    CHECK(first==class_getMethodImplementation(d.class,@selector(gestureRecognizer:shouldReceiveTouch:)));
    d.allows=YES;CHECK([d gestureRecognizer:@"pageBack" shouldReceiveTouch:@"background"]);CHECK(d.calls==4);
    // Gating a subclass must not modify its superclass's method implementation.
    GateParent *parent=[GateParent new];parent.allows=YES;GateChild *child=[GateChild new];child.allows=YES;
    IMP inherited=class_getMethodImplementation(parent.class,@selector(gestureRecognizer:shouldReceiveTouch:));
    CHECK([BSSGestureGate installOnDelegate:child shouldBlock:^BOOL(id g,id t){return YES;}]);
    CHECK(inherited==class_getMethodImplementation(parent.class,@selector(gestureRecognizer:shouldReceiveTouch:)));
    CHECK(![child gestureRecognizer:@"any" shouldReceiveTouch:@"any"]);
    CHECK([parent gestureRecognizer:@"any" shouldReceiveTouch:@"any"]);
    GateNoMethod *noMethod=[GateNoMethod new];CHECK([BSSGestureGate installOnDelegate:noMethod shouldBlock:blockBubble]);
    id<NSObject> dynamic=noMethod;CHECK([dynamic respondsToSelector:@selector(gestureRecognizer:shouldReceiveTouch:)]);
    CHECK([(GateDelegate *)dynamic gestureRecognizer:@"pageBack" shouldReceiveTouch:@"background"]);
    CHECK(![(GateDelegate *)dynamic gestureRecognizer:@"pageBack" shouldReceiveTouch:@"bubble"]);
    GateBadTypes *bad=[GateBadTypes new];CHECK(![BSSGestureGate installOnDelegate:bad shouldBlock:blockBubble]);CHECK(!bad.called);
    // A later plugin wraps our wrapper. Reinstall without losing that chain.
    SEL sel=@selector(gestureRecognizer:shouldReceiveTouch:);IMP saved=class_getMethodImplementation(d.class,sel);
    __block NSUInteger foreignCalls=0;
    IMP foreign=imp_implementationWithBlock(^BOOL(id obj,id g,id t){foreignCalls++;return ((BOOL(*)(id,SEL,id,id))saved)(obj,sel,g,t);});
    class_replaceMethod(d.class,sel,foreign,method_getTypeEncoding(class_getInstanceMethod(d.class,sel)));
    CHECK([BSSGestureGate installOnDelegate:d shouldBlock:blockBubble]);
    CHECK([d gestureRecognizer:@"pageBack" shouldReceiveTouch:@"background"]);CHECK(foreignCalls==1);CHECK(d.calls==5);
    CHECK(![d gestureRecognizer:@"pageBack" shouldReceiveTouch:@"bubble"]);CHECK(foreignCalls==1);CHECK(d.calls==5);
    printf("PASS: %lu touch gate checks; original delegates, non-bubble touches, inheritance and late wrappers preserved\n",(unsigned long)checks);
}return 0;}
