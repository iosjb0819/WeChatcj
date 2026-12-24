#import <Foundation/Foundation.h>
#import "WCFZVersion.h"
#import "WCFZSettings.h"
#import "WCFZRegistration.h"
#import "FEHooks.h"
#import "MFDataExtractor.h"
#import "MFAutoForwardStore.h"
#import "BSReadingHistory.h"
#import "BSMotion.h"

static int gPassed = 0;
static int gFailed = 0;

static void Expect(BOOL cond, NSString *name) {
    if (cond) {
        gPassed++;
    } else {
        gFailed++;
        fprintf(stderr, "FAIL: %s\n", name.UTF8String);
    }
}

#pragma mark - Mock Objects

@interface MockPluginsMgr : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *version;
@property(nonatomic, copy) NSString *controller;
- (void)registerControllerWithTitle:(NSString *)title version:(NSString *)version controller:(NSString *)controller;
@end
@implementation MockPluginsMgr
- (void)registerControllerWithTitle:(NSString *)title version:(NSString *)version controller:(NSString *)controller {
    self.title = title;
    self.version = version;
    self.controller = controller;
}
@end

@interface MockFloatUtil : NSObject
+ (NSUInteger)multiContentTaskMaxCount;
@end
@implementation MockFloatUtil
+ (NSUInteger)multiContentTaskMaxCount { return 5; }
@end

@interface MockFloatLang : NSObject
- (NSString *)getStringForCurLanguage:(NSString *)key;
@end
@implementation MockFloatLang
- (NSString *)getStringForCurLanguage:(NSString *)key {
    if ([key isEqualToString:@"Minimization_Max_Window_Alert"]) {
        return @"最多同时开启5个浮窗";
    }
    return key;
}
@end

@interface MockFloatController : NSObject
@property(nonatomic) NSUInteger count;
@property(nonatomic, strong) MockFloatLang *lang;
@property(nonatomic, copy) NSString *lastAlertText;
- (NSUInteger)getMultiContentTaskTaskCount;
- (BOOL)isMultiContentTaskReachMaxCount;
- (void)showMultiContentMaxCountAlertTips;
@end
@implementation MockFloatController
- (NSUInteger)getMultiContentTaskTaskCount { return self.count; }
- (BOOL)isMultiContentTaskReachMaxCount { return self.count >= 5; }
- (void)showMultiContentMaxCountAlertTips {
    self.lastAlertText = [self.lang getStringForCurLanguage:@"Minimization_Max_Window_Alert"];
}
@end

@interface MockMediaItem : NSObject
@property(nonatomic) NSInteger type;
@property(nonatomic, copy) NSString *dataUrl;
@property(nonatomic, copy) NSString *thumbUrl;
@property(nonatomic, copy) NSString *livePhotoVideoUrl;
- (NSString *)pathForData;
- (NSString *)pathForSightData;
@end
@implementation MockMediaItem
- (NSString *)pathForData { return nil; }
- (NSString *)pathForSightData { return nil; }
@end

@interface MockContentObj : NSObject
@property(nonatomic) NSInteger type;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *contentUrl;
@property(nonatomic, copy) NSArray *mediaList;
@end
@implementation MockContentObj
@end

@interface MockDataItem : NSObject
@property(nonatomic, copy) NSString *contentDesc;
@property(nonatomic, strong) MockContentObj *contentObj;
@end
@implementation MockDataItem
@end

#pragma mark - Test Suites

static void TestSettings(void) {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"WCFZTest-%@", NSUUID.UUID.UUIDString]];
    WCFZSettings *s = [[WCFZSettings alloc] initWithDirectory:dir];
    Expect(s.available, @"Settings available on first launch");
    Expect([s.values[@"left"] boolValue] == YES, @"Default left=YES");
    Expect([s.values[@"floatCapacity"] boolValue] == YES, @"Default floatCapacity=YES");
    Expect([s.values[@"floatSwipe"] boolValue] == YES, @"Default floatSwipe=YES");
    Expect([s.values[@"momentsForward"] boolValue] == YES, @"Default momentsForward=YES");
    Expect(MFIsForwardEnabled() == YES, @"MFIsForwardEnabled synced to YES");

    Expect([s setNumber:@NO forKey:@"momentsForward"], @"Toggle momentsForward OFF");
    Expect(MFIsForwardEnabled() == NO, @"MFIsForwardEnabled synced to NO");
    Expect([s setNumber:@NO forKey:@"floatCapacity"], @"Toggle floatCapacity OFF");
    Expect(![s setNumber:@2 forKey:@"peerRight"], @"Reject peerRight=2 (revoke)");
    Expect(![s setNumber:@1 forKey:@"unknownKey"], @"Reject unknown key");

    WCFZSettings *reloaded = [[WCFZSettings alloc] initWithDirectory:dir];
    Expect(reloaded.available, @"Reloaded settings available");
    Expect([reloaded.values[@"momentsForward"] boolValue] == NO, @"Persisted momentsForward=NO");
    Expect([reloaded.values[@"floatCapacity"] boolValue] == NO, @"Persisted floatCapacity=NO");
    Expect(MFIsForwardEnabled() == NO, @"Reloaded MFIsForwardEnabled=NO");

    Expect([reloaded setNumber:@YES forKey:@"momentsForward"], @"Restore momentsForward ON");
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
}

static void TestRegistration(void) {
    WCFZRegistration *reg = [[WCFZRegistration alloc] initWithControllerName:@"WCFZPanel"];
    MockPluginsMgr *mgr = [MockPluginsMgr new];
    Expect([reg registerWithManager:mgr], @"Register with valid mock WCPluginsMgr");
    Expect([mgr.title isEqualToString:@"WCFZ"], @"Registered title is WCFZ");
    Expect([mgr.version isEqualToString:WCFZ_VERSION], @"Registered version matches WCFZ_VERSION");
    Expect([mgr.controller isEqualToString:@"WCFZPanel"], @"Registered controller is WCFZPanel");
    Expect(reg.registered, @"Registration marked registered=YES");

    WCFZRegistration *badReg = [[WCFZRegistration alloc] initWithControllerName:@"WCFZPanel"];
    Expect(![badReg registerWithManager:[NSObject new]], @"Reject incompatible manager");
}

static void TestFloatDynamicToggle(void) {
    __block BOOL capEnabled = YES;
    FESetCapacityEnabledProvider(^BOOL { return capEnabled; });

    NSString *err = nil;
    Expect(FEInstall(MockFloatUtil.class, MockFloatController.class, &err), @"FEInstall succeeds on native 5");
    Expect(FEInstallAlert(MockFloatLang.class, MockFloatController.class), @"FEInstallAlert succeeds");

    MockFloatController *ctrl = [MockFloatController new];
    ctrl.lang = [MockFloatLang new];

    // Enabled: capacity 8
    Expect([MockFloatUtil multiContentTaskMaxCount] == 8, @"Enabled capacity is 8");
    ctrl.count = 7;
    Expect(![ctrl isMultiContentTaskReachMaxCount], @"Count 7 < 8 not reached");
    ctrl.count = 8;
    Expect([ctrl isMultiContentTaskReachMaxCount], @"Count 8 >= 8 reached");
    [ctrl showMultiContentMaxCountAlertTips];
    Expect([ctrl.lastAlertText isEqualToString:@"最多同时开启8个浮窗"], @"Enabled alert text rewritten to 8");

    // Disabled: dynamically falls back to native 5
    capEnabled = NO;
    Expect([MockFloatUtil multiContentTaskMaxCount] == 5, @"Disabled capacity falls back to 5");
    ctrl.count = 5;
    Expect([ctrl isMultiContentTaskReachMaxCount], @"Count 5 >= 5 reached when disabled");
    [ctrl showMultiContentMaxCountAlertTips];
    Expect([ctrl.lastAlertText isEqualToString:@"最多同时开启5个浮窗"], @"Disabled alert text stays native 5");

    // Re-enabled: back to 8
    capEnabled = YES;
    Expect([MockFloatUtil multiContentTaskMaxCount] == 8, @"Re-enabled capacity returns to 8");
}

static void TestMomentsExtractor(void) {
    // Text only
    MockDataItem *textItem = [MockDataItem new];
    textItem.contentDesc = @"测试朋友圈纯文本";
    MFForwardPayload *p1 = MFExtractPayload(textItem);
    Expect(p1.kind == MFContentKindText && p1.hasForwardableContent, @"Text-only extraction");

    // Images
    MockDataItem *imgItem = [MockDataItem new];
    imgItem.contentDesc = @"九宫格图片";
    MockContentObj *imgObj = [MockContentObj new];
    imgObj.type = 1;
    MockMediaItem *m1 = [MockMediaItem new];
    m1.type = 2;
    m1.dataUrl = @"file:///tmp/photo1.jpg";
    imgObj.mediaList = @[m1];
    imgItem.contentObj = imgObj;
    MFForwardPayload *p2 = MFExtractPayload(imgItem);
    Expect(p2.kind == MFContentKindImages && p2.mediaAssets.count == 1, @"Image extraction");

    // Video
    MockDataItem *vidItem = [MockDataItem new];
    vidItem.contentDesc = @"视频动态";
    MockContentObj *vidObj = [MockContentObj new];
    vidObj.type = 15;
    MockMediaItem *mv = [MockMediaItem new];
    mv.type = 6;
    mv.dataUrl = @"file:///tmp/video.mp4";
    vidObj.mediaList = @[mv];
    vidItem.contentObj = vidObj;
    MFForwardPayload *p3 = MFExtractPayload(vidItem);
    Expect(p3.kind == MFContentKindVideo && p3.mediaAssets.count == 1, @"Video extraction");

    // Web link / article
    MockDataItem *linkItem = [MockDataItem new];
    MockContentObj *linkObj = [MockContentObj new];
    linkObj.type = 3;
    linkObj.title = @"测试文章";
    linkObj.contentUrl = @"article://demo/item-1";
    linkItem.contentObj = linkObj;
    MFForwardPayload *p4 = MFExtractPayload(linkItem);
    Expect(p4.kind == MFContentKindWebLink && [p4.webURL isEqualToString:@"article://demo/item-1"], @"WebLink extraction");

    // Finder / 视频号 (rawType 28 with caption & no webURL)
    MockDataItem *finderItem = [MockDataItem new];
    finderItem.contentDesc = @"看看这个视频号";
    MockContentObj *finderObj = [MockContentObj new];
    finderObj.type = 28;
    finderItem.contentObj = finderObj;
    MFForwardPayload *p5 = MFExtractPayload(finderItem);
    Expect(p5.kind == MFContentKindWebLink && p5.rawContentType == 28 && p5.hasForwardableContent, @"Finder rawType=28 with caption stays WebLink");

    // Finder / 视频号 (rawType 28 with empty caption & empty title)
    MockDataItem *finderBare = [MockDataItem new];
    MockContentObj *finderBareObj = [MockContentObj new];
    finderBareObj.type = 28;
    finderBare.contentObj = finderBareObj;
    MFForwardPayload *p6 = MFExtractPayload(finderBare);
    Expect(p6.kind == MFContentKindWebLink && p6.hasForwardableContent, @"Finder rawType=28 empty caption/title is forwardable");

    // Finder / 视频号 variants (rawType 34/45/50/53)
    for (NSNumber *rt in @[@34, @45, @50, @53]) {
        MockDataItem *fi = [MockDataItem new];
        MockContentObj *fo = [MockContentObj new];
        fo.type = rt.integerValue;
        fi.contentObj = fo;
        MFForwardPayload *pf = MFExtractPayload(fi);
        Expect(pf.kind == MFContentKindWebLink && pf.hasForwardableContent,
               [NSString stringWithFormat:@"Finder rawType=%@ forwardable", rt]);
    }
}

static void TestChatMotionAndHistory(void) {
    Expect(BSSHorizontalDirection(-40, 2) == -1, @"Left horizontal direction");
    Expect(BSSHorizontalDirection(40, 2) == 1, @"Right horizontal direction");
    Expect(BSSHorizontalDirection(2, 40) == 0, @"Vertical scroll rejected");
    Expect(BSSDragDistance(50) > 0, @"Drag distance positive");

    BSSReadingHistory *h = [BSSReadingHistory new];
    BSSReadingMark *mark = [BSSReadingMark new];
    mark.message = [NSObject new];
    mark.identity = @"msg-1001";
    mark.viewportY = 120.0;
    [h push:mark];
    Expect(h.count == 1, @"Reading history push count=1");
    Expect([h.peek.identity isEqualToString:@"msg-1001"], @"Reading history peek matches");
    Expect([h commitReturn:mark] && h.count == 0, @"Reading history commitReturn pops mark");
}

static void TestAutoForwardStore(void) {
    NSString *suite = [NSString stringWithFormat:@"local.wcfz.test.%@", NSUUID.UUID.UUIDString];
    NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:suite];
    MFAutoForwardSetDefaultsSuiteForTesting(ud);

    Expect(!MFIsAutoForwardEnabled(), @"AutoForward disabled by default");
    Expect([MFAutoForwardTargetSummary() isEqualToString:@"未选择"], @"Empty target summary");

    MFAutoForwardAddTargets(@[
        @{@"username": @"wxid_alice", @"displayName": @"Alice"},
        @{@"username": @"wxid_bob", @"displayName": @"Bob"},
        @{@"username": @"wxid_alice", @"displayName": @"Alice备注"}
    ]);
    Expect(MFAutoForwardTargets().count == 2, @"Targets deduplicated to 2");
    Expect([MFAutoForwardDisplayNameForUsername(@"wxid_alice") isEqualToString:@"Alice备注"], @"Updated display name preserved");
    Expect([MFAutoForwardTargetSummary() isEqualToString:@"Alice备注 等 2 人"], @"Summary shows 2 friends");

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    Expect(!MFAutoForwardShouldForwardItem(@"tid_1", @"wxid_alice", @"wxid_me", now + 10), @"Disabled toggle blocks forwarding");

    MFSetAutoForwardEnabled(YES);
    Expect(MFIsAutoForwardEnabled(), @"AutoForward enabled");
    Expect(MFAutoForwardEnabledSince() > 0, @"EnabledSince recorded");

    // Self post blocked
    Expect(!MFAutoForwardShouldForwardItem(@"tid_self", @"wxid_me", @"wxid_me", now + 10), @"Self post rejected");
    // Unwatched friend blocked
    Expect(!MFAutoForwardShouldForwardItem(@"tid_other", @"wxid_charlie", @"wxid_me", now + 10), @"Unwatched friend rejected");
    // Old post (before enabled/added) blocked
    Expect(!MFAutoForwardShouldForwardItem(@"tid_old", @"wxid_alice", @"wxid_me", now - 3600), @"Old post rejected");
    // New post from watched friend allowed
    Expect(MFAutoForwardShouldForwardItem(@"tid_new", @"wxid_alice", @"wxid_me", now + 10), @"New watched post allowed");

    // Deduplication
    MFAutoForwardMarkForwardedItemID(@"tid_new");
    Expect(MFAutoForwardHasForwardedItemID(@"tid_new"), @"Item marked forwarded");
    Expect(!MFAutoForwardShouldForwardItem(@"tid_new", @"wxid_alice", @"wxid_me", now + 10), @"Duplicate item rejected");

    // Remove target
    MFAutoForwardRemoveTargetUsername(@"wxid_bob");
    Expect(MFAutoForwardTargets().count == 1, @"Target removed");
    Expect([MFAutoForwardTargetSummary() isEqualToString:@"Alice备注"], @"Single target summary shows name");

    MFAutoForwardSetDefaultsSuiteForTesting(nil);
    [ud removePersistentDomainForName:suite];
}

int main(void) {
    @autoreleasepool {
        TestSettings();
        TestRegistration();
        TestFloatDynamicToggle();
        TestMomentsExtractor();
        TestChatMotionAndHistory();
        TestAutoForwardStore();
        printf("WCFZTests: %d passed, %d failed\n", gPassed, gFailed);
        return gFailed == 0 ? 0 : 1;
    }
}
