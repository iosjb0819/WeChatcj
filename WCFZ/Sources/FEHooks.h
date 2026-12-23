#import <Foundation/Foundation.h>

BOOL FEInstall(Class util, Class controller, NSString **error);
BOOL FEInstalled(void);
NSUInteger FECapacity(void);
BOOL FEInstallAlert(Class language, Class controller);
void FESetCapacityEnabledProvider(BOOL (^enabled)(void));
