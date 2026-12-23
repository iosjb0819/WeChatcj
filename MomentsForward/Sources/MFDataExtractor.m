#import "MFDataExtractor.h"
#import "MFVersion.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdarg.h>
#include <string.h>

static NSString * const kMFEnabledDefaultsKey = @"local.momentsforward.enabled";

@implementation MFMediaAsset
@end

@implementation MFForwardPayload

- (instancetype)init {
    self = [super init];
    if (self) {
        _mediaAssets = @[];
    }
    return self;
}

- (NSString *)kindDisplayName {
    switch (self.kind) {
        case MFContentKindText: return @"纯文字";
        case MFContentKindImages: return self.mediaAssets.count > 1 ? @"多图" : @"图片";
        case MFContentKindVideo: return @"视频";
        case MFContentKindLivePhoto: return @"实况图";
        case MFContentKindWebLink: return @"网页/文章";
        case MFContentKindMusic: return @"音乐";
        case MFContentKindMiniProgram: return @"小程序";
        case MFContentKindUnknown:
        default: return @"动态";
    }
}

- (BOOL)hasForwardableContent {
    if (self.caption.length > 0) return YES;
    if (self.mediaAssets.count > 0) return YES;
    if (self.webURL.length > 0) return YES;
    if (self.miniProgramUsername.length > 0) return YES;
    if (self.title.length > 0) return YES;
    if (self.rawDataItem != nil &&
        (self.kind == MFContentKindWebLink ||
         self.kind == MFContentKindMusic ||
         self.kind == MFContentKindMiniProgram)) {
        return YES;
    }
    return NO;
}

@end

static BOOL MFIsValidReturnEncoding(const char *enc) {
    if (!enc || enc[0] == '\0') return NO;
    char c = enc[0];
    return c == '@' || c == 'i' || c == 'I' || c == 'l' || c == 'L' ||
           c == 'q' || c == 'Q' || c == 's' || c == 'S' || c == 'c' ||
           c == 'C' || c == 'B' || c == 'd' || c == 'f';
}

BOOL MFIsConcreteInstanceMethod(Class _Nullable cls, SEL _Nullable sel) {
    if (!cls || !sel) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP imp = method_getImplementation(m);
    if (!imp) return NO;
#if defined(__arm64__) || defined(__x86_64__)
    if (imp == _objc_msgForward) return NO;
#endif
    return YES;
}

id _Nullable MFSafeValue(id _Nullable object, NSString *selectorName) {
    if (!object || selectorName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selectorName);
    Class cls = object_getClass(object);
    if (!MFIsConcreteInstanceMethod(cls, sel)) return nil;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 2) return nil;
    char *ret = method_copyReturnType(m);
    BOOL isObject = (ret && ret[0] == '@');
    if (ret) free(ret);
    if (!isObject) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, sel);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

NSString * _Nullable MFSafeString(id _Nullable object, NSString *selectorName) {
    id val = MFSafeValue(object, selectorName);
    if ([val isKindOfClass:NSString.class]) {
        return (NSString *)val;
    }
    if ([val isKindOfClass:NSURL.class]) {
        return [(NSURL *)val absoluteString];
    }
    return nil;
}

NSInteger MFSafeInteger(id _Nullable object, NSString *selectorName, NSInteger fallback) {
    if (!object || selectorName.length == 0) return fallback;
    SEL sel = NSSelectorFromString(selectorName);
    Class cls = object_getClass(object);
    if (!MFIsConcreteInstanceMethod(cls, sel)) return fallback;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 2) return fallback;
    char *ret = method_copyReturnType(m);
    if (!MFIsValidReturnEncoding(ret)) {
        if (ret) free(ret);
        return fallback;
    }
    char c = ret[0];
    free(ret);
    @try {
        if (c == '@') {
            id obj = ((id (*)(id, SEL))objc_msgSend)(object, sel);
            if ([obj respondsToSelector:@selector(integerValue)]) return [obj integerValue];
            return fallback;
        }
        if (c == 'B' || c == 'c' || c == 'C') {
            return (NSInteger)((signed char (*)(id, SEL))objc_msgSend)(object, sel);
        }
        if (c == 's' || c == 'S') {
            return (NSInteger)((short (*)(id, SEL))objc_msgSend)(object, sel);
        }
        if (c == 'i' || c == 'I') {
            return (NSInteger)((int (*)(id, SEL))objc_msgSend)(object, sel);
        }
        if (c == 'q' || c == 'l') {
            return (NSInteger)((long long (*)(id, SEL))objc_msgSend)(object, sel);
        }
        if (c == 'Q' || c == 'L') {
            return (NSInteger)((unsigned long long (*)(id, SEL))objc_msgSend)(object, sel);
        }
    } @catch (__unused NSException *exception) {
        return fallback;
    }
    return fallback;
}

BOOL MFSafeBool(id _Nullable object, NSString *selectorName, BOOL fallback) {
    if (!object || selectorName.length == 0) return fallback;
    SEL sel = NSSelectorFromString(selectorName);
    Class cls = object_getClass(object);
    if (!MFIsConcreteInstanceMethod(cls, sel)) return fallback;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m || method_getNumberOfArguments(m) != 2) return fallback;
    char *ret = method_copyReturnType(m);
    char c = ret ? ret[0] : '\0';
    if (ret) free(ret);
    @try {
        if (c == 'B') {
            return ((BOOL (*)(id, SEL))objc_msgSend)(object, sel);
        }
        if (c == 'c' || c == 'C') {
            return ((signed char (*)(id, SEL))objc_msgSend)(object, sel) != 0;
        }
        if (c == 'i' || c == 'I' || c == 'q' || c == 'Q' || c == 'l' || c == 'L') {
            return MFSafeInteger(object, selectorName, fallback ? 1 : 0) != 0;
        }
    } @catch (__unused NSException *exception) {
        return fallback;
    }
    return fallback;
}

static NSString * _Nullable MFFirstNonEmptyString(id obj, NSArray<NSString *> *selectors) {
    for (NSString *sel in selectors) {
        NSString *s = MFSafeString(obj, sel);
        if (s.length > 0) return s;
    }
    return nil;
}

static MFMediaAsset *MFExtractMediaAsset(id mediaItem) {
    MFMediaAsset *asset = [[MFMediaAsset alloc] init];
    asset.rawItem = mediaItem;
    asset.mediaID = MFFirstNonEmptyString(mediaItem, @[@"tid", @"mediaID", @"mid"]);

    NSString *dataURL = MFFirstNonEmptyString(mediaItem, @[@"dataUrl", @"dataURL", @"url"]);
    if (!dataURL) {
        id dataUrlObj = MFSafeValue(mediaItem, @"dataUrl");
        dataURL = MFFirstNonEmptyString(dataUrlObj, @[@"url", @"urlString"]);
    }
    NSString *thumbURL = MFFirstNonEmptyString(mediaItem, @[@"previewUrls", @"thumbUrl", @"thumbURL", @"thumb"]);
    if (!thumbURL) {
        id thumbObj = MFSafeValue(mediaItem, @"previewUrls");
        if ([thumbObj isKindOfClass:NSArray.class] && [(NSArray *)thumbObj count] > 0) {
            id first = [(NSArray *)thumbObj firstObject];
            thumbURL = [first isKindOfClass:NSString.class] ? first : MFFirstNonEmptyString(first, @[@"url"]);
        }
    }
    asset.thumbURL = thumbURL;

    asset.localImagePath = MFFirstNonEmptyString(mediaItem, @[@"pathForImage", @"getPathForImage", @"pathForData", @"tmpPathForImage", @"localPath"]);
    asset.localVideoPath = MFFirstNonEmptyString(mediaItem, @[@"getPathForSightData", @"pathForSightData", @"pathForVideo", @"tmpPathForSightData", @"videoPath", @"livePhotoVideoPath"]);

    NSInteger mType = MFSafeInteger(mediaItem, @"type", 0);
    asset.mediaType = mType;

    id liveInfo = MFSafeValue(mediaItem, @"livePhotoInfo") ?: MFSafeValue(mediaItem, @"livePhoto");
    NSString *liveVideoURL = MFFirstNonEmptyString(mediaItem, @[@"livePhotoVideoUrl", @"liveVideoUrl", @"livePhotoDataUrl"]);
    if (!liveVideoURL && liveInfo) {
        liveVideoURL = MFFirstNonEmptyString(liveInfo, @[@"videoUrl", @"dataUrl", @"url", @"path"]);
    }
    BOOL liveFlag = MFSafeBool(mediaItem, @"isLivePhoto", NO) ||
                    MFSafeBool(mediaItem, @"hasLivePhoto", NO) ||
                    (liveInfo != nil) ||
                    (liveVideoURL.length > 0);
    asset.isLivePhoto = liveFlag;

    BOOL videoFlag = (mType == 6) ||
                     MFSafeBool(mediaItem, @"isVideo", NO);
    if (liveFlag) {
        asset.isVideo = NO;
        asset.imageURL = dataURL;
        asset.videoURL = liveVideoURL;
    } else if (videoFlag) {
        asset.isVideo = YES;
        asset.videoURL = dataURL;
        asset.imageURL = thumbURL;
    } else {
        asset.isVideo = NO;
        asset.imageURL = dataURL ?: thumbURL;
    }

    return asset;
}

MFContentKind MFClassifyContentType(NSInteger rawType,
                                    NSArray<MFMediaAsset *> *assets,
                                    NSString * _Nullable webURL,
                                    NSString * _Nullable miniProgramUsername,
                                    NSString * _Nullable caption) {
    if (miniProgramUsername.length > 0 || rawType == 36 || rawType == 44) {
        return MFContentKindMiniProgram;
    }
    for (MFMediaAsset *asset in assets) {
        if (asset.isLivePhoto) return MFContentKindLivePhoto;
    }
    if (rawType == 4 || rawType == 5 || rawType == 42) {
        return MFContentKindMusic;
    }
    if (rawType == 15) {
        return MFContentKindVideo;
    }
    for (MFMediaAsset *asset in assets) {
        if (asset.isVideo) return MFContentKindVideo;
    }
    if (rawType == 1) {
        return assets.count > 0 ? MFContentKindImages : (caption.length > 0 ? MFContentKindText : MFContentKindUnknown);
    }
    if (rawType == 28 || rawType == 34 || rawType == 45 || rawType == 50 || rawType == 53) {
        return MFContentKindWebLink;
    }
    if (rawType == 3 || rawType == 10 || rawType == 14 || rawType == 26) {
        return webURL.length > 0 ? MFContentKindWebLink : (caption.length > 0 ? MFContentKindText : MFContentKindWebLink);
    }
    if (rawType == 2) {
        return MFContentKindText;
    }
    if (assets.count > 0) {
        return MFContentKindImages;
    }
    if (webURL.length > 0) {
        return MFContentKindWebLink;
    }
    if (caption.length > 0) {
        return MFContentKindText;
    }
    return MFContentKindUnknown;
}

MFForwardPayload * _Nullable MFExtractPayload(id _Nullable dataItem) {
    if (!dataItem) return nil;
    MFForwardPayload *payload = [[MFForwardPayload alloc] init];
    payload.rawDataItem = dataItem;
    payload.dataItemID = MFFirstNonEmptyString(dataItem, @[@"tid", @"dataItemID"]);
    payload.caption = MFFirstNonEmptyString(dataItem, @[@"contentDesc", @"caption", @"desc"]);

    id contentObj = MFSafeValue(dataItem, @"contentObj");
    payload.rawContentObj = contentObj;
    payload.rawContentType = MFSafeInteger(contentObj, @"type", 0);
    payload.title = MFFirstNonEmptyString(contentObj, @[@"title", @"linkTitle"]);
    payload.desc = MFFirstNonEmptyString(contentObj, @[@"desc", @"linkDesc", @"summary"]);
    payload.webURL = MFFirstNonEmptyString(contentObj, @[@"contentUrl", @"url", @"linkUrl"]);
    if (payload.title.length == 0) {
        id finderItem = MFSafeValue(contentObj, @"finderShareItem") ?:
                        MFSafeValue(contentObj, @"finderLiveShareItem") ?:
                        MFSafeValue(contentObj, @"megaVideoShareItem") ?:
                        MFSafeValue(contentObj, @"finderTopicShareItem") ?:
                        MFSafeValue(contentObj, @"wcFinderShareItem") ?:
                        MFSafeValue(contentObj, @"shareFinderObject");
        if (finderItem) {
            payload.title = MFFirstNonEmptyString(finderItem, @[@"desc", @"nickname", @"title"]) ?: @"视频号";
        }
    }

    id appInfo = MFSafeValue(dataItem, @"appInfo") ?: MFSafeValue(contentObj, @"appInfo");
    if (appInfo) {
        payload.appID = MFFirstNonEmptyString(appInfo, @[@"appID", @"appId"]);
        payload.appName = MFFirstNonEmptyString(appInfo, @[@"appName", @"displayName"]);
    }
    id appMsg = MFSafeValue(contentObj, @"appMsgShareInfo") ?: MFSafeValue(contentObj, @"weappInfo");
    if (appMsg) {
        payload.miniProgramUsername = MFFirstNonEmptyString(appMsg, @[@"userName", @"username", @"ghId"]);
        payload.miniProgramPath = MFFirstNonEmptyString(appMsg, @[@"pagePath", @"path"]);
    }
    if (!payload.miniProgramUsername) {
        payload.miniProgramUsername = MFFirstNonEmptyString(contentObj, @[@"weappUserName", @"miniProgramUsername"]);
    }

    id rawMediaList = MFSafeValue(contentObj, @"mediaList");
    NSMutableArray<MFMediaAsset *> *assets = [NSMutableArray array];
    if ([rawMediaList isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)rawMediaList) {
            if (item) {
                [assets addObject:MFExtractMediaAsset(item)];
            }
        }
    }
    payload.mediaAssets = [assets copy];

    if (!payload.thumbURL && payload.mediaAssets.count > 0) {
        payload.thumbURL = payload.mediaAssets.firstObject.thumbURL ?: payload.mediaAssets.firstObject.imageURL;
    }

    payload.kind = MFClassifyContentType(payload.rawContentType,
                                         payload.mediaAssets,
                                         payload.webURL,
                                         payload.miniProgramUsername,
                                         payload.caption);
    return payload;
}

BOOL MFIsSupportedWeChatBundle(NSDictionary * _Nullable infoDictionary,
                               NSString * _Nullable bundlePath,
                               BOOL hasWeChatClasses) {
    if ([bundlePath.pathExtension isEqualToString:@"appex"]) return NO;
    if (hasWeChatClasses) return YES;
    if (![infoDictionary isKindOfClass:NSDictionary.class]) return NO;
    NSString *executable = infoDictionary[@"CFBundleExecutable"];
    if ([executable isKindOfClass:NSString.class] && [executable isEqualToString:@"WeChat"]) {
        return YES;
    }
    NSString *bundleID = infoDictionary[@"CFBundleIdentifier"];
    if ([bundleID isKindOfClass:NSString.class] && [bundleID isEqualToString:@"com.tencent.xin"]) {
        return YES;
    }
    return NO;
}

BOOL MFIsSupportedWeChatHost(NSDictionary * _Nullable infoDictionary) {
    BOOL hasWeChatClasses = (NSClassFromString(@"WCTimeLineViewController") != nil) ||
                            (NSClassFromString(@"CommonMessageCellView") != nil &&
                             NSClassFromString(@"BaseMsgContentViewController") != nil);
    return MFIsSupportedWeChatBundle(infoDictionary, NSBundle.mainBundle.bundlePath, hasWeChatClasses);
}

BOOL MFIsForwardEnabled(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults objectForKey:kMFEnabledDefaultsKey] == nil) {
        return YES;
    }
    return [defaults boolForKey:kMFEnabledDefaultsKey];
}

void MFSetForwardEnabled(BOOL enabled) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:enabled forKey:kMFEnabledDefaultsKey];
    [defaults synchronize];
    MFDiagnosticLog(@"Forward enabled set to %d", enabled ? 1 : 0);
}

static NSString *MFDiagnosticLogPath(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *cacheDir = paths.firstObject;
    if (cacheDir.length == 0) return nil;
    return [cacheDir stringByAppendingPathComponent:@"MomentsForward.log"];
}

void MFDiagnosticLog(NSString *format, ...) {
    if (!format) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    static dispatch_queue_t logQueue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        logQueue = dispatch_queue_create("local.momentsforward.log", DISPATCH_QUEUE_SERIAL);
    });

    dispatch_async(logQueue, ^{
        @autoreleasepool {
            NSString *logPath = MFDiagnosticLogPath();
            if (logPath.length == 0) return;
            NSFileManager *fm = NSFileManager.defaultManager;
            if ([fm fileExistsAtPath:logPath]) {
                NSDictionary *attrs = [fm attributesOfItemAtPath:logPath error:nil];
                unsigned long long size = [attrs fileSize];
                if (size > 128 * 1024) {
                    [fm removeItemAtPath:logPath error:nil];
                }
            }
            NSDateFormatter *df = [[NSDateFormatter alloc] init];
            df.dateFormat = @"HH:mm:ss";
            NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [df stringFromDate:[NSDate date]], message];
            NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
            if (!data) return;
            if ([fm fileExistsAtPath:logPath]) {
                NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
                if (fh) {
                    [fh seekToEndOfFile];
                    [fh writeData:data];
                    [fh closeFile];
                }
            } else {
                [data writeToFile:logPath atomically:YES];
            }
        }
    });
}

NSString *MFReadDiagnosticReport(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSString *hostVer = info[@"CFBundleShortVersionString"] ?: @"unknown";
    NSString *bundleID = info[@"CFBundleIdentifier"] ?: @"unknown";
    NSMutableString *report = [NSMutableString stringWithFormat:
                               @"MomentsForward %@\nOS: %@\nWeChat: %@ (%@)\nEnabled: %@\n\n",
                               MF_PLUGIN_VERSION_NS,
                               NSProcessInfo.processInfo.operatingSystemVersionString,
                               hostVer,
                               bundleID,
                               MFIsForwardEnabled() ? @"YES" : @"NO"];
    NSString *logPath = MFDiagnosticLogPath();
    if (logPath.length > 0) {
        NSString *log = [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:nil];
        if (log.length > 0) {
            [report appendString:log];
        } else {
            [report appendString:@"(暂无运行日志)\n"];
        }
    }
    return report;
}
