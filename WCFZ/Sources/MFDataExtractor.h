#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MFContentKind) {
    MFContentKindUnknown = 0,
    MFContentKindText,
    MFContentKindImages,
    MFContentKindVideo,
    MFContentKindLivePhoto,
    MFContentKindWebLink,
    MFContentKindMusic,
    MFContentKindMiniProgram,
};

@interface MFMediaAsset : NSObject
@property (nonatomic, copy, nullable) NSString *mediaID;
@property (nonatomic, copy, nullable) NSString *imageURL;
@property (nonatomic, copy, nullable) NSString *thumbURL;
@property (nonatomic, copy, nullable) NSString *videoURL;
@property (nonatomic, copy, nullable) NSString *localImagePath;
@property (nonatomic, copy, nullable) NSString *localVideoPath;
@property (nonatomic, assign) BOOL isLivePhoto;
@property (nonatomic, assign) BOOL isVideo;
@property (nonatomic, assign) NSInteger mediaType;
@property (nonatomic, strong, nullable) id rawItem;
@end

@interface MFForwardPayload : NSObject
@property (nonatomic, assign) MFContentKind kind;
@property (nonatomic, copy, nullable) NSString *dataItemID;
@property (nonatomic, copy, nullable) NSString *caption;
@property (nonatomic, assign) NSInteger rawContentType;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *desc;
@property (nonatomic, copy, nullable) NSString *webURL;
@property (nonatomic, copy, nullable) NSString *thumbURL;
@property (nonatomic, copy, nullable) NSString *appID;
@property (nonatomic, copy, nullable) NSString *appName;
@property (nonatomic, copy, nullable) NSString *miniProgramUsername;
@property (nonatomic, copy, nullable) NSString *miniProgramPath;
@property (nonatomic, copy) NSArray<MFMediaAsset *> *mediaAssets;
@property (nonatomic, strong, nullable) id rawDataItem;
@property (nonatomic, strong, nullable) id rawContentObj;

- (NSString *)kindDisplayName;
- (BOOL)hasForwardableContent;
@end

/// Safely read a key/selector value from an arbitrary runtime object without throwing.
id _Nullable MFSafeValue(id _Nullable object, NSString *selectorName);

/// Safely read a non-empty NSString from an object via a selector name.
NSString * _Nullable MFSafeString(id _Nullable object, NSString *selectorName);

/// Safely read an NSInteger from an object via a selector name.
NSInteger MFSafeInteger(id _Nullable object, NSString *selectorName, NSInteger fallback);

/// Safely read a BOOL from an object via a selector name.
BOOL MFSafeBool(id _Nullable object, NSString *selectorName, BOOL fallback);

/// Extract a normalized MFForwardPayload from a WeChat WCDataItem-compatible object.
MFForwardPayload * _Nullable MFExtractPayload(id _Nullable dataItem);

/// Classify a WeChat Moments content object into MFContentKind.
MFContentKind MFClassifyContentType(NSInteger rawType,
                                    NSArray<MFMediaAsset *> *assets,
                                    NSString * _Nullable webURL,
                                    NSString * _Nullable miniProgramUsername,
                                    NSString * _Nullable caption);

/// Check whether a runtime class/selector combination represents a concrete (non-abstract) method.
BOOL MFIsConcreteInstanceMethod(Class _Nullable cls, SEL _Nullable sel);

/// Check whether the host bundle is WeChat (supports cloned/re-signed bundle IDs, excludes .appex).
BOOL MFIsSupportedWeChatBundle(NSDictionary * _Nullable infoDictionary,
                               NSString * _Nullable bundlePath,
                               BOOL hasWeChatClasses);

/// Convenience wrapper checking NSBundle.mainBundle + runtime WeChat classes.
BOOL MFIsSupportedWeChatHost(NSDictionary * _Nullable infoDictionary);

/// Persistent master toggle (defaults to YES).
BOOL MFIsForwardEnabled(void);
void MFSetForwardEnabled(BOOL enabled);

/// Append a concise diagnostic line (capped automatically to prevent unbounded growth).
void MFDiagnosticLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Read full diagnostic report for sharing/debugging from the settings page.
NSString *MFReadDiagnosticReport(void);

NS_ASSUME_NONNULL_END
