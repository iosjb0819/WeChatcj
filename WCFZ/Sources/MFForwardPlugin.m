#import "MFForwardPlugin.h"
#import "MFDataExtractor.h"
#import "WCFZVersion.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>

static NSString * const kMFForwardMenuTitle = @"转发";
static const NSInteger kMFForwardButtonTag = 9808101;
static const NSInteger kMFForwardDividerTag = 9808102;
static const void *kMFOperateBarDataItemKey = &kMFOperateBarDataItemKey;
static const void *kMFOperateBarExpandedKey = &kMFOperateBarExpandedKey;

static __weak id gMFCurrentDataItem = nil;
static __weak UIViewController *gMFCurrentMomentsVC = nil;
static BOOL gMFHooksInstalled = NO;
static int gMFInstalledHookCount = 0;
static NSString *gMFLastMenuHit = @"尚未在朋友圈触发菜单";
static BOOL gMFPresentingCompose = NO;

#pragma mark - Helpers

static UIWindow *MFKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ws.windows) {
            if (window.isKeyWindow) return window;
        }
        if (ws.windows.count > 0) return ws.windows.firstObject;
    }
    return nil;
}

static UIViewController *MFTopViewController(UIViewController *root) {
    if (!root) {
        UIWindow *win = MFKeyWindow();
        root = win.rootViewController;
    }
    while (root) {
        if (root.presentedViewController && !root.presentedViewController.isBeingDismissed) {
            root = root.presentedViewController;
            continue;
        }
        if ([root isKindOfClass:UINavigationController.class]) {
            UIViewController *top = ((UINavigationController *)root).topViewController;
            if (top) {
                root = top;
                continue;
            }
        }
        if ([root isKindOfClass:UITabBarController.class]) {
            UIViewController *sel = ((UITabBarController *)root).selectedViewController;
            if (sel) {
                root = sel;
                continue;
            }
        }
        break;
    }
    return root;
}

static BOOL MFIsMomentsViewController(UIViewController *vc) {
    if (!vc) return NO;
    NSString *clsName = NSStringFromClass(vc.class);
    return [clsName containsString:@"WCTimeLine"] ||
           [clsName containsString:@"WCCommentDetail"] ||
           [clsName containsString:@"WCContentItem"] ||
           [clsName containsString:@"WCImageFullScreen"] ||
           [clsName containsString:@"WCSight"] ||
           [clsName containsString:@"Moments"];
}

static BOOL MFIsWCDataItem(id obj) {
    if (!obj) return NO;
    NSString *clsName = NSStringFromClass(object_getClass(obj));
    if ([clsName isEqualToString:@"WCDataItem"] || [clsName containsString:@"WCDataItem"]) {
        return YES;
    }
    return MFSafeValue(obj, @"contentObj") != nil;
}

static id MFExtractDataItemFromObject(id obj) {
    if (!obj) return nil;
    if (MFIsWCDataItem(obj)) return obj;

    NSArray<NSString *> *candidateSelectors = @[
        @"m_item",
        @"item",
        @"dataItem",
        @"m_dataItem",
        @"wcDataItem",
        @"currentDataItem",
        @"getDataItem",
        @"oDataItem",
    ];
    for (NSString *sel in candidateSelectors) {
        id val = MFSafeValue(obj, sel);
        if (MFIsWCDataItem(val)) return val;
    }
    NSArray<NSString *> *candidateIvars = @[@"m_item", @"_m_item", @"_item", @"m_dataItem", @"_dataItem", @"_m_dataItem", @"dataItem"];
    Class cls = object_getClass(obj);
    for (NSString *ivarName in candidateIvars) {
        Ivar ivar = class_getInstanceVariable(cls, ivarName.UTF8String);
        if (!ivar) continue;
        const char *enc = ivar_getTypeEncoding(ivar);
        if (!enc || enc[0] != '@') continue;
        @try {
            id val = object_getIvar(obj, ivar);
            if (MFIsWCDataItem(val)) return val;
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

static void MFRecordActiveContext(id source, id dataItem) {
    if (MFIsWCDataItem(dataItem)) {
        gMFCurrentDataItem = dataItem;
    }
    if ([source isKindOfClass:UIViewController.class] && MFIsMomentsViewController((UIViewController *)source)) {
        gMFCurrentMomentsVC = (UIViewController *)source;
    } else if ([source isKindOfClass:UIView.class]) {
        UIResponder *r = ((UIView *)source).nextResponder;
        while (r) {
            if ([r isKindOfClass:UIViewController.class]) {
                if (MFIsMomentsViewController((UIViewController *)r)) {
                    gMFCurrentMomentsVC = (UIViewController *)r;
                }
                break;
            }
            r = r.nextResponder;
        }
    }
}

static void MFSafeSetValue(id obj, NSString *selectorName, id value) {
    if (!obj || selectorName.length == 0) return;
    SEL sel = NSSelectorFromString(selectorName);
    Class cls = object_getClass(obj);
    if (!MFIsConcreteInstanceMethod(cls, sel)) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 3) return;
    char *arg = method_copyArgumentType(m, 2);
    BOOL ok = (arg && arg[0] == '@');
    if (arg) free(arg);
    if (!ok) return;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(obj, sel, value);
    } @catch (__unused NSException *e) {
        MFDiagnosticLog(@"setValue failed: %@ on %@", selectorName, NSStringFromClass(cls));
    }
}

static void MFShowBriefNotice(NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = MFTopViewController(nil);
        if (!top || message.length == 0) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [top presentViewController:alert animated:YES completion:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [alert dismissViewControllerAnimated:YES completion:nil];
        });
    });
}

NSString *MFCurrentHookStatusSummary(void) {
    if (!MFIsForwardEnabled()) {
        return @"已关闭";
    }
    if (!gMFHooksInstalled) {
        return @"等待微信加载朋友圈组件";
    }
    return [NSString stringWithFormat:@"已启用（%d 项挂钩）· %@", gMFInstalledHookCount, gMFLastMenuHit];
}

#pragma mark - Native Media Loading & Compose Construction

static NSData *MFLoadDataForURLString(NSString *urlString) {
    if (urlString.length == 0) return nil;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return nil;
    if (url.isFileURL) {
        return [NSData dataWithContentsOfURL:url];
    }
    NSURLRequest *req = [NSURLRequest requestWithURL:url
                                         cachePolicy:NSURLRequestReturnCacheDataElseLoad
                                     timeoutInterval:12.0];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSData *resultData = nil;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:req
                                                               completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (!err && data.length > 0) {
            resultData = data;
        }
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12.5 * NSEC_PER_SEC)));
    return resultData;
}

static NSString *MFDownloadToTempFile(NSString *urlString, NSString *ext) {
    NSData *data = MFLoadDataForURLString(urlString);
    if (data.length == 0) return nil;
    NSString *name = [NSString stringWithFormat:@"mf_%@.%@", NSUUID.UUID.UUIDString, ext ?: @"mp4"];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    return [data writeToFile:path atomically:YES] ? path : nil;
}

static id MFBuildNativeImageObject(UIImage *image, NSString * _Nullable liveVideoPath) {
    if (!image) return nil;
    Class mmImageCls = NSClassFromString(@"MMImage");
    if (!mmImageCls) return image;
    id mmImage = nil;
    SEL initSel = NSSelectorFromString(@"initWithImage:");
    if (MFIsConcreteInstanceMethod(mmImageCls, initSel)) {
        @try {
            mmImage = ((id (*)(id, SEL, id))objc_msgSend)([mmImageCls alloc], initSel, image);
        } @catch (__unused NSException *e) {
            mmImage = nil;
        }
    }
    if (!mmImage) {
        return image;
    }
    if (liveVideoPath.length > 0) {
        MFSafeSetValue(mmImage, @"setLivePhotoVideoPath:", liveVideoPath);
        MFSafeSetValue(mmImage, @"setVideoPath:", liveVideoPath);
    }
    return mmImage;
}

static unsigned long long MFValidLocalFileSize(NSString * _Nullable path) {
    if (path.length == 0) return 0;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:path]) return 0;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    return [attrs fileSize];
}

static UIImage * _Nullable MFExtractFirstFrameFromVideoPath(NSString *videoPath) {
    if (videoPath.length == 0) return nil;
    NSURL *url = [NSURL fileURLWithPath:videoPath];
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:asset];
    gen.appliesPreferredTrackTransform = YES;
    gen.maximumSize = CGSizeMake(720, 720);
    NSError *err = nil;
    CGImageRef cgImg = [gen copyCGImageAtTime:kCMTimeZero actualTime:NULL error:&err];
    if (!cgImg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cgImg];
    CGImageRelease(cgImg);
    return img;
}

static id _Nullable MFBuildNativeSightDraft(NSString *videoPath, MFForwardPayload *payload) {
    unsigned long long fsize = MFValidLocalFileSize(videoPath);
    Class sightDraftCls = NSClassFromString(@"SightDraft");
    Class sightItemCls = NSClassFromString(@"SightDraftItem");
    if (!sightDraftCls || fsize < 1024) {
        MFDiagnosticLog(@"SightDraft skip: cls=%@ size=%llu", sightDraftCls ? @"YES" : @"NO", fsize);
        return nil;
    }

    UIImage *thumb = MFExtractFirstFrameFromVideoPath(videoPath);
    if (!thumb && payload.mediaAssets.firstObject.thumbURL.length > 0) {
        NSData *td = MFLoadDataForURLString(payload.mediaAssets.firstObject.thumbURL);
        if (td.length > 0) thumb = [UIImage imageWithData:td];
    }
    NSURL *fileURL = [NSURL fileURLWithPath:videoPath];

    Class metaDraft = object_getClass(sightDraftCls);
    SEL urlFactory = NSSelectorFromString(@"draftWithVideoURL:");
    if (MFIsConcreteInstanceMethod(metaDraft, urlFactory)) {
        @try {
            id d = ((id (*)(id, SEL, id))objc_msgSend)(sightDraftCls, urlFactory, fileURL);
            if (d) {
                MFDiagnosticLog(@"SightDraft built via draftWithVideoURL: size=%llu thumb=%@", fsize, thumb ? @"YES" : @"NO");
                return d;
            }
        } @catch (__unused NSException *e) {}
    }
    SEL pathFactory = NSSelectorFromString(@"draftWithVideoPath:");
    if (MFIsConcreteInstanceMethod(metaDraft, pathFactory)) {
        @try {
            id d = ((id (*)(id, SEL, id))objc_msgSend)(sightDraftCls, pathFactory, videoPath);
            if (d) {
                MFDiagnosticLog(@"SightDraft built via draftWithVideoPath: size=%llu thumb=%@", fsize, thumb ? @"YES" : @"NO");
                return d;
            }
        } @catch (__unused NSException *e) {}
    }

    id draft = [[sightDraftCls alloc] init];
    id item = nil;
    if (sightItemCls) {
        Class metaItem = object_getClass(sightItemCls);
        SEL subSceneFactory = NSSelectorFromString(@"draftItemWithThumbImg:andPath:inSubScene:");
        SEL simpleFactory = NSSelectorFromString(@"draftItemWithThumbImg:andPath:");
        if (MFIsConcreteInstanceMethod(metaItem, subSceneFactory)) {
            @try {
                item = ((id (*)(id, SEL, id, id, unsigned int))objc_msgSend)(sightItemCls, subSceneFactory, thumb, videoPath, 0);
            } @catch (__unused NSException *e) {}
        }
        if (!item && MFIsConcreteInstanceMethod(metaItem, simpleFactory)) {
            @try {
                item = ((id (*)(id, SEL, id, id))objc_msgSend)(sightItemCls, simpleFactory, thumb, videoPath);
            } @catch (__unused NSException *e) {}
        }
        if (!item) {
            item = [[sightItemCls alloc] init];
            MFSafeSetValue(item, @"setVideoPath:", videoPath);
            if (thumb) MFSafeSetValue(item, @"setThumbImg:", thumb);
        }
    }

    if (item) {
        SEL addItemSel = NSSelectorFromString(@"addItem:");
        if (MFIsConcreteInstanceMethod(sightDraftCls, addItemSel)) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(draft, addItemSel, item);
                MFDiagnosticLog(@"SightDraft built via addItem: size=%llu thumb=%@", fsize, thumb ? @"YES" : @"NO");
                return draft;
            } @catch (__unused NSException *e) {}
        }
        MFSafeSetValue(draft, @"setItemAry:", [NSMutableArray arrayWithObject:item]);
        MFDiagnosticLog(@"SightDraft built via setItemAry: size=%llu thumb=%@", fsize, thumb ? @"YES" : @"NO");
        return draft;
    }

    MFDiagnosticLog(@"SightDraft fallback failed size=%llu itemCls=%@", fsize, sightItemCls ? @"YES" : @"NO");
    return nil;
}

static Class MFResolveCommitClass(BOOL preferForward) {
    NSArray<NSString *> *candidates = preferForward
        ? @[@"WCForwardViewController", @"WCNewCommitViewController", @"WCCommitViewController"]
        : @[@"WCNewCommitViewController", @"WCCommitViewController", @"WCForwardViewController"];
    for (NSString *name in candidates) {
        Class cls = NSClassFromString(name);
        if (cls) return cls;
    }
    int count = objc_getClassList(NULL, 0);
    if (count > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        if (classes) {
            objc_getClassList(classes, count);
            NSMutableArray<NSString *> *found = [NSMutableArray array];
            Class best = Nil;
            for (int i = 0; i < count; i++) {
                const char *cname = class_getName(classes[i]);
                if (!cname) continue;
                if (strstr(cname, "CommitViewController") != NULL || strstr(cname, "WCForwardViewController") != NULL) {
                    NSString *s = [NSString stringWithUTF8String:cname];
                    if (s) [found addObject:s];
                    if (!best && strstr(cname, "WC") == cname && strstr(cname, "CommitViewController") != NULL) {
                        best = classes[i];
                    }
                }
            }
            free(classes);
            if (found.count > 0) {
                MFDiagnosticLog(@"Discovered commit classes: %@", [found componentsJoinedByString:@", "]);
            }
            if (best) return best;
        }
    }
    return Nil;
}

static void MFPrefillCaptionOnComposeVC(UIViewController *vc, NSString *caption) {
    if (!vc || caption.length == 0) return;
    MFSafeSetValue(vc, @"setDefaultText:", caption);
    MFSafeSetValue(vc, @"setContentDesc:", caption);
    MFSafeSetValue(vc, @"setText:", caption);
    MFSafeSetValue(vc, @"setForwardText:", caption);

    dispatch_async(dispatch_get_main_queue(), ^{
        if (!vc.isViewLoaded) {
            [vc loadViewIfNeeded];
        }
        NSArray<NSString *> *tvNames = @[@"textView", @"m_textView", @"_textView", @"_m_textView"];
        for (NSString *name in tvNames) {
            id tv = MFSafeValue(vc, name);
            if (!tv) {
                Ivar iv = class_getInstanceVariable(vc.class, name.UTF8String);
                if (iv) {
                    const char *enc = ivar_getTypeEncoding(iv);
                    if (enc && enc[0] == '@') {
                        @try { tv = object_getIvar(vc, iv); } @catch (__unused NSException *e) {}
                    }
                }
            }
            if (!tv) continue;
            if ([tv isKindOfClass:UITextView.class]) {
                UITextView *textView = (UITextView *)tv;
                if (textView.text.length == 0) {
                    textView.text = caption;
                }
                break;
            } else {
                NSString *cur = MFSafeString(tv, @"text");
                if (cur.length == 0) {
                    MFSafeSetValue(tv, @"setText:", caption);
                }
                break;
            }
        }
    });
}

static UIViewController *MFCreateNativeCommitVC(MFForwardPayload *payload,
                                                NSArray * _Nullable preparedImages,
                                                NSString * _Nullable preparedVideoPath) {
    BOOL preferForward = (payload.rawDataItem != nil &&
                          (payload.kind == MFContentKindWebLink ||
                           payload.kind == MFContentKindMusic ||
                           payload.kind == MFContentKindMiniProgram));
    Class commitCls = MFResolveCommitClass(preferForward);
    if (!commitCls) {
        MFDiagnosticLog(@"No native Moments compose controller class found");
        return nil;
    }

    UIViewController *vc = nil;

    if (preferForward && payload.rawDataItem) {
        SEL dataItemInit = NSSelectorFromString(@"initWithDataItem:");
        if (MFIsConcreteInstanceMethod(commitCls, dataItemInit)) {
            @try {
                id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], dataItemInit, payload.rawDataItem);
                if ([obj isKindOfClass:UIViewController.class]) {
                    vc = (UIViewController *)obj;
                }
            } @catch (__unused NSException *e) {}
        }
        if (!vc) {
            Class newCommit = NSClassFromString(@"WCNewCommitViewController");
            if (newCommit) commitCls = newCommit;
        }
    }

    if (!vc && preparedImages.count > 0) {
        SEL imgContactsSel = NSSelectorFromString(@"initWithImages:contacts:");
        if (MFIsConcreteInstanceMethod(commitCls, imgContactsSel)) {
            @try {
                id obj = ((id (*)(id, SEL, id, id))objc_msgSend)([commitCls alloc], imgContactsSel, preparedImages, nil);
                if ([obj isKindOfClass:UIViewController.class]) {
                    vc = (UIViewController *)obj;
                }
            } @catch (__unused NSException *e) {}
        }
        if (!vc) {
            NSArray<NSString *> *inits = @[@"initWithImages:", @"initWithImageArray:"];
            for (NSString *selName in inits) {
                SEL sel = NSSelectorFromString(selName);
                if (!MFIsConcreteInstanceMethod(commitCls, sel)) continue;
                @try {
                    id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], sel, preparedImages);
                    if ([obj isKindOfClass:UIViewController.class]) {
                        vc = (UIViewController *)obj;
                        break;
                    }
                } @catch (__unused NSException *e) {}
            }
        }
    }

    if (!vc && preparedVideoPath.length > 0) {
        SEL sightSel = NSSelectorFromString(@"initWithSightDraft:");
        SEL videoSel = NSSelectorFromString(@"initWithVideoPath:");
        if (MFIsConcreteInstanceMethod(commitCls, sightSel)) {
            id draft = MFBuildNativeSightDraft(preparedVideoPath, payload);
            if (draft) {
                @try {
                    id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], sightSel, draft);
                    if ([obj isKindOfClass:UIViewController.class]) {
                        vc = (UIViewController *)obj;
                    }
                } @catch (__unused NSException *e) {}
            }
        }
        if (!vc && MFIsConcreteInstanceMethod(commitCls, videoSel)) {
            @try {
                id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], videoSel, preparedVideoPath);
                if ([obj isKindOfClass:UIViewController.class]) {
                    vc = (UIViewController *)obj;
                }
            } @catch (__unused NSException *e) {}
        }
    }

    if (!vc) {
        @try {
            vc = [[commitCls alloc] init];
        } @catch (__unused NSException *e) {
            return nil;
        }
    }

    UIViewController *timelineVC = gMFCurrentMomentsVC;
    if (!timelineVC || ![NSStringFromClass(timelineVC.class) containsString:@"WCTimeLine"]) {
        UIViewController *top = MFTopViewController(nil);
        if (top && [NSStringFromClass(top.class) containsString:@"WCTimeLine"]) {
            timelineVC = top;
        } else if (top.navigationController) {
            for (UIViewController *itemVC in top.navigationController.viewControllers.reverseObjectEnumerator) {
                if ([NSStringFromClass(itemVC.class) containsString:@"WCTimeLine"]) {
                    timelineVC = itemVC;
                    break;
                }
            }
        }
    }
    if (timelineVC) {
        MFSafeSetValue(vc, @"setDelegate:", timelineVC);
        MFSafeSetValue(vc, @"setForwardDelegate:", timelineVC);
    }
    MFDiagnosticLog(@"Created compose VC: %@ (delegate=%@)",
                    NSStringFromClass(vc.class),
                    timelineVC ? NSStringFromClass(timelineVC.class) : @"nil");

    if (payload.caption.length > 0) {
        MFPrefillCaptionOnComposeVC(vc, payload.caption);
    }

    if (preparedImages.count > 0) {
        MFSafeSetValue(vc, @"setImages:", preparedImages);
    }
    if (preferForward && payload.rawDataItem) {
        MFSafeSetValue(vc, @"setDataItem:", payload.rawDataItem);
        MFSafeSetValue(vc, @"setForwardDataItem:", payload.rawDataItem);
        if (payload.webURL.length > 0) MFSafeSetValue(vc, @"setShareUrl:", payload.webURL);
        if (payload.title.length > 0) MFSafeSetValue(vc, @"setShareTitle:", payload.title);
    }

    return vc;
}

static void MFPresentNativeCompose(UIViewController *composeVC) {
    if (!composeVC) {
        gMFPresentingCompose = NO;
        MFShowBriefNotice(@"未能打开原生发朋友圈编辑页");
        return;
    }
    UIViewController *presenter = gMFCurrentMomentsVC;
    if (!presenter || !presenter.view.window || presenter.presentedViewController) {
        presenter = MFTopViewController(nil);
    }
    if (!presenter) {
        gMFPresentingCompose = NO;
        return;
    }

    UIViewController *toPresent = composeVC;
    if (![composeVC isKindOfClass:UINavigationController.class]) {
        Class mmNavCls = NSClassFromString(@"MMUINavigationController");
        if (mmNavCls && [mmNavCls isSubclassOfClass:UINavigationController.class]) {
            toPresent = [[mmNavCls alloc] initWithRootViewController:composeVC];
        } else {
            toPresent = [[UINavigationController alloc] initWithRootViewController:composeVC];
        }
    }
    toPresent.modalPresentationStyle = UIModalPresentationFullScreen;
    [presenter presentViewController:toPresent animated:YES completion:^{
        gMFPresentingCompose = NO;
    }];
}

#pragma mark - On-Demand Native WeChat Download (Only When User Taps Forward)

static id _Nullable MFGetMMService(NSString *className) {
    Class svcCls = NSClassFromString(className);
    if (!svcCls) return nil;
    Class centerCls = NSClassFromString(@"MMServiceCenter");
    if (centerCls) {
        SEL defaultSel = NSSelectorFromString(@"defaultCenter");
        if ([centerCls respondsToSelector:defaultSel]) {
            @try {
                id center = ((id (*)(id, SEL))objc_msgSend)(centerCls, defaultSel);
                SEL getSvcSel = NSSelectorFromString(@"getService:");
                if (center && [center respondsToSelector:getSvcSel]) {
                    id svc = ((id (*)(id, SEL, Class))objc_msgSend)(center, getSvcSel, svcCls);
                    if (svc) return svc;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    Class ctxCls = NSClassFromString(@"MMContext");
    if (ctxCls) {
        SEL activeSel = NSSelectorFromString(@"activeUserContext");
        if ([ctxCls respondsToSelector:activeSel]) {
            @try {
                id ctx = ((id (*)(id, SEL))objc_msgSend)(ctxCls, activeSel);
                SEL getSvcSel = NSSelectorFromString(@"getService:");
                if (ctx && [ctx respondsToSelector:getSvcSel]) {
                    id svc = ((id (*)(id, SEL, Class))objc_msgSend)(ctx, getSvcSel, svcCls);
                    if (svc) return svc;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    return nil;
}

static id _Nullable MFGetWCFacadeService(void) {
    return MFGetMMService(@"WCFacade");
}

static id _Nullable MFGetWCDownloadMgr(id _Nullable facade) {
    id mgr = MFGetMMService(@"WCDownloadMgr");
    if (mgr) return mgr;
    if (facade) {
        for (NSString *selName in @[@"downloadMgr", @"getDownloadMgr", @"m_downloadMgr"]) {
            SEL sel = NSSelectorFromString(selName);
            @try {
                NSMethodSignature *sig = [facade methodSignatureForSelector:sel];
                if (sig && sig.numberOfArguments == 2 && sig.methodReturnType && sig.methodReturnType[0] == '@') {
                    id v = ((id (*)(id, SEL))objc_msgSend)(facade, sel);
                    if (v) return v;
                }
            } @catch (__unused NSException *e) {}
        }
        Class cls = object_getClass(facade);
        for (NSString *ivarName in @[@"m_downloadMgr", @"_m_downloadMgr", @"_downloadMgr", @"m_oDownloadMgr"]) {
            Ivar iv = class_getInstanceVariable(cls, ivarName.UTF8String);
            if (!iv) continue;
            const char *enc = ivar_getTypeEncoding(iv);
            if (enc && enc[0] == '@') {
                @try {
                    id v = object_getIvar(facade, iv);
                    if (v) return v;
                } @catch (__unused NSException *e) {}
            }
        }
    }
    return nil;
}

static BOOL MFInvokeOneObjectArg(id target, NSString *selectorName, id arg) {
    if (!target || !arg || selectorName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selectorName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3) return NO;
        const char *argType = [sig getArgumentTypeAtIndex:2];
        if (!argType || argType[0] != '@') return NO;
        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
        MFDiagnosticLog(@"Download invoked %@ on %@", selectorName, NSStringFromClass(object_getClass(target)));
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static void MFPullDownloadToFront(id target, id mediaItem, NSInteger downloadType) {
    if (!target || !mediaItem) return;
    SEL sel = NSSelectorFromString(@"pullDownloadMediaToFront:downloadType:");
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 4) return;
        const char *a1 = [sig getArgumentTypeAtIndex:2];
        const char *a2 = [sig getArgumentTypeAtIndex:3];
        if (!a1 || a1[0] != '@' || !a2) return;
        char t2 = a2[0];
        if (t2 == 'i' || t2 == 'I') {
            ((void (*)(id, SEL, id, int))objc_msgSend)(target, sel, mediaItem, (int)downloadType);
        } else {
            ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(target, sel, mediaItem, downloadType);
        }
    } @catch (__unused NSException *e) {}
}

static BOOL MFInvokeDownloadMediaWithType(id target, id mediaItem, NSInteger downloadType) {
    if (!target || !mediaItem) return NO;
    NSArray<NSString *> *sels = @[
        @"forceDownloadMedia:downloadType:",
        @"forceDownloadMediaWithProcessNotify:downloadType:",
        @"downloadMedia:downloadType:",
        @"downloadMediaWithProcessNotify:downloadType:",
        @"beginDownloadMedia:downloadType:",
        @"forceDownloadImage:downloadType:",
        @"downloadImage:downloadType:",
        @"beginDownloadVideoWithMediaItem:downloadType:"
    ];
    for (NSString *selName in sels) {
        SEL sel = NSSelectorFromString(selName);
        @try {
            NSMethodSignature *sig = [target methodSignatureForSelector:sel];
            if (!sig || sig.numberOfArguments != 4) continue;
            const char *a1 = [sig getArgumentTypeAtIndex:2];
            const char *a2 = [sig getArgumentTypeAtIndex:3];
            if (!a1 || a1[0] != '@' || !a2) continue;
            char t2 = a2[0];
            BOOL isIntLike = (t2 == 'i' || t2 == 'I' || t2 == 'q' || t2 == 'Q' || t2 == 'l' || t2 == 'L' || t2 == 's' || t2 == 'S' || t2 == 'c' || t2 == 'C' || t2 == 'B');
            if (!isIntLike) continue;
            if (t2 == 'i' || t2 == 'I') {
                ((void (*)(id, SEL, id, int))objc_msgSend)(target, sel, mediaItem, (int)downloadType);
            } else {
                ((void (*)(id, SEL, id, NSInteger))objc_msgSend)(target, sel, mediaItem, downloadType);
            }
            MFPullDownloadToFront(target, mediaItem, downloadType);
            MFDiagnosticLog(@"Download invoked %@ (type=%ld) + pullToFront on %@", selName, (long)downloadType, NSStringFromClass(object_getClass(target)));
            return YES;
        } @catch (__unused NSException *e) {}
    }
    return NO;
}

static NSString *MFCollectDownloadSelectorsForClass(Class _Nullable cls) {
    if (!cls) return @"(nil)";
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    Class cur = cls;
    while (cur && cur != NSObject.class && hits.count < 24) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cur, &count);
        for (unsigned int i = 0; i < count && hits.count < 24; i++) {
            const char *name = sel_getName(method_getName(methods[i]));
            if (!name) continue;
            if (strstr(name, "Download") || strstr(name, "download")) {
                NSString *s = [NSString stringWithUTF8String:name];
                if (s && ![hits containsObject:s]) [hits addObject:s];
            }
        }
        if (methods) free(methods);
        cur = class_getSuperclass(cur);
    }
    return hits.count > 0 ? [hits componentsJoinedByString:@", "] : @"(none)";
}

static void MFLogDownloadDiscoveryOnce(id _Nullable facade, id _Nullable dlMgr, id _Nullable mediaItem) {
    static BOOL logged = NO;
    if (logged) return;
    logged = YES;
    MFDiagnosticLog(@"Download discovery: facadeCls=%@ dlMgrCls=%@ mediaCls=%@",
                    facade ? NSStringFromClass(object_getClass(facade)) : @"nil",
                    dlMgr ? NSStringFromClass(object_getClass(dlMgr)) : @"nil",
                    mediaItem ? NSStringFromClass(object_getClass(mediaItem)) : @"nil");
    MFDiagnosticLog(@"WCFacade class selectors: %@", MFCollectDownloadSelectorsForClass(NSClassFromString(@"WCFacade")));
    MFDiagnosticLog(@"WCDownloadMgr class selectors: %@", MFCollectDownloadSelectorsForClass(NSClassFromString(@"WCDownloadMgr")));
    if (mediaItem) {
        MFDiagnosticLog(@"MediaItem class selectors: %@", MFCollectDownloadSelectorsForClass(object_getClass(mediaItem)));
    }
    int count = objc_getClassList(NULL, 0);
    if (count > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        if (classes) {
            objc_getClassList(classes, count);
            NSMutableArray<NSString *> *wcDl = [NSMutableArray array];
            for (int i = 0; i < count && wcDl.count < 16; i++) {
                const char *cname = class_getName(classes[i]);
                if (!cname) continue;
                if (strstr(cname, "WC") == cname && strstr(cname, "Download") != NULL) {
                    NSString *s = [NSString stringWithUTF8String:cname];
                    if (s) [wcDl addObject:s];
                }
            }
            free(classes);
            MFDiagnosticLog(@"WC*Download* classes: %@", [wcDl componentsJoinedByString:@", "]);
        }
    }
}

@interface MFDownloadCancelToken : NSObject
@property (atomic, assign) BOOL cancelled;
@end
@implementation MFDownloadCancelToken
@end

static unsigned long long MFResolveTempDownloadBytes(MFMediaAsset *asset) {
    id raw = asset.rawItem;
    if (!raw) return 0;
    NSArray<NSString *> *sels = @[@"tmpPathForSightData", @"getTmpPathForSightData", @"pathForSightData", @"getPathForSightData"];
    unsigned long long best = 0;
    for (NSString *s in sels) {
        NSString *p = MFSafeString(raw, s);
        unsigned long long sz = MFValidLocalFileSize(p);
        if (sz > best) best = sz;
    }
    return best;
}

static NSString * _Nullable MFResolveLiveLocalPath(MFMediaAsset *asset, BOOL isVideo) {
    if (isVideo) {
        if (MFValidLocalFileSize(asset.localVideoPath) > 1024) return asset.localVideoPath;
        id raw = asset.rawItem;
        if (raw) {
            NSArray<NSString *> *sels = @[@"getPathForSightData", @"pathForSightData", @"pathForVideo", @"videoPath"];
            for (NSString *s in sels) {
                NSString *p = MFSafeString(raw, s);
                if (MFValidLocalFileSize(p) > 1024) return p;
            }
        }
        return nil;
    } else {
        if (MFValidLocalFileSize(asset.localImagePath) > 256) return asset.localImagePath;
        id raw = asset.rawItem;
        if (raw) {
            NSArray<NSString *> *sels = @[@"pathForImage", @"getPathForImage", @"pathForData", @"tmpPathForImage", @"pathForPreview", @"getThumbImagePath"];
            for (NSString *s in sels) {
                NSString *p = MFSafeString(raw, s);
                if (MFValidLocalFileSize(p) > 256) return p;
            }
        }
        return nil;
    }
}

static UIImage * _Nullable MFGetCachedNativeImage(MFMediaAsset *asset) {
    NSString *p = MFResolveLiveLocalPath(asset, NO);
    if (p.length > 0) {
        UIImage *img = [UIImage imageWithContentsOfFile:p];
        if (img) return img;
    }
    id raw = asset.rawItem;
    if (!raw) return nil;
    id cached = MFSafeValue(raw, @"imageFromCache") ?: MFSafeValue(raw, @"getImage");
    if ([cached isKindOfClass:UIImage.class]) return (UIImage *)cached;
    id facade = MFGetWCFacadeService();
    if (facade) {
        SEL getImgSel = NSSelectorFromString(@"getImageFromMedia:");
        @try {
            NSMethodSignature *sig = [facade methodSignatureForSelector:getImgSel];
            if (sig && sig.numberOfArguments == 3) {
                id img = ((id (*)(id, SEL, id))objc_msgSend)(facade, getImgSel, raw);
                if ([img isKindOfClass:UIImage.class]) return (UIImage *)img;
            }
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

static BOOL MFTriggerOnDemandNativeDownload(MFMediaAsset *asset, BOOL isVideo) {
    id raw = asset.rawItem;
    if (!raw) return NO;
    id facade = MFGetWCFacadeService();
    id dlMgr = MFGetWCDownloadMgr(facade);
    __block BOOL triggered = NO;
    void (^work)(void) = ^{
        // 1. Try WCDownloadMgr first (primary Moments media downloader in WeChat 8.0.x)
        if (dlMgr) {
            if (isVideo) {
                triggered = MFInvokeDownloadMediaWithType(dlMgr, raw, 4) ||
                            MFInvokeDownloadMediaWithType(dlMgr, raw, 21);
                if (!triggered) {
                    for (NSString *sel in @[@"addDownloadTask:", @"startDownloadSight:", @"downloadSight:", @"beginDownloadVideoWithMediaItem:", @"startDownloadVideo:"]) {
                        if (MFInvokeOneObjectArg(dlMgr, sel, raw)) { triggered = YES; break; }
                    }
                }
            } else {
                triggered = MFInvokeDownloadMediaWithType(dlMgr, raw, 1);
                if (!triggered) {
                    for (NSString *sel in @[@"forceDownloadImage:", @"downloadImage:", @"addDownloadTask:"]) {
                        if (MFInvokeOneObjectArg(dlMgr, sel, raw)) { triggered = YES; break; }
                    }
                }
            }
        }

        // 2. Try WCFacade (proxy-safe via methodSignatureForSelector:)
        if (!triggered && facade) {
            if (isVideo) {
                for (NSString *sel in @[@"beginDownloadVideoWithMediaItem:", @"downloadVideo:", @"startDownloadVideo:", @"forceDownloadVideo:", @"downloadSight:", @"startDownloadSight:"]) {
                    if (MFInvokeOneObjectArg(facade, sel, raw)) { triggered = YES; break; }
                }
                if (!triggered) {
                    triggered = MFInvokeDownloadMediaWithType(facade, raw, 4) ||
                                MFInvokeDownloadMediaWithType(facade, raw, 21);
                }
            } else {
                for (NSString *sel in @[@"forceDownloadImage:", @"forceDownloadImageWithMediaItem:", @"downloadImage:", @"startDownloadImage:", @"downloadImageWithMediaItem:"]) {
                    if (MFInvokeOneObjectArg(facade, sel, raw)) { triggered = YES; break; }
                }
                if (!triggered) {
                    triggered = MFInvokeDownloadMediaWithType(facade, raw, 1);
                }
            }
        }

        // 3. Try direct WCMediaItem download selectors
        if (!triggered) {
            for (NSString *selName in (isVideo ? @[@"downloadSight", @"startDownload", @"forceDownload"] : @[@"startDownload", @"forceDownload"])) {
                SEL sel = NSSelectorFromString(selName);
                @try {
                    NSMethodSignature *sig = [raw methodSignatureForSelector:sel];
                    if (sig && sig.numberOfArguments == 2) {
                        ((void (*)(id, SEL))objc_msgSend)(raw, sel);
                        MFDiagnosticLog(@"Download invoked %@ on %@", selName, NSStringFromClass(object_getClass(raw)));
                        triggered = YES;
                        break;
                    }
                } @catch (__unused NSException *e) {}
            }
        }

        if (!triggered) {
            MFLogDownloadDiscoveryOnce(facade, dlMgr, raw);
        }
    };
    if (NSThread.isMainThread) {
        work();
    } else {
        dispatch_sync(dispatch_get_main_queue(), work);
    }
    MFDiagnosticLog(@"On-demand native download triggered=%d isVideo=%d facade=%@ dlMgr=%@",
                    triggered ? 1 : 0,
                    isVideo ? 1 : 0,
                    facade ? @"YES" : @"NO",
                    dlMgr ? @"YES" : @"NO");
    return triggered;
}

static BOOL MFNeedsOnDemandDownload(MFForwardPayload *payload) {
    if (payload.kind == MFContentKindVideo) {
        MFMediaAsset *first = payload.mediaAssets.firstObject;
        return first != nil && MFResolveLiveLocalPath(first, YES) == nil;
    }
    if (payload.kind == MFContentKindImages || payload.kind == MFContentKindLivePhoto) {
        for (MFMediaAsset *asset in payload.mediaAssets) {
            if (!MFGetCachedNativeImage(asset)) return YES;
        }
    }
    return NO;
}

BOOL MFOpenNativeComposeForDataItem(id _Nullable dataItem) {
    if (!MFIsForwardEnabled() || gMFPresentingCompose) return NO;
    id target = dataItem ?: gMFCurrentDataItem;
    MFForwardPayload *payload = MFExtractPayload(target);
    if (!payload || !payload.hasForwardableContent) {
        MFDiagnosticLog(@"No forwardable payload extracted from %@ (rawType=%ld)",
                        target ? NSStringFromClass(object_getClass(target)) : @"nil",
                        payload ? (long)payload.rawContentType : -1L);
        MFShowBriefNotice(@"未获取到可转发的朋友圈内容");
        return NO;
    }

    gMFPresentingCompose = YES;
    MFDiagnosticLog(@"Forwarding kind=%@ rawType=%ld media=%lu",
                    payload.kindDisplayName,
                    (long)payload.rawContentType,
                    (unsigned long)payload.mediaAssets.count);

    BOOL needWait = MFNeedsOnDemandDownload(payload);
    MFDownloadCancelToken *cancelToken = [[MFDownloadCancelToken alloc] init];
    __block UIAlertController *loadingAlert = nil;
    if (needWait) {
        UIViewController *top = gMFCurrentMomentsVC ?: MFTopViewController(nil);
        if (top && !top.presentedViewController) {
            loadingAlert = [UIAlertController alertControllerWithTitle:nil
                                                               message:@"正在获取素材…"
                                                        preferredStyle:UIAlertControllerStyleAlert];
            [loadingAlert addAction:[UIAlertAction actionWithTitle:@"取消"
                                                             style:UIAlertActionStyleCancel
                                                           handler:^(__unused UIAlertAction *action) {
                cancelToken.cancelled = YES;
            }]];
            [top presentViewController:loadingAlert animated:NO completion:nil];
        }
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *preparedImages = [NSMutableArray array];
        NSString *preparedVideoPath = nil;

        if (payload.kind == MFContentKindImages || payload.kind == MFContentKindLivePhoto) {
            for (MFMediaAsset *asset in payload.mediaAssets) {
                if (cancelToken.cancelled) break;
                UIImage *img = MFGetCachedNativeImage(asset);
                if (!img) {
                    if (MFTriggerOnDemandNativeDownload(asset, NO)) {
                        for (int attempt = 0; attempt < 48 && !img && !cancelToken.cancelled; attempt++) {
                            [NSThread sleepForTimeInterval:0.25];
                            img = MFGetCachedNativeImage(asset);
                        }
                    }
                }
                if (cancelToken.cancelled) break;
                if (!img && asset.imageURL.length > 0) {
                    NSData *data = MFLoadDataForURLString(asset.imageURL);
                    if (data.length > 0) img = [UIImage imageWithData:data];
                }
                if (!img && asset.thumbURL.length > 0) {
                    NSData *data = MFLoadDataForURLString(asset.thumbURL);
                    if (data.length > 0) img = [UIImage imageWithData:data];
                }
                if (!img) continue;

                NSString *livePath = nil;
                if (asset.isLivePhoto) {
                    NSString *lp = MFResolveLiveLocalPath(asset, YES);
                    if (lp.length > 0) {
                        livePath = lp;
                    } else if (asset.videoURL.length > 0) {
                        livePath = MFDownloadToTempFile(asset.videoURL, @"mov");
                    }
                }
                id mediaObj = MFBuildNativeImageObject(img, livePath);
                if (mediaObj) [preparedImages addObject:mediaObj];
            }
            MFDiagnosticLog(@"Prepared images count=%lu/%lu", (unsigned long)preparedImages.count, (unsigned long)payload.mediaAssets.count);
        } else if (payload.kind == MFContentKindVideo) {
            MFMediaAsset *first = payload.mediaAssets.firstObject;
            NSString *srcPath = MFResolveLiveLocalPath(first, YES);
            if (!srcPath && first) {
                if (MFTriggerOnDemandNativeDownload(first, YES)) {
                    BOOL triedFallbackType = NO;
                    for (int attempt = 0; attempt < 120 && !srcPath && !cancelToken.cancelled; attempt++) {
                        [NSThread sleepForTimeInterval:0.25];
                        srcPath = MFResolveLiveLocalPath(first, YES);
                        if (srcPath) break;

                        unsigned long long tmpBytes = MFResolveTempDownloadBytes(first);
                        if (!triedFallbackType && attempt == 12 && tmpBytes == 0) {
                            triedFallbackType = YES;
                            dispatch_async(dispatch_get_main_queue(), ^{
                                id facade = MFGetWCFacadeService();
                                id dlMgr = MFGetWCDownloadMgr(facade);
                                if (dlMgr && first.rawItem) {
                                    MFInvokeDownloadMediaWithType(dlMgr, first.rawItem, 21);
                                }
                                MFLogDownloadDiscoveryOnce(facade, dlMgr, first.rawItem);
                            });
                        }
                        if (loadingAlert && (attempt % 2 == 1)) {
                            int elapsedSec = (attempt + 1) / 4;
                            NSString *msg = tmpBytes > 0
                                ? [NSString stringWithFormat:@"正在下载视频… %.1f MB", (double)tmpBytes / (1024.0 * 1024.0)]
                                : (elapsedSec >= 2 ? [NSString stringWithFormat:@"正在获取素材… %d秒", elapsedSec] : @"正在获取素材…");
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (!cancelToken.cancelled && loadingAlert) {
                                    loadingAlert.message = msg;
                                }
                            });
                        }
                    }
                }
            }
            if (!cancelToken.cancelled) {
                if (MFValidLocalFileSize(srcPath) > 1024) {
                    NSString *copyName = [NSString stringWithFormat:@"mf_copy_%@.mp4", NSUUID.UUID.UUIDString];
                    NSString *copyPath = [NSTemporaryDirectory() stringByAppendingPathComponent:copyName];
                    if ([NSFileManager.defaultManager copyItemAtPath:srcPath toPath:copyPath error:nil]) {
                        preparedVideoPath = copyPath;
                    } else {
                        preparedVideoPath = srcPath;
                    }
                } else if (first.videoURL.length > 0) {
                    preparedVideoPath = MFDownloadToTempFile(first.videoURL, @"mp4");
                }
            }
            MFDiagnosticLog(@"Prepared video path=%@ size=%llu url=%@ cancelled=%d",
                            preparedVideoPath.lastPathComponent ?: @"nil",
                            MFValidLocalFileSize(preparedVideoPath),
                            first.videoURL.length > 0 ? @"YES" : @"NO",
                            cancelToken.cancelled ? 1 : 0);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            void (^finish)(void) = ^{
                if (cancelToken.cancelled) {
                    gMFPresentingCompose = NO;
                    return;
                }
                BOOL expectsMedia = (payload.kind == MFContentKindVideo ||
                                     payload.kind == MFContentKindImages ||
                                     payload.kind == MFContentKindLivePhoto);
                BOOL hasMedia = (preparedImages.count > 0 || preparedVideoPath.length > 0);
                if (expectsMedia && !hasMedia) {
                    gMFPresentingCompose = NO;
                    MFShowBriefNotice(@"素材尚未加载，请先点开图片或视频后再转发");
                    return;
                }
                UIViewController *composeVC = MFCreateNativeCommitVC(payload,
                                                                     preparedImages.count > 0 ? preparedImages : nil,
                                                                     preparedVideoPath);
                MFPresentNativeCompose(composeVC);
            };
            if (loadingAlert && loadingAlert.presentingViewController) {
                [loadingAlert dismissViewControllerAnimated:NO completion:finish];
            } else {
                finish();
            }
        });
    });

    return YES;
}

#pragma mark - Native Operate Pill Injection ([ ♡ 赞 | 💬 评论 ] -> [ ♡ 赞 | 💬 评论 | ↪ 转发 ])

static NSString *MFButtonDisplayText(UIView *view) {
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)view;
        NSString *t = btn.currentTitle ?: btn.titleLabel.text;
        if (t.length > 0) return [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UILabel.class]) {
            NSString *t = ((UILabel *)sub).text;
            if (t.length > 0) return [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
    }
    return @"";
}

static void MFCollectOperateButtons(UIView *root, UIButton **likeBtnOut, UIButton **commentBtnOut) {
    if (!root || root.hidden || root.alpha < 0.01) return;
    if ([root isKindOfClass:UIButton.class]) {
        NSString *title = MFButtonDisplayText(root);
        if ([title isEqualToString:@"赞"] || [title isEqualToString:@"取消"] || [title isEqualToString:@"Like"]) {
            *likeBtnOut = (UIButton *)root;
        } else if ([title isEqualToString:@"评论"] || [title isEqualToString:@"Comment"]) {
            *commentBtnOut = (UIButton *)root;
        }
    }
    for (UIView *sub in root.subviews) {
        MFCollectOperateButtons(sub, likeBtnOut, commentBtnOut);
    }
}

static UIButton *MFBuildForwardOperateButton(UIButton *referenceBtn) {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.tag = kMFForwardButtonTag;
    UIFont *font = referenceBtn.titleLabel.font ?: [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    UIColor *color = [referenceBtn titleColorForState:UIControlStateNormal] ?: UIColor.whiteColor;
    btn.titleLabel.font = font;
    [btn setTitle:[NSString stringWithFormat:@" %@", kMFForwardMenuTitle] forState:UIControlStateNormal];
    [btn setTitleColor:color forState:UIControlStateNormal];
    [btn setTitleColor:[color colorWithAlphaComponent:0.65] forState:UIControlStateHighlighted];

    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium];
    UIImage *icon = [UIImage systemImageNamed:@"arrowshape.turn.up.right" withConfiguration:symCfg];
    if (icon) {
        [btn setImage:[icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
        btn.tintColor = color;
    }
    return btn;
}

static void MFDismissOperateBar(UIView *bar) {
    if (!bar) return;
    SEL hideSel = NSSelectorFromString(@"hide");
    if (MFIsConcreteInstanceMethod(object_getClass(bar), hideSel)) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(bar, hideSel);
            return;
        } @catch (__unused NSException *e) {}
    }
    bar.hidden = YES;
}

static void MFOnOperateBarForwardTap(UIButton *sender) {
    UIView *bar = sender.superview;
    while (bar && !objc_getAssociatedObject(bar, kMFOperateBarExpandedKey) && bar.superview) {
        bar = bar.superview;
    }
    id item = objc_getAssociatedObject(sender, kMFOperateBarDataItemKey) ?:
              MFExtractDataItemFromObject(bar) ?:
              gMFCurrentDataItem;
    MFDismissOperateBar(bar);
    MFOpenNativeComposeForDataItem(item);
}

static void MFInjectIntoOperatePillView(UIView *pillView, id _Nullable explicitDataItem) {
    if (!pillView || pillView.bounds.size.width < 60) return;

    UIButton *likeBtn = nil;
    UIButton *commentBtn = nil;
    MFCollectOperateButtons(pillView, &likeBtn, &commentBtn);
    if (!likeBtn || !commentBtn) return;

    UIView *btnParent = commentBtn.superview;
    if (!btnParent) return;

    if (!MFIsForwardEnabled()) {
        UIView *existingBtn = [btnParent viewWithTag:kMFForwardButtonTag];
        UIView *existingDivider = [btnParent viewWithTag:kMFForwardDividerTag];
        existingBtn.hidden = YES;
        existingDivider.hidden = YES;
        return;
    }

    if (pillView.hidden) pillView.hidden = NO;

    id item = explicitDataItem ?: MFExtractDataItemFromObject(pillView) ?: gMFCurrentDataItem;
    if (item) {
        MFRecordActiveContext(pillView, item);
    }

    CGFloat btnW = MAX(commentBtn.bounds.size.width, 74.0);
    CGFloat btnH = MAX(commentBtn.bounds.size.height, pillView.bounds.size.height);

    UIButton *forwardBtn = [btnParent viewWithTag:kMFForwardButtonTag];
    BOOL createdNew = NO;
    if (!forwardBtn) {
        forwardBtn = MFBuildForwardOperateButton(commentBtn);
        [forwardBtn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            MFOnOperateBarForwardTap((UIButton *)action.sender);
        }] forControlEvents:UIControlEventTouchUpInside];
        createdNew = YES;
    }
    forwardBtn.hidden = NO;
    objc_setAssociatedObject(forwardBtn, kMFOperateBarDataItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(pillView, kMFOperateBarExpandedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CGFloat neededRight = CGRectGetMaxX(commentBtn.frame) + btnW;
    CGFloat currentParentW = btnParent.bounds.size.width;
    if (currentParentW < neededRight - 2.0) {
        CGFloat delta = neededRight - currentParentW;
        CGFloat oldOuterW = pillView.frame.size.width;
        CGRect f = pillView.frame;
        CGFloat actualGrow = MAX(delta, 40.0);
        f.origin.x = MAX(12.0, f.origin.x - actualGrow);
        f.size.width += actualGrow;
        pillView.frame = f;

        for (UIView *sub in pillView.subviews) {
            if (fabs(sub.frame.size.width - oldOuterW) < 4.0) {
                CGRect sf = sub.frame;
                sf.size.width += actualGrow;
                sub.frame = sf;
            }
        }
        if (btnParent != pillView && fabs(btnParent.frame.size.width - oldOuterW) < 4.0) {
            CGRect pf = btnParent.frame;
            pf.size.width += actualGrow;
            btnParent.frame = pf;
        }
    }

    if ([btnParent isKindOfClass:UIStackView.class]) {
        UIStackView *stack = (UIStackView *)btnParent;
        if (createdNew) {
            [stack addArrangedSubview:forwardBtn];
        }
    } else {
        UIView *divider = [btnParent viewWithTag:kMFForwardDividerTag];
        if (!divider) {
            divider = [[UIView alloc] initWithFrame:CGRectZero];
            divider.tag = kMFForwardDividerTag;
            divider.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.22];
            [btnParent addSubview:divider];
        }
        divider.hidden = NO;
        divider.frame = CGRectMake(CGRectGetMaxX(commentBtn.frame),
                                   commentBtn.frame.origin.y + btnH * 0.25,
                                   0.5,
                                   btnH * 0.5);
        forwardBtn.frame = CGRectMake(CGRectGetMaxX(commentBtn.frame),
                                      commentBtn.frame.origin.y,
                                      btnW,
                                      btnH);
        if (createdNew) {
            [btnParent addSubview:forwardBtn];
        }
    }

    if (createdNew) {
        gMFLastMenuHit = [NSString stringWithFormat:@"已命中原生操作栏(%@)", NSStringFromClass(pillView.class)];
        MFDiagnosticLog(@"Injected forward button into operate pill: %@", NSStringFromClass(pillView.class));
    }
}

static void MFScanWindowForOperatePill(id _Nullable explicitDataItem) {
    if (!MFIsForwardEnabled()) return;
    UIWindow *win = MFKeyWindow();
    if (!win) return;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:win];
    while (queue.count > 0) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (v.hidden || v.alpha < 0.01) continue;
        NSString *clsName = NSStringFromClass(v.class);
        if ([clsName containsString:@"OperateFloat"] || [clsName containsString:@"OperateMenu"] || [clsName containsString:@"OperateBar"]) {
            MFInjectIntoOperatePillView(v, explicitDataItem);
            return;
        }
        if (v.bounds.size.height >= 28.0 && v.bounds.size.height <= 64.0 &&
            v.bounds.size.width >= 100.0 && v.bounds.size.width <= 320.0) {
            UIButton *l = nil, *c = nil;
            MFCollectOperateButtons(v, &l, &c);
            if (l && c) {
                MFInjectIntoOperatePillView(v, explicitDataItem);
                return;
            }
        }
        for (UIView *sub in v.subviews) {
            [queue addObject:sub];
        }
    }
}

#pragma mark - Defensive Swizzling Helpers

static BOOL MFSwizzleInstanceMethod(Class cls, SEL sel, IMP newIMP, IMP *origOut) {
    if (!cls || !sel || !newIMP || !origOut) return NO;
    if (!MFIsConcreteInstanceMethod(cls, sel)) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP oldIMP = method_getImplementation(m);
    if (oldIMP == newIMP) return NO;
    *origOut = oldIMP;
    class_replaceMethod(cls, sel, newIMP, method_getTypeEncoding(m));
    return YES;
}

#pragma mark - Context Tracking & Operate Pill Hooks

static BOOL MFSwizzleSetDataItemOnClass(Class cls) {
    if (!cls) return NO;
    SEL sel = NSSelectorFromString(@"setDataItem:");
    if (!MFIsConcreteInstanceMethod(cls, sel)) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char *ret = method_copyReturnType(m);
    char *arg = method_copyArgumentType(m, 2);
    BOOL ok = (ret && strcmp(ret, "v") == 0 && arg && arg[0] == '@');
    if (ret) free(ret);
    if (arg) free(arg);
    if (!ok) return NO;
    IMP oldIMP = method_getImplementation(m);
    IMP newIMP = imp_implementationWithBlock(^(id selfObj, id dataItem) {
        ((void (*)(id, SEL, id))oldIMP)(selfObj, sel, dataItem);
        MFRecordActiveContext(selfObj, dataItem);
    });
    class_replaceMethod(cls, sel, newIMP, method_getTypeEncoding(m));
    return YES;
}

static void (*gOrigOnOperate)(id, SEL, id) = NULL;
static void MFHook_OnOperate(id self, SEL cmd, id sender) {
    id item = MFExtractDataItemFromObject(sender) ?: MFExtractDataItemFromObject(self);
    MFRecordActiveContext(self, item);
    if (gOrigOnOperate) gOrigOnOperate(self, cmd, sender);
    if (MFIsForwardEnabled()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MFScanWindowForOperatePill(item);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MFScanWindowForOperatePill(item);
        });
    }
}

static void (*gOrigOperateShowWithItem)(id, SEL, id, CGPoint) = NULL;
static void MFHook_OperateShowWithItem(id self, SEL cmd, id itemData, CGPoint tipPoint) {
    if ([self isKindOfClass:UIView.class]) {
        ((UIView *)self).hidden = NO;
    }
    if (gOrigOperateShowWithItem) gOrigOperateShowWithItem(self, cmd, itemData, tipPoint);
    if ([self isKindOfClass:UIView.class]) {
        MFRecordActiveContext(self, itemData);
        dispatch_async(dispatch_get_main_queue(), ^{
            MFInjectIntoOperatePillView((UIView *)self, itemData);
        });
    }
}

static void (*gOrigOperateLayoutSubviews)(id, SEL) = NULL;
static void MFHook_OperateLayoutSubviews(id self, SEL cmd) {
    if (gOrigOperateLayoutSubviews) gOrigOperateLayoutSubviews(self, cmd);
    if ([self isKindOfClass:UIView.class]) {
        MFInjectIntoOperatePillView((UIView *)self, nil);
    }
}

static void (*gOrigDetailViewDidAppear)(id, SEL, BOOL) = NULL;
static void MFRunStaticVideoDownloadDumpOnce(void);
static void MFHook_DetailViewDidAppear(id self, SEL cmd, BOOL animated) {
    if (gOrigDetailViewDidAppear) gOrigDetailViewDidAppear(self, cmd, animated);
    id item = MFExtractDataItemFromObject(self);
    MFRecordActiveContext(self, item);
    MFRunStaticVideoDownloadDumpOnce();
}

#pragma mark - Video Player Download Probe (One-Shot Diagnostic Capture)

static int gMFProbeLogCount = 0;

static BOOL MFIsIntLikeEncoding(char c) {
    return (c == 'i' || c == 'I' || c == 'q' || c == 'Q' || c == 'l' || c == 'L' || c == 'B' || c == 'c' || c == 'C');
}

static NSString *MFMethodSigSummary(Method m) {
    const char *name = sel_getName(method_getName(m));
    char *ret = method_copyReturnType(m);
    unsigned int argc = method_getNumberOfArguments(m);
    NSMutableString *sig = [NSMutableString stringWithFormat:@"%s(%s", name ? name : "?", ret ? ret : "?"];
    if (ret) free(ret);
    if (argc > 2) {
        [sig appendString:@"|"];
        for (unsigned int i = 2; i < argc; i++) {
            char *arg = method_copyArgumentType(m, i);
            [sig appendFormat:@"%s%s", (i > 2 ? "," : ""), arg ? arg : "?"];
            if (arg) free(arg);
        }
    }
    [sig appendString:@")"];
    return sig;
}

static void MFDumpClassMethodsWithFilter(Class _Nullable cls, NSArray<NSString *> * _Nullable keywords, NSUInteger maxCount) {
    if (!cls) return;
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    Class cur = cls;
    while (cur && cur != NSObject.class && items.count < maxCount) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cur, &count);
        for (unsigned int i = 0; i < count && items.count < maxCount; i++) {
            const char *rawName = sel_getName(method_getName(methods[i]));
            if (!rawName || rawName[0] == '.') continue;
            NSString *selStr = [NSString stringWithUTF8String:rawName];
            if (!selStr || [seen containsObject:selStr]) continue;
            if (keywords.count > 0) {
                BOOL matched = NO;
                for (NSString *kw in keywords) {
                    if ([selStr rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound) {
                        matched = YES;
                        break;
                    }
                }
                if (!matched) continue;
            }
            [seen addObject:selStr];
            [items addObject:MFMethodSigSummary(methods[i])];
        }
        if (methods) free(methods);
        cur = class_getSuperclass(cur);
    }
    if (items.count == 0) return;
    NSString *clsName = NSStringFromClass(cls);
    NSUInteger chunk = 10;
    for (NSUInteger idx = 0; idx < items.count; idx += chunk) {
        NSUInteger len = MIN(chunk, items.count - idx);
        NSArray<NSString *> *slice = [items subarrayWithRange:NSMakeRange(idx, len)];
        MFDiagnosticLog(@"[DUMP %@ %lu-%lu] %@",
                        clsName,
                        (unsigned long)(idx + 1),
                        (unsigned long)(idx + len),
                        [slice componentsJoinedByString:@"; "]);
    }
}

static NSString *MFProbeObjDesc(id _Nullable obj) {
    if (!obj) return @"nil";
    return NSStringFromClass(object_getClass(obj)) ?: @"obj";
}

static BOOL MFWrapProbeMethod(Class cls, SEL sel) {
    if (!cls || !sel) return NO;
    if (!MFIsConcreteInstanceMethod(cls, sel)) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;

    static NSMutableSet<NSString *> *wrappedSet = nil;
    if (!wrappedSet) wrappedSet = [NSMutableSet set];
    NSString *key = [NSString stringWithFormat:@"%@::%@", NSStringFromClass(cls), NSStringFromSelector(sel)];
    if ([wrappedSet containsObject:key]) return NO;

    unsigned int argc = method_getNumberOfArguments(m);
    if (argc < 2 || argc > 4) return NO;

    char *retEnc = method_copyReturnType(m);
    char retC = retEnc ? retEnc[0] : '\0';
    if (retEnc) free(retEnc);
    BOOL retOK = (retC == 'v' || retC == '@' || retC == 'B' || retC == 'c' || retC == 'i' || retC == 'I' || retC == 'q' || retC == 'Q');
    if (!retOK) return NO;

    char a1C = '\0';
    char a2C = '\0';
    if (argc >= 3) {
        char *e1 = method_copyArgumentType(m, 2);
        a1C = e1 ? e1[0] : '\0';
        if (e1) free(e1);
        if (a1C != '@' && !MFIsIntLikeEncoding(a1C)) return NO;
    }
    if (argc == 4) {
        char *e2 = method_copyArgumentType(m, 3);
        a2C = e2 ? e2[0] : '\0';
        if (e2) free(e2);
        if (a1C != '@' || (a2C != '@' && !MFIsIntLikeEncoding(a2C))) return NO;
    }

    IMP oldIMP = method_getImplementation(m);
    const char *typeEnc = method_getTypeEncoding(m);
    NSString *clsName = NSStringFromClass(cls);
    NSString *selName = NSStringFromSelector(sel);
    IMP newIMP = NULL;

    if (argc == 2) {
        if (retC == 'v') {
            newIMP = imp_implementationWithBlock(^(id selfObj) {
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@", clsName, selName);
                }
                ((void (*)(id, SEL))oldIMP)(selfObj, sel);
            });
        } else if (retC == '@') {
            newIMP = imp_implementationWithBlock(^id(id selfObj) {
                id r = ((id (*)(id, SEL))oldIMP)(selfObj, sel);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ -> %@", clsName, selName, MFProbeObjDesc(r));
                }
                return r;
            });
        } else if (retC == 'B' || retC == 'c') {
            newIMP = imp_implementationWithBlock(^BOOL(id selfObj) {
                BOOL r = ((BOOL (*)(id, SEL))oldIMP)(selfObj, sel);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ -> %d", clsName, selName, r ? 1 : 0);
                }
                return r;
            });
        } else if (retC == 'i' || retC == 'I') {
            newIMP = imp_implementationWithBlock(^int(id selfObj) {
                int r = ((int (*)(id, SEL))oldIMP)(selfObj, sel);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ -> %d", clsName, selName, r);
                }
                return r;
            });
        } else if (retC == 'q' || retC == 'Q') {
            newIMP = imp_implementationWithBlock(^long long(id selfObj) {
                long long r = ((long long (*)(id, SEL))oldIMP)(selfObj, sel);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ -> %lld", clsName, selName, r);
                }
                return r;
            });
        }
    } else if (argc == 3 && a1C == '@') {
        if (retC == 'v') {
            newIMP = imp_implementationWithBlock(^(id selfObj, id a1) {
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@)", clsName, selName, MFProbeObjDesc(a1));
                }
                ((void (*)(id, SEL, id))oldIMP)(selfObj, sel, a1);
            });
        } else if (retC == '@') {
            newIMP = imp_implementationWithBlock(^id(id selfObj, id a1) {
                id r = ((id (*)(id, SEL, id))oldIMP)(selfObj, sel, a1);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@) -> %@", clsName, selName, MFProbeObjDesc(a1), MFProbeObjDesc(r));
                }
                return r;
            });
        } else if (retC == 'B' || retC == 'c') {
            newIMP = imp_implementationWithBlock(^BOOL(id selfObj, id a1) {
                BOOL r = ((BOOL (*)(id, SEL, id))oldIMP)(selfObj, sel, a1);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@) -> %d", clsName, selName, MFProbeObjDesc(a1), r ? 1 : 0);
                }
                return r;
            });
        } else if (retC == 'i' || retC == 'I') {
            newIMP = imp_implementationWithBlock(^int(id selfObj, id a1) {
                int r = ((int (*)(id, SEL, id))oldIMP)(selfObj, sel, a1);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@) -> %d", clsName, selName, MFProbeObjDesc(a1), r);
                }
                return r;
            });
        } else if (retC == 'q' || retC == 'Q') {
            newIMP = imp_implementationWithBlock(^long long(id selfObj, id a1) {
                long long r = ((long long (*)(id, SEL, id))oldIMP)(selfObj, sel, a1);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@) -> %lld", clsName, selName, MFProbeObjDesc(a1), r);
                }
                return r;
            });
        }
    } else if (argc == 3 && MFIsIntLikeEncoding(a1C)) {
        if (retC == '@') {
            if (a1C == 'i' || a1C == 'I') {
                newIMP = imp_implementationWithBlock(^id(id selfObj, int a1) {
                    id r = ((id (*)(id, SEL, int))oldIMP)(selfObj, sel, a1);
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (i=%d) -> %@", clsName, selName, a1, MFProbeObjDesc(r));
                    }
                    return r;
                });
            } else {
                newIMP = imp_implementationWithBlock(^id(id selfObj, long long a1) {
                    id r = ((id (*)(id, SEL, long long))oldIMP)(selfObj, sel, a1);
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (q=%lld) -> %@", clsName, selName, a1, MFProbeObjDesc(r));
                    }
                    return r;
                });
            }
        } else if (retC == 'v') {
            if (a1C == 'i' || a1C == 'I') {
                newIMP = imp_implementationWithBlock(^(id selfObj, int a1) {
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (i=%d)", clsName, selName, a1);
                    }
                    ((void (*)(id, SEL, int))oldIMP)(selfObj, sel, a1);
                });
            } else {
                newIMP = imp_implementationWithBlock(^(id selfObj, long long a1) {
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (q=%lld)", clsName, selName, a1);
                    }
                    ((void (*)(id, SEL, long long))oldIMP)(selfObj, sel, a1);
                });
            }
        }
    } else if (argc == 4 && a1C == '@' && a2C == '@') {
        if (retC == 'v') {
            newIMP = imp_implementationWithBlock(^(id selfObj, id a1, id a2) {
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, a2=%@)", clsName, selName, MFProbeObjDesc(a1), MFProbeObjDesc(a2));
                }
                ((void (*)(id, SEL, id, id))oldIMP)(selfObj, sel, a1, a2);
            });
        } else if (retC == '@') {
            newIMP = imp_implementationWithBlock(^id(id selfObj, id a1, id a2) {
                id r = ((id (*)(id, SEL, id, id))oldIMP)(selfObj, sel, a1, a2);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, a2=%@) -> %@", clsName, selName, MFProbeObjDesc(a1), MFProbeObjDesc(a2), MFProbeObjDesc(r));
                }
                return r;
            });
        } else if (retC == 'B' || retC == 'c') {
            newIMP = imp_implementationWithBlock(^BOOL(id selfObj, id a1, id a2) {
                BOOL r = ((BOOL (*)(id, SEL, id, id))oldIMP)(selfObj, sel, a1, a2);
                if (gMFProbeLogCount < 60) {
                    gMFProbeLogCount++;
                    MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, a2=%@) -> %d", clsName, selName, MFProbeObjDesc(a1), MFProbeObjDesc(a2), r ? 1 : 0);
                }
                return r;
            });
        }
    } else if (argc == 4 && a1C == '@' && MFIsIntLikeEncoding(a2C)) {
        if (retC == 'v') {
            if (a2C == 'i' || a2C == 'I') {
                newIMP = imp_implementationWithBlock(^(id selfObj, id a1, int a2) {
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, i=%d)", clsName, selName, MFProbeObjDesc(a1), a2);
                    }
                    ((void (*)(id, SEL, id, int))oldIMP)(selfObj, sel, a1, a2);
                });
            } else {
                newIMP = imp_implementationWithBlock(^(id selfObj, id a1, long long a2) {
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, q=%lld)", clsName, selName, MFProbeObjDesc(a1), a2);
                    }
                    ((void (*)(id, SEL, id, long long))oldIMP)(selfObj, sel, a1, a2);
                });
            }
        } else if (retC == 'B' || retC == 'c') {
            if (a2C == 'i' || a2C == 'I') {
                newIMP = imp_implementationWithBlock(^BOOL(id selfObj, id a1, int a2) {
                    BOOL r = ((BOOL (*)(id, SEL, id, int))oldIMP)(selfObj, sel, a1, a2);
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, i=%d) -> %d", clsName, selName, MFProbeObjDesc(a1), a2, r ? 1 : 0);
                    }
                    return r;
                });
            } else {
                newIMP = imp_implementationWithBlock(^BOOL(id selfObj, id a1, long long a2) {
                    BOOL r = ((BOOL (*)(id, SEL, id, long long))oldIMP)(selfObj, sel, a1, a2);
                    if (gMFProbeLogCount < 60) {
                        gMFProbeLogCount++;
                        MFDiagnosticLog(@"[PROBE] %@ -%@ (a1=%@, q=%lld) -> %d", clsName, selName, MFProbeObjDesc(a1), a2, r ? 1 : 0);
                    }
                    return r;
                });
            }
        }
    }

    if (!newIMP) return NO;
    class_replaceMethod(cls, sel, newIMP, typeEnc);
    [wrappedSet addObject:key];
    return YES;
}

static int MFProbeMethodsMatchingKeywords(Class _Nullable cls, NSArray<NSString *> *keywords, int maxHooks) {
    if (!cls || maxHooks <= 0) return 0;
    int hooked = 0;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count && hooked < maxHooks; i++) {
        SEL sel = method_getName(methods[i]);
        const char *rawName = sel_getName(sel);
        if (!rawName || rawName[0] == '.') continue;
        NSString *selStr = [NSString stringWithUTF8String:rawName];
        if (!selStr) continue;
        BOOL matched = NO;
        for (NSString *kw in keywords) {
            if ([selStr rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound) {
                matched = YES;
                break;
            }
        }
        if (matched && MFWrapProbeMethod(cls, sel)) {
            hooked++;
        }
    }
    if (methods) free(methods);
    return hooked;
}

static void MFRunStaticVideoDownloadDumpOnce(void) {
    static BOOL dumped = NO;
    if (dumped) return;
    dumped = YES;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id facade = MFGetWCFacadeService();
        if (facade) {
            SEL cdnSel = NSSelectorFromString(@"videoDownloadCdnMgrForCategory:");
            @try {
                NSMethodSignature *sig = [facade methodSignatureForSelector:cdnSel];
                if (sig && sig.numberOfArguments == 3 && sig.methodReturnType && sig.methodReturnType[0] == '@') {
                    const char *a1 = [sig getArgumentTypeAtIndex:2];
                    id mgr = nil;
                    if (a1 && (a1[0] == 'i' || a1[0] == 'I')) {
                        mgr = ((id (*)(id, SEL, int))objc_msgSend)(facade, cdnSel, 0);
                    } else {
                        mgr = ((id (*)(id, SEL, long long))objc_msgSend)(facade, cdnSel, 0);
                    }
                    MFDiagnosticLog(@"[DUMP] videoDownloadCdnMgrForCategory:0 -> %@", MFProbeObjDesc(mgr));
                    if (mgr) {
                        MFDumpClassMethodsWithFilter(object_getClass(mgr), @[@"download", @"start", @"begin", @"add", @"video", @"sight"], 30);
                    }
                }
            } @catch (__unused NSException *e) {}
        }

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            MFDumpClassMethodsWithFilter(NSClassFromString(@"WCPlayerDownloader"), nil, 40);
            MFDumpClassMethodsWithFilter(NSClassFromString(@"WCMediaDownloader"), nil, 40);
            MFDumpClassMethodsWithFilter(NSClassFromString(@"WCMomentsPlayerSourceDownloadContext"), nil, 35);
            MFDumpClassMethodsWithFilter(NSClassFromString(@"WCPlayerDownloadInfo"), nil, 30);
            MFDumpClassMethodsWithFilter(NSClassFromString(@"WCDownloadArgsWrap"), nil, 30);
            MFDumpClassMethodsWithFilter(NSClassFromString(@"WCContentItemViewTemplateNewSight"),
                                         @[@"play", @"click", @"sight", @"video", @"download"], 30);

            int count = objc_getClassList(NULL, 0);
            if (count > 0) {
                Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
                if (classes) {
                    objc_getClassList(classes, count);
                    NSMutableArray<NSString *> *foundNames = [NSMutableArray array];
                    NSMutableArray<Class> *dumpTargets = [NSMutableArray array];
                    for (int i = 0; i < count && foundNames.count < 25; i++) {
                        const char *cname = class_getName(classes[i]);
                        if (!cname) continue;
                        BOOL hit = (strstr(cname, "VideoDownload") != NULL) ||
                                   (strstr(cname, "SightDownload") != NULL) ||
                                   (strstr(cname, "Cdn") != NULL && (strstr(cname, "Sns") != NULL || strstr(cname, "Sight") != NULL)) ||
                                   (strstr(cname, "WCMoments") != NULL && (strstr(cname, "Player") != NULL || strstr(cname, "Download") != NULL));
                        if (hit) {
                            NSString *s = [NSString stringWithUTF8String:cname];
                            if (s) [foundNames addObject:s];
                            if (dumpTargets.count < 4 &&
                                (strstr(cname, "VideoDownload") != NULL || strstr(cname, "SightDownload") != NULL)) {
                                [dumpTargets addObject:classes[i]];
                            }
                        }
                    }
                    free(classes);
                    if (foundNames.count > 0) {
                        MFDiagnosticLog(@"[DUMP] VideoDownload/Player classes: %@", [foundNames componentsJoinedByString:@", "]);
                    }
                    for (Class targetCls in dumpTargets) {
                        MFDumpClassMethodsWithFilter(targetCls, @[@"download", @"start", @"begin", @"add", @"video", @"sight"], 20);
                    }
                }
            }
        });
    });
}

static void MFInstallVideoDownloadProbe(void) {
    int probeHooks = 0;

    Class facadeCls = NSClassFromString(@"WCFacade");
    if (facadeCls && MFWrapProbeMethod(facadeCls, NSSelectorFromString(@"videoDownloadCdnMgrForCategory:"))) {
        probeHooks++;
    }

    NSArray<NSString *> *dlKeywords = @[@"start", @"begin", @"download", @"add"];
    for (NSString *clsName in @[@"WCPlayerDownloader", @"WCMediaDownloader", @"WCMomentsPlayerSourceDownloadContext"]) {
        probeHooks += MFProbeMethodsMatchingKeywords(NSClassFromString(clsName), dlKeywords, 12);
    }

    probeHooks += MFProbeMethodsMatchingKeywords(NSClassFromString(@"WCContentItemViewTemplateNewSight"),
                                                 @[@"click", @"play", @"download"], 10);

    int count = objc_getClassList(NULL, 0);
    if (count > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        if (classes) {
            objc_getClassList(classes, count);
            int extraClasses = 0;
            for (int i = 0; i < count && extraClasses < 4; i++) {
                const char *cname = class_getName(classes[i]);
                if (!cname) continue;
                if (strstr(cname, "VideoDownload") != NULL || strstr(cname, "SightDownload") != NULL) {
                    probeHooks += MFProbeMethodsMatchingKeywords(classes[i], dlKeywords, 10);
                    extraClasses++;
                }
            }
            free(classes);
        }
    }

    MFDiagnosticLog(@"VideoDownload probe installed (%d hooks)", probeHooks);
}

#pragma mark - Install Entry Point

void MFInstallMomentsForwardHooks(void) {
    if (gMFHooksInstalled) return;
    int installedCount = 0;

    Class operateCls = NSClassFromString(@"WCOperateFloatView");
    if (operateCls) {
        if (MFSwizzleInstanceMethod(operateCls, NSSelectorFromString(@"showWithItemData:tipPoint:"), (IMP)MFHook_OperateShowWithItem, (IMP *)&gOrigOperateShowWithItem)) {
            installedCount++;
        }
        if (MFSwizzleInstanceMethod(operateCls, @selector(layoutSubviews), (IMP)MFHook_OperateLayoutSubviews, (IMP *)&gOrigOperateLayoutSubviews)) {
            installedCount++;
        }
    }

    NSArray<NSString *> *cellClasses = @[
        @"WCTimeLineCellView",
        @"WCContentItemBaseView",
        @"WCContentItemViewTemplateNewSight",
        @"WCContentItemViewTemplateNews",
        @"WCContentItemViewTemplateGrid",
    ];
    for (NSString *name in cellClasses) {
        Class cls = NSClassFromString(name);
        if (MFSwizzleSetDataItemOnClass(cls)) {
            installedCount++;
        }
    }

    Class tlVC = NSClassFromString(@"WCTimeLineViewController");
    if (tlVC) {
        if (MFSwizzleInstanceMethod(tlVC, NSSelectorFromString(@"onOperate:"), (IMP)MFHook_OnOperate, (IMP *)&gOrigOnOperate)) {
            installedCount++;
        }
        if (MFSwizzleInstanceMethod(tlVC, NSSelectorFromString(@"viewDidAppear:"), (IMP)MFHook_DetailViewDidAppear, (IMP *)&gOrigDetailViewDidAppear)) {
            installedCount++;
        }
    }

    if (installedCount > 0) {
        gMFHooksInstalled = YES;
        gMFInstalledHookCount = installedCount;
        MFDiagnosticLog(@"WCFZ %s MomentsForward installed %d hook(s) for WeChat %s (operateCls=%@)",
                        WCFZ_VERSION_C,
                        installedCount,
                        WCFZ_TARGET_WECHAT,
                        operateCls ? @"YES" : @"NO");
        MFInstallVideoDownloadProbe();
    }
}
