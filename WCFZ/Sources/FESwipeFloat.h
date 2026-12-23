#import <Foundation/Foundation.h>

BOOL FEInstallSwipeFloat(Class task, Class taskMgr, Class util, Class config, Class circle);
BOOL FESwipeFloatInstalled(void);
void FESetSwipeFloatEnabledProvider(BOOL (^enabled)(void));
