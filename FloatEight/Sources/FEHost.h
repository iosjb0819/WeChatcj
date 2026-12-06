#import <Foundation/Foundation.h>
// Clone signing changes CFBundleIdentifier; identify the supported main host
// using its executable/version and validate native interfaces before hooking.
// Supports WeChat 8.0.79+ (including 8.0.80 / 8.0.81); every hook validates
// runtime Objective-C method signatures and native invariants before attaching.
NS_INLINE BOOL FEIsSupportedHost(NSDictionary *info) {
    if (![info isKindOfClass:NSDictionary.class]) return NO;
    if (![info[@"CFBundleExecutable"] isEqual:@"WeChat"] || info[@"NSExtension"] != nil) return NO;
    id version = info[@"CFBundleShortVersionString"];
    if (![version isKindOfClass:NSString.class]) return NO;
    NSArray<NSString *> *parts = [(NSString *)version componentsSeparatedByString:@"."];
    if (parts.count < 3) return NO;
    if (![parts[0] isEqualToString:@"8"] || ![parts[1] isEqualToString:@"0"]) return NO;
    NSScanner *scanner = [NSScanner scannerWithString:parts[2]];
    NSInteger patch = -1;
    if (![scanner scanInteger:&patch] || !scanner.isAtEnd) return NO;
    return patch >= 79;
}
