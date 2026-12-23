#import "WCFZSettings.h"
#import "WCFZVersion.h"
#import "MFDataExtractor.h"
#import <TargetConditionals.h>
#include <math.h>

static NSDictionary<NSString *, NSNumber *> *WCFZDefaults(void) {
    return @{
        // 聊天
        @"left": @YES,
        @"right": @YES,
        @"jump": @YES,
        @"titleProfile": @YES,
        @"chatSyncStatus": @YES,
        @"titleGlass": @YES,
        @"ownLeft": @1,
        @"peerLeft": @1,
        @"ownRight": @2,
        @"peerRight": @3,
        // 浮窗
        @"floatCapacity": @YES,
        @"floatSwipe": @YES,
        // 朋友圈
        @"momentsForward": @YES,
    };
}

static BOOL WCFZIsToggleKey(NSString *key) {
    static NSSet<NSString *> *toggles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        toggles = [NSSet setWithArray:@[
            @"left", @"right", @"jump", @"titleProfile", @"chatSyncStatus", @"titleGlass",
            @"floatCapacity", @"floatSwipe", @"momentsForward"
        ]];
    });
    return [toggles containsObject:key];
}

static BOOL WCFZInteger(id value, long long low, long long high) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    double n = [value doubleValue];
    return isfinite(n) && n >= low && n <= high && n == [value longLongValue];
}

static NSDictionary<NSString *, NSNumber *> *WCFZNormalizeValues(id values) {
    if (![values isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary<NSString *, NSNumber *> *defaults = WCFZDefaults();
    NSArray<NSString *> *required = @[@"left", @"right", @"jump", @"ownLeft", @"peerLeft", @"ownRight", @"peerRight"];
    for (NSString *key in values) {
        if (!defaults[key]) return nil;
    }
    NSMutableDictionary<NSString *, NSNumber *> *merged = [NSMutableDictionary dictionaryWithCapacity:defaults.count];
    for (NSString *key in defaults) {
        id v = values[key];
        if (!v) {
            if ([required containsObject:key]) return nil;
            v = defaults[key];
        }
        BOOL toggle = WCFZIsToggleKey(key);
        if (!WCFZInteger(v, 0, toggle ? 1 : 3)) return nil;
        if ([key hasPrefix:@"peer"] && [v integerValue] == 2) return nil;
        merged[key] = v;
    }
    return [merged copy];
}

static BOOL WCFZValidValues(id values) {
    return WCFZNormalizeValues(values) != nil;
}

static BOOL WCFZMissing(NSError *error) {
    return [error.domain isEqual:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError;
}

@interface WCFZSettings ()
@property(nonatomic) BOOL available;
@property(nonatomic, copy) NSString *status;
@property(nonatomic, copy) NSDictionary<NSString *, NSNumber *> *values;
@property(nonatomic, copy) NSString *directory;
@property(nonatomic) unsigned long long revision;
@end

@implementation WCFZSettings

+ (instancetype)shared {
    static WCFZSettings *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        s = [[self alloc] initWithDirectory:[base stringByAppendingPathComponent:@"WCFZ"]];
    });
    return s;
}

- (instancetype)initWithDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _directory = [directory copy];
        _values = WCFZDefaults();
        _status = @"尚未读取";
        [self reload];
        MFSetForwardEnabled([_values[@"momentsForward"] boolValue]);
    }
    return self;
}

- (NSString *)path:(NSString *)name {
    return [self.directory stringByAppendingPathComponent:name];
}

- (void)record:(NSString *)event {
    @synchronized(self) {
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm fileExistsAtPath:self.directory]) {
            NSDictionary *attributes = nil;
#if TARGET_OS_IPHONE
            attributes = @{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication};
#endif
            if (![fm createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:attributes error:nil]) return;
        }
        NSString *path = [self path:@"diagnostics.log"];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs[NSFileSize] unsignedLongLongValue] > 256 * 1024) {
            [fm removeItemAtPath:[self path:@"diagnostics.previous.log"] error:nil];
            [fm moveItemAtPath:path toPath:[self path:@"diagnostics.previous.log"] error:nil];
        }
        NSISO8601DateFormatter *fmt = [NSISO8601DateFormatter new];
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [fmt stringFromDate:NSDate.date], event];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (![fm fileExistsAtPath:path]) {
            [data writeToFile:path atomically:YES];
            return;
        }
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
        @try {
            [h seekToEndOfFile];
            [h writeData:data];
            [h closeFile];
        } @catch (__unused NSException *e) {
            @try { [h closeFile]; } @catch (__unused NSException *ignored) {}
        }
    }
}

- (NSDictionary *)readSnapshot:(NSString *)name missing:(BOOL *)missing {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:[self path:name] options:0 error:&error];
    *missing = WCFZMissing(error);
    if (!data) {
        [self record:[NSString stringWithFormat:@"read %@ error=%@/%ld", name, error.domain, (long)error.code]];
        return nil;
    }
    NSDictionary *doc = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:&error];
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"schema"] isEqual:@1] ||
        !WCFZInteger(doc[@"revision"], 1, 9007199254740991LL) || !WCFZValidValues(doc[@"values"])) {
        [self record:[NSString stringWithFormat:@"read %@ invalid_snapshot", name]];
        return nil;
    }
    return doc;
}

- (void)reload {
    @synchronized(self) {
        BOOL missingA = NO, missingB = NO;
        NSDictionary *a = [self readSnapshot:@"settings.plist" missing:&missingA];
        NSDictionary *b = [self readSnapshot:@"settings.backup.plist" missing:&missingB];
        NSDictionary *best = a;
        if (b && (!a || [b[@"revision"] unsignedLongLongValue] > [a[@"revision"] unsignedLongLongValue])) {
            best = b;
        }
        if (best) {
            unsigned long long rev = [best[@"revision"] unsignedLongLongValue];
            if (rev >= self.revision) {
                self.values = WCFZNormalizeValues(best[@"values"]);
                self.revision = rev;
            }
            self.available = YES;
            self.status = (a && b && [a isEqual:b]) ? @"配置已读取" : @"已从可用副本读取配置";
            MFSetForwardEnabled([self.values[@"momentsForward"] boolValue]);
            [self record:[NSString stringWithFormat:@"load revision=%llu redundancy=%d", self.revision, a && b && [a isEqual:b]]];
        } else if (missingA && missingB && self.revision == 0) {
            self.available = YES;
            self.status = @"首次使用；更改设置后保存";
            MFSetForwardEnabled([self.values[@"momentsForward"] boolValue]);
        } else {
            self.available = NO;
            self.status = @"配置暂时无法读取，保留当前状态；请解锁后重试或导出日志";
            [self record:@"load unavailable; no defaults written"];
        }
    }
}

- (BOOL)setNumber:(NSNumber *)value forKey:(NSString *)key {
    @synchronized(self) {
        if (!self.available) {
            [self reload];
            if (!self.available) return NO;
        }
        NSMutableDictionary *next = [self.values mutableCopy];
        next[key] = value;
        if (!WCFZValidValues(next) || self.revision >= 9007199254740991ULL) return NO;
        NSError *error = nil;
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:nil error:&error]) {
            self.status = @"配置目录无法创建，设置未更改";
            return NO;
        }
        unsigned long long revision = self.revision + 1;
        NSDictionary *doc = @{@"schema": @1, @"revision": @(revision), @"values": next};
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:doc format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
        if (!data) {
            self.status = @"配置编码失败，设置未更改";
            return NO;
        }
        NSUInteger saved = 0;
        for (NSString *name in @[@"settings.plist", @"settings.backup.plist"]) {
            NSString *path = [self path:name];
            error = nil;
            NSDataWritingOptions options = NSDataWritingAtomic;
#if TARGET_OS_IPHONE
            options |= NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
#endif
            BOOL ok = [data writeToFile:path options:options error:&error];
            BOOL missing = NO;
            NSDictionary *verify = ok ? [self readSnapshot:name missing:&missing] : nil;
            if (ok && [verify isEqual:doc]) {
                saved++;
            } else {
                [self record:[NSString stringWithFormat:@"save %@ failed error=%@/%ld", name, error.domain, (long)error.code]];
            }
        }
        if (!saved) {
            self.available = NO;
            self.status = @"保存未能确认，保留当前状态；请重读配置或导出日志";
            return NO;
        }
        self.values = next;
        self.revision = revision;
        if ([key isEqualToString:@"momentsForward"]) {
            MFSetForwardEnabled([value boolValue]);
        }
        self.status = saved == 2 ? @"已保存并校验两个副本" : @"已保存；一个副本不可用，请导出日志";
        [self record:[NSString stringWithFormat:@"save revision=%llu key=%@ value=%@ copies=%lu", revision, key, value, (unsigned long)saved]];
        return YES;
    }
}

- (NSString *)diagnosticReport {
    @synchronized(self) {
        NSMutableString *s = [NSMutableString stringWithFormat:@"WCFZ %@\nOS: %@\nHost version: %@\nAvailable: %d\nRevision: %llu\nStatus: %@\nSettings: %@\n\n",
                              WCFZ_VERSION,
                              NSProcessInfo.processInfo.operatingSystemVersionString,
                              NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"unknown",
                              self.available,
                              self.revision,
                              self.status,
                              self.values];
        for (NSString *name in @[@"diagnostics.previous.log", @"diagnostics.log"]) {
            NSString *log = [NSString stringWithContentsOfFile:[self path:name] encoding:NSUTF8StringEncoding error:nil];
            if (log) [s appendFormat:@"%@\n%@\n", name, log];
        }
        NSString *mfReport = MFReadDiagnosticReport();
        if (mfReport.length > 0) {
            [s appendFormat:@"\n=== MomentsForward ===\n%@\n", mfReport];
        }
        return s;
    }
}

@end
