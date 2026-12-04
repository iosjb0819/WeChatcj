#import <Foundation/Foundation.h>
// Clone signing changes CFBundleIdentifier; identify the supported main host
// using its executable/version and validate native interfaces before hooking.
// 8.0.80 checked: same interfaces, native capacity 5, predicate >4, and all
// 18 Minimization_Max_Window_Alert translations identical to 8.0.79.
NS_INLINE BOOL FEIsSupportedHost(NSDictionary *info) {
    id version=info[@"CFBundleShortVersionString"];
    return [info[@"CFBundleExecutable"] isEqual:@"WeChat"] &&
           ([version isEqual:@"8.0.79"] || [version isEqual:@"8.0.80"]) &&
           info[@"NSExtension"]==nil;
}
