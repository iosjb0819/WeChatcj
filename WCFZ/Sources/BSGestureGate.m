#import "BSGestureGate.h"
#import <objc/runtime.h>
#include <string.h>
#include <stdio.h>
@interface BSSGateEntry : NSObject
@property(nonatomic) IMP wrapper;
@property(nonatomic,copy) BOOL (^policy)(id,id);
@end
@implementation BSSGateEntry
@end
@implementation BSSGestureGate
+ (BOOL)installOnDelegate:(id)delegate shouldBlock:(BOOL (^)(id,id))policy {
    if (!delegate || !policy) return NO;
    static NSMutableDictionary<NSString *,BSSGateEntry *> *entries;
    @synchronized(self) {
        if (!entries) entries=[NSMutableDictionary new];
        Class cls=object_getClass(delegate);SEL sel=NSSelectorFromString(@"gestureRecognizer:shouldReceiveTouch:");
        NSString *key=NSStringFromClass(cls);Method m=class_getInstanceMethod(cls,sel);
        IMP old=m?method_getImplementation(m):NULL;
        BSSGateEntry *entry=entries[key];
        if (entry && entry.wrapper==old) {entry.policy=policy;return YES;}
        if (m) {
            char ret[16],a[16],b[16];
            method_getReturnType(m,ret,sizeof(ret));method_getArgumentType(m,2,a,sizeof(a));method_getArgumentType(m,3,b,sizeof(b));
            if (method_getNumberOfArguments(m)!=4 || (strcmp(ret,@encode(BOOL)) && strcmp(ret,"c")) || a[0]!='@' || b[0]!='@') return NO;
        }
        // Capture this original once. If another plugin subsequently wraps us,
        // reinstallation creates a new immutable chain rather than a recursion.
        entry=[BSSGateEntry new];entry.policy=policy;
        IMP wrapper=imp_implementationWithBlock(^BOOL(id obj,id recognizer,id touch) {
            if (entry.policy(recognizer,touch)) return NO;
            return old?((BOOL(*)(id,SEL,id,id))old)(obj,sel,recognizer,touch):YES;
        });
        entry.wrapper=wrapper;
        char types[64];snprintf(types,sizeof(types),"%s32@0:8@16@24",@encode(BOOL));
        class_replaceMethod(cls,sel,wrapper,m?method_getTypeEncoding(m):types);
        entries[key]=entry;return YES;
    }
}
@end
