#import "MFForwardPlugin.h"
#import "MFDataExtractor.h"
#import "MFVersion.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString * const kMFForwardMenuTitle = @"转发";
static NSString * const kMFTagForwardAction = @"local.momentsforward.action";

static __weak id gMFCurrentDataItem = nil;
static __weak UIViewController *gMFCurrentMomentsVC = nil;
static BOOL gMFHooksInstalled = NO;
static BOOL gMFPresentingCompose = NO;
static BOOL gMFInjectingMenuItem = NO;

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
    // Check common ivars safely if selectors are not exposed.
    NSArray<NSString *> *candidateIvars = @[@"m_dataItem", @"_dataItem", @"_m_dataItem", @"dataItem"];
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

static UIViewController *MFCreateNativeCommitVC(MFForwardPayload *payload,
                                                NSArray * _Nullable preparedImages,
                                                NSString * _Nullable preparedVideoPath) {
    Class commitCls = NSClassFromString(@"WCCommitViewController");
    if (!commitCls) {
        MFDiagnosticLog(@"WCCommitViewController not found");
        return nil;
    }

    UIViewController *vc = nil;

    // 1. Images / Live Photo compose
    if (preparedImages.count > 0) {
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

    // 2. Video compose
    if (!vc && preparedVideoPath.length > 0) {
        SEL sightSel = NSSelectorFromString(@"initWithSightDraft:");
        SEL videoSel = NSSelectorFromString(@"initWithVideoPath:");
        if (MFIsConcreteInstanceMethod(commitCls, videoSel)) {
            @try {
                id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], videoSel, preparedVideoPath);
                if ([obj isKindOfClass:UIViewController.class]) {
                    vc = (UIViewController *)obj;
                }
            } @catch (__unused NSException *e) {}
        }
        if (!vc && MFIsConcreteInstanceMethod(commitCls, sightSel)) {
            Class sightDraftCls = NSClassFromString(@"SightDraft");
            if (sightDraftCls) {
                id draft = [[sightDraftCls alloc] init];
                MFSafeSetValue(draft, @"setVideoPath:", preparedVideoPath);
                @try {
                    id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], sightSel, draft);
                    if ([obj isKindOfClass:UIViewController.class]) {
                        vc = (UIViewController *)obj;
                    }
                } @catch (__unused NSException *e) {}
            }
        }
    }

    // 3. Link / Article / Music / Mini Program / existing WCDataItem compose
    if (!vc && payload.rawDataItem &&
        (payload.kind == MFContentKindWebLink ||
         payload.kind == MFContentKindMusic ||
         payload.kind == MFContentKindMiniProgram)) {
        SEL dataItemInit = NSSelectorFromString(@"initWithDataItem:");
        if (MFIsConcreteInstanceMethod(commitCls, dataItemInit)) {
            @try {
                id obj = ((id (*)(id, SEL, id))objc_msgSend)([commitCls alloc], dataItemInit, payload.rawDataItem);
                if ([obj isKindOfClass:UIViewController.class]) {
                    vc = (UIViewController *)obj;
                }
            } @catch (__unused NSException *e) {}
        }
    }

    // 4. Plain text or generic fallback
    if (!vc) {
        @try {
            vc = [[commitCls alloc] init];
        } @catch (__unused NSException *e) {
            return nil;
        }
    }

    // Pre-fill caption text inside native editor.
    if (payload.caption.length > 0) {
        MFSafeSetValue(vc, @"setDefaultText:", payload.caption);
        MFSafeSetValue(vc, @"setContentDesc:", payload.caption);
        MFSafeSetValue(vc, @"setText:", payload.caption);
    }

    // Attach media/content fallback setters if init didn't take them.
    if (preparedImages.count > 0) {
        MFSafeSetValue(vc, @"setImages:", preparedImages);
    }
    if (payload.rawDataItem &&
        (payload.kind == MFContentKindWebLink ||
         payload.kind == MFContentKindMusic ||
         payload.kind == MFContentKindMiniProgram)) {
        MFSafeSetValue(vc, @"setDataItem:", payload.rawDataItem);
        MFSafeSetValue(vc, @"setForwardDataItem:", payload.rawDataItem);
    }
    if (payload.kind == MFContentKindWebLink || payload.kind == MFContentKindMusic || payload.kind == MFContentKindMiniProgram) {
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

BOOL MFOpenNativeComposeForDataItem(id _Nullable dataItem) {
    if (gMFPresentingCompose) return NO;
    id target = dataItem ?: gMFCurrentDataItem;
    MFForwardPayload *payload = MFExtractPayload(target);
    if (!payload || !payload.hasForwardableContent) {
        MFDiagnosticLog(@"No forwardable payload extracted from %@", target ? NSStringFromClass(object_getClass(target)) : @"nil");
        MFShowBriefNotice(@"未获取到可转发的朋友圈内容");
        return NO;
    }

    gMFPresentingCompose = YES;
    MFDiagnosticLog(@"Forwarding kind=%@ rawType=%ld media=%lu",
                    payload.kindDisplayName,
                    (long)payload.rawContentType,
                    (unsigned long)payload.mediaAssets.count);

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *preparedImages = [NSMutableArray array];
        NSString *preparedVideoPath = nil;

        if (payload.kind == MFContentKindImages || payload.kind == MFContentKindLivePhoto) {
            for (MFMediaAsset *asset in payload.mediaAssets) {
                UIImage *img = nil;
                if (asset.localImagePath.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:asset.localImagePath]) {
                    img = [UIImage imageWithContentsOfFile:asset.localImagePath];
                }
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
                    if (asset.localVideoPath.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:asset.localVideoPath]) {
                        livePath = asset.localVideoPath;
                    } else if (asset.videoURL.length > 0) {
                        livePath = MFDownloadToTempFile(asset.videoURL, @"mov");
                    }
                }
                id mediaObj = MFBuildNativeImageObject(img, livePath);
                if (mediaObj) [preparedImages addObject:mediaObj];
            }
        } else if (payload.kind == MFContentKindVideo) {
            MFMediaAsset *first = payload.mediaAssets.firstObject;
            if (first.localVideoPath.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:first.localVideoPath]) {
                preparedVideoPath = first.localVideoPath;
            } else if (first.videoURL.length > 0) {
                preparedVideoPath = MFDownloadToTempFile(first.videoURL, @"mp4");
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *composeVC = MFCreateNativeCommitVC(payload,
                                                                 preparedImages.count > 0 ? preparedImages : nil,
                                                                 preparedVideoPath);
            MFPresentNativeCompose(composeVC);
        });
    });

    return YES;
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

#pragma mark - Context Tracking Hooks

static void (*gOrigCellSetDataItem)(id, SEL, id) = NULL;
static void MFHook_CellSetDataItem(id self, SEL cmd, id dataItem) {
    if (gOrigCellSetDataItem) gOrigCellSetDataItem(self, cmd, dataItem);
    MFRecordActiveContext(self, dataItem);
}

static void (*gOrigOnOperate)(id, SEL, id) = NULL;
static void MFHook_OnOperate(id self, SEL cmd, id sender) {
    id item = MFExtractDataItemFromObject(sender) ?: MFExtractDataItemFromObject(self);
    MFRecordActiveContext(self, item);
    if (gOrigOnOperate) gOrigOnOperate(self, cmd, sender);
}

static void (*gOrigDetailViewDidAppear)(id, SEL, BOOL) = NULL;
static void MFHook_DetailViewDidAppear(id self, SEL cmd, BOOL animated) {
    if (gOrigDetailViewDidAppear) gOrigDetailViewDidAppear(self, cmd, animated);
    id item = MFExtractDataItemFromObject(self);
    MFRecordActiveContext(self, item);
}

#pragma mark - Native Menu Hooks

static void (*gOrigMenuSetItems)(id, SEL, NSArray *) = NULL;
static void MFHook_MenuSetItems(id self, SEL cmd, NSArray *items) {
    if (gMFInjectingMenuItem || !gOrigMenuSetItems) {
        if (gOrigMenuSetItems) gOrigMenuSetItems(self, cmd, items);
        return;
    }
    UIViewController *top = MFTopViewController(nil);
    BOOL inMoments = MFIsMomentsViewController(top) || (gMFCurrentMomentsVC && gMFCurrentMomentsVC.view.window != nil);
    if (inMoments && gMFCurrentDataItem && [items isKindOfClass:NSArray.class] && items.count > 0) {
        BOOL alreadyHasForward = NO;
        for (id menuItem in items) {
            NSString *title = MFSafeString(menuItem, @"title");
            if ([title isEqualToString:kMFForwardMenuTitle]) {
                alreadyHasForward = YES;
                break;
            }
        }
        if (!alreadyHasForward) {
            Class itemCls = object_getClass(items.firstObject);
            if (!itemCls) itemCls = UIMenuItem.class;
            SEL initSel = NSSelectorFromString(@"initWithTitle:action:");
            if (MFIsConcreteInstanceMethod(itemCls, initSel)) {
                gMFInjectingMenuItem = YES;
                @try {
                    id forwardItem = ((id (*)(id, SEL, id, SEL))objc_msgSend)(
                        [itemCls alloc], initSel, kMFForwardMenuTitle, @selector(mf_onForwardMenuTap:));
                    if (forwardItem) {
                        NSMutableArray *updated = [items mutableCopy];
                        [updated addObject:forwardItem];
                        gOrigMenuSetItems(self, cmd, updated);
                        MFDiagnosticLog(@"Injected native menu item into %@", NSStringFromClass(object_getClass(self)));
                        gMFInjectingMenuItem = NO;
                        return;
                    }
                } @catch (__unused NSException *e) {
                } @finally {
                    gMFInjectingMenuItem = NO;
                }
            }
        }
    }
    gOrigMenuSetItems(self, cmd, items);
}

// Responder action for UIMenuItem / MMMenuItem
static void MFOnForwardMenuAction(id self, SEL cmd, id sender) {
    id item = MFExtractDataItemFromObject(self) ?: gMFCurrentDataItem;
    MFOpenNativeComposeForDataItem(item);
}

// WCActionSheet injection hook (only when Moments context is active and menu contains typical Moments actions)
static const void *kMFActionSheetForwardIndexKey = &kMFActionSheetForwardIndexKey;
static void (*gOrigWCActionSheetShow)(id, SEL, id) = NULL;
static void (*gOrigWCActionSheetClicked)(id, SEL, NSInteger) = NULL;

static BOOL MFIsMomentsActionSheet(id sheet) {
    if (!sheet) return NO;
    UIViewController *top = MFTopViewController(nil);
    if (!MFIsMomentsViewController(top) && !(gMFCurrentMomentsVC && gMFCurrentMomentsVC.view.window != nil)) {
        return NO;
    }
    if (!gMFCurrentDataItem) return NO;
    NSInteger count = MFSafeInteger(sheet, @"numberOfButtons", 0);
    if (count <= 0) return NO;
    BOOL looksLikeMomentsMenu = NO;
    SEL titleAtIdx = NSSelectorFromString(@"buttonTitleAtIndex:");
    if (MFIsConcreteInstanceMethod(object_getClass(sheet), titleAtIdx)) {
        for (NSInteger i = 0; i < count; i++) {
            NSString *t = nil;
            @try {
                t = ((id (*)(id, SEL, NSInteger))objc_msgSend)(sheet, titleAtIdx, i);
            } @catch (__unused NSException *e) {}
            if (![t isKindOfClass:NSString.class]) continue;
            if ([t isEqualToString:kMFForwardMenuTitle]) return NO; // already injected
            if ([t isEqualToString:@"收藏"] ||
                [t isEqualToString:@"复制"] ||
                [t isEqualToString:@"保存图片"] ||
                [t isEqualToString:@"保存视频"] ||
                [t isEqualToString:@"发送给朋友"] ||
                [t isEqualToString:@"投诉"]) {
                looksLikeMomentsMenu = YES;
            }
        }
    }
    return looksLikeMomentsMenu;
}

static void MFHook_WCActionSheetShow(id self, SEL cmd, id view) {
    if (MFIsMomentsActionSheet(self)) {
        SEL addBtnSel = NSSelectorFromString(@"addButtonWithTitle:");
        if (MFIsConcreteInstanceMethod(object_getClass(self), addBtnSel)) {
            @try {
                NSInteger idx = ((NSInteger (*)(id, SEL, id))objc_msgSend)(self, addBtnSel, kMFForwardMenuTitle);
                objc_setAssociatedObject(self, kMFActionSheetForwardIndexKey, @(idx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                MFDiagnosticLog(@"Injected WCActionSheet button '%@' at index %ld", kMFForwardMenuTitle, (long)idx);
            } @catch (__unused NSException *e) {}
        }
    }
    if (gOrigWCActionSheetShow) gOrigWCActionSheetShow(self, cmd, view);
}

static void MFHook_WCActionSheetClicked(id self, SEL cmd, NSInteger index) {
    NSNumber *forwardIdx = objc_getAssociatedObject(self, kMFActionSheetForwardIndexKey);
    if (forwardIdx && forwardIdx.integerValue == index) {
        MFOpenNativeComposeForDataItem(gMFCurrentDataItem);
        return;
    }
    if (gOrigWCActionSheetClicked) gOrigWCActionSheetClicked(self, cmd, index);
}

#pragma mark - Install Entry Point

void MFInstallMomentsForwardHooks(void) {
    if (gMFHooksInstalled) return;
    int installedCount = 0;

    // 1. Register responder action on UIResponder so menu items can invoke it cleanly.
    SEL actionSel = @selector(mf_onForwardMenuTap:);
    if (!class_getInstanceMethod(UIResponder.class, actionSel)) {
        class_addMethod(UIResponder.class, actionSel, (IMP)MFOnForwardMenuAction, "v@:@");
    }

    // 2. Context tracking on Moments timeline/detail classes.
    NSArray<NSString *> *cellClasses = @[
        @"WCTimeLineCellView",
        @"WCContentItemBaseView",
        @"WCContentItemViewTemplateNewSight",
        @"WCContentItemViewTemplateNews",
        @"WCContentItemViewTemplateGrid",
    ];
    for (NSString *name in cellClasses) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        if (MFSwizzleInstanceMethod(cls, NSSelectorFromString(@"setDataItem:"), (IMP)MFHook_CellSetDataItem, (IMP *)&gOrigCellSetDataItem)) {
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

    // 3. Native MMMenuController / UIMenuController injection.
    NSArray<NSString *> *menuClasses = @[@"MMMenuController", @"UIMenuController"];
    for (NSString *name in menuClasses) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        if (MFSwizzleInstanceMethod(cls, NSSelectorFromString(@"setMenuItems:"), (IMP)MFHook_MenuSetItems, (IMP *)&gOrigMenuSetItems)) {
            installedCount++;
        }
    }

    // 4. Native WCActionSheet injection.
    Class sheetCls = NSClassFromString(@"WCActionSheet");
    if (sheetCls) {
        if (MFSwizzleInstanceMethod(sheetCls, NSSelectorFromString(@"showInView:"), (IMP)MFHook_WCActionSheetShow, (IMP *)&gOrigWCActionSheetShow)) {
            installedCount++;
        }
        if (MFSwizzleInstanceMethod(sheetCls, NSSelectorFromString(@"dismissWithClickedButtonIndex:animated:"), (IMP)MFHook_WCActionSheetClicked, (IMP *)&gOrigWCActionSheetClicked)) {
            installedCount++;
        }
    }

    if (installedCount > 0) {
        gMFHooksInstalled = YES;
        MFDiagnosticLog(@"MomentsForward %s installed %d hook(s) for WeChat %s",
                        MF_PLUGIN_VERSION, installedCount, MF_TARGET_WECHAT);
    }
}
