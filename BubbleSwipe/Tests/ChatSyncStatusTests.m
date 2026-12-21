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

@interface MockLabel : NSObject
@property(nonatomic, copy) NSString *text;
@property(nonatomic, assign) BOOL isHidden;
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

        // 2. Display text & spinner visibility
        CHECK([[BSSChatSyncStatus displayTextForState:BSSChatSyncStateReceiving] isEqualToString:@"收取中..."]);
        CHECK([[BSSChatSyncStatus displayTextForState:BSSChatSyncStateConnecting] isEqualToString:@"连接中..."]);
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

        // 4. Locating NewMainFrameViewController from chat controller's navigation stack
        MockChatController *chatVC = [MockChatController new];
        MockNavController *nav = [MockNavController new];
        nav.viewControllers = @[mainVC, chatVC];
        chatVC.navigationController = nav;
        CHECK([BSSChatSyncStatus findMainControllerFromChatController:chatVC] == mainVC);

        // 5. Locating NewMainFrameViewController via tabBarController when chat is on another stack
        MockNavController *otherNav = [MockNavController new];
        otherNav.viewControllers = @[chatVC];
        MockNavController *tab0Nav = [MockNavController new];
        tab0Nav.viewControllers = @[mainVC];
        MockTabController *tab = [MockTabController new];
        tab.viewControllers = @[tab0Nav, otherNav];
        chatVC.navigationController = otherNav;
        chatVC.tabBarController = tab;
        CHECK([BSSChatSyncStatus findMainControllerFromChatController:chatVC] == mainVC);

        // Nil safety
        CHECK([BSSChatSyncStatus findMainControllerFromChatController:nil] == nil);
        CHECK([BSSChatSyncStatus stateFromMainController:nil sourceUsed:nil] == BSSChatSyncStateIdle);

        printf("PASS: %lu chat sync status checks\n", (unsigned long)checks);
    }
    return 0;
}
