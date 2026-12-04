#import "FEHooks.h"
#import "FEHost.h"
#import "FESwipeFloat.h"
// No settings, plugin-manager entry, persistent state, network or background loop.
static void attempt(void) {
    // Independent of the capacity hooks: a mismatch only keeps the native 星标 corner.
    FEInstallSwipeFloat(NSClassFromString(@"WAAppTask"),NSClassFromString(@"WAAppTaskMgr"),
                        NSClassFromString(@"MinimizeTaskUtil"),NSClassFromString(@"MiniTaskConfigUtil"),
                        NSClassFromString(@"MinimizeGestureCircleView"));
    Class controller=NSClassFromString(@"MinimizeViewController");
    if(FEInstall(NSClassFromString(@"MinimizeTaskUtil"),controller,NULL))
        FEInstallAlert(NSClassFromString(@"MMLanguageMgr"),controller);
}
__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        if(!FEIsSupportedHost(NSBundle.mainBundle.infoDictionary))return;
        dispatch_async(dispatch_get_main_queue(),^{
            attempt();
            // Bounded retries for delayed image loading; no repeating timer.
            for(int i=1;i<=5;i++)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)i*2*NSEC_PER_SEC),dispatch_get_main_queue(),^{attempt();});
        });
    }
}
