#import "MFDataExtractor.h"
#import "MFForwardPlugin.h"
#import <Foundation/Foundation.h>

static void MFAttemptInstall(void) {
    MFInstallMomentsForwardHooks();
}

__attribute__((constructor)) static void MFStart(void) {
    @autoreleasepool {
        if (!MFIsSupportedWeChatHost(NSBundle.mainBundle.infoDictionary)) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MFAttemptInstall();
            // Bounded retries in case WeChat loads Moments classes lazily; no repeating timer.
            for (int i = 1; i <= 5; i++) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)i * 2 * NSEC_PER_SEC),
                               dispatch_get_main_queue(), ^{
                    MFAttemptInstall();
                });
            }
        });
    }
}
