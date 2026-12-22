#import <Foundation/Foundation.h>
#import "BSSettings.h"
#include <stdlib.h>
static NSUInteger checks;
#define CHECK(x) do {checks++; if (!(x)) {fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}} while(0)
static NSString *Fresh(void) {return [NSTemporaryDirectory() stringByAppendingPathComponent:[@"BubbleSwipe-test-" stringByAppendingString:NSUUID.UUID.UUIDString]];}
static NSString *Path(NSString *base,NSString *name){return [base stringByAppendingPathComponent:name];}
static void Remove(NSString *s){[NSFileManager.defaultManager removeItemAtPath:s error:nil];}
int main(void) {@autoreleasepool {
    NSString *base=Fresh();BSSSettings *s=[[BSSSettings alloc] initWithDirectory:base];
    CHECK(s.available);CHECK([s.values[@"left"] boolValue]);
    CHECK([s setNumber:@NO forKey:@"left"]);CHECK([s setNumber:@NO forKey:@"right"]);CHECK([s setNumber:@NO forKey:@"jump"]);
    CHECK([s setNumber:@3 forKey:@"ownLeft"]);CHECK([s setNumber:@0 forKey:@"peerRight"]);
    BSSSettings *r=[[BSSSettings alloc] initWithDirectory:base];
    CHECK(r.available);CHECK(![r.values[@"left"] boolValue]);CHECK(![r.values[@"right"] boolValue]);CHECK(![r.values[@"jump"] boolValue]);
    CHECK([r.values[@"ownLeft"] integerValue]==3);CHECK([r.values[@"peerRight"] integerValue]==0);
    CHECK(![r setNumber:@2 forKey:@"peerRight"]);CHECK(![r setNumber:@4 forKey:@"ownLeft"]);CHECK(![r setNumber:@1 forKey:@"unknown"]);CHECK(![r setNumber:@0.5 forKey:@"left"]);
    NSData *good=[NSData dataWithContentsOfFile:Path(base,@"settings.backup.plist")];
    [@"corrupt" writeToFile:Path(base,@"settings.plist") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    r=[[BSSSettings alloc] initWithDirectory:base];CHECK(r.available);CHECK(![r.values[@"left"] boolValue]);
    CHECK([r setNumber:@YES forKey:@"jump"]);CHECK([[NSData dataWithContentsOfFile:Path(base,@"settings.plist")] isEqual:[NSData dataWithContentsOfFile:Path(base,@"settings.backup.plist")]]);
    // Keep an older valid primary and a newer backup: highest revision wins.
    [good writeToFile:Path(base,@"settings.plist") atomically:YES];
    r=[[BSSSettings alloc] initWithDirectory:base];CHECK([r.values[@"jump"] boolValue]);
    Remove(Path(base,@"settings.plist"));r=[[BSSSettings alloc] initWithDirectory:base];CHECK(r.available);CHECK(![r.values[@"left"] boolValue]);
    // Neither corrupt nor temporarily inaccessible files may become persisted defaults.
    [@"bad" writeToFile:Path(base,@"settings.backup.plist") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [r reload];CHECK(!r.available);CHECK(![r.values[@"left"] boolValue]);
    CHECK(![r setNumber:@YES forKey:@"left"]);CHECK(![NSFileManager.defaultManager fileExistsAtPath:Path(base,@"settings.plist")]);
    BSSSettings *blocked=[[BSSSettings alloc] initWithDirectory:base];CHECK(!blocked.available);
    // User repairs files: reload restores availability without overwriting them.
    [good writeToFile:Path(base,@"settings.backup.plist") atomically:YES];[blocked reload];CHECK(blocked.available);CHECK(![blocked.values[@"left"] boolValue]);
    Remove(base);
    // Full save failure: both target names are nonempty directories.
    base=Fresh();s=[[BSSSettings alloc] initWithDirectory:base];
    for (NSString *n in @[@"settings.plist",@"settings.backup.plist"]) {
        [NSFileManager.defaultManager createDirectoryAtPath:Path(base,n) withIntermediateDirectories:YES attributes:nil error:nil];
        [@"block" writeToFile:Path(Path(base,n),@"child") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    CHECK(![s setNumber:@NO forKey:@"left"]);CHECK([s.values[@"left"] boolValue]);Remove(base);
    // Partial redundancy failure: a valid single write can still survive restart.
    base=Fresh();s=[[BSSSettings alloc] initWithDirectory:base];
    [NSFileManager.defaultManager createDirectoryAtPath:Path(base,@"settings.plist/child") withIntermediateDirectories:YES attributes:nil error:nil];
    CHECK([s setNumber:@NO forKey:@"left"]);r=[[BSSSettings alloc] initWithDirectory:base];CHECK(r.available);CHECK(![r.values[@"left"] boolValue]);Remove(base);
    // Concurrent updates must serialize and retain all unrelated keys.
    base=Fresh();s=[[BSSSettings alloc] initWithDirectory:base];
    dispatch_apply(40,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t i){
        @autoreleasepool {BOOL ok=[s setNumber:@(i%2) forKey:i%2?@"left":@"right"];if(!ok) abort();}
    });
    r=[[BSSSettings alloc] initWithDirectory:base];CHECK(r.available);CHECK([r.values[@"left"] boolValue]);CHECK(![r.values[@"right"] boolValue]);
    CHECK(![[r diagnosticReport] containsString:base]);
    // Legacy 0.2.0 7-key snapshots must migrate cleanly with titleProfile, chatSyncStatus and titleGlass defaulting to YES.
    base=Fresh();
    NSDictionary *legacy=@{@"schema":@1,@"revision":@5,@"values":@{@"left":@NO,@"right":@YES,@"jump":@YES,@"ownLeft":@3,@"peerLeft":@1,@"ownRight":@2,@"peerRight":@0}};
    [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *n in @[@"settings.plist",@"settings.backup.plist"]) [legacy writeToFile:Path(base,n) atomically:YES];
    r=[[BSSSettings alloc] initWithDirectory:base];
    CHECK(r.available);CHECK(![r.values[@"left"] boolValue]);CHECK([r.values[@"titleProfile"] boolValue]);CHECK([r.values[@"chatSyncStatus"] boolValue]);CHECK([r.values[@"titleGlass"] boolValue]);
    CHECK([r setNumber:@NO forKey:@"titleProfile"]);CHECK([r setNumber:@NO forKey:@"chatSyncStatus"]);CHECK([r setNumber:@NO forKey:@"titleGlass"]);
    r=[[BSSSettings alloc] initWithDirectory:base];
    CHECK(r.available);CHECK(![r.values[@"titleProfile"] boolValue]);CHECK(![r.values[@"chatSyncStatus"] boolValue]);CHECK(![r.values[@"titleGlass"] boolValue]);
    Remove(base);
    // Malformed snapshots cannot silently activate defaults.
    base=Fresh();
    [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *bad=@{@"schema":@1,@"revision":@41,@"values":@{@"left":@YES}};
    for (NSString *n in @[@"settings.plist",@"settings.backup.plist"]) [bad writeToFile:Path(base,n) atomically:YES];
    r=[[BSSSettings alloc] initWithDirectory:base];CHECK(!r.available);Remove(base);
    printf("PASS: %lu settings checks, including corruption, restart, legacy migration, partial/full write failure and concurrent updates\n",(unsigned long)checks);
}return 0;}
