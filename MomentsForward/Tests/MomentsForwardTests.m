#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "MFDataExtractor.h"
#import "MFAutoForwardStore.h"
#import "MFPluginRegistration.h"

static int gPassed = 0;
static int gFailed = 0;

static void MFAssert(BOOL condition, const char *name) {
    if (condition) {
        gPassed++;
    } else {
        gFailed++;
        fprintf(stderr, "FAIL: %s\n", name);
    }
}

@interface MockLiveInfo : NSObject
@property (nonatomic, copy) NSString *videoUrl;
@end
@implementation MockLiveInfo
@end

@interface MockMediaItem : NSObject
@property (nonatomic, copy) NSString *tid;
@property (nonatomic, copy) NSString *dataUrl;
@property (nonatomic, copy) NSString *thumbUrl;
@property (nonatomic, assign) NSInteger type;
@property (nonatomic, assign) BOOL isLivePhoto;
@property (nonatomic, assign) BOOL isVideo;
@property (nonatomic, copy) NSString *localPath;
@property (nonatomic, copy) NSString *videoPath;
@property (nonatomic, strong) MockLiveInfo *livePhotoInfo;
@end
@implementation MockMediaItem
@end

@interface MockWeappInfo : NSObject
@property (nonatomic, copy) NSString *userName;
@property (nonatomic, copy) NSString *pagePath;
@end
@implementation MockWeappInfo
@end

@interface MockContentObj : NSObject
@property (nonatomic, assign) NSInteger type;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *desc;
@property (nonatomic, copy) NSString *contentUrl;
@property (nonatomic, copy) NSArray<MockMediaItem *> *mediaList;
@property (nonatomic, strong) MockWeappInfo *weappInfo;
@end
@implementation MockContentObj
@end

@interface MockDataItem : NSObject
@property (nonatomic, copy) NSString *tid;
@property (nonatomic, copy) NSString *contentDesc;
@property (nonatomic, strong) MockContentObj *contentObj;
@end
@implementation MockDataItem
@end

@interface MockPluginsMgr : NSObject
@property (nonatomic, copy) NSString *registeredTitle;
@property (nonatomic, copy) NSString *registeredVersion;
@property (nonatomic, copy) NSString *registeredController;
@property (nonatomic, assign) NSInteger callCount;
- (void)registerControllerWithTitle:(NSString *)title version:(NSString *)version controller:(NSString *)controller;
@end
@implementation MockPluginsMgr
- (void)registerControllerWithTitle:(NSString *)title version:(NSString *)version controller:(NSString *)controller {
    self.registeredTitle = title;
    self.registeredVersion = version;
    self.registeredController = controller;
    self.callCount++;
}
@end

int main(void) {
    @autoreleasepool {
        // 1. Host check (stock WeChat, cloned/re-signed WeChat, .appex exclusion)
        MFAssert(MFIsSupportedWeChatBundle(@{@"CFBundleIdentifier": @"com.tencent.xin"}, @"/App/WeChat.app", NO), "host_stock_wechat");
        MFAssert(MFIsSupportedWeChatBundle(@{@"CFBundleIdentifier": @"com.custom.clone", @"CFBundleExecutable": @"WeChat"}, @"/App/WeChat.app", NO), "host_cloned_wechat_by_exec");
        MFAssert(MFIsSupportedWeChatBundle(@{@"CFBundleIdentifier": @"com.custom.clone"}, @"/App/WeChat.app", YES), "host_cloned_wechat_by_class");
        MFAssert(!MFIsSupportedWeChatBundle(@{@"CFBundleExecutable": @"WeChat"}, @"/App/Share.appex", YES), "host_appex_rejected");
        MFAssert(!MFIsSupportedWeChatBundle(@{@"CFBundleIdentifier": @"com.apple.mobilesafari"}, @"/App/Safari.app", NO), "host_other_rejected");
        MFAssert(!MFIsSupportedWeChatBundle(nil, nil, NO), "host_nil_rejected");

        // 2. Plugin registration into WCPluginsMgr
        MockPluginsMgr *mgr = [[MockPluginsMgr alloc] init];
        MFPluginRegistration *reg = [[MFPluginRegistration alloc] initWithControllerName:@"MFSettingsViewController"];
        MFAssert([reg registerWithManager:mgr], "plugin_reg_succeeds");
        MFAssert(reg.registered, "plugin_reg_flag");
        MFAssert([mgr.registeredTitle isEqualToString:@"朋友圈转发"], "plugin_reg_title");
        MFAssert([mgr.registeredController isEqualToString:@"MFSettingsViewController"], "plugin_reg_controller");
        MFAssert([reg registerWithManager:mgr] && mgr.callCount == 1, "plugin_reg_idempotent");

        // 3. Pure text Moments post
        MockContentObj *textObj = [[MockContentObj alloc] init];
        textObj.type = 2;
        MockDataItem *textItem = [[MockDataItem alloc] init];
        textItem.tid = @"1001";
        textItem.contentDesc = @"今天天气不错";
        textItem.contentObj = textObj;
        MFForwardPayload *pText = MFExtractPayload(textItem);
        MFAssert(pText.kind == MFContentKindText, "text_kind");
        MFAssert([pText.caption isEqualToString:@"今天天气不错"], "text_caption");
        MFAssert(pText.hasForwardableContent, "text_forwardable");
        MFAssert([pText.kindDisplayName isEqualToString:@"纯文字"], "text_display");

        // 4. Multi-image Moments post
        MockMediaItem *img1 = [[MockMediaItem alloc] init];
        img1.tid = @"m1";
        img1.type = 2;
        img1.dataUrl = @"file:///tmp/1.jpg";
        MockMediaItem *img2 = [[MockMediaItem alloc] init];
        img2.tid = @"m2";
        img2.type = 2;
        img2.dataUrl = @"file:///tmp/2.jpg";
        MockContentObj *imgObj = [[MockContentObj alloc] init];
        imgObj.type = 1;
        imgObj.mediaList = @[img1, img2];
        MockDataItem *imgItem = [[MockDataItem alloc] init];
        imgItem.tid = @"1002";
        imgItem.contentDesc = @"两张图";
        imgItem.contentObj = imgObj;
        MFForwardPayload *pImg = MFExtractPayload(imgItem);
        MFAssert(pImg.kind == MFContentKindImages, "images_kind");
        MFAssert(pImg.mediaAssets.count == 2, "images_count");
        MFAssert([pImg.kindDisplayName isEqualToString:@"多图"], "images_display");
        MFAssert([pImg.mediaAssets.firstObject.imageURL isEqualToString:@"file:///tmp/1.jpg"], "images_first_url");

        // 5. Short video Moments post
        MockMediaItem *vid = [[MockMediaItem alloc] init];
        vid.tid = @"v1";
        vid.type = 6;
        vid.dataUrl = @"file:///tmp/video.mp4";
        vid.thumbUrl = @"file:///tmp/thumb.jpg";
        vid.isVideo = YES;
        MockContentObj *vidObj = [[MockContentObj alloc] init];
        vidObj.type = 15;
        vidObj.mediaList = @[vid];
        MockDataItem *vidItem = [[MockDataItem alloc] init];
        vidItem.tid = @"1003";
        vidItem.contentObj = vidObj;
        MFForwardPayload *pVid = MFExtractPayload(vidItem);
        MFAssert(pVid.kind == MFContentKindVideo, "video_kind");
        MFAssert(pVid.mediaAssets.firstObject.isVideo, "video_asset_flag");
        MFAssert([pVid.mediaAssets.firstObject.videoURL isEqualToString:@"file:///tmp/video.mp4"], "video_url");
        MFAssert([pVid.mediaAssets.firstObject.imageURL isEqualToString:@"file:///tmp/thumb.jpg"], "video_thumb_as_image");

        // 6. Live Photo Moments post
        MockLiveInfo *liveInfo = [[MockLiveInfo alloc] init];
        liveInfo.videoUrl = @"file:///tmp/live.mov";
        MockMediaItem *lp = [[MockMediaItem alloc] init];
        lp.tid = @"lp1";
        lp.type = 2;
        lp.dataUrl = @"file:///tmp/live.heic";
        lp.livePhotoInfo = liveInfo;
        MockContentObj *lpObj = [[MockContentObj alloc] init];
        lpObj.type = 1;
        lpObj.mediaList = @[lp];
        MockDataItem *lpItem = [[MockDataItem alloc] init];
        lpItem.tid = @"1004";
        lpItem.contentObj = lpObj;
        MFForwardPayload *pLP = MFExtractPayload(lpItem);
        MFAssert(pLP.kind == MFContentKindLivePhoto, "live_photo_kind");
        MFAssert(pLP.mediaAssets.firstObject.isLivePhoto, "live_photo_flag");
        MFAssert(!pLP.mediaAssets.firstObject.isVideo, "live_photo_not_plain_video");
        MFAssert([pLP.mediaAssets.firstObject.videoURL isEqualToString:@"file:///tmp/live.mov"], "live_photo_video_url");
        MFAssert([pLP.mediaAssets.firstObject.imageURL isEqualToString:@"file:///tmp/live.heic"], "live_photo_image_url");

        // 7. Web link / Official Account article
        MockContentObj *linkObj = [[MockContentObj alloc] init];
        linkObj.type = 3;
        linkObj.title = @"好文章";
        linkObj.desc = @"摘要";
        linkObj.contentUrl = @"article://demo/item-1";
        MockDataItem *linkItem = [[MockDataItem alloc] init];
        linkItem.tid = @"1005";
        linkItem.contentDesc = @"推荐阅读";
        linkItem.contentObj = linkObj;
        MFForwardPayload *pLink = MFExtractPayload(linkItem);
        MFAssert(pLink.kind == MFContentKindWebLink, "link_kind");
        MFAssert([pLink.title isEqualToString:@"好文章"], "link_title");
        MFAssert([pLink.webURL isEqualToString:@"article://demo/item-1"], "link_url");

        // 8. Music post
        MockContentObj *musicObj = [[MockContentObj alloc] init];
        musicObj.type = 4;
        musicObj.title = @"稻香";
        musicObj.contentUrl = @"music://track/1";
        MockDataItem *musicItem = [[MockDataItem alloc] init];
        musicItem.tid = @"1006";
        musicItem.contentObj = musicObj;
        MFForwardPayload *pMusic = MFExtractPayload(musicItem);
        MFAssert(pMusic.kind == MFContentKindMusic, "music_kind");

        // 9. Mini Program post
        MockWeappInfo *weapp = [[MockWeappInfo alloc] init];
        weapp.userName = @"gh_1234567890ab@app";
        weapp.pagePath = @"pages/index/index";
        MockContentObj *mpObj = [[MockContentObj alloc] init];
        mpObj.type = 36;
        mpObj.title = @"某小程序";
        mpObj.weappInfo = weapp;
        MockDataItem *mpItem = [[MockDataItem alloc] init];
        mpItem.tid = @"1007";
        mpItem.contentObj = mpObj;
        MFForwardPayload *pMP = MFExtractPayload(mpItem);
        MFAssert(pMP.kind == MFContentKindMiniProgram, "miniprogram_kind");
        MFAssert([pMP.miniProgramUsername isEqualToString:@"gh_1234567890ab@app"], "miniprogram_username");
        MFAssert([pMP.miniProgramPath isEqualToString:@"pages/index/index"], "miniprogram_path");

        // 9b. Finder / 视频号 posts (with caption, bare without caption/title, and 34/45/50/53 variants)
        MockContentObj *finderObj = [[MockContentObj alloc] init];
        finderObj.type = 28;
        MockDataItem *finderItem = [[MockDataItem alloc] init];
        finderItem.tid = @"1008";
        finderItem.contentDesc = @"推荐这个视频号";
        finderItem.contentObj = finderObj;
        MFForwardPayload *pFinder = MFExtractPayload(finderItem);
        MFAssert(pFinder.kind == MFContentKindWebLink && pFinder.hasForwardableContent, "finder_28_with_caption");

        MockDataItem *finderBare = [[MockDataItem alloc] init];
        finderBare.tid = @"1009";
        finderBare.contentObj = finderObj;
        MFForwardPayload *pFinderBare = MFExtractPayload(finderBare);
        MFAssert(pFinderBare.kind == MFContentKindWebLink && pFinderBare.hasForwardableContent, "finder_28_bare");

        for (NSNumber *rt in @[@34, @45, @50, @53]) {
            MockContentObj *fo = [[MockContentObj alloc] init];
            fo.type = rt.integerValue;
            MockDataItem *fi = [[MockDataItem alloc] init];
            fi.contentObj = fo;
            MFForwardPayload *pf = MFExtractPayload(fi);
            MFAssert(pf.kind == MFContentKindWebLink && pf.hasForwardableContent, "finder_variant_forwardable");
        }

        // 10. Safety checks on missing / non-existent selectors and nil
        MFAssert(MFExtractPayload(nil) == nil, "nil_item_safe");
        MFAssert(MFSafeString(textItem, @"nonExistentSelectorXYZ") == nil, "missing_selector_safe");
        MFAssert(MFSafeInteger(textItem, @"nonExistentIntXYZ", -1) == -1, "missing_int_safe");
        MFAssert(!MFIsConcreteInstanceMethod(MockDataItem.class, NSSelectorFromString(@"nonExistentSelectorXYZ")), "nonexistent_not_concrete");
        MFAssert(MFIsConcreteInstanceMethod(MockDataItem.class, @selector(contentDesc)), "real_selector_is_concrete");

        // 11. Auto-forward store tests
        NSString *suite = [NSString stringWithFormat:@"local.mf.test.%@", NSUUID.UUID.UUIDString];
        NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:suite];
        MFAutoForwardSetDefaultsSuiteForTesting(ud);
        MFAssert(!MFIsAutoForwardEnabled(), "auto_default_off");
        MFAutoForwardAddTargets(@[@{@"username": @"wxid_friend1", @"displayName": @"好友一"}]);
        MFAssert(MFAutoForwardTargets().count == 1, "auto_target_added");
        MFAssert([MFAutoForwardTargetSummary() isEqualToString:@"好友一"], "auto_single_summary");
        MFSetAutoForwardEnabled(YES);
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        MFAssert(!MFAutoForwardShouldForwardItem(@"old_1", @"wxid_friend1", @"wxid_me", now - 600), "auto_old_blocked");
        MFAssert(!MFAutoForwardShouldForwardItem(@"self_1", @"wxid_me", @"wxid_me", now + 10), "auto_self_blocked");
        MFAssert(MFAutoForwardShouldForwardItem(@"new_1", @"wxid_friend1", @"wxid_me", now + 10), "auto_new_allowed");
        MFAutoForwardMarkForwardedItemID(@"new_1");
        MFAssert(!MFAutoForwardShouldForwardItem(@"new_1", @"wxid_friend1", @"wxid_me", now + 10), "auto_dedup_blocked");
        MFAutoForwardRemoveTargetUsername(@"wxid_friend1");
        MFAssert(MFAutoForwardTargets().count == 0, "auto_target_removed");
        MFAutoForwardSetDefaultsSuiteForTesting(nil);
        [ud removePersistentDomainForName:suite];

        printf("MomentsForwardTests: %d passed, %d failed\n", gPassed, gFailed);
        return gFailed == 0 ? 0 : 1;
    }
}
