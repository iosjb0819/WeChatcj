#import <Foundation/Foundation.h>
#import "BSChatSyncStatus.h"
#include <stdio.h>
#include <stdlib.h>

static NSUInteger checks = 0;
#define CHECK(cond) do { \
    checks++; \
    if (!(cond)) { \
        fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); \
        exit(1); \
    } \
} while (0)

@interface MockFont : NSObject
@property(nonatomic, assign) double pointSize;
@end
@implementation MockFont
@end

@interface MockLabel : NSObject
@property(nonatomic, copy) NSString *text;
@property(nonatomic, assign) BOOL isHidden;
@property(nonatomic, strong) MockFont *font;
@property(nonatomic, copy) NSArray *subviews;
@end
@implementation MockLabel
@end

@interface MockNavItem : NSObject
@property(nonatomic, strong) id titleView;
@property(nonatomic, copy) NSString *title;
@end
@implementation MockNavItem
@end

@interface NewMainFrameViewController : NSObject
@property(nonatomic, strong) MockNavItem *navigationItem;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *m_nsTitle;
@property(nonatomic, strong) id m_titleView;
@end
@implementation NewMainFrameViewController
@end

@interface MockNavController : NSObject
@property(nonatomic, copy) NSArray *viewControllers;
@property(nonatomic, weak) id tabBarController;
@end
@implementation MockNavController
@end

@interface MockTabController : NSObject
@property(nonatomic, copy) NSArray *viewControllers;
@end
@implementation MockTabController
@end

@interface MockChatController : NSObject
@property(nonatomic, strong) MockNavItem *navigationItem;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) MockNavController *navigationController;
@property(nonatomic, strong) MockTabController *tabBarController;
@end
@implementation MockChatController
@end

int main(void) {
    @autoreleasepool {
        // 1. State parsing from text (Simplified, Traditional, English, and idle titles)
        CHECK([BSSChatSyncStatus stateFromTitleText:nil] == BSSChatSyncStateIdle);
        CHECK([BSSChatSyncStatus stateFromTitleText:@""] == BSSChatSyncStateIdle);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"微信"] == BSSChatSyncStateIdle);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"微信(12)"] == BSSChatSyncStateIdle);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"WeChat"] == BSSChatSyncStateIdle);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"张三"] == BSSChatSyncStateIdle);

        CHECK([BSSChatSyncStatus stateFromTitleText:@"收取中..."] == BSSChatSyncStateReceiving);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"收取中"] == BSSChatSyncStateReceiving);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"正在收取"] == BSSChatSyncStateReceiving);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"Receiving..."] == BSSChatSyncStateReceiving);

        CHECK([BSSChatSyncStatus stateFromTitleText:@"连接中..."] == BSSChatSyncStateConnecting);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"連線中..."] == BSSChatSyncStateConnecting);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"Connecting..."] == BSSChatSyncStateConnecting);

        CHECK([BSSChatSyncStatus stateFromTitleText:@"微信(未连接)"] == BSSChatSyncStateDisconnected);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"未连接"] == BSSChatSyncStateDisconnected);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"未連線"] == BSSChatSyncStateDisconnected);
        CHECK([BSSChatSyncStatus stateFromTitleText:@"Disconnected"] == BSSChatSyncStateDisconnected);

        // 2. Display text & spinner visibility (WeChat 8.0.81 native wording without ellipsis)
        CHECK([[BSSChatSyncStatus displayTextForState:BSSChatSyncStateReceiving] isEqualToString:@"收取中"]);
        CHECK([[BSSChatSyncStatus displayTextForState:BSSChatSyncStateConnecting] isEqualToString:@"连接中"]);
        CHECK([[BSSChatSyncStatus displayTextForState:BSSChatSyncStateDisconnected] isEqualToString:@"未连接"]);
        CHECK([BSSChatSyncStatus displayTextForState:BSSChatSyncStateIdle] == nil);

        CHECK([BSSChatSyncStatus showsSpinnerForState:BSSChatSyncStateReceiving] == YES);
        CHECK([BSSChatSyncStatus showsSpinnerForState:BSSChatSyncStateConnecting] == YES);
        CHECK([BSSChatSyncStatus showsSpinnerForState:BSSChatSyncStateDisconnected] == NO);
        CHECK([BSSChatSyncStatus showsSpinnerForState:BSSChatSyncStateIdle] == NO);

        // 3. Reading state from main controller's navigationItem.titleView (nested visible label)
        NewMainFrameViewController *mainVC = [NewMainFrameViewController new];
        mainVC.navigationItem = [MockNavItem new];
        MockLabel *container = [MockLabel new];
        MockLabel *hiddenLabel = [MockLabel new];
        hiddenLabel.text = @"未连接";
        hiddenLabel.isHidden = YES;
        MockLabel *visibleLabel = [MockLabel new];
        visibleLabel.text = @"收取中...";
        container.subviews = @[hiddenLabel, visibleLabel];
        mainVC.navigationItem.titleView = container;

        NSString *source = nil;
        CHECK([BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source] == BSSChatSyncStateReceiving);
        CHECK([source isEqualToString:@"nav.titleView"]);

        // Hidden status label should be ignored when visible label is idle
        visibleLabel.text = @"微信(3)";
        source = nil;
        CHECK([BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source] == BSSChatSyncStateIdle);
        CHECK(source == nil);

        // Fallback to navigationItem.title
        mainVC.navigationItem.title = @"连接中...";
        CHECK([BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source] == BSSChatSyncStateConnecting);
        CHECK([source isEqualToString:@"nav.title"]);

        // Fallback to vc.title
        mainVC.navigationItem.title = @"微信";
        mainVC.title = @"微信(未连接)";
        CHECK([BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source] == BSSChatSyncStateDisconnected);
        CHECK([source isEqualToString:@"vc.title"]);

        // Fallback to m_nsTitle
        mainVC.title = @"微信";
        mainVC.m_nsTitle = @"收取中";
        CHECK([BSSChatSyncStatus stateFromMainController:mainVC sourceUsed:&source] == BSSChatSyncStateReceiving);
        CHECK([source isEqualToString:@"vc.m_nsTitle"]);

        // 4. Primary peer title extraction (largest-font label wins over smaller "换铃声" pill)
        MockChatController *chatVC = [MockChatController new];
        chatVC.navigationItem = [MockNavItem new];
        MockLabel *chatTitleContainer = [MockLabel new];
        MockLabel *ringtonePill = [MockLabel new];
        ringtonePill.text = @"换铃声";
        MockFont *smallFont = [MockFont new]; smallFont.pointSize = 11.0;
        ringtonePill.font = smallFont;

        MockLabel *peerNameLabel = [MockLabel new];
        peerNameLabel.text = @"何美";
        MockFont *largeFont = [MockFont new]; largeFont.pointSize = 17.0;
        peerNameLabel.font = largeFont;

        MockLabel *hiddenName = [MockLabel new];
        hiddenName.text = @"隐藏大标题";
        hiddenName.isHidden = YES;
        MockFont *hugeFont = [MockFont new]; hugeFont.pointSize = 24.0;
        hiddenName.font = hugeFont;

        chatTitleContainer.subviews = @[ringtonePill, hiddenName, peerNameLabel];
        chatVC.navigationItem.titleView = chatTitleContainer;
        CHECK([[BSSChatSyncStatus primaryTitleFromController:chatVC] isEqualToString:@"何美"]);

        // Fallback to navigationItem.title / vc.title when titleView has no valid name
        chatVC.navigationItem.titleView = nil;
        chatVC.navigationItem.title = @"工作群(18)";
        CHECK([[BSSChatSyncStatus primaryTitleFromController:chatVC] isEqualToString:@"工作群(18)"]);

        chatVC.navigationItem.title = @"收取中...";
        chatVC.title = @"客户A";
        CHECK([[BSSChatSyncStatus primaryTitleFromController:chatVC] isEqualToString:@"客户A"]);

        // 5. Locating NewMainFrameViewController from chat controller's navigation stack
        MockNavController *nav = [MockNavController new];
        nav.viewControllers = @[mainVC, chatVC];
        chatVC.navigationController = nav;
        CHECK([BSSChatSyncStatus findMainControllerFromChatController:chatVC] == mainVC);

        // 6. Locating NewMainFrameViewController via tabBarController when chat is on another stack
        MockNavController *otherNav = [MockNavController new];
        otherNav.viewControllers = @[chatVC];
        MockNavController *tab0Nav = [MockNavController new];
        tab0Nav.viewControllers = @[mainVC];
        MockTabController *tab = [MockTabController new];
        tab.viewControllers = @[tab0Nav, otherNav];
        chatVC.navigationController = otherNav;
        chatVC.tabBarController = tab;
        CHECK([BSSChatSyncStatus findMainControllerFromChatController:chatVC] == mainVC);

        // 7. Liquid Glass host version gating (only WeChat >= 8.0.80)
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:nil] == NO);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@""] == NO);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"invalid"] == NO);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"7.0.21"] == NO);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"8.0.50"] == NO);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"8.0.79"] == NO);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"8.0.80"] == YES);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"8.0.81"] == YES);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"8.0.100"] == YES);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"8.1.0"] == YES);
        CHECK([BSSChatSyncStatus isLiquidGlassHostVersionSupported:@"9.0.0"] == YES);

        // Nil safety
        CHECK([BSSChatSyncStatus findMainControllerFromChatController:nil] == nil);
        CHECK([BSSChatSyncStatus stateFromMainController:nil sourceUsed:nil] == BSSChatSyncStateIdle);
        CHECK([BSSChatSyncStatus primaryTitleFromController:nil] == nil);

        printf("PASS: %lu chat sync status checks\n", (unsigned long)checks);
    }
    return 0;
}
