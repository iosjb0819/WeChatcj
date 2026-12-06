#import <Foundation/Foundation.h>
#import "FEHooks.h"
#import "FEHost.h"
static int checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
@interface NativeUtil : NSObject
+ (NSUInteger)multiContentTaskMaxCount;
@end
@implementation NativeUtil
+ (NSUInteger)multiContentTaskMaxCount {return 5;}
@end
@interface CompetingUtil : NativeUtil
@end
@implementation CompetingUtil
+ (NSUInteger)multiContentTaskMaxCount {return 10;}
@end
@interface WrongUtil : NSObject
+ (BOOL)multiContentTaskMaxCount;
@end
@implementation WrongUtil
+ (BOOL)multiContentTaskMaxCount {return YES;}
@end
@interface NativeLanguage : NSObject
@property(copy) NSString *format;
- (NSString *)getStringForCurLanguage:(NSString *)key;
@end
@implementation NativeLanguage
- (NSString *)getStringForCurLanguage:(NSString *)key {return self.format ?: @"浮窗已满%d个";}
@end
static NativeLanguage *language;
static NSString *shown;
static BOOL throwAlert;
@interface NativeController : NSObject
@property NSUInteger count;
- (NSUInteger)getMultiContentTaskTaskCount;
- (BOOL)isMultiContentTaskReachMaxCount;
- (void)showMultiContentMaxCountAlertTips;
@end
@implementation NativeController
- (void)showMultiContentMaxCountAlertTips {
    NSString *format=[language getStringForCurLanguage:@"Minimization_Max_Window_Alert"];
    shown=[NSString stringWithFormat:format,5];
    if(throwAlert)@throw [NSException exceptionWithName:@"MockPresentationFailure" reason:nil userInfo:nil];
}
- (NSUInteger)getMultiContentTaskTaskCount {return self.count;}
- (BOOL)isMultiContentTaskReachMaxCount {return self.count>=5;}
@end
@interface TargetUtil : NativeUtil @end
@implementation TargetUtil @end
@interface TargetController : NativeController @end
@implementation TargetController @end
int main(void){@autoreleasepool{
    NSMutableDictionary *host=[@{@"CFBundleExecutable":@"WeChat",@"CFBundleShortVersionString":@"8.0.79",@"CFBundleIdentifier":@"com.tencent.xin"} mutableCopy];
    CHECK(FEIsSupportedHost(host));
    host[@"CFBundleIdentifier"]=@"com.example.myclone";CHECK(FEIsSupportedHost(host));
    [host removeObjectForKey:@"CFBundleIdentifier"];CHECK(FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"8.0.80";CHECK(FEIsSupportedHost(host));
    host[@"CFBundleIdentifier"]=@"com.example.myclone";CHECK(FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"8.0.81";CHECK(FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"8.0.82";CHECK(FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"8.0.78";CHECK(!FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"7.0.99";CHECK(!FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"9.0.0";CHECK(!FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"8.0.81-beta";CHECK(!FEIsSupportedHost(host));
    host[@"CFBundleShortVersionString"]=@"8.0.79";host[@"CFBundleExecutable"]=@"OtherApp";CHECK(!FEIsSupportedHost(host));
    host[@"CFBundleExecutable"]=@"WeChat";host[@"NSExtension"]=@{};CHECK(!FEIsSupportedHost(host));
    CHECK(!FEIsSupportedHost(@{}));
    NSString *error;
    CHECK(!FEInstall(Nil,Nil,&error));CHECK(error.length>0);CHECK(!FEInstalled());
    CHECK(!FEInstall(WrongUtil.class,TargetController.class,&error));
    CHECK(!FEInstall(CompetingUtil.class,TargetController.class,&error));
    CHECK([NativeUtil multiContentTaskMaxCount]==5);
    NativeController *original=NativeController.new;original.count=5;
    CHECK([original isMultiContentTaskReachMaxCount]);
    CHECK(FEInstall(TargetUtil.class,TargetController.class,&error));CHECK(FEInstalled());
    CHECK([TargetUtil multiContentTaskMaxCount]==8);CHECK([NativeUtil multiContentTaskMaxCount]==5);
    TargetController *target=TargetController.new;
    for(NSUInteger n=0;n<=10;n++){target.count=n;CHECK([target isMultiContentTaskReachMaxCount]==(n>=8));}
    CHECK([original isMultiContentTaskReachMaxCount]);
    // Exercise a host-like list consumer through the actual swizzled dispatch:
    // first eight survive unchanged; the ninth follows native-style eviction.
    NSMutableArray *items=NSMutableArray.new;
    for(NSUInteger n=1;n<=9;n++){
        if(items.count>=[TargetUtil multiContentTaskMaxCount])[items removeLastObject];
        [items insertObject:@(n) atIndex:0];
        CHECK(items.count==MIN(n,8));
        if(n==8)CHECK([items.lastObject isEqual:@1]);
    }
    CHECK(([items isEqual:@[@9,@8,@7,@6,@5,@4,@3,@2]]));
    CHECK(FEInstall(TargetUtil.class,TargetController.class,&error));
    CHECK([TargetUtil multiContentTaskMaxCount]==8);
    CHECK(!FEInstallAlert(NSObject.class,TargetController.class));
    CHECK(FEInstallAlert(NativeLanguage.class,TargetController.class));
    language=NativeLanguage.new;
    CHECK([[language getStringForCurLanguage:@"Minimization_Max_Window_Alert"] isEqual:@"浮窗已满%d个"]);
    [target showMultiContentMaxCountAlertTips];CHECK([shown isEqual:@"浮窗已满8个"]);
    language.format=@"At most %lu windows";
    [target showMultiContentMaxCountAlertTips];CHECK([shown isEqual:@"At most 8 windows"]);
    language.format=@"At most %d windows; 100%% native";
    [target showMultiContentMaxCountAlertTips];CHECK([shown isEqual:@"At most 8 windows; 100% native"]);
    language.format=@"Unchanged";[target showMultiContentMaxCountAlertTips];CHECK([shown isEqual:@"Unchanged"]);
    language.format=@"浮窗已满%d个";throwAlert=YES;
    @try{[target showMultiContentMaxCountAlertTips];} @catch(NSException *e){CHECK([e.name isEqual:@"MockPresentationFailure"]);}
    CHECK([[language getStringForCurLanguage:@"Minimization_Max_Window_Alert"] isEqual:@"浮窗已满%d个"]);
    throwAlert=NO;CHECK(FEInstallAlert(NativeLanguage.class,TargetController.class));
    NSData *fixtureData=[NSData dataWithContentsOfFile:@"Tests/Fixtures/NativeAlertStrings.json"];
    CHECK(fixtureData!=nil);
    NSArray *fixtures=[NSJSONSerialization JSONObjectWithData:fixtureData options:0 error:NULL];
    CHECK(fixtures.count==18);
    for(NSDictionary *fixture in fixtures) {
        language.format=fixture[@"original"];
        [target showMultiContentMaxCountAlertTips];
        if(![shown isEqual:fixture[@"expected"]])fprintf(stderr,"Locale: %s\n",[fixture[@"locale"] UTF8String]);
        CHECK([shown isEqual:fixture[@"expected"]]);
        CHECK([[language getStringForCurLanguage:@"Minimization_Max_Window_Alert"] isEqual:fixture[@"original"]]);
    }
    printf("PASS: %d hook integration checks (mock host, not on-device WeChat)\n",checks);
}return 0;}
