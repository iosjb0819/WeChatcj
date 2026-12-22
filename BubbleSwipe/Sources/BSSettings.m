#import "BSSettings.h"
#import "BSVersion.h"
#import <TargetConditionals.h>
#include <errno.h>
#include <math.h>

static NSDictionary *BSDefaults(void) {
    return @{ @"left": @YES, @"right": @YES, @"jump": @YES, @"titleProfile": @YES,
              @"chatSyncStatus": @YES, @"titleGlass": @YES,
              @"ownLeft": @1, @"peerLeft": @1, @"ownRight": @2, @"peerRight": @3 };
}
static BOOL BSInteger(id value, long long low, long long high) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    double n=[value doubleValue];
    return isfinite(n) && n >= low && n <= high && n == [value longLongValue];
}
static NSDictionary *BSNormalizeValues(id values) {
    if (![values isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *defaults=BSDefaults();
    NSArray *required=@[@"left",@"right",@"jump",@"ownLeft",@"peerLeft",@"ownRight",@"peerRight"];
    for (NSString *key in values) {
        if (!defaults[key]) return nil;
    }
    NSMutableDictionary *merged=[NSMutableDictionary dictionaryWithCapacity:defaults.count];
    for (NSString *key in defaults) {
        id v=values[key];
        if (!v) {
            if ([required containsObject:key]) return nil;
            v=defaults[key];
        }
        BOOL toggle=[@[@"left",@"right",@"jump",@"titleProfile",@"chatSyncStatus",@"titleGlass"] containsObject:key];
        if (!BSInteger(v,0,toggle?1:3)) return nil;
        if ([key hasPrefix:@"peer"] && [v integerValue]==2) return nil;
        merged[key]=v;
    }
    return [merged copy];
}
static BOOL BSValidValues(id values) {
    return BSNormalizeValues(values)!=nil;
}
static BOOL BSMissing(NSError *error) {
    return [error.domain isEqual:NSCocoaErrorDomain] && error.code==NSFileReadNoSuchFileError;
}
@interface BSSSettings ()
@property(nonatomic) BOOL available;
@property(nonatomic, copy) NSString *status;
@property(nonatomic, copy) NSDictionary<NSString *,NSNumber *> *values;
@property(nonatomic, copy) NSString *directory;
@property(nonatomic) unsigned long long revision;
@end
@implementation BSSSettings
+ (instancetype)shared {
    static BSSSettings *s; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *base=NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
        s=[[self alloc] initWithDirectory:[base stringByAppendingPathComponent:@"BubbleSwipe"]];
    });
    return s;
}
- (instancetype)initWithDirectory:(NSString *)directory {
    if ((self=[super init])) {
        _directory=[directory copy]; _values=BSDefaults(); _status=@"尚未读取";
        [self reload];
    }
    return self;
}
- (NSString *)path:(NSString *)name { return [self.directory stringByAppendingPathComponent:name]; }
- (void)record:(NSString *)event {
    @synchronized(self) {
        NSFileManager *fm=NSFileManager.defaultManager;
        if (![fm fileExistsAtPath:self.directory]) {
            NSDictionary *attributes=nil;
#if TARGET_OS_IPHONE
            attributes=@{NSFileProtectionKey:NSFileProtectionCompleteUntilFirstUserAuthentication};
#endif
            if (![fm createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:attributes error:nil]) return;
        }
        NSString *path=[self path:@"diagnostics.log"];
        NSDictionary *attrs=[fm attributesOfItemAtPath:path error:nil];
        if ([attrs[NSFileSize] unsignedLongLongValue] > 256*1024) {
            [fm removeItemAtPath:[self path:@"diagnostics.previous.log"] error:nil];
            [fm moveItemAtPath:path toPath:[self path:@"diagnostics.previous.log"] error:nil];
        }
        NSISO8601DateFormatter *fmt=[NSISO8601DateFormatter new];
        NSString *line=[NSString stringWithFormat:@"%@ %@\n",[fmt stringFromDate:NSDate.date],event];
        NSData *data=[line dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm fileExistsAtPath:path]) { [data writeToFile:path atomically:YES]; return; }
        NSFileHandle *h=[NSFileHandle fileHandleForWritingAtPath:path];
        @try { [h seekToEndOfFile]; [h writeData:data]; [h closeFile]; }
        @catch (__unused NSException *e) { @try {[h closeFile];} @catch (__unused NSException *ignored) {} }
    }
}
- (NSDictionary *)readSnapshot:(NSString *)name missing:(BOOL *)missing {
    NSError *error=nil;
    NSData *data=[NSData dataWithContentsOfFile:[self path:name] options:0 error:&error];
    *missing=BSMissing(error);
    if (!data) {
        [self record:[NSString stringWithFormat:@"read %@ error=%@/%ld",name,error.domain,(long)error.code]];
        return nil;
    }
    NSDictionary *doc=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:&error];
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"schema"] isEqual:@1] ||
        !BSInteger(doc[@"revision"],1,9007199254740991LL) || !BSValidValues(doc[@"values"])) {
        [self record:[NSString stringWithFormat:@"read %@ invalid_snapshot",name]];
        return nil;
    }
    return doc;
}
- (void)reload {
    @synchronized(self) {
        BOOL missingA=NO,missingB=NO;
        NSDictionary *a=[self readSnapshot:@"settings.plist" missing:&missingA];
        NSDictionary *b=[self readSnapshot:@"settings.backup.plist" missing:&missingB];
        NSDictionary *best=a;
        if (b && (!a || [b[@"revision"] unsignedLongLongValue]>[a[@"revision"] unsignedLongLongValue])) best=b;
        if (best) {
            unsigned long long rev=[best[@"revision"] unsignedLongLongValue];
            // Never roll a running process back to an older disk snapshot.
            if (rev>=self.revision) { self.values=BSNormalizeValues(best[@"values"]); self.revision=rev; }
            self.available=YES;
            self.status=(a && b && [a isEqual:b])?@"配置已读取":@"已从可用副本读取配置";
            [self record:[NSString stringWithFormat:@"load revision=%llu redundancy=%d",self.revision,a && b && [a isEqual:b]]];
        } else if (missingA && missingB && self.revision==0) {
            self.available=YES; self.status=@"首次使用；更改设置后保存";
        } else {
            // Do not persist defaults over unreadable/corrupt existing settings.
            self.available=NO; self.status=@"配置暂时无法读取，保留当前状态；请解锁后重试或导出日志";
            [self record:@"load unavailable; no defaults written"];
        }
    }
}
- (BOOL)setNumber:(NSNumber *)value forKey:(NSString *)key {
    @synchronized(self) {
        if (!self.available) { [self reload]; if (!self.available) return NO; }
        NSMutableDictionary *next=[self.values mutableCopy]; next[key]=value;
        if (!BSValidValues(next) || self.revision>=9007199254740991ULL) return NO;
        NSError *error=nil;
        NSFileManager *fm=NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:nil error:&error]) {
            self.status=@"配置目录无法创建，设置未更改"; return NO;
        }
        unsigned long long revision=self.revision+1;
        NSDictionary *doc=@{@"schema":@1,@"revision":@(revision),@"values":next};
        NSData *data=[NSPropertyListSerialization dataWithPropertyList:doc format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
        if (!data) {self.status=@"配置编码失败，设置未更改";return NO;}
        NSUInteger saved=0;
        for (NSString *name in @[@"settings.plist",@"settings.backup.plist"]) {
            NSString *path=[self path:name]; error=nil;
            NSDataWritingOptions options=NSDataWritingAtomic;
#if TARGET_OS_IPHONE
            options |= NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
#endif
            BOOL ok=[data writeToFile:path options:options error:&error];
            BOOL missing=NO;
            NSDictionary *verify=ok?[self readSnapshot:name missing:&missing]:nil;
            if (ok && [verify isEqual:doc]) saved++;
            else [self record:[NSString stringWithFormat:@"save %@ failed error=%@/%ld",name,error.domain,(long)error.code]];
        }
        if (!saved) {
            self.available=NO;
            self.status=@"保存未能确认，保留当前状态；请重读配置或导出日志";
            return NO;
        }
        self.values=next; self.revision=revision;
        self.status=saved==2?@"已保存并校验两个副本":@"已保存；一个副本不可用，请导出日志";
        [self record:[NSString stringWithFormat:@"save revision=%llu key=%@ value=%@ copies=%lu",revision,key,value,(unsigned long)saved]];
        return YES;
    }
}
- (NSString *)diagnosticReport {
    @synchronized(self) {
        NSMutableString *s=[NSMutableString stringWithFormat:@"BubbleSwipe %@\nOS: %@\nHost version: %@\nAvailable: %d\nRevision: %llu\nStatus: %@\nSettings: %@\n\n",BSS_VERSION,NSProcessInfo.processInfo.operatingSystemVersionString,NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]?:@"unknown",self.available,self.revision,self.status,self.values];
        for (NSString *name in @[@"diagnostics.previous.log",@"diagnostics.log"]) {
            NSString *log=[NSString stringWithContentsOfFile:[self path:name] encoding:NSUTF8StringEncoding error:nil];
            if (log) [s appendFormat:@"%@\n%@\n",name,log];
        }
        return s;
    }
}
@end
