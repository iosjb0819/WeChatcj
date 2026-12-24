#import "MFForwardPlugin.h"
#import "MFDataExtractor.h"
#import "MFAutoForwardStore.h"
#import "MFVersion.h"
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

static void MFShowFloatingToast(NSString *message) {
    if (message.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = MFKeyWindow();
        if (!win) return;
        UILabel *label = [[UILabel alloc] init];
        label.text = message;
        label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 1;
        [label sizeToFit];

        CGFloat padX = 18.0;
        CGFloat padY = 10.0;
        CGFloat w = MIN(win.bounds.size.width - 48.0, label.bounds.size.width + padX * 2.0);
        CGFloat h = label.bounds.size.height + padY * 2.0;
        CGFloat topInset = win.safeAreaInsets.top > 0 ? win.safeAreaInsets.top : 44.0;

        UIView *pill = [[UIView alloc] initWithFrame:CGRectMake((win.bounds.size.width - w) * 0.5, topInset + 12.0, w, h)];
        pill.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.88];
        pill.layer.cornerRadius = h * 0.5;
        pill.clipsToBounds = YES;
        pill.userInteractionEnabled = NO;
        pill.alpha = 0.0;
        label.frame = CGRectInset(pill.bounds, padX * 0.5, 0.0);
        [pill addSubview:label];
        [win addSubview:pill];

        [UIView animateWithDuration:0.18 animations:^{
            pill.alpha = 1.0;
        } completion:^(__unused BOOL finished) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [UIView animateWithDuration:0.25 animations:^{
                    pill.alpha = 0.0;
                } completion:^(__unused BOOL done) {
                    [pill removeFromSuperview];
                }];
            });
        }];
    });
}

@interface MFAlertBackdropDismissHelper : NSObject
@property (nonatomic, weak) UIAlertController *alert;
@end
@implementation MFAlertBackdropDismissHelper
- (void)handleBackdropTap:(__unused UITapGestureRecognizer *)gr {
    [self.alert dismissViewControllerAnimated:YES completion:nil];
}
@end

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

static UITextView * _Nullable MFFindInnerUITextView(id obj) {
    if (!obj) return nil;
    if ([obj isKindOfClass:UITextView.class]) return (UITextView *)obj;
    id inner = MFSafeValue(obj, @"textView") ?: MFSafeValue(obj, @"m_textView");
    if ([inner isKindOfClass:UITextView.class]) return (UITextView *)inner;
    if ([obj isKindOfClass:UIView.class]) {
        for (UIView *sub in ((UIView *)obj).subviews) {
            if ([sub isKindOfClass:UITextView.class]) return (UITextView *)sub;
        }
    }
    return nil;
}

static void MFInvokeVoidNoArg(id target, NSString *selName) {
    if (!target || selName.length == 0) return;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2) return;
        ((void (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (__unused NSException *e) {}
}

static BOOL MFInvokeGrowTextViewHeightChanged(id target, id tv, CGFloat height) {
    if (!target || !tv) return NO;
    SEL sel = NSSelectorFromString(@"MMGrowTextViewHeightDidChanged:");
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3) return NO;
        const char *argType = [sig getArgumentTypeAtIndex:2];
        if (!argType) return NO;
        if (argType[0] == '@') {
            ((void (*)(id, SEL, id))objc_msgSend)(target, sel, tv);
            return YES;
        } else if (argType[0] == 'd') {
            ((void (*)(id, SEL, double))objc_msgSend)(target, sel, (double)height);
            return YES;
        } else if (argType[0] == 'f') {
            ((void (*)(id, SEL, float))objc_msgSend)(target, sel, (float)height);
            return YES;
        }
    } @catch (__unused NSException *e) {}
    return NO;
}

static void MFPrefillCaptionOnComposeVC(UIViewController *vc, NSString *caption) {
    if (!vc || caption.length == 0) return;
    MFSafeSetValue(vc, @"setDefaultText:", caption);
    MFSafeSetValue(vc, @"setContentDesc:", caption);
    MFSafeSetValue(vc, @"setText:", caption);
    MFSafeSetValue(vc, @"setForwardText:", caption);

    __weak UIViewController *weakVC = vc;
    void (^applyAndRelayout)(BOOL) = ^(BOOL finalPass) {
        UIViewController *strongVC = weakVC;
        if (!strongVC) return;
        if (!strongVC.isViewLoaded) {
            [strongVC loadViewIfNeeded];
        }
        NSArray<NSString *> *tvNames = @[@"textView", @"m_textView", @"_textView", @"_m_textView", @"m_growTextView", @"_m_growTextView", @"growTextView"];
        id tv = nil;
        for (NSString *name in tvNames) {
            tv = MFSafeValue(strongVC, name);
            if (!tv) {
                Ivar iv = class_getInstanceVariable(strongVC.class, name.UTF8String);
                if (iv) {
                    const char *enc = ivar_getTypeEncoding(iv);
                    if (enc && enc[0] == '@') {
                        @try { tv = object_getIvar(strongVC, iv); } @catch (__unused NSException *e) {}
                    }
                }
            }
            if (tv) break;
        }
        if (!tv) return;

        UITextView *innerTV = MFFindInnerUITextView(tv);
        BOOL changed = NO;
        if ([tv isKindOfClass:UITextView.class]) {
            UITextView *textView = (UITextView *)tv;
            if (textView.text.length == 0) {
                textView.text = caption;
                changed = YES;
            }
        } else {
            NSString *cur = MFSafeString(tv, @"text");
            if (cur.length == 0) {
                MFSafeSetValue(tv, @"setText:", caption);
                changed = YES;
            }
            if (innerTV && innerTV.text.length == 0) {
                innerTV.text = caption;
                changed = YES;
            }
        }

        if (changed || finalPass) {
            CGFloat fitH = 0.0;
            CGFloat targetH = 0.0;
            if (innerTV) {
                if (tv != innerTV && [tv respondsToSelector:@selector(textViewDidChange:)]) {
                    @try {
                        ((void (*)(id, SEL, id))objc_msgSend)(tv, @selector(textViewDidChange:), innerTV);
                    } @catch (__unused NSException *e) {}
                }
                id<UITextViewDelegate> del = innerTV.delegate;
                if (del && del != tv && [del respondsToSelector:@selector(textViewDidChange:)]) {
                    @try { [del textViewDidChange:innerTV]; } @catch (__unused NSException *e) {}
                }
                [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:innerTV];
                if (strongVC != (id)del && [strongVC respondsToSelector:@selector(textViewDidChange:)]) {
                    @try {
                        ((void (*)(id, SEL, id))objc_msgSend)(strongVC, @selector(textViewDidChange:), innerTV);
                    } @catch (__unused NSException *e) {}
                }

                CGFloat fitW = innerTV.bounds.size.width;
                if (fitW < 80.0 && [tv isKindOfClass:UIView.class]) {
                    fitW = ((UIView *)tv).bounds.size.width;
                }
                if (fitW < 80.0) {
                    fitW = strongVC.view.bounds.size.width - 40.0;
                }
                if (fitW > 80.0) {
                    CGSize fitSize = [innerTV sizeThatFits:CGSizeMake(fitW, CGFLOAT_MAX)];
                    fitH = ceil(fitSize.height);
                    CGFloat curH = [tv isKindOfClass:UIView.class] ? ((UIView *)tv).frame.size.height : innerTV.frame.size.height;
                    targetH = MIN(260.0, MAX(curH, fitH + 18.0));
                    if ([tv isKindOfClass:UIView.class] && targetH > ((UIView *)tv).frame.size.height + 1.0) {
                        UIView *tvView = (UIView *)tv;
                        CGRect tf = tvView.frame;
                        tf.size.height = targetH;
                        tvView.frame = tf;
                    }
                    if (targetH > innerTV.frame.size.height + 1.0) {
                        CGRect itf = innerTV.frame;
                        itf.size.height = targetH;
                        innerTV.frame = itf;
                    }
                }
                [innerTV setNeedsLayout];
                [innerTV layoutIfNeeded];
            }
            if ([tv isKindOfClass:UIView.class]) {
                [(UIView *)tv setNeedsLayout];
                [(UIView *)tv layoutIfNeeded];
            }
            BOOL heightCb = MFInvokeGrowTextViewHeightChanged(strongVC, tv, targetH > 0 ? targetH : fitH);
            MFInvokeVoidNoArg(strongVC, @"layoutCommitContentContainer");
            MFInvokeVoidNoArg(strongVC, @"layoutCommitInputViewsForDismissedState");
            MFInvokeVoidNoArg(strongVC, @"onDragableSelectorViewHeightChanged");
            [strongVC.view setNeedsLayout];
            [strongVC.view layoutIfNeeded];
            if (finalPass) {
                CGFloat tvH = [tv isKindOfClass:UIView.class] ? ((UIView *)tv).frame.size.height : 0.0;
                MFDiagnosticLog(@"Prefill relayout done: tvH=%.0f fitH=%.0f heightCb=%d", tvH, fitH, heightCb ? 1 : 0);
            }
        }
    };

    dispatch_async(dispatch_get_main_queue(), ^{
        applyAndRelayout(NO);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        applyAndRelayout(NO);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        applyAndRelayout(YES);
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

static NSMutableArray<UIViewController *> *gMFActiveHiddenPublishHosts = nil;

static UIButton * _Nullable MFFindPublishButtonInView(UIView * _Nullable root) {
    if (!root) return nil;
    if ([root isKindOfClass:UIButton.class]) return (UIButton *)root;
    for (UIView *sub in root.subviews) {
        UIButton *b = MFFindPublishButtonInView(sub);
        if (b) return b;
    }
    return nil;
}

static void MFExecuteDirectPublishInternal(UIViewController *composeVC,
                                           BOOL isAutoForward,
                                           NSString * _Nullable successToast,
                                           void (^ _Nullable completion)(BOOL succeeded)) {
    if (!composeVC) {
        gMFPresentingCompose = NO;
        if (!isAutoForward) {
            MFShowFloatingToast(@"发表失败，未获取到内容");
        }
        if (completion) completion(NO);
        return;
    }
    UIWindow *win = MFKeyWindow();
    if (!win) {
        if (isAutoForward) {
            gMFPresentingCompose = NO;
            if (completion) completion(NO);
        } else {
            MFPresentNativeCompose(composeVC);
            if (completion) completion(NO);
        }
        return;
    }

    UIViewController *hostNav = composeVC;
    if (![composeVC isKindOfClass:UINavigationController.class]) {
        Class mmNavCls = NSClassFromString(@"MMUINavigationController");
        if (mmNavCls && [mmNavCls isSubclassOfClass:UINavigationController.class]) {
            hostNav = [[mmNavCls alloc] initWithRootViewController:composeVC];
        } else {
            hostNav = [[UINavigationController alloc] initWithRootViewController:composeVC];
        }
    }

    if (!gMFActiveHiddenPublishHosts) {
        gMFActiveHiddenPublishHosts = [NSMutableArray array];
    }
    [gMFActiveHiddenPublishHosts addObject:hostNav];

    hostNav.view.frame = win.bounds;
    hostNav.view.alpha = 0.0;
    hostNav.view.userInteractionEnabled = NO;
    [win addSubview:hostNav.view];
    [hostNav beginAppearanceTransition:YES animated:NO];
    [hostNav endAppearanceTransition];
    [composeVC loadViewIfNeeded];
    [composeVC.view setNeedsLayout];
    [composeVC.view layoutIfNeeded];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.40 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        BOOL fired = NO;
        UIBarButtonItem *rItem = composeVC.navigationItem.rightBarButtonItem;
        if (rItem.customView) {
            UIButton *btn = MFFindPublishButtonInView(rItem.customView);
            if (btn) {
                BOOL wasEnabled = btn.enabled;
                if (!btn.enabled) btn.enabled = YES;
                @try {
                    [btn sendActionsForControlEvents:UIControlEventTouchUpInside];
                    fired = YES;
                    MFDiagnosticLog(@"DirectPublish fired customView button(%@) wasEnabled=%d auto=%d", btn.currentTitle ?: @"", wasEnabled ? 1 : 0, isAutoForward ? 1 : 0);
                } @catch (__unused NSException *e) {}
            }
        }
        if (!fired && rItem.target && rItem.action) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(rItem.target, rItem.action, rItem);
                fired = YES;
                MFDiagnosticLog(@"DirectPublish fired rightBarItem %@:%@ auto=%d",
                                NSStringFromClass(object_getClass(rItem.target)),
                                NSStringFromSelector(rItem.action),
                                isAutoForward ? 1 : 0);
            } @catch (__unused NSException *e) {}
        }
        if (!fired) {
            NSArray<NSString *> *publishSels = @[@"OnDone", @"onDone", @"OnDone:", @"onDone:", @"doneCommit", @"onCommit:", @"onSend:", @"onPublish:"];
            for (NSString *selName in publishSels) {
                SEL sel = NSSelectorFromString(selName);
                if (!MFIsConcreteInstanceMethod(composeVC.class, sel)) continue;
                Method m = class_getInstanceMethod(composeVC.class, sel);
                unsigned int argc = m ? method_getNumberOfArguments(m) : 0;
                @try {
                    if (argc == 2) {
                        ((void (*)(id, SEL))objc_msgSend)(composeVC, sel);
                        fired = YES;
                    } else if (argc == 3) {
                        ((void (*)(id, SEL, id))objc_msgSend)(composeVC, sel, rItem);
                        fired = YES;
                    }
                    if (fired) {
                        MFDiagnosticLog(@"DirectPublish fired selector %@ on %@ auto=%d", selName, NSStringFromClass(composeVC.class), isAutoForward ? 1 : 0);
                        break;
                    }
                } @catch (__unused NSException *e) {}
            }
        }

        if (fired) {
            gMFPresentingCompose = NO;
            MFShowFloatingToast(successToast.length > 0 ? successToast : @"已静默发表到朋友圈");
            if (completion) completion(YES);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [hostNav.view removeFromSuperview];
                [gMFActiveHiddenPublishHosts removeObject:hostNav];
            });
        } else {
            MFDiagnosticLog(@"DirectPublish fallback: no publish action found on %@ auto=%d", NSStringFromClass(composeVC.class), isAutoForward ? 1 : 0);
            [hostNav.view removeFromSuperview];
            [gMFActiveHiddenPublishHosts removeObject:hostNav];
            if (isAutoForward) {
                gMFPresentingCompose = NO;
                if (completion) completion(NO);
            } else {
                MFPresentNativeCompose(composeVC);
                if (completion) completion(NO);
            }
        }
    });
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
        if (MFValidLocalFileSize(asset.localImagePath) > 1024) return asset.localImagePath;
        id raw = asset.rawItem;
        if (raw) {
            NSArray<NSString *> *sels = @[@"pathForImage", @"getPathForImage", @"pathForData", @"pathForBigImage", @"getBigImagePath"];
            for (NSString *s in sels) {
                NSString *p = MFSafeString(raw, s);
                if (MFValidLocalFileSize(p) > 1024) return p;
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

static id _Nullable MFGetWCVideoDownloadCDNMgr(id _Nullable facade) {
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
                if (mgr) return mgr;
            }
        } @catch (__unused NSException *e) {}
    }
    return MFGetMMService(@"WCDownloadVideoCDNMgr");
}

static id _Nullable MFStartMediaDownloaderForVideo(id _Nullable dataItem, id rawMediaItem) {
    if (!rawMediaItem) return nil;
    Class dlCls = NSClassFromString(@"WCMediaDownloader");
    if (!dlCls) return nil;
    id downloader = nil;
    SEL initBoth = NSSelectorFromString(@"initWithDataItem:mediaItem:");
    SEL initVid = NSSelectorFromString(@"initWithVideoMediaItem:");
    if (dataItem && MFIsConcreteInstanceMethod(dlCls, initBoth)) {
        @try {
            downloader = ((id (*)(id, SEL, id, id))objc_msgSend)([dlCls alloc], initBoth, dataItem, rawMediaItem);
        } @catch (__unused NSException *e) { downloader = nil; }
    }
    if (!downloader && MFIsConcreteInstanceMethod(dlCls, initVid)) {
        @try {
            downloader = ((id (*)(id, SEL, id))objc_msgSend)([dlCls alloc], initVid, rawMediaItem);
        } @catch (__unused NSException *e) { downloader = nil; }
    }
    if (!downloader) return nil;
    SEL startSel = NSSelectorFromString(@"Video_startDownload");
    if (MFIsConcreteInstanceMethod(object_getClass(downloader), startSel)) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(downloader, startSel);
            MFDiagnosticLog(@"Video download invoked WCMediaDownloader -Video_startDownload");
            return downloader;
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

static id _Nullable MFStartMediaDownloaderForImage(id _Nullable dataItem, id rawMediaItem) {
    if (!rawMediaItem) return nil;
    Class dlCls = NSClassFromString(@"WCMediaDownloader");
    if (!dlCls) return nil;
    id downloader = nil;
    SEL initBoth = NSSelectorFromString(@"initWithDataItem:mediaItem:");
    if (dataItem && MFIsConcreteInstanceMethod(dlCls, initBoth)) {
        @try {
            downloader = ((id (*)(id, SEL, id, id))objc_msgSend)([dlCls alloc], initBoth, dataItem, rawMediaItem);
        } @catch (__unused NSException *e) { downloader = nil; }
    }
    if (!downloader) return nil;
    SEL startSel = NSSelectorFromString(@"Image_startDownload");
    if (MFIsConcreteInstanceMethod(object_getClass(downloader), startSel)) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(downloader, startSel);
            MFDiagnosticLog(@"Image download invoked WCMediaDownloader -Image_startDownload");
            return downloader;
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

static void MFClearMediaDownloaderOnMain(id _Nullable downloader) {
    if (!downloader) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        SEL clearSel = NSSelectorFromString(@"clear");
        if (MFIsConcreteInstanceMethod(object_getClass(downloader), clearSel)) {
            @try {
                ((void (*)(id, SEL))objc_msgSend)(downloader, clearSel);
            } @catch (__unused NSException *e) {}
        }
    });
}

static BOOL MFStartNativeVideoDownload(id _Nullable dataItem, MFMediaAsset *asset, id * _Nullable outDownloader) {
    id raw = asset.rawItem;
    if (!raw) return NO;
    __block BOOL triggered = NO;
    __block id createdDownloader = nil;
    void (^work)(void) = ^{
        createdDownloader = MFStartMediaDownloaderForVideo(dataItem, raw);
        if (createdDownloader) {
            triggered = YES;
            return;
        }
        id facade = MFGetWCFacadeService();
        id videoCdnMgr = MFGetWCVideoDownloadCDNMgr(facade);
        if (videoCdnMgr) {
            SEL startSel = NSSelectorFromString(@"StartDownloadVideo:");
            @try {
                NSMethodSignature *sig = [videoCdnMgr methodSignatureForSelector:startSel];
                if (sig && sig.numberOfArguments == 3) {
                    unsigned long long ret = ((unsigned long long (*)(id, SEL, id))objc_msgSend)(videoCdnMgr, startSel, raw);
                    MFDiagnosticLog(@"VideoCDN fallback StartDownloadVideo: ret=%llu on %@", ret, NSStringFromClass(object_getClass(videoCdnMgr)));
                    triggered = YES;
                }
            } @catch (__unused NSException *e) {}
            if (!triggered) {
                SEL modeSel = NSSelectorFromString(@"StartDownloadVideo:DownloadMode:");
                @try {
                    NSMethodSignature *sig = [videoCdnMgr methodSignatureForSelector:modeSel];
                    if (sig && sig.numberOfArguments == 4) {
                        unsigned long long ret = ((unsigned long long (*)(id, SEL, id, unsigned long long))objc_msgSend)(videoCdnMgr, modeSel, raw, 0);
                        MFDiagnosticLog(@"VideoCDN fallback StartDownloadVideo:DownloadMode:0 ret=%llu on %@", ret, NSStringFromClass(object_getClass(videoCdnMgr)));
                        triggered = YES;
                    }
                } @catch (__unused NSException *e) {}
            }
        }
    };
    if (NSThread.isMainThread) {
        work();
    } else {
        dispatch_sync(dispatch_get_main_queue(), work);
    }
    if (outDownloader && createdDownloader) {
        *outDownloader = createdDownloader;
    }
    return triggered;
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
                triggered = MFInvokeDownloadMediaWithType(dlMgr, raw, 2);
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
                    triggered = MFInvokeDownloadMediaWithType(facade, raw, 2);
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

static BOOL MFHasCachedImageWithoutDecoding(MFMediaAsset *asset) {
    if (!asset) return NO;
    return MFResolveLiveLocalPath(asset, NO).length > 0;
}

static BOOL MFNeedsOnDemandDownload(MFForwardPayload *payload) {
    if (payload.kind == MFContentKindVideo) {
        MFMediaAsset *first = payload.mediaAssets.firstObject;
        return first != nil && MFResolveLiveLocalPath(first, YES) == nil;
    }
    if (payload.kind == MFContentKindImages || payload.kind == MFContentKindLivePhoto) {
        for (MFMediaAsset *asset in payload.mediaAssets) {
            if (!MFHasCachedImageWithoutDecoding(asset)) return YES;
        }
    }
    return NO;
}

static BOOL MFStartForwardFlowInternal(id _Nullable dataItem,
                                       BOOL directPublish,
                                       BOOL isAutoForward,
                                       NSString * _Nullable autoAuthorName,
                                       void (^ _Nullable completion)(BOOL succeeded)) {
    if ((!isAutoForward && !MFIsForwardEnabled()) || gMFPresentingCompose) {
        if (completion) completion(NO);
        return NO;
    }
    id target = dataItem ?: gMFCurrentDataItem;
    MFForwardPayload *payload = MFExtractPayload(target);
    if (!payload || !payload.hasForwardableContent) {
        MFDiagnosticLog(@"No forwardable payload extracted from %@ (rawType=%ld auto=%d)",
                        target ? NSStringFromClass(object_getClass(target)) : @"nil",
                        payload ? (long)payload.rawContentType : -1L,
                        isAutoForward ? 1 : 0);
        if (!isAutoForward) {
            MFShowBriefNotice(@"未获取到可转发的朋友圈内容");
        }
        if (completion) completion(NO);
        return NO;
    }

    gMFPresentingCompose = YES;
    MFDiagnosticLog(@"Forwarding kind=%@ rawType=%ld media=%lu directPublish=%d auto=%d",
                    payload.kindDisplayName,
                    (long)payload.rawContentType,
                    (unsigned long)payload.mediaAssets.count,
                    directPublish ? 1 : 0,
                    isAutoForward ? 1 : 0);

    BOOL needWait = MFNeedsOnDemandDownload(payload);
    MFDownloadCancelToken *cancelToken = [[MFDownloadCancelToken alloc] init];
    __block UIAlertController *loadingAlert = nil;
    if (needWait && !isAutoForward) {
        if (directPublish) {
            MFShowFloatingToast(@"正在后台准备素材并发表…");
        } else {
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
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *preparedImages = [NSMutableArray array];
        NSString *preparedVideoPath = nil;

        if (payload.kind == MFContentKindImages || payload.kind == MFContentKindLivePhoto) {
            NSArray<MFMediaAsset *> *assets = payload.mediaAssets;
            NSUInteger totalCount = assets.count;
            NSMutableArray<NSNumber *> *pendingIndices = [NSMutableArray array];
            for (NSUInteger i = 0; i < totalCount; i++) {
                if (!MFHasCachedImageWithoutDecoding(assets[i])) {
                    [pendingIndices addObject:@(i)];
                }
            }

            if (pendingIndices.count > 0 && !cancelToken.cancelled) {
                NSMutableArray *activeImageDownloaders = [NSMutableArray array];
                __block NSUInteger triggeredCount = 0;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    for (NSNumber *idxNum in pendingIndices) {
                        if (cancelToken.cancelled) break;
                        MFMediaAsset *pendingAsset = assets[idxNum.unsignedIntegerValue];
                        id dl = MFStartMediaDownloaderForImage(payload.rawDataItem, pendingAsset.rawItem);
                        if (dl) {
                            [activeImageDownloaders addObject:dl];
                            triggeredCount++;
                        } else if (MFTriggerOnDemandNativeDownload(pendingAsset, NO)) {
                            triggeredCount++;
                        }
                    }
                });

                if (triggeredCount > 0 && !cancelToken.cancelled) {
                    NSMutableSet<NSNumber *> *remaining = [NSMutableSet setWithArray:pendingIndices];
                    BOOL triedFallbackType2 = NO;
                    for (int attempt = 0; attempt < 187 && remaining.count > 0 && !cancelToken.cancelled; attempt++) {
                        [NSThread sleepForTimeInterval:0.08];
                        NSMutableArray<NSNumber *> *doneNow = [NSMutableArray array];
                        for (NSNumber *idxNum in remaining) {
                            if (MFHasCachedImageWithoutDecoding(assets[idxNum.unsignedIntegerValue])) {
                                [doneNow addObject:idxNum];
                            }
                        }
                        for (NSNumber *idxNum in doneNow) {
                            [remaining removeObject:idxNum];
                        }
                        if (!triedFallbackType2 && attempt == 25 && remaining.count > 0 && !cancelToken.cancelled) {
                            triedFallbackType2 = YES;
                            NSArray<NSNumber *> *stillPending = remaining.allObjects;
                            dispatch_sync(dispatch_get_main_queue(), ^{
                                for (NSNumber *idxNum in stillPending) {
                                    if (cancelToken.cancelled) break;
                                    MFTriggerOnDemandNativeDownload(assets[idxNum.unsignedIntegerValue], NO);
                                }
                            });
                        }
                        if (loadingAlert && totalCount > 1 && (attempt % 4 == 3 || remaining.count == 0)) {
                            NSUInteger readyCount = totalCount - remaining.count;
                            NSString *msg = [NSString stringWithFormat:@"正在加载高清图片… %lu/%lu",
                                             (unsigned long)readyCount,
                                             (unsigned long)totalCount];
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (!cancelToken.cancelled && loadingAlert) {
                                    loadingAlert.message = msg;
                                }
                            });
                        }
                    }
                    MFDiagnosticLog(@"Concurrent image batch done: total=%lu triggered=%lu remaining=%lu",
                                    (unsigned long)totalCount,
                                    (unsigned long)triggeredCount,
                                    (unsigned long)remaining.count);
                }
                for (id dl in activeImageDownloaders) {
                    MFClearMediaDownloaderOnMain(dl);
                }
                [activeImageDownloaders removeAllObjects];
            }

            CGSize firstImagePx = CGSizeZero;
            for (MFMediaAsset *asset in assets) {
                if (cancelToken.cancelled) break;
                UIImage *img = nil;
                NSString *hdPath = MFResolveLiveLocalPath(asset, NO);
                if (hdPath.length > 0) {
                    img = [UIImage imageWithContentsOfFile:hdPath];
                }
                if (!img && asset.imageURL.length > 0) {
                    NSData *data = MFLoadDataForURLString(asset.imageURL);
                    if (data.length > 0) img = [UIImage imageWithData:data];
                }
                if (!img) {
                    img = MFGetCachedNativeImage(asset);
                }
                if (!img && asset.thumbURL.length > 0) {
                    NSData *data = MFLoadDataForURLString(asset.thumbURL);
                    if (data.length > 0) img = [UIImage imageWithData:data];
                }
                if (!img) continue;

                if (CGSizeEqualToSize(firstImagePx, CGSizeZero)) {
                    firstImagePx = CGSizeMake(img.size.width * img.scale, img.size.height * img.scale);
                }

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
            MFDiagnosticLog(@"Prepared images count=%lu/%lu firstPx=%.0fx%.0f",
                            (unsigned long)preparedImages.count,
                            (unsigned long)totalCount,
                            firstImagePx.width,
                            firstImagePx.height);
        } else if (payload.kind == MFContentKindVideo) {
            MFMediaAsset *first = payload.mediaAssets.firstObject;
            NSString *srcPath = MFResolveLiveLocalPath(first, YES);
            id activeDownloader = nil;
            if (!srcPath && first) {
                if (MFStartNativeVideoDownload(payload.rawDataItem, first, &activeDownloader)) {
                    BOOL triedMediaDownloader = (activeDownloader != nil);
                    for (int attempt = 0; attempt < 300 && !srcPath && !cancelToken.cancelled; attempt++) {
                        [NSThread sleepForTimeInterval:0.10];
                        srcPath = MFResolveLiveLocalPath(first, YES);
                        if (srcPath) break;

                        unsigned long long tmpBytes = MFResolveTempDownloadBytes(first);
                        if (!triedMediaDownloader && attempt == 15 && tmpBytes == 0 && first.rawItem) {
                            triedMediaDownloader = YES;
                            __block id fallbackDl = nil;
                            dispatch_sync(dispatch_get_main_queue(), ^{
                                fallbackDl = MFStartMediaDownloaderForVideo(payload.rawDataItem, first.rawItem);
                            });
                            activeDownloader = fallbackDl;
                        }
                        if (loadingAlert && (attempt % 4 == 3)) {
                            int elapsedSec = (attempt + 1) / 10;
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
            if (activeDownloader) {
                MFClearMediaDownloaderOnMain(activeDownloader);
                activeDownloader = nil;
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
                    if (completion) completion(NO);
                    return;
                }
                BOOL expectsMedia = (payload.kind == MFContentKindVideo ||
                                     payload.kind == MFContentKindImages ||
                                     payload.kind == MFContentKindLivePhoto);
                BOOL hasMedia = (preparedImages.count > 0 || preparedVideoPath.length > 0);
                if (expectsMedia && !hasMedia) {
                    gMFPresentingCompose = NO;
                    if (!isAutoForward) {
                        if (directPublish) {
                            MFShowFloatingToast(@"素材尚未加载，请先点开后再发表");
                        } else {
                            MFShowBriefNotice(@"素材尚未加载，请先点开图片或视频后再转发");
                        }
                    }
                    if (completion) completion(NO);
                    return;
                }
                UIViewController *composeVC = MFCreateNativeCommitVC(payload,
                                                                     preparedImages.count > 0 ? preparedImages : nil,
                                                                     preparedVideoPath);
                if (directPublish) {
                    NSString *toast = nil;
                    if (isAutoForward) {
                        toast = autoAuthorName.length > 0
                            ? [NSString stringWithFormat:@"自动转圈：已发表「%@」的动态", autoAuthorName]
                            : @"自动转圈：已发表新动态";
                    }
                    MFExecuteDirectPublishInternal(composeVC, isAutoForward, toast, completion);
                } else {
                    MFPresentNativeCompose(composeVC);
                    if (completion) completion(YES);
                }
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

static BOOL MFStartForwardFlowForDataItem(id _Nullable dataItem, BOOL directPublish) {
    return MFStartForwardFlowInternal(dataItem, directPublish, NO, nil, nil);
}

BOOL MFOpenNativeComposeForDataItem(id _Nullable dataItem) {
    return MFStartForwardFlowForDataItem(dataItem, NO);
}

static NSString *MFBuildForwardConfirmMessage(MFForwardPayload * _Nullable payload) {
    NSString *kindDesc = @"朋友圈动态";
    if (payload) {
        switch (payload.kind) {
            case MFContentKindImages:
                kindDesc = [NSString stringWithFormat:@"%lu 张图片", (unsigned long)payload.mediaAssets.count];
                break;
            case MFContentKindLivePhoto:
                kindDesc = [NSString stringWithFormat:@"%lu 张实况照片", (unsigned long)payload.mediaAssets.count];
                break;
            case MFContentKindVideo:
                kindDesc = @"1 段视频";
                break;
            case MFContentKindText:
                kindDesc = @"纯文字";
                break;
            case MFContentKindWebLink:
                kindDesc = @"链接分享";
                break;
            case MFContentKindMusic:
                kindDesc = @"音乐分享";
                break;
            case MFContentKindMiniProgram:
                kindDesc = @"小程序分享";
                break;
            default:
                break;
        }
    }

    NSString *captionPreview = nil;
    if (payload.caption.length > 0) {
        NSString *flat = [[payload.caption componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
        flat = [flat stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (flat.length > 0) {
            if (flat.length > 26) {
                NSRange r = [flat rangeOfComposedCharacterSequenceAtIndex:26];
                captionPreview = [[flat substringToIndex:r.location] stringByAppendingString:@"…"];
            } else {
                captionPreview = flat;
            }
        }
    }

    if (captionPreview.length > 0) {
        return [NSString stringWithFormat:@"%@\n%@", kindDesc, captionPreview];
    }
    return kindDesc;
}

static void MFShowForwardModeAlert(id _Nullable dataItem) {
    if (!MFIsForwardEnabled() || gMFPresentingCompose) return;
    id target = dataItem ?: gMFCurrentDataItem;
    UIViewController *presenter = gMFCurrentMomentsVC;
    if (!presenter || !presenter.view.window || presenter.presentedViewController) {
        presenter = MFTopViewController(nil);
    }
    if (!presenter) {
        MFStartForwardFlowForDataItem(target, NO);
        return;
    }

    MFForwardPayload *previewPayload = MFExtractPayload(target);
    NSString *message = MFBuildForwardConfirmMessage(previewPayload);

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"转发朋友圈"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *publishAction = [UIAlertAction actionWithTitle:@"发表"
                                                            style:UIAlertActionStyleDefault
                                                          handler:^(__unused UIAlertAction *action) {
        MFStartForwardFlowForDataItem(target, YES);
    }];
    UIAlertAction *editAction = [UIAlertAction actionWithTitle:@"编辑"
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(__unused UIAlertAction *action) {
        MFStartForwardFlowForDataItem(target, NO);
    }];
    UIAlertAction *cancelAction = [UIAlertAction actionWithTitle:@"取消"
                                                           style:UIAlertActionStyleCancel
                                                         handler:nil];
    [alert addAction:publishAction];
    [alert addAction:editAction];
    [alert addAction:cancelAction];
    alert.preferredAction = publishAction;

    [presenter presentViewController:alert animated:YES completion:^{
        UIView *backdrop = alert.view.superview.subviews.firstObject;
        if (backdrop) {
            backdrop.userInteractionEnabled = YES;
            MFAlertBackdropDismissHelper *helper = [[MFAlertBackdropDismissHelper alloc] init];
            helper.alert = alert;
            objc_setAssociatedObject(alert, @selector(handleBackdropTap:), helper, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:helper action:@selector(handleBackdropTap:)];
            [backdrop addGestureRecognizer:tap];
        }
    }];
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
    MFShowForwardModeAlert(item);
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

static void MFAutoForwardInspectLiveDataItem(id _Nullable dataItem);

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
        if (dataItem) {
            MFAutoForwardInspectLiveDataItem(dataItem);
        }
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
static void MFHook_DetailViewDidAppear(id self, SEL cmd, BOOL animated) {
    if (gOrigDetailViewDidAppear) gOrigDetailViewDidAppear(self, cmd, animated);
    id item = MFExtractDataItemFromObject(self);
    MFRecordActiveContext(self, item);
}

#pragma mark - Auto-Forward: Native Contact Picker & Foreground Scheduler

static UIColor *MFAutoForwardWeChatColor(NSString *name, UIColor *fallback) {
    id color = MFSafeValue(NSClassFromString(@"WCColor"), name);
    return [color isKindOfClass:UIColor.class] ? (UIColor *)color : fallback;
}

static UIColor *MFAutoForwardWeChatGreen(void) {
    return [UIColor colorWithRed:7.0 / 255.0 green:193.0 / 255.0 blue:96.0 / 255.0 alpha:1.0];
}

static NSString * _Nullable MFContactUsername(id _Nullable contact) {
    if (!contact) return nil;
    for (NSString *sel in @[@"m_nsUsrName", @"nsUsrName", @"userName", @"username"]) {
        NSString *u = MFSafeString(contact, sel);
        if (u.length > 0) return u;
    }
    return nil;
}

static NSString *MFContactDisplayName(id _Nullable contact, NSString *fallbackUsername) {
    if (!contact) return fallbackUsername;
    for (NSString *sel in @[@"getContactDisplayName", @"m_nsRemark", @"m_nsNickName", @"nickName", @"displayName"]) {
        NSString *n = MFSafeString(contact, sel);
        if (n.length > 0) return n;
    }
    return fallbackUsername;
}

static NSString * _Nullable MFContactAvatarURL(id _Nullable contact) {
    if (!contact) return nil;
    for (NSString *sel in @[@"m_nsHeadImgUrl", @"m_nsHeadHDImgUrl", @"headImgUrl"]) {
        NSString *url = MFSafeString(contact, sel);
        if (url.length > 0) return url;
    }
    return nil;
}

static NSString * _Nullable MFGetSelfUsername(void) {
    id contactMgr = MFGetMMService(@"CContactMgr");
    if (!contactMgr) return nil;
    id selfContact = MFSafeValue(contactMgr, @"getSelfContact");
    return MFContactUsername(selfContact);
}

static BOOL MFIsSelectableFriendUsername(NSString * _Nullable username, NSString * _Nullable selfUsername) {
    if (username.length == 0) return NO;
    if (selfUsername.length > 0 && [username isEqualToString:selfUsername]) return NO;
    if ([username hasSuffix:@"@chatroom"] ||
        [username hasSuffix:@"@im.chatroom"] ||
        [username hasSuffix:@"@openim"] ||
        [username hasSuffix:@"@app"] ||
        [username hasPrefix:@"gh_"] ||
        [username hasPrefix:@"fake_"]) {
        return NO;
    }
    static NSSet<NSString *> *systemAccounts = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        systemAccounts = [NSSet setWithArray:@[
            @"weixin", @"filehelper", @"fmessage", @"medianote", @"newsapp",
            @"qmessage", @"tmessage", @"floatbottle", @"shakeapp", @"lbsapp",
            @"masssendapp", @"feedsapp", @"voipapp", @"officialaccounts",
            @"notification_messages", @"mphelper", @"qmail", @"qqmail",
            @"weibo", @"qqsync", @"brandservice", @"wechat"
        ]];
    });
    if ([systemAccounts containsObject:username.lowercaseString]) return NO;
    return YES;
}

static BOOL MFIsSelectableContactObject(id _Nullable contact, NSString * _Nullable username, NSString * _Nullable selfUsername) {
    if (!MFIsSelectableFriendUsername(username, selfUsername)) return NO;
    if (!contact) return YES;
    if (MFSafeInteger(contact, @"isChatroom", 0) != 0) return NO;
    if (MFSafeInteger(contact, @"isBrandContact", 0) != 0) return NO;
    if (MFSafeInteger(contact, @"isOpenIMContact", 0) != 0) return NO;
    return YES;
}

@interface MFContactEntry : NSObject
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy, nullable) NSString *avatarURL;
@end

@implementation MFContactEntry
@end

static NSCache<NSString *, UIImage *> *MFAvatarImageCache(void) {
    static NSCache<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 400;
    });
    return cache;
}

static NSMutableSet<NSString *> *MFAvatarInFlightSet(void) {
    static NSMutableSet<NSString *> *inFlight = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inFlight = [NSMutableSet set];
    });
    return inFlight;
}

static UIImage *MFAvatarPlaceholderImage(NSString *displayName, NSString *username) {
    NSString *trimmed = [displayName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *initial = @"友";
    if (trimmed.length > 0) {
        NSRange firstRange = [trimmed rangeOfComposedCharacterSequenceAtIndex:0];
        initial = [[trimmed substringWithRange:firstRange] uppercaseString];
    }
    NSUInteger h = username.hash;
    NSArray<UIColor *> *palette = @[
        [UIColor colorWithRed:0.25 green:0.56 blue:0.86 alpha:1.0],
        [UIColor colorWithRed:0.20 green:0.68 blue:0.47 alpha:1.0],
        [UIColor colorWithRed:0.88 green:0.54 blue:0.24 alpha:1.0],
        [UIColor colorWithRed:0.55 green:0.46 blue:0.84 alpha:1.0],
        [UIColor colorWithRed:0.32 green:0.64 blue:0.68 alpha:1.0],
    ];
    UIColor *bgColor = palette[h % palette.count];
    CGSize size = CGSizeMake(40.0, 40.0);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [bgColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:6.0] fill];
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont systemFontOfSize:18.0 weight:UIFontWeightMedium],
            NSForegroundColorAttributeName: UIColor.whiteColor,
        };
        CGSize textSize = [initial sizeWithAttributes:attrs];
        CGRect textRect = CGRectMake((size.width - textSize.width) * 0.5,
                                     (size.height - textSize.height) * 0.5,
                                     textSize.width,
                                     textSize.height);
        [initial drawInRect:textRect withAttributes:attrs];
    }];
}

static UIImage * _Nullable MFResolveSyncWeChatAvatar(NSString *username) {
    if (username.length == 0) return nil;
    UIImage *cached = [MFAvatarImageCache() objectForKey:username];
    if (cached) return cached;

    id headMgr = MFGetMMService(@"MMHeadImageMgr");
    if (headMgr) {
        for (NSString *selName in @[@"getHeadImage:", @"getHeadImg:", @"getHeadImageForUsrName:"]) {
            SEL sel = NSSelectorFromString(selName);
            @try {
                NSMethodSignature *sig = [headMgr methodSignatureForSelector:sel];
                if (!sig || sig.numberOfArguments != 3) continue;
                const char *a = [sig getArgumentTypeAtIndex:2];
                const char *r = sig.methodReturnType;
                if (!a || a[0] != '@' || !r || r[0] != '@') continue;
                id img = ((id (*)(id, SEL, id))objc_msgSend)(headMgr, sel, username);
                if ([img isKindOfClass:UIImage.class]) {
                    [MFAvatarImageCache() setObject:(UIImage *)img forKey:username];
                    return (UIImage *)img;
                }
            } @catch (__unused NSException *e) {}
        }
    }
    return nil;
}

static void MFResolveWeChatAvatarForEntry(MFContactEntry *entry, void (^completion)(UIImage * _Nullable image)) {
    if (!entry || entry.username.length == 0) {
        if (completion) completion(nil);
        return;
    }
    UIImage *syncImg = MFResolveSyncWeChatAvatar(entry.username);
    if (syncImg) {
        if (completion) completion(syncImg);
        return;
    }
    if (entry.avatarURL.length == 0) {
        if (completion) completion(nil);
        return;
    }
    NSURL *url = [NSURL URLWithString:entry.avatarURL];
    if (!url) {
        if (completion) completion(nil);
        return;
    }
    NSString *key = entry.username;
    NSMutableSet<NSString *> *inFlight = MFAvatarInFlightSet();
    if ([inFlight containsObject:key]) {
        return;
    }
    [inFlight addObject:key];
    NSURLRequest *req = [NSURLRequest requestWithURL:url
                                         cachePolicy:NSURLRequestReturnCacheDataElseLoad
                                     timeoutInterval:8.0];
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:req
                                                               completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        UIImage *img = (!err && data.length > 0) ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [MFAvatarInFlightSet() removeObject:key];
            if (img) {
                [MFAvatarImageCache() setObject:img forKey:key];
            }
            if (completion) completion(img);
        });
    }];
    [task resume];
}

static NSArray * _Nullable MFQueryContactList(id contactMgr, unsigned int listType, unsigned int contactType) {
    SEL listSel = NSSelectorFromString(@"getContactList:contactType:");
    @try {
        NSMethodSignature *sig = [contactMgr methodSignatureForSelector:listSel];
        if (!sig || sig.numberOfArguments != 4 || !sig.methodReturnType || sig.methodReturnType[0] != '@') {
            return nil;
        }
        const char *a1 = [sig getArgumentTypeAtIndex:2];
        id res = nil;
        if (a1 && (a1[0] == 'I' || a1[0] == 'i')) {
            res = ((id (*)(id, SEL, unsigned int, unsigned int))objc_msgSend)(contactMgr, listSel, listType, contactType);
        } else {
            res = ((id (*)(id, SEL, NSUInteger, NSUInteger))objc_msgSend)(contactMgr, listSel, (NSUInteger)listType, (NSUInteger)contactType);
        }
        if ([res isKindOfClass:NSArray.class] && [(NSArray *)res count] > 0) {
            return (NSArray *)res;
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSArray<MFContactEntry *> *MFLoadAllWeChatFriends(void) {
    id contactMgr = MFGetMMService(@"CContactMgr");
    if (!contactMgr) {
        MFDiagnosticLog(@"AutoForward friend load: CContactMgr unavailable");
        return @[];
    }
    NSString *selfUsername = MFGetSelfUsername();

    NSArray *rawContacts = MFQueryContactList(contactMgr, 1, 0);
    if (rawContacts.count == 0) {
        rawContacts = MFQueryContactList(contactMgr, 1, 7);
    }
    if (rawContacts.count == 0) {
        for (NSString *selName in @[@"getAllContacts", @"getAllFriendContacts"]) {
            id res = MFSafeValue(contactMgr, selName);
            if ([res isKindOfClass:NSArray.class] && [(NSArray *)res count] > 0) {
                rawContacts = (NSArray *)res;
                break;
            }
        }
    }

    NSMutableArray<MFContactEntry *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id c in rawContacts) {
        NSString *u = MFContactUsername(c);
        if (!MFIsSelectableContactObject(c, u, selfUsername)) continue;
        if ([seen containsObject:u]) continue;
        [seen addObject:u];

        MFContactEntry *entry = [[MFContactEntry alloc] init];
        entry.username = u;
        entry.displayName = MFContactDisplayName(c, u) ?: u;
        entry.avatarURL = MFContactAvatarURL(c);
        [result addObject:entry];
    }

    MFDiagnosticLog(@"AutoForward loaded %lu selectable WeChat friend(s) from %lu raw contact(s)",
                    (unsigned long)result.count,
                    (unsigned long)rawContacts.count);
    return result;
}

#pragma mark - WeChat-Styled Friend Picker (Standard UINavigationController)

@interface MFContactPickerCell : UITableViewCell
@property (nonatomic, strong) UIImageView *checkImageView;
@property (nonatomic, strong) UIImageView *avatarImageView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, copy, nullable) NSString *representedUsername;
- (void)configureWithEntry:(MFContactEntry *)entry selected:(BOOL)selected;
@end

@implementation MFContactPickerCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _checkImageView = [[UIImageView alloc] init];
        _checkImageView.translatesAutoresizingMaskIntoConstraints = NO;
        _checkImageView.contentMode = UIViewContentModeScaleAspectFit;

        _avatarImageView = [[UIImageView alloc] init];
        _avatarImageView.translatesAutoresizingMaskIntoConstraints = NO;
        _avatarImageView.contentMode = UIViewContentModeScaleAspectFill;
        _avatarImageView.layer.cornerRadius = 6.0;
        _avatarImageView.clipsToBounds = YES;

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        [self.contentView addSubview:_checkImageView];
        [self.contentView addSubview:_avatarImageView];
        [self.contentView addSubview:_nameLabel];

        [NSLayoutConstraint activateConstraints:@[
            [_checkImageView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16.0],
            [_checkImageView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_checkImageView.widthAnchor constraintEqualToConstant:24.0],
            [_checkImageView.heightAnchor constraintEqualToConstant:24.0],

            [_avatarImageView.leadingAnchor constraintEqualToAnchor:_checkImageView.trailingAnchor constant:12.0],
            [_avatarImageView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_avatarImageView.widthAnchor constraintEqualToConstant:40.0],
            [_avatarImageView.heightAnchor constraintEqualToConstant:40.0],

            [_nameLabel.leadingAnchor constraintEqualToAnchor:_avatarImageView.trailingAnchor constant:12.0],
            [_nameLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16.0],
            [_nameLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        ]];
    }
    return self;
}

- (void)configureWithEntry:(MFContactEntry *)entry selected:(BOOL)selected {
    self.representedUsername = entry.username;
    self.backgroundColor = MFAutoForwardWeChatColor(@"cellBackgroundColor", UIColor.secondarySystemGroupedBackgroundColor);
    self.nameLabel.text = entry.displayName;
    self.nameLabel.textColor = MFAutoForwardWeChatColor(@"labelColor", UIColor.labelColor);

    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:22.0 weight:UIImageSymbolWeightRegular];
    if (selected) {
        self.checkImageView.image = [UIImage systemImageNamed:@"checkmark.circle.fill" withConfiguration:symCfg];
        self.checkImageView.tintColor = MFAutoForwardWeChatGreen();
    } else {
        self.checkImageView.image = [UIImage systemImageNamed:@"circle" withConfiguration:symCfg];
        self.checkImageView.tintColor = MFAutoForwardWeChatColor(@"tertiaryLabelColor", UIColor.tertiaryLabelColor);
    }

    UIImage *syncAvatar = MFResolveSyncWeChatAvatar(entry.username);
    if (syncAvatar) {
        self.avatarImageView.image = syncAvatar;
    } else {
        self.avatarImageView.image = MFAvatarPlaceholderImage(entry.displayName, entry.username);
        NSString *expectedUsername = entry.username;
        __weak typeof(self) weakSelf = self;
        MFResolveWeChatAvatarForEntry(entry, ^(UIImage * _Nullable image) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !image) return;
            if ([strongSelf.representedUsername isEqualToString:expectedUsername]) {
                strongSelf.avatarImageView.image = image;
            }
        });
    }
}

@end

@interface MFWeChatFriendPickerViewController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) void (^onConfirm)(NSArray<NSDictionary<NSString *, NSString *> *> *selected);
@property (nonatomic, copy) NSArray<MFContactEntry *> *allFriends;
@property (nonatomic, copy) NSArray<NSString *> *sectionTitles;
@property (nonatomic, copy) NSArray<NSArray<MFContactEntry *> *> *sectionEntries;
@property (nonatomic, copy) NSArray<MFContactEntry *> *filteredFriends;
@property (nonatomic, assign) BOOL isSearching;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedUsernames;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIBarButtonItem *doneButtonItem;
@end

@implementation MFWeChatFriendPickerViewController

static NSString * const kMFContactPickerCellID = @"MFContactPickerCell";

- (instancetype)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _selectedUsernames = [NSMutableSet set];
    }
    return self;
}

- (void)applyTheme {
    UIColor *bg = MFAutoForwardWeChatColor(@"backgroundColor", UIColor.systemBackgroundColor);
    self.tableView.backgroundColor = bg;
    self.tableView.separatorColor = MFAutoForwardWeChatColor(@"seperatorColor", UIColor.separatorColor);
    self.tableView.sectionIndexColor = MFAutoForwardWeChatColor(@"secondaryLabelColor", UIColor.secondaryLabelColor);
    self.tableView.sectionIndexBackgroundColor = UIColor.clearColor;
}

- (void)updateDoneButtonTitle {
    NSUInteger count = self.selectedUsernames.count;
    self.doneButtonItem.title = count > 0
        ? [NSString stringWithFormat:@"完成(%lu)", (unsigned long)count]
        : @"完成";
}

- (void)buildIndexedSectionsFromFriends:(NSArray<MFContactEntry *> *)friends {
    UILocalizedIndexedCollation *collation = [UILocalizedIndexedCollation currentCollation];
    NSUInteger sectionCount = collation.sectionTitles.count;
    NSMutableArray<NSMutableArray<MFContactEntry *> *> *buckets = [NSMutableArray arrayWithCapacity:sectionCount];
    for (NSUInteger i = 0; i < sectionCount; i++) {
        [buckets addObject:[NSMutableArray array]];
    }
    for (MFContactEntry *entry in friends) {
        NSInteger idx = [collation sectionForObject:entry collationStringSelector:@selector(displayName)];
        if (idx >= 0 && (NSUInteger)idx < sectionCount) {
            [buckets[(NSUInteger)idx] addObject:entry];
        }
    }

    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSArray<MFContactEntry *> *> *sections = [NSMutableArray array];
    for (NSUInteger i = 0; i < sectionCount; i++) {
        if (buckets[i].count == 0) continue;
        NSArray<MFContactEntry *> *sorted = [collation sortedArrayFromArray:buckets[i]
                                                    collationStringSelector:@selector(displayName)];
        [titles addObject:collation.sectionTitles[i]];
        [sections addObject:sorted];
    }
    self.sectionTitles = titles;
    self.sectionEntries = sections;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"选择好友";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = 56.0;
    self.tableView.separatorInset = UIEdgeInsetsMake(0.0, 104.0, 0.0, 0.0);
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [self.tableView registerClass:MFContactPickerCell.class forCellReuseIdentifier:kMFContactPickerCellID];
    [self applyTheme];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"取消"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(onCancel)];
    self.doneButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                                           style:UIBarButtonItemStyleDone
                                                          target:self
                                                          action:@selector(onDone)];
    self.doneButtonItem.tintColor = MFAutoForwardWeChatGreen();
    self.navigationItem.rightBarButtonItem = self.doneButtonItem;

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"搜索好友备注或昵称";
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    for (NSDictionary<NSString *, NSString *> *t in MFAutoForwardTargets()) {
        NSString *u = t[@"username"];
        if (u.length > 0) [self.selectedUsernames addObject:u];
    }

    self.allFriends = @[];
    self.sectionTitles = @[];
    self.sectionEntries = @[];
    self.filteredFriends = @[];
    [self updateDoneButtonTitle];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<MFContactEntry *> *loaded = MFLoadAllWeChatFriends();
        UILocalizedIndexedCollation *collation = [UILocalizedIndexedCollation currentCollation];
        NSUInteger sectionCount = collation.sectionTitles.count;
        NSMutableArray<NSMutableArray<MFContactEntry *> *> *buckets = [NSMutableArray arrayWithCapacity:sectionCount];
        for (NSUInteger i = 0; i < sectionCount; i++) {
            [buckets addObject:[NSMutableArray array]];
        }
        for (MFContactEntry *entry in loaded) {
            NSInteger idx = [collation sectionForObject:entry collationStringSelector:@selector(displayName)];
            if (idx >= 0 && (NSUInteger)idx < sectionCount) {
                [buckets[(NSUInteger)idx] addObject:entry];
            }
        }
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        NSMutableArray<NSArray<MFContactEntry *> *> *sections = [NSMutableArray array];
        for (NSUInteger i = 0; i < sectionCount; i++) {
            if (buckets[i].count == 0) continue;
            NSArray<MFContactEntry *> *sorted = [collation sortedArrayFromArray:buckets[i]
                                                        collationStringSelector:@selector(displayName)];
            [titles addObject:collation.sectionTitles[i]];
            [sections addObject:sorted];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.allFriends = loaded;
            strongSelf.sectionTitles = titles;
            strongSelf.sectionEntries = sections;
            [strongSelf.tableView reloadData];
        });
    });
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (self.isViewLoaded && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyTheme];
        [self.tableView reloadData];
    }
}

- (void)onCancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)onDone {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *picked = [NSMutableArray array];
    NSMutableSet<NSString *> *added = [NSMutableSet set];
    for (MFContactEntry *f in self.allFriends) {
        if ([self.selectedUsernames containsObject:f.username]) {
            [picked addObject:@{@"username": f.username, @"displayName": f.displayName ?: f.username}];
            [added addObject:f.username];
        }
    }
    for (NSDictionary<NSString *, NSString *> *existing in MFAutoForwardTargets()) {
        NSString *u = existing[@"username"];
        if (u.length > 0 && [self.selectedUsernames containsObject:u] && ![added containsObject:u]) {
            [picked addObject:existing];
            [added addObject:u];
        }
    }
    void (^cb)(NSArray<NSDictionary<NSString *, NSString *> *> *) = self.onConfirm;
    [self dismissViewControllerAnimated:YES completion:^{
        if (cb) cb(picked);
    }];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *kw = [searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (kw.length == 0) {
        self.isSearching = NO;
        self.filteredFriends = @[];
    } else {
        self.isSearching = YES;
        NSMutableArray<MFContactEntry *> *hits = [NSMutableArray array];
        for (MFContactEntry *f in self.allFriends) {
            if ([f.displayName localizedCaseInsensitiveContainsString:kw] ||
                [f.username localizedCaseInsensitiveContainsString:kw]) {
                [hits addObject:f];
            }
        }
        self.filteredFriends = hits;
    }
    [self.tableView reloadData];
}

- (MFContactEntry * _Nullable)entryAtIndexPath:(NSIndexPath *)indexPath {
    if (self.isSearching) {
        if ((NSUInteger)indexPath.row < self.filteredFriends.count) {
            return self.filteredFriends[(NSUInteger)indexPath.row];
        }
        return nil;
    }
    if ((NSUInteger)indexPath.section < self.sectionEntries.count) {
        NSArray<MFContactEntry *> *rows = self.sectionEntries[(NSUInteger)indexPath.section];
        if ((NSUInteger)indexPath.row < rows.count) {
            return rows[(NSUInteger)indexPath.row];
        }
    }
    return nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    if (self.isSearching) return 1;
    return self.sectionEntries.count > 0 ? (NSInteger)self.sectionEntries.count : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (self.isSearching) {
        return self.filteredFriends.count > 0 ? (NSInteger)self.filteredFriends.count : 1;
    }
    if (self.sectionEntries.count == 0) return 1;
    return (NSInteger)self.sectionEntries[(NSUInteger)section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (self.isSearching || self.sectionTitles.count == 0) return nil;
    return self.sectionTitles[(NSUInteger)section];
}

- (NSArray<NSString *> *)sectionIndexTitlesForTableView:(UITableView *)tableView {
    if (self.isSearching || self.sectionTitles.count == 0) return nil;
    return self.sectionTitles;
}

- (NSInteger)tableView:(UITableView *)tableView sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)index {
    return index;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MFContactEntry *entry = [self entryAtIndexPath:indexPath];
    if (!entry) {
        UITableViewCell *emptyCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        emptyCell.backgroundColor = MFAutoForwardWeChatColor(@"cellBackgroundColor", UIColor.secondarySystemGroupedBackgroundColor);
        emptyCell.textLabel.text = self.allFriends.count == 0 ? @"正在加载微信好友…" : @"未找到匹配好友";
        emptyCell.textLabel.textColor = MFAutoForwardWeChatColor(@"secondaryLabelColor", UIColor.secondaryLabelColor);
        emptyCell.textLabel.textAlignment = NSTextAlignmentCenter;
        emptyCell.selectionStyle = UITableViewCellSelectionStyleNone;
        return emptyCell;
    }

    MFContactPickerCell *cell = [tableView dequeueReusableCellWithIdentifier:kMFContactPickerCellID forIndexPath:indexPath];
    BOOL selected = [self.selectedUsernames containsObject:entry.username];
    [cell configureWithEntry:entry selected:selected];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MFContactEntry *entry = [self entryAtIndexPath:indexPath];
    if (!entry) return;
    if ([self.selectedUsernames containsObject:entry.username]) {
        [self.selectedUsernames removeObject:entry.username];
    } else {
        [self.selectedUsernames addObject:entry.username];
    }
    [self updateDoneButtonTitle];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - Native MultiSelectContactsViewController Safe Host

static void MFSafeSetIntegerArg(id obj, NSString *selectorName, NSInteger value) {
    if (!obj || selectorName.length == 0) return;
    SEL sel = NSSelectorFromString(selectorName);
    @try {
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3) return;
        const char *a = [sig getArgumentTypeAtIndex:2];
        if (!a) return;
        char t = a[0];
        if (t == 'B') {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, sel, value != 0);
        } else if (t == 'c' || t == 'C') {
            ((void (*)(id, SEL, signed char))objc_msgSend)(obj, sel, (signed char)(value != 0));
        } else if (t == 'i' || t == 'I') {
            ((void (*)(id, SEL, int))objc_msgSend)(obj, sel, (int)value);
        } else if (t == 'q' || t == 'Q' || t == 'l' || t == 'L') {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(obj, sel, value);
        }
    } @catch (__unused NSException *e) {}
}

static NSDictionary<NSString *, NSString *> * _Nullable MFContactDictFromObject(id _Nullable contact, NSString * _Nullable selfUsername) {
    NSString *u = MFContactUsername(contact);
    if (!MFIsSelectableContactObject(contact, u, selfUsername)) return nil;
    NSString *name = MFContactDisplayName(contact, u) ?: u;
    return @{@"username": u, @"displayName": name};
}

@interface MFNativePickerNavigationController : UINavigationController
- (void)sanitizeOverlappingTitleForViewController:(UIViewController * _Nullable)vc;
@end

@implementation MFNativePickerNavigationController

- (void)sanitizeOverlappingTitleForViewController:(UIViewController * _Nullable)vc {
    if (!vc) return;
    if (vc.navigationItem.titleView && vc.navigationItem.title.length > 0) {
        vc.navigationItem.title = nil;
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self sanitizeOverlappingTitleForViewController:self.topViewController];
}

- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    if (self.viewControllers.count <= 1) {
        [self dismissViewControllerAnimated:animated completion:nil];
        return nil;
    }
    return [super popViewControllerAnimated:animated];
}

- (NSArray<UIViewController *> *)popToRootViewControllerAnimated:(BOOL)animated {
    if (self.viewControllers.count <= 1) {
        [self dismissViewControllerAnimated:animated completion:nil];
        return nil;
    }
    return [super popToRootViewControllerAnimated:animated];
}

@end

#pragma mark - Watched Friends Management Page

@interface MFAutoForwardTargetsViewController : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *targets;
@property (nonatomic, weak, nullable) UIViewController *activeNativePicker;
@end

@implementation MFAutoForwardTargetsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)applyTheme {
    self.tableView.backgroundColor = MFAutoForwardWeChatColor(@"backgroundColor", UIColor.systemGroupedBackgroundColor);
    self.tableView.separatorColor = MFAutoForwardWeChatColor(@"seperatorColor", UIColor.separatorColor);
}

- (void)reloadTargets {
    self.targets = MFAutoForwardTargets();
    if (self.targets.count > 0) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                                  style:UIBarButtonItemStylePlain
                                                                                 target:self
                                                                                 action:@selector(onClearAll)];
    } else {
        self.navigationItem.rightBarButtonItem = nil;
    }
    [self.tableView reloadData];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"跟转好友";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 50;
    [self applyTheme];
    [self reloadTargets];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self applyTheme];
    [self reloadTargets];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (self.isViewLoaded && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyTheme];
        [self.tableView reloadData];
    }
}

- (void)onClearAll {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空跟转好友"
                                                                   message:@"清空后将停止自动转发这些好友的新动态。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(__unused UIAlertAction *action) {
        MFSetAutoForwardTargets(@[]);
        MFAutoForwardRefreshSchedule();
        [self reloadTargets];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)dismissActiveNativePickerWithCompletion:(void (^ _Nullable)(void))completion {
    UIViewController *presented = self.presentedViewController ?: self.activeNativePicker;
    self.activeNativePicker = nil;
    if (presented && !presented.isBeingDismissed) {
        [presented dismissViewControllerAnimated:YES completion:completion];
    } else if (completion) {
        completion();
    }
}

- (void)presentWeChatFriendPicker {
    if (self.presentedViewController || self.activeNativePicker) return;

    Class pickerCls = NSClassFromString(@"MultiSelectContactsViewController");
    UIViewController *pickerVC = nil;
    if (pickerCls && [pickerCls isSubclassOfClass:UIViewController.class]) {
        @try {
            pickerVC = [[pickerCls alloc] init];
        } @catch (__unused NSException *e) {
            pickerVC = nil;
        }
    }

    if (pickerVC) {
        MFSafeSetValue(pickerVC, @"setM_delegate:", self);
        MFSafeSetValue(pickerVC, @"setDelegate:", self);
        MFSafeSetIntegerArg(pickerVC, @"setM_uiScene:", 1);
        MFSafeSetIntegerArg(pickerVC, @"setM_bShowRadarCreateRoom:", 0);
        MFSafeSetIntegerArg(pickerVC, @"setM_bShowHistoryGroup:", 0);
        MFSafeSetIntegerArg(pickerVC, @"setM_bMultiSelect:", 1);
        MFSafeSetIntegerArg(pickerVC, @"setM_bKeepCurViewAfterSelect:", 0);

        MFNativePickerNavigationController *nav = [[MFNativePickerNavigationController alloc] initWithRootViewController:pickerVC];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        self.activeNativePicker = nav;
        MFDiagnosticLog(@"AutoForward presenting native MultiSelectContactsViewController in isolated nav");
        __weak MFNativePickerNavigationController *weakNav = nav;
        __weak UIViewController *weakPicker = pickerVC;
        [self presentViewController:nav animated:YES completion:^{
            [weakNav sanitizeOverlappingTitleForViewController:weakPicker];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakNav sanitizeOverlappingTitleForViewController:weakPicker];
        });
        return;
    }

    MFWeChatFriendPickerViewController *picker = [[MFWeChatFriendPickerViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    picker.onConfirm = ^(NSArray<NSDictionary<NSString *, NSString *> *> *selected) {
        MFSetAutoForwardTargets(selected);
        MFAutoForwardRefreshSchedule();
        MFDiagnosticLog(@"AutoForward updated targets from fallback picker (total=%lu)",
                        (unsigned long)selected.count);
        [weakSelf reloadTargets];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    MFDiagnosticLog(@"AutoForward presenting async fallback friend picker");
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)handleNativePickedContacts:(NSArray * _Nullable)contacts {
    NSString *selfUsername = MFGetSelfUsername();
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *picked = [NSMutableArray array];
    for (id obj in contacts) {
        NSDictionary<NSString *, NSString *> *dict = MFContactDictFromObject(obj, selfUsername);
        if (dict) [picked addObject:dict];
    }
    if (picked.count > 0) {
        MFAutoForwardAddTargets(picked);
        MFAutoForwardRefreshSchedule();
        MFDiagnosticLog(@"AutoForward added %lu friend(s) from native picker (total=%lu)",
                        (unsigned long)picked.count,
                        (unsigned long)MFAutoForwardTargets().count);
    }
    __weak typeof(self) weakSelf = self;
    [self dismissActiveNativePickerWithCompletion:^{
        [weakSelf reloadTargets];
    }];
}

// Native MultiSelectContactsViewControllerDelegate callbacks
- (void)onMultiSelectContactReturn:(NSArray *)contacts {
    [self handleNativePickedContacts:contacts];
}

- (void)onMultiSelectContactReturn:(NSArray *)contacts selectContactFromGroup:(__unused id)group type:(__unused unsigned int)type {
    [self handleNativePickedContacts:contacts];
}

- (void)onMultiSelectContactCancelForSns {
    MFDiagnosticLog(@"AutoForward native picker cancelled (Sns)");
    [self dismissActiveNativePickerWithCompletion:nil];
}

- (void)onMultiSelectContactViewControllerCancel {
    MFDiagnosticLog(@"AutoForward native picker cancelled");
    [self dismissActiveNativePickerWithCompletion:nil];
}

- (void)onCancelBack:(__unused id)sender {
    MFDiagnosticLog(@"AutoForward native picker onCancelBack");
    [self dismissActiveNativePickerWithCompletion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    return self.targets.count > 0 ? (NSInteger)self.targets.count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 1) {
        return self.targets.count > 0
            ? [NSString stringWithFormat:@"已选好友（%lu 人）", (unsigned long)self.targets.count]
            : @"已选好友";
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"开启“自动转圈”后，微信在前台会自动检测这些好友新发的朋友圈（图文、视频、纯文字、链接与视频号）并静默发表，不会重复转发历史动态。左滑好友可移除。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = MFAutoForwardWeChatColor(@"cellBackgroundColor", UIColor.secondarySystemGroupedBackgroundColor);
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];

    if (indexPath.section == 0) {
        cell.textLabel.text = @"选择微信好友";
        cell.textLabel.textColor = MFAutoForwardWeChatGreen();
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    if (self.targets.count == 0) {
        cell.textLabel.text = @"暂未选择好友";
        cell.textLabel.textColor = MFAutoForwardWeChatColor(@"secondaryLabelColor", UIColor.secondaryLabelColor);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSDictionary<NSString *, NSString *> *target = self.targets[(NSUInteger)indexPath.row];
    cell.textLabel.text = target[@"displayName"] ?: target[@"username"];
    cell.textLabel.textColor = MFAutoForwardWeChatColor(@"labelColor", UIColor.labelColor);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 0) {
        [self presentWeChatFriendPicker];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 1 && self.targets.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 1 && (NSUInteger)indexPath.row < self.targets.count) {
        NSString *u = self.targets[(NSUInteger)indexPath.row][@"username"];
        if (u.length > 0) {
            MFAutoForwardRemoveTargetUsername(u);
            MFAutoForwardRefreshSchedule();
            [self reloadTargets];
        }
    }
}

@end

UIViewController *MFCreateAutoForwardTargetsViewController(void) {
    return [[MFAutoForwardTargetsViewController alloc] init];
}

#pragma mark - Auto-Forward Foreground Periodic Scheduler (Option B)

static const NSTimeInterval kMFAutoForwardPollInterval = 60.0;
static const NSTimeInterval kMFAutoForwardCooldownInterval = 15.0;
static const NSTimeInterval kMFAutoForwardBusyRetryInterval = 5.0;

static NSString *MFExtractItemIDFromDataItem(id dataItem) {
    for (NSString *sel in @[@"tid", @"m_tid", @"itemID", @"m_nsTid"]) {
        NSString *v = MFSafeString(dataItem, sel);
        if (v.length > 0) return v;
    }
    return @"";
}

static NSString *MFExtractAuthorFromDataItem(id dataItem) {
    for (NSString *sel in @[@"username", @"m_nsUsername", @"nsUsername", @"userName", @"m_nsUsrName"]) {
        NSString *v = MFSafeString(dataItem, sel);
        if (v.length > 0) return v;
    }
    return @"";
}

static NSTimeInterval MFExtractCreateTimeFromDataItem(id dataItem) {
    for (NSString *sel in @[@"createtime", @"createTime", @"m_createtime", @"m_uiCreateTime"]) {
        NSInteger v = MFSafeInteger(dataItem, sel, 0);
        if (v > 0) return (NSTimeInterval)v;
    }
    return 0;
}

static BOOL MFInvokeNoArgRefreshSelector(id target, NSString *selName) {
    if (!target || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2) return NO;
        const char *ret = sig.methodReturnType;
        if (!ret) return NO;
        if (ret[0] == 'v') {
            ((void (*)(id, SEL))objc_msgSend)(target, sel);
            return YES;
        } else if (ret[0] == 'B' || ret[0] == 'c' || ret[0] == 'i' || ret[0] == 'I' || ret[0] == 'q' || ret[0] == 'Q') {
            (void)((long long (*)(id, SEL))objc_msgSend)(target, sel);
            return YES;
        }
    } @catch (__unused NSException *e) {}
    return NO;
}

static NSInteger MFInvokeCountSelector(id target, NSString *selName) {
    if (!target || selName.length == 0) return -1;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2 || !sig.methodReturnType) return -1;
        char r = sig.methodReturnType[0];
        if (r == 'q' || r == 'l') return (NSInteger)((long long (*)(id, SEL))objc_msgSend)(target, sel);
        if (r == 'Q' || r == 'L') return (NSInteger)((unsigned long long (*)(id, SEL))objc_msgSend)(target, sel);
        if (r == 'i') return (NSInteger)((int (*)(id, SEL))objc_msgSend)(target, sel);
        if (r == 'I') return (NSInteger)((unsigned int (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (__unused NSException *e) {}
    return -1;
}

static id _Nullable MFInvokeItemAtIndexSelector(id target, NSString *selName, NSUInteger idx) {
    if (!target || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3 || !sig.methodReturnType || sig.methodReturnType[0] != '@') return nil;
        const char *a = [sig getArgumentTypeAtIndex:2];
        if (!a) return nil;
        if (a[0] == 'i') return ((id (*)(id, SEL, int))objc_msgSend)(target, sel, (int)idx);
        if (a[0] == 'I') return ((id (*)(id, SEL, unsigned int))objc_msgSend)(target, sel, (unsigned int)idx);
        return ((id (*)(id, SEL, NSUInteger))objc_msgSend)(target, sel, idx);
    } @catch (__unused NSException *e) {}
    return nil;
}

static BOOL MFInvokeOneIntRefreshSelector(id target, NSString *selName, NSInteger argVal) {
    if (!target || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3) return NO;
        const char *a = [sig getArgumentTypeAtIndex:2];
        if (!a) return NO;
        char t = a[0];
        if (t == 'B') {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(target, sel, argVal != 0);
            return YES;
        } else if (t == 'c' || t == 'C') {
            ((void (*)(id, SEL, signed char))objc_msgSend)(target, sel, (signed char)(argVal != 0));
            return YES;
        } else if (t == 'i' || t == 'I') {
            ((void (*)(id, SEL, int))objc_msgSend)(target, sel, (int)argVal);
            return YES;
        } else if (t == 'q' || t == 'Q' || t == 'l' || t == 'L') {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, argVal);
            return YES;
        }
    } @catch (__unused NSException *e) {}
    return NO;
}

static BOOL MFInvokeOneObjectArgRefreshSelector(id target, NSString *selName, id arg) {
    if (!target || !arg || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3 || !sig.methodReturnType) return NO;
        const char *a = [sig getArgumentTypeAtIndex:2];
        if (!a || a[0] != '@') return NO;
        char r = sig.methodReturnType[0];
        if (r == 'v') {
            ((void (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
            return YES;
        } else if (r == 'B' || r == 'c' || r == 'i' || r == 'I' || r == 'q' || r == 'Q' || r == 'l' || r == 'L') {
            (void)((long long (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
            return YES;
        } else if (r == '@') {
            (void)((id (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
            return YES;
        }
    } @catch (__unused NSException *e) {}
    return NO;
}

static id _Nullable MFInvokeOneObjectArgReturningObject(id target, NSString *selName, id arg) {
    if (!target || !arg || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 3 || !sig.methodReturnType || sig.methodReturnType[0] != '@') return nil;
        const char *a = [sig getArgumentTypeAtIndex:2];
        if (!a || a[0] != '@') return nil;
        return ((id (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
    } @catch (__unused NSException *e) {}
    return nil;
}

static NSArray * _Nullable MFInvokeFetchCachedDataItemsForUsername(id tlMgr, NSString *username, unsigned int maxCount) {
    if (!tlMgr || username.length == 0) return nil;
    SEL sel = NSSelectorFromString(@"fetchCachedDataItemsForUsername:withMaxCount:");
    @try {
        NSMethodSignature *sig = [tlMgr methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 4 || !sig.methodReturnType || sig.methodReturnType[0] != '@') return nil;
        const char *a1 = [sig getArgumentTypeAtIndex:2];
        const char *a2 = [sig getArgumentTypeAtIndex:3];
        if (!a1 || a1[0] != '@' || !a2) return nil;
        id res = nil;
        if (a2[0] == 'I' || a2[0] == 'i') {
            res = ((id (*)(id, SEL, id, unsigned int))objc_msgSend)(tlMgr, sel, username, maxCount);
        } else {
            res = ((id (*)(id, SEL, id, NSUInteger))objc_msgSend)(tlMgr, sel, username, (NSUInteger)maxCount);
        }
        return [res isKindOfClass:NSArray.class] ? (NSArray *)res : nil;
    } @catch (__unused NSException *e) {}
    return nil;
}

static id _Nullable MFGetObjectIvarNamed(id _Nullable obj, const char *ivarName) {
    if (!obj || !ivarName) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(obj), ivarName);
    if (!iv) return nil;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || enc[0] != '@') return nil;
    @try {
        return object_getIvar(obj, iv);
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static id _Nullable MFGetWCTimeLineMgr(id _Nullable facade) {
    id mgr = MFGetMMService(@"WCTimelineMgr") ?: MFGetMMService(@"WCTimeLineMgr");
    if (mgr) return mgr;
    if (facade) {
        for (NSString *selName in @[@"timelineMgr", @"getTimelineMgr", @"m_timelineMgr", @"m_oTimelineMgr"]) {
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
        for (NSString *ivarName in @[@"m_timelineMgr", @"_m_timelineMgr", @"_timelineMgr", @"m_oTimelineMgr"]) {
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

static NSString *MFCollectTimelineSelectorsForClass(Class _Nullable cls, BOOL allMethods) {
    if (!cls) return @"(nil)";
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    Class cur = cls;
    NSUInteger maxHits = allMethods ? 60 : 36;
    while (cur && cur != NSObject.class && hits.count < maxHits) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(cur, &count);
        for (unsigned int i = 0; i < count && hits.count < maxHits; i++) {
            const char *name = sel_getName(method_getName(methods[i]));
            if (!name) continue;
            if (!allMethods) {
                if (strstr(name, "LLComment") || strstr(name, "LLDelete") || strstr(name, "Height") ||
                    strstr(name, "Layout") || strstr(name, "layout") || strstr(name, "log") ||
                    strstr(name, "Cache") || strstr(name, "Detail")) {
                    continue;
                }
                if (!(strstr(name, "update") || strstr(name, "Update") || strstr(name, "Head") ||
                      strstr(name, "Count") || strstr(name, "Index") || strstr(name, "Data") ||
                      strstr(name, "Timeline") || strstr(name, "timeline") || strstr(name, "Changed"))) {
                    continue;
                }
            }
            unsigned int argc = method_getNumberOfArguments(methods[i]);
            NSString *s = [NSString stringWithFormat:@"%s(%u)", name, argc > 2 ? argc - 2 : 0];
            if (s && ![hits containsObject:s]) [hits addObject:s];
        }
        if (methods) free(methods);
        cur = class_getSuperclass(cur);
    }
    return hits.count > 0 ? [hits componentsJoinedByString:@", "] : @"(none)";
}

static NSString *MFCollectObjectIvarsForClass(Class _Nullable cls) {
    if (!cls) return @"(nil)";
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList(cls, &count);
    for (unsigned int i = 0; i < count && hits.count < 30; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *enc = ivar_getTypeEncoding(ivars[i]);
        if (name && enc && enc[0] == '@') {
            [hits addObject:[NSString stringWithUTF8String:name]];
        }
    }
    if (ivars) free(ivars);
    return hits.count > 0 ? [hits componentsJoinedByString:@", "] : @"(none)";
}

static void MFLogTimelineDiscoveryOnce(id _Nullable facade, id _Nullable tlMgr) {
    static BOOL logged = NO;
    if (logged) return;
    logged = YES;
    Class tlCls = tlMgr ? object_getClass(tlMgr) : (NSClassFromString(@"WCTimelineMgr") ?: NSClassFromString(@"WCTimeLineMgr"));
    MFDiagnosticLog(@"AutoForward discovery: facade=%@ tlMgr=%@",
                    facade ? NSStringFromClass(object_getClass(facade)) : @"nil",
                    tlCls ? NSStringFromClass(tlCls) : @"nil");
    MFDiagnosticLog(@"WCTimelineMgr ivars: %@", MFCollectObjectIvarsForClass(tlCls));
    MFDiagnosticLog(@"WCTimelineMgr selectors: %@", MFCollectTimelineSelectorsForClass(tlCls, YES));
    MFDiagnosticLog(@"WCFacade core timeline selectors: %@", MFCollectTimelineSelectorsForClass(NSClassFromString(@"WCFacade"), NO));
}

@interface MFAutoForwardScheduler : NSObject
@property (nonatomic, strong, nullable) NSTimer *pollTimer;
@property (nonatomic, strong) NSMutableArray *pendingItems;
@property (nonatomic, strong) NSMutableSet<NSString *> *queuedIDs;
@property (nonatomic, assign) BOOL isProcessing;
@property (nonatomic, assign) NSTimeInterval lastPublishAt;
@property (nonatomic, assign) BOOL observersRegistered;
@property (nonatomic, assign) NSUInteger homepagePollCursor;
+ (instancetype)shared;
- (void)refreshSchedule;
- (void)inspectDataItem:(id _Nullable)dataItem;
@end

@implementation MFAutoForwardScheduler

+ (instancetype)shared {
    static MFAutoForwardScheduler *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _pendingItems = [NSMutableArray array];
        _queuedIDs = [NSMutableSet set];
    }
    return self;
}

- (void)ensureObservers {
    if (self.observersRegistered) return;
    self.observersRegistered = YES;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(onAppDidBecomeActive)
                                               name:UIApplicationDidBecomeActiveNotification
                                             object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(onAppWillResignActive)
                                               name:UIApplicationWillResignActiveNotification
                                             object:nil];
}

- (void)stopTimer {
    if (self.pollTimer) {
        [self.pollTimer invalidate];
        self.pollTimer = nil;
    }
}

- (void)startTimerIfNeeded {
    if (self.pollTimer) return;
    if (!MFIsAutoForwardEnabled() || MFAutoForwardTargets().count == 0) return;
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:kMFAutoForwardPollInterval
                                                      target:self
                                                    selector:@selector(onPollTimerFired)
                                                    userInfo:nil
                                                     repeats:YES];
    self.pollTimer.tolerance = 5.0;
}

- (void)refreshSchedule {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self ensureObservers];
        BOOL active = MFIsAutoForwardEnabled() && MFAutoForwardTargets().count > 0;
        if (!active) {
            [self stopTimer];
            [self.pendingItems removeAllObjects];
            [self.queuedIDs removeAllObjects];
            return;
        }
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
            [self startTimerIfNeeded];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self triggerSilentTimelineRefreshAndScan];
            });
        }
    });
}

- (void)onAppDidBecomeActive {
    if (!MFIsAutoForwardEnabled() || MFAutoForwardTargets().count == 0) {
        [self stopTimer];
        return;
    }
    [self startTimerIfNeeded];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self triggerSilentTimelineRefreshAndScan];
    });
}

- (void)onAppWillResignActive {
    [self stopTimer];
}

- (void)onPollTimerFired {
    [self triggerSilentTimelineRefreshAndScan];
}

- (void)triggerSilentTimelineRefreshAndScan {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    if (!MFIsAutoForwardEnabled() || MFAutoForwardTargets().count == 0) {
        [self stopTimer];
        return;
    }

    id facade = MFGetWCFacadeService();
    id tlMgr = MFGetWCTimeLineMgr(facade);
    BOOL refreshed = NO;
    NSArray<NSString *> *refreshSels = @[
        @"updateTimelineHead",
        @"updateDataHead",
        @"tryUpdateDataHead",
        @"updateTimelineHeadWithFirstPage",
        @"updateDataHeadWithPrePage",
        @"beginUpdateTimelineHead",
        @"getTimelineHead",
        @"refreshTimelineHead"
    ];
    NSArray *targets = (tlMgr && facade ? @[tlMgr, facade] : (tlMgr ? @[tlMgr] : (facade ? @[facade] : @[])));
    static BOOL loggedRefreshHit = NO;
    for (id target in targets) {
        for (NSString *sel in refreshSels) {
            if (MFInvokeNoArgRefreshSelector(target, sel)) {
                refreshed = YES;
                if (!loggedRefreshHit) {
                    loggedRefreshHit = YES;
                    MFDiagnosticLog(@"AutoForward refresh hit %@ on %@", sel, NSStringFromClass(object_getClass(target)));
                }
                break;
            }
        }
        if (refreshed) break;
    }
    if (!refreshed) {
        NSArray<NSString *> *oneArgRefreshSels = @[
            @"updateDataHead:",
            @"updateTimelineHead:",
            @"updateDataHeadWithScene:",
            @"updateTimelineHeadWithScene:",
            @"tryUpdateDataHead:",
            @"beginUpdateDataHead:"
        ];
        for (id target in targets) {
            for (NSString *sel in oneArgRefreshSels) {
                if (MFInvokeOneIntRefreshSelector(target, sel, 0)) {
                    refreshed = YES;
                    if (!loggedRefreshHit) {
                        loggedRefreshHit = YES;
                        MFDiagnosticLog(@"AutoForward refresh(1-arg) hit %@ on %@", sel, NSStringFromClass(object_getClass(target)));
                    }
                    break;
                }
            }
            if (refreshed) break;
        }
    }
    if (!refreshed) {
        MFLogTimelineDiscoveryOnce(facade, tlMgr);
    }

    // Silently refresh watched friends' personal Moments albums so folded (微商折叠) posts are never missed.
    if (facade) {
        NSArray<NSDictionary<NSString *, NSString *> *> *watched = MFAutoForwardTargets();
        NSUInteger total = watched.count;
        NSUInteger batch = MIN(total, (NSUInteger)5);
        static BOOL loggedHomepageRefresh = NO;
        for (NSUInteger i = 0; i < batch; i++) {
            NSUInteger idx = (self.homepagePollCursor + i) % total;
            NSString *u = watched[idx][@"username"];
            if (u.length == 0) continue;
            if (MFInvokeOneObjectArgRefreshSelector(facade, @"updateHomePageHead:", u)) {
                if (!loggedHomepageRefresh) {
                    loggedHomepageRefresh = YES;
                    MFDiagnosticLog(@"AutoForward homepage refresh hit updateHomePageHead: for %@", u);
                }
            }
        }
        if (total > 0) {
            self.homepagePollCursor = (self.homepagePollCursor + batch) % total;
        }
    }

    [self scanCachedTimelineItems];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self scanCachedTimelineItems];
    });
}

- (NSUInteger)inspectCandidateCollection:(id _Nullable)obj maxItems:(NSUInteger)maxItems {
    if (!obj) return 0;
    NSUInteger inspected = 0;
    if ([obj isKindOfClass:NSArray.class]) {
        NSArray *items = (NSArray *)obj;
        NSUInteger limit = MIN(items.count, maxItems);
        for (NSUInteger i = 0; i < limit; i++) {
            id item = items[i];
            if (MFIsWCDataItem(item)) {
                [self inspectDataItem:item];
                inspected++;
            }
        }
    } else if ([obj isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)obj;
        for (id val in dict.allValues) {
            if (inspected >= maxItems) break;
            if (MFIsWCDataItem(val)) {
                [self inspectDataItem:val];
                inspected++;
            } else if ([val isKindOfClass:NSArray.class]) {
                inspected += [self inspectCandidateCollection:val maxItems:(maxItems - inspected)];
            }
        }
    }
    return inspected;
}

- (BOOL)scanItemsFromSource:(id _Nullable)source {
    if (!source) return NO;
    static BOOL loggedScanHit = NO;
    NSInteger count = -1;
    for (NSString *cSel in @[@"getTimelineDataItemCount", @"getTimelineDataCount", @"getCountOfDataItem", @"getDataCount", @"countOfDataItem", @"dataCount"]) {
        count = MFInvokeCountSelector(source, cSel);
        if (count >= 0) break;
    }
    if (count > 0) {
        NSUInteger limit = (NSUInteger)MIN(count, 40);
        NSUInteger inspected = 0;
        for (NSUInteger i = 0; i < limit; i++) {
            id item = MFInvokeItemAtIndexSelector(source, @"getTimelineDataItemOfIndex:", i);
            if (!item) item = MFInvokeItemAtIndexSelector(source, @"getTimelineDataItemAtIndex:", i);
            if (!item) item = MFInvokeItemAtIndexSelector(source, @"getDataItemOfIndex:", i);
            if (!item) item = MFInvokeItemAtIndexSelector(source, @"getDataItemAtIndex:", i);
            if (item) {
                inspected++;
                [self inspectDataItem:item];
            }
        }
        if (inspected > 0) {
            if (!loggedScanHit) {
                loggedScanHit = YES;
                MFDiagnosticLog(@"AutoForward scanned %lu item(s) via count/index on %@",
                                (unsigned long)inspected, NSStringFromClass(object_getClass(source)));
            }
            return YES;
        }
    }

    for (NSString *arrSel in @[@"timelineDataItems", @"getAllTimelineDataItems", @"getAllDataItem", @"m_arrData", @"dataList", @"dataItems"]) {
        id res = MFSafeValue(source, arrSel);
        NSUInteger inspected = [self inspectCandidateCollection:res maxItems:40];
        if (inspected > 0) {
            if (!loggedScanHit) {
                loggedScanHit = YES;
                MFDiagnosticLog(@"AutoForward scanned %lu item(s) via %@ on %@",
                                (unsigned long)inspected, arrSel, NSStringFromClass(object_getClass(source)));
            }
            return YES;
        }
    }

    Class cls = object_getClass(source);
    unsigned int ivCount = 0;
    Ivar *ivars = class_copyIvarList(cls, &ivCount);
    BOOL foundByIvar = NO;
    for (unsigned int i = 0; i < ivCount; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *enc = ivar_getTypeEncoding(ivars[i]);
        if (!name || !enc || enc[0] != '@') continue;
        if (strstr(name, "delegate") || strstr(name, "Delegate") || strstr(name, "weak") || strstr(name, "Weak")) continue;
        @try {
            id res = object_getIvar(source, ivars[i]);
            NSUInteger inspected = [self inspectCandidateCollection:res maxItems:40];
            if (inspected > 0) {
                if (!loggedScanHit) {
                    loggedScanHit = YES;
                    MFDiagnosticLog(@"AutoForward scanned %lu item(s) via ivar %s on %@",
                                    (unsigned long)inspected, name, NSStringFromClass(cls));
                }
                foundByIvar = YES;
            }
        } @catch (__unused NSException *e) {}
    }
    if (ivars) free(ivars);
    return foundByIvar;
}

- (void)scanTargetHomepagesAndFoldedCachesWithFacade:(id _Nullable)facade tlMgr:(id _Nullable)tlMgr {
    if (tlMgr) {
        id feedsMgr = MFGetObjectIvarNamed(tlMgr, "_microMerchantFeedsMgr");
        if (feedsMgr) [self scanItemsFromSource:feedsMgr];
        id foldMgr = MFGetObjectIvarNamed(tlMgr, "_microMerchantFoldMgr");
        if (foldMgr) [self scanItemsFromSource:foldMgr];
    }

    NSArray<NSDictionary<NSString *, NSString *> *> *watched = MFAutoForwardTargets();
    static BOOL loggedHomepageHit = NO;
    static BOOL loggedUserCacheHit = NO;
    for (NSDictionary<NSString *, NSString *> *entry in watched) {
        NSString *u = entry[@"username"];
        if (u.length == 0) continue;
        if (facade) {
            id hpData = MFInvokeOneObjectArgReturningObject(facade, @"getHomepageData:", u);
            NSUInteger hpCount = [self inspectCandidateCollection:hpData maxItems:20];
            if (hpCount == 0 && hpData && ![hpData isKindOfClass:NSArray.class]) {
                [self scanItemsFromSource:hpData];
            }
            if (hpCount > 0 && !loggedHomepageHit) {
                loggedHomepageHit = YES;
                MFDiagnosticLog(@"AutoForward homepage scan hit %lu item(s) for %@", (unsigned long)hpCount, u);
            }
        }
        if (tlMgr) {
            NSArray *cached = MFInvokeFetchCachedDataItemsForUsername(tlMgr, u, 20);
            NSUInteger cCount = [self inspectCandidateCollection:cached maxItems:20];
            if (cCount > 0 && !loggedUserCacheHit) {
                loggedUserCacheHit = YES;
                MFDiagnosticLog(@"AutoForward userCache scan hit %lu item(s) for %@", (unsigned long)cCount, u);
            }
        }
    }
}

- (void)scanCachedTimelineItems {
    if (!MFIsAutoForwardEnabled() || MFAutoForwardTargets().count == 0) return;
    id facade = MFGetWCFacadeService();
    id tlMgr = MFGetWCTimeLineMgr(facade);
    BOOL scannedTL = [self scanItemsFromSource:tlMgr];
    [self scanTargetHomepagesAndFoldedCachesWithFacade:facade tlMgr:tlMgr];
    if (!scannedTL) {
        if (![self scanItemsFromSource:facade]) {
            MFLogTimelineDiscoveryOnce(facade, tlMgr);
        }
    }
}

- (void)inspectDataItem:(id _Nullable)dataItem {
    if (!dataItem || !MFIsAutoForwardEnabled() || MFAutoForwardTargets().count == 0) return;
    NSString *itemID = MFExtractItemIDFromDataItem(dataItem);
    NSString *author = MFExtractAuthorFromDataItem(dataItem);
    if (itemID.length == 0 || author.length == 0) return;
    if ([self.queuedIDs containsObject:itemID]) return;

    NSTimeInterval createTime = MFExtractCreateTimeFromDataItem(dataItem);
    NSString *selfUsername = MFGetSelfUsername();
    if (!MFAutoForwardShouldForwardItem(itemID, author, selfUsername, createTime)) {
        if (MFAutoForwardDisplayNameForUsername(author) != nil && !MFAutoForwardHasForwardedItemID(itemID)) {
            MFDiagnosticLog(@"AutoForward skipped target item=%@ author=%@ createTime=%.0f since=%.0f",
                            itemID, author, createTime, MFAutoForwardEnabledSince());
        }
        return;
    }

    [self.queuedIDs addObject:itemID];
    [self.pendingItems addObject:dataItem];
    MFDiagnosticLog(@"AutoForward enqueued item=%@ author=%@ createTime=%.0f queue=%lu",
                    itemID, author, createTime, (unsigned long)self.pendingItems.count);
    [self processNextIfReady];
}

- (void)processNextIfReady {
    if (self.isProcessing || self.pendingItems.count == 0) return;
    if (!MFIsAutoForwardEnabled() || MFAutoForwardTargets().count == 0) {
        [self.pendingItems removeAllObjects];
        [self.queuedIDs removeAllObjects];
        return;
    }
    if (gMFPresentingCompose) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMFAutoForwardBusyRetryInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self processNextIfReady];
        });
        return;
    }

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (self.lastPublishAt > 0 && (now - self.lastPublishAt) < kMFAutoForwardCooldownInterval) {
        NSTimeInterval delay = (kMFAutoForwardCooldownInterval - (now - self.lastPublishAt)) + 0.2;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self processNextIfReady];
        });
        return;
    }

    if (self.pendingItems.count > 1) {
        [self.pendingItems sortUsingComparator:^NSComparisonResult(id a, id b) {
            NSTimeInterval ta = MFExtractCreateTimeFromDataItem(a);
            NSTimeInterval tb = MFExtractCreateTimeFromDataItem(b);
            if (ta < tb) return NSOrderedAscending;
            if (ta > tb) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    }

    id dataItem = self.pendingItems.firstObject;
    [self.pendingItems removeObjectAtIndex:0];
    NSString *itemID = MFExtractItemIDFromDataItem(dataItem);
    NSString *author = MFExtractAuthorFromDataItem(dataItem);
    if (itemID.length == 0 || MFAutoForwardHasForwardedItemID(itemID)) {
        if (itemID.length > 0) [self.queuedIDs removeObject:itemID];
        [self processNextIfReady];
        return;
    }

    NSString *authorName = MFAutoForwardDisplayNameForUsername(author) ?: author;
    self.isProcessing = YES;
    MFDiagnosticLog(@"AutoForward starting silent publish item=%@ author=%@", itemID, authorName);

    __weak typeof(self) weakSelf = self;
    BOOL started = MFStartForwardFlowInternal(dataItem, YES, YES, authorName, ^(BOOL succeeded) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (succeeded) {
            MFAutoForwardMarkForwardedItemID(itemID);
            strongSelf.lastPublishAt = NSDate.date.timeIntervalSince1970;
            MFDiagnosticLog(@"AutoForward succeeded item=%@ author=%@", itemID, authorName);
        } else {
            MFDiagnosticLog(@"AutoForward failed item=%@ author=%@", itemID, authorName);
        }
        [strongSelf.queuedIDs removeObject:itemID];
        strongSelf.isProcessing = NO;
        if (strongSelf.pendingItems.count > 0) {
            NSTimeInterval nextDelay = succeeded ? kMFAutoForwardCooldownInterval : kMFAutoForwardBusyRetryInterval;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(nextDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf processNextIfReady];
            });
        }
    });

    if (!started) {
        self.isProcessing = NO;
        [self.queuedIDs removeObject:itemID];
        if (self.pendingItems.count > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMFAutoForwardBusyRetryInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self processNextIfReady];
            });
        }
    }
}

@end

static void MFAutoForwardInspectLiveDataItem(id _Nullable dataItem) {
    if (!dataItem) return;
    if (NSThread.isMainThread) {
        [[MFAutoForwardScheduler shared] inspectDataItem:dataItem];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[MFAutoForwardScheduler shared] inspectDataItem:dataItem];
        });
    }
}

static BOOL MFSwizzleDataItemSetter(Class cls, NSString *selName) {
    if (!cls || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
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
        if (dataItem) {
            MFAutoForwardInspectLiveDataItem(dataItem);
        }
    });
    class_replaceMethod(cls, sel, newIMP, method_getTypeEncoding(m));
    return YES;
}

static BOOL MFSwizzleTimelineDataChanged(Class cls, NSString *selName) {
    if (!cls || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
    if (!MFIsConcreteInstanceMethod(cls, sel)) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 5) return NO;
    char *ret = method_copyReturnType(m);
    char *a1 = method_copyArgumentType(m, 2);
    char *a2 = method_copyArgumentType(m, 3);
    char *a3 = method_copyArgumentType(m, 4);
    BOOL ok = (ret && strcmp(ret, "v") == 0 && a1 && a1[0] == '@' && a2 && a2[0] == '@' && a3 && a3[0] == '@');
    if (ret) free(ret);
    if (a1) free(a1);
    if (a2) free(a2);
    if (a3) free(a3);
    if (!ok) return NO;
    IMP oldIMP = method_getImplementation(m);
    IMP newIMP = imp_implementationWithBlock(^(id selfObj, id added, id changed, id deleted) {
        ((void (*)(id, SEL, id, id, id))oldIMP)(selfObj, sel, added, changed, deleted);
        if ([added isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)added) {
                MFAutoForwardInspectLiveDataItem(item);
            }
        }
        if ([changed isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)changed) {
                MFAutoForwardInspectLiveDataItem(item);
            }
        }
    });
    class_replaceMethod(cls, sel, newIMP, method_getTypeEncoding(m));
    return YES;
}

void MFAutoForwardRefreshSchedule(void) {
    [[MFAutoForwardScheduler shared] refreshSchedule];
}

#pragma mark - WeChat Plugin Manager Settings Page (MFSettingsViewController)

static UIColor *MFWeChatColor(NSString *name, UIColor *fallback) {
    id color = MFSafeValue(NSClassFromString(@"WCColor"), name);
    return [color isKindOfClass:UIColor.class] ? (UIColor *)color : fallback;
}

@interface MFSettingsViewController : UITableViewController
@end

@implementation MFSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)applyTheme {
    self.tableView.backgroundColor = MFWeChatColor(@"backgroundColor", UIColor.systemGroupedBackgroundColor);
    self.tableView.separatorColor = MFWeChatColor(@"seperatorColor", UIColor.separatorColor);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MF_PLUGIN_NAME_NS;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 48;
    [self applyTheme];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self applyTheme];
    [self.tableView reloadData];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (self.isViewLoaded && [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self applyTheme];
        [self.tableView reloadData];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : 4;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"开启“自动转圈”并选择跟转好友后，微信在前台会自动检测这些好友新发的朋友圈并静默发表。";
    }
    return @"仅用于微信 8.0.81 朋友圈转发；如真机上出现异常，可点上方导出诊断日志排查。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = MFWeChatColor(@"cellBackgroundColor", UIColor.secondarySystemGroupedBackgroundColor);
    cell.textLabel.textColor = MFWeChatColor(@"labelColor", UIColor.labelColor);
    cell.detailTextLabel.textColor = MFWeChatColor(@"secondaryLabelColor", UIColor.secondaryLabelColor);
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"原生菜单转发";
            UISwitch *sw = [[UISwitch alloc] init];
            sw.onTintColor = MFAutoForwardWeChatGreen();
            sw.on = MFIsForwardEnabled();
            [sw addTarget:self action:@selector(onToggle:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = @"自动转圈";
            UISwitch *sw = [[UISwitch alloc] init];
            sw.onTintColor = MFAutoForwardWeChatGreen();
            sw.on = MFIsAutoForwardEnabled();
            [sw addTarget:self action:@selector(onToggleAutoForward:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = @"跟转好友";
            cell.detailTextLabel.text = MFAutoForwardTargetSummary();
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (indexPath.row == 0) {
        cell.textLabel.text = @"运行状态";
        cell.detailTextLabel.text = MFCurrentHookStatusSummary();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.row == 1) {
        cell.textLabel.text = @"自动转圈";
        cell.detailTextLabel.text = MFAutoForwardStatusSummary();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (indexPath.row == 2) {
        cell.textLabel.text = @"导出诊断日志";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = @"版本";
        cell.detailTextLabel.text = MF_PLUGIN_VERSION_NS;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)onToggle:(UISwitch *)sender {
    MFSetForwardEnabled(sender.on);
    [self.tableView reloadData];
}

- (void)onToggleAutoForward:(UISwitch *)sender {
    MFSetAutoForwardEnabled(sender.on);
    MFAutoForwardRefreshSchedule();
    [self.tableView reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == 2) {
        [self.navigationController pushViewController:MFCreateAutoForwardTargetsViewController() animated:YES];
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 2) {
        NSString *report = MFReadDiagnosticReport();
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"MomentsForward-diagnostics.txt"];
        [report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]]
                                                                            applicationActivities:nil];
        share.popoverPresentationController.sourceView = tableView;
        share.popoverPresentationController.sourceRect = [tableView rectForRowAtIndexPath:indexPath];
        [self presentViewController:share animated:YES completion:nil];
    }
}

@end

#pragma mark - Install Entry Point

void MFInstallMomentsForwardHooks(void) {
    MFAutoForwardRefreshSchedule();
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
        if (MFSwizzleDataItemSetter(cls, @"setItemData:")) {
            installedCount++;
        }
        if (MFSwizzleDataItemSetter(cls, @"updateWithDataItem:")) {
            installedCount++;
        }
    }

    NSMutableArray<NSString *> *hookNames = [NSMutableArray array];
    for (NSString *mgrName in @[@"WCTimelineMgr", @"WCTimeLineMgr", @"WCFacade", @"WCTimeLineViewController"]) {
        Class cls = NSClassFromString(mgrName);
        if (MFSwizzleTimelineDataChanged(cls, @"onDataChangedWithAdded:andChanged:andDeleted:")) {
            installedCount++;
            [hookNames addObject:[NSString stringWithFormat:@"%@.onDataChanged", mgrName]];
        }
        if (MFSwizzleTimelineDataChanged(cls, @"onTimelineDataChangedWithAdded:andChanged:andDeleted:")) {
            installedCount++;
            [hookNames addObject:[NSString stringWithFormat:@"%@.onTimelineDataChanged", mgrName]];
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
        MFDiagnosticLog(@"MomentsForward %s installed %d hook(s) for WeChat %s (operateCls=%@ tlHooks=%@)",
                        MF_PLUGIN_VERSION,
                        installedCount,
                        MF_TARGET_WECHAT,
                        operateCls ? @"YES" : @"NO",
                        [hookNames componentsJoinedByString:@","]);
    }
}
