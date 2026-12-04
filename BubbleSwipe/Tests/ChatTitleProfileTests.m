#import <Foundation/Foundation.h>
#import "BSChatTitleProfile.h"
#include <stdio.h>
#include <stdlib.h>

static NSUInteger checks = 0;
#define CHECK(x) do { checks++; if (!(x)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x); exit(1); } } while (0)

@interface FakeContact : NSObject
@property(nonatomic, copy) NSString *m_nsUsrName;
@property(nonatomic) BOOL chatroomFlag;
@property(nonatomic) BOOL exposeIsChatroom;
@end

@implementation FakeContact
- (BOOL)isChatroom { return self.chatroomFlag; }
- (BOOL)respondsToSelector:(SEL)aSelector {
    if (aSelector == @selector(isChatroom)) return self.exposeIsChatroom;
    return [super respondsToSelector:aSelector];
}
@end

@interface FakeNav : NSObject
@property(nonatomic, strong) id pushedVC;
@property(nonatomic) BOOL pushedAnimated;
@property(nonatomic) NSUInteger pushCount;
- (void)pushViewController:(id)vc animated:(BOOL)animated;
@end
@implementation FakeNav
- (void)pushViewController:(id)vc animated:(BOOL)animated {
    self.pushedVC = vc;
    self.pushedAnimated = animated;
    self.pushCount++;
}
@end

@interface FakeSearchHelper : NSObject
@property(nonatomic) NSUInteger startSearchCount;
@property(nonatomic) BOOL throwOnStart;
- (void)startSearch;
@end
@implementation FakeSearchHelper
- (void)startSearch {
    if (self.throwOnStart) @throw [NSException exceptionWithName:@"SearchBoom" reason:@"boom" userInfo:nil];
    self.startSearchCount++;
}
@end

static BOOL gAllowCreateMsgSearchHelper = NO;
static __weak id gLastCreatedHelperController = nil;
static __weak id gLastCreatedHelperDelegate = nil;
static NSUInteger gCreatedHelperStartCount = 0;

@interface MsgSearchHelper : NSObject
@property(nonatomic, weak) id contentsController;
@property(nonatomic, weak) id m_delegate;
- (instancetype)initWithContentsController:(id)controller;
- (void)startSearch;
@end

@implementation MsgSearchHelper
- (instancetype)initWithContentsController:(id)controller {
    if (!gAllowCreateMsgSearchHelper) return nil;
    if ((self = [super init])) {
        _contentsController = controller;
        gLastCreatedHelperController = controller;
    }
    return self;
}
- (void)setM_delegate:(id)m_delegate {
    _m_delegate = m_delegate;
    gLastCreatedHelperDelegate = m_delegate;
}
- (void)startSearch {
    gCreatedHelperStartCount++;
}
@end

@interface FakeLogicDelegate : NSObject
@property(nonatomic, strong) id contact;
@property(nonatomic, strong) id openedContact;
@property(nonatomic) NSUInteger openContactCount;
@property(nonatomic) NSUInteger openDetailCount;
@property(nonatomic) NSUInteger openSearchCount;
@property(nonatomic) BOOL throwOnOpenContact;
@property(nonatomic) BOOL exposeOpenMsgSearch;
- (id)GetContact;
- (void)OpenContactInfo:(id)contact;
- (void)OpenDetailInfo;
- (void)openMsgSearch;
@end

@implementation FakeLogicDelegate
- (id)GetContact { return self.contact; }
- (void)OpenContactInfo:(id)contact {
    if (self.throwOnOpenContact) @throw [NSException exceptionWithName:@"TestException" reason:@"boom" userInfo:nil];
    self.openedContact = contact;
    self.openContactCount++;
}
- (void)OpenDetailInfo { self.openDetailCount++; }
- (void)openMsgSearch { self.openSearchCount++; }
- (BOOL)respondsToSelector:(SEL)aSelector {
    if (aSelector == @selector(openMsgSearch)) return self.exposeOpenMsgSearch;
    return [super respondsToSelector:aSelector];
}
@end

@interface FakeRoomContentLogicController : FakeLogicDelegate
@end
@implementation FakeRoomContentLogicController
@end

@interface FakeChatVC : NSObject
@property(nonatomic, strong) id contact;
@property(nonatomic, strong) id m_delegate;
@property(nonatomic, strong) FakeNav *navigationController;
@property(nonatomic, strong) FakeSearchHelper *m_msgSearchHelper;
@property(nonatomic) BOOL exposeVCOpenContact;
@property(nonatomic) BOOL exposeVCOpenChatInfo;
@property(nonatomic) BOOL exposeVCOnSearchButton;
@property(nonatomic) BOOL exposeVCOnSearchItem;
@property(nonatomic) BOOL exposeVCOpenMsgSearch;
@property(nonatomic) BOOL lazyInitHelper;
@property(nonatomic) int lastInitScene;
@property(nonatomic, strong) id vcOpenedContact;
@property(nonatomic) NSUInteger vcOpenChatInfoCount;
@property(nonatomic) NSUInteger vcOnSearchButtonCount;
@property(nonatomic) NSUInteger vcOnSearchItemCount;
@property(nonatomic) NSUInteger vcOpenMsgSearchCount;
- (id)GetContact;
- (void)OpenContactInfo:(id)contact;
- (void)openChatInfo:(id)sender;
- (void)onSearchButton:(id)sender;
- (void)onSearchItem;
- (void)openMsgSearch;
- (void)initMsgSearchHelper:(int)scene;
@end

@implementation FakeChatVC
- (id)GetContact { return self.contact; }
- (void)OpenContactInfo:(id)contact { self.vcOpenedContact = contact; }
- (void)openChatInfo:(id)sender { (void)sender; self.vcOpenChatInfoCount++; }
- (void)onSearchButton:(id)sender { (void)sender; self.vcOnSearchButtonCount++; }
- (void)onSearchItem { self.vcOnSearchItemCount++; }
- (void)openMsgSearch { self.vcOpenMsgSearchCount++; }
- (void)initMsgSearchHelper:(int)scene {
    self.lastInitScene = scene;
    if (self.lazyInitHelper && !self.m_msgSearchHelper) {
        self.m_msgSearchHelper = [FakeSearchHelper new];
    }
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    if (aSelector == @selector(OpenContactInfo:)) return self.exposeVCOpenContact;
    if (aSelector == @selector(openChatInfo:)) return self.exposeVCOpenChatInfo;
    if (aSelector == @selector(onSearchButton:)) return self.exposeVCOnSearchButton;
    if (aSelector == @selector(onSearchItem)) return self.exposeVCOnSearchItem;
    if (aSelector == @selector(openMsgSearch)) return self.exposeVCOpenMsgSearch;
    if (aSelector == @selector(initMsgSearchHelper:)) return self.lazyInitHelper;
    return [super respondsToSelector:aSelector];
}
@end

@interface ContactInfoViewController : NSObject
@property(nonatomic, strong) id m_contact;
@end
@implementation ContactInfoViewController
@end

@interface FakeFallbackOnlyVC : NSObject
@property(nonatomic, strong) id m_contact;
@property(nonatomic, strong) FakeNav *navigationController;
@end
@implementation FakeFallbackOnlyVC
@end

@interface FakeBadSigVC : NSObject
@property(nonatomic, strong) id contact;
- (id)GetContact;
- (NSInteger)OpenContactInfo:(id)contact;
- (NSInteger)openMsgSearch;
@end
@implementation FakeBadSigVC
- (id)GetContact { return self.contact; }
- (NSInteger)OpenContactInfo:(id)contact { (void)contact; return 42; }
- (NSInteger)openMsgSearch { return 99; }
@end

int main(void) {
    @autoreleasepool {
        // 1. Nil safety
        CHECK([BSSChatTitleProfile contactForController:nil] == nil);
        CHECK([BSSChatTitleProfile chatKindForController:nil contact:nil] == BSSChatKindUnknown);
        CHECK(![BSSChatTitleProfile openDetailForController:nil]);
        CHECK(![BSSChatTitleProfile openSearchForController:nil]);

        // 2. Single chat tap -> delegate.OpenContactInfo:
        FakeContact *peer = [FakeContact new];
        peer.m_nsUsrName = @"wxid_alice123";
        peer.exposeIsChatroom = YES;
        peer.chatroomFlag = NO;
        FakeLogicDelegate *delegate = [FakeLogicDelegate new];
        delegate.contact = peer;
        FakeChatVC *singleVC = [FakeChatVC new];
        singleVC.contact = peer;
        singleVC.m_delegate = delegate;
        singleVC.exposeVCOpenContact = NO;
        singleVC.exposeVCOpenChatInfo = YES;

        CHECK([BSSChatTitleProfile contactForController:singleVC] == peer);
        CHECK([BSSChatTitleProfile chatKindForController:singleVC contact:nil] == BSSChatKindSingle);
        NSString *route = nil;
        CHECK([BSSChatTitleProfile openDetailForController:singleVC routeUsed:&route]);
        CHECK([route isEqualToString:@"delegate.OpenContactInfo:"]);
        CHECK(delegate.openedContact == peer);
        CHECK(delegate.openContactCount == 1);
        CHECK(singleVC.vcOpenChatInfoCount == 0);

        // 3. Single chat via vc.OpenContactInfo: when exposed directly on VC
        singleVC.exposeVCOpenContact = YES;
        CHECK([BSSChatTitleProfile openDetailForController:singleVC routeUsed:&route]);
        CHECK([route isEqualToString:@"vc.OpenContactInfo:"]);
        CHECK(singleVC.vcOpenedContact == peer);

        // 4. OpenIM single chat (@openim)
        FakeContact *openimPeer = [FakeContact new];
        openimPeer.m_nsUsrName = @"25984999999@openim";
        openimPeer.exposeIsChatroom = NO;
        FakeLogicDelegate *openimDelegate = [FakeLogicDelegate new];
        openimDelegate.contact = openimPeer;
        FakeChatVC *openimVC = [FakeChatVC new];
        openimVC.m_delegate = openimDelegate;
        CHECK([BSSChatTitleProfile contactForController:openimVC] == openimPeer);
        CHECK([BSSChatTitleProfile chatKindForController:openimVC contact:nil] == BSSChatKindSingle);
        CHECK([BSSChatTitleProfile openDetailForController:openimVC routeUsed:&route]);
        CHECK([route isEqualToString:@"delegate.OpenContactInfo:"]);
        CHECK(openimDelegate.openedContact == openimPeer);

        // 5. Single chat fallback to ContactInfoViewController push
        FakeFallbackOnlyVC *fallbackVC = [FakeFallbackOnlyVC new];
        fallbackVC.m_contact = peer;
        fallbackVC.navigationController = [FakeNav new];
        CHECK([BSSChatTitleProfile openDetailForController:fallbackVC routeUsed:&route]);
        CHECK([route isEqualToString:@"push.ContactInfoViewController"]);
        CHECK(fallbackVC.navigationController.pushCount == 1);
        CHECK(fallbackVC.navigationController.pushedAnimated);
        CHECK([fallbackVC.navigationController.pushedVC isKindOfClass:ContactInfoViewController.class]);
        CHECK([(ContactInfoViewController *)fallbackVC.navigationController.pushedVC m_contact] == peer);

        // 6. Exception in delegate.OpenContactInfo: falls back cleanly
        FakeLogicDelegate *throwingDelegate = [FakeLogicDelegate new];
        throwingDelegate.contact = peer;
        throwingDelegate.throwOnOpenContact = YES;
        FakeChatVC *throwVC = [FakeChatVC new];
        throwVC.contact = peer;
        throwVC.m_delegate = throwingDelegate;
        throwVC.navigationController = [FakeNav new];
        CHECK([BSSChatTitleProfile openDetailForController:throwVC routeUsed:&route]);
        CHECK([route isEqualToString:@"push.ContactInfoViewController"]);
        CHECK(throwVC.navigationController.pushCount == 1);

        // 7. Group chat (@chatroom) opens vc.openChatInfo:
        FakeContact *group = [FakeContact new];
        group.m_nsUsrName = @"123456789@chatroom";
        group.exposeIsChatroom = YES;
        group.chatroomFlag = YES;
        FakeLogicDelegate *groupDelegate = [FakeLogicDelegate new];
        groupDelegate.contact = group;
        FakeChatVC *groupVC = [FakeChatVC new];
        groupVC.contact = group;
        groupVC.m_delegate = groupDelegate;
        groupVC.exposeVCOpenChatInfo = YES;
        groupVC.exposeVCOpenContact = YES;
        CHECK([BSSChatTitleProfile chatKindForController:groupVC contact:nil] == BSSChatKindGroup);
        CHECK([BSSChatTitleProfile openDetailForController:groupVC routeUsed:&route]);
        CHECK([route isEqualToString:@"vc.openChatInfo:"]);
        CHECK(groupVC.vcOpenChatInfoCount == 1);
        CHECK(groupVC.vcOpenedContact == nil);
        CHECK(groupDelegate.openContactCount == 0);

        // 8. OpenIM group chat (@im.chatroom) falls back to delegate.OpenDetailInfo
        FakeContact *openimGroup = [FakeContact new];
        openimGroup.m_nsUsrName = @"99887766@im.chatroom";
        openimGroup.exposeIsChatroom = NO;
        FakeLogicDelegate *openimGroupDelegate = [FakeLogicDelegate new];
        openimGroupDelegate.contact = openimGroup;
        FakeChatVC *openimGroupVC = [FakeChatVC new];
        openimGroupVC.contact = openimGroup;
        openimGroupVC.m_delegate = openimGroupDelegate;
        openimGroupVC.exposeVCOpenChatInfo = NO;
        CHECK([BSSChatTitleProfile chatKindForController:openimGroupVC contact:nil] == BSSChatKindGroup);
        CHECK([BSSChatTitleProfile openDetailForController:openimGroupVC routeUsed:&route]);
        CHECK([route isEqualToString:@"delegate.OpenDetailInfo"]);
        CHECK(openimGroupDelegate.openDetailCount == 1);

        // 9. Group detection by RoomContentLogicController class name
        FakeRoomContentLogicController *roomLogic = [FakeRoomContentLogicController new];
        FakeChatVC *roomOnlyVC = [FakeChatVC new];
        roomOnlyVC.m_delegate = roomLogic;
        roomOnlyVC.exposeVCOpenChatInfo = NO;
        CHECK([BSSChatTitleProfile chatKindForController:roomOnlyVC contact:nil] == BSSChatKindGroup);
        CHECK([BSSChatTitleProfile openDetailForController:roomOnlyVC routeUsed:&route]);
        CHECK([route isEqualToString:@"delegate.OpenDetailInfo"]);
        CHECK(roomLogic.openDetailCount == 1);

        // 10. Long-press search: existing m_msgSearchHelper.startSearch takes priority over onSearchButton:
        gAllowCreateMsgSearchHelper = NO;
        FakeChatVC *helperVC = [FakeChatVC new];
        helperVC.m_msgSearchHelper = [FakeSearchHelper new];
        helperVC.exposeVCOnSearchButton = YES;
        CHECK([BSSChatTitleProfile openSearchForController:helperVC routeUsed:&route]);
        CHECK([route isEqualToString:@"helper.startSearch"]);
        CHECK(helperVC.m_msgSearchHelper.startSearchCount == 1);
        CHECK(helperVC.vcOnSearchButtonCount == 0);

        // 11. Long-press search: lazy initMsgSearchHelper:1 then startSearch
        FakeChatVC *lazyVC = [FakeChatVC new];
        lazyVC.lazyInitHelper = YES;
        lazyVC.exposeVCOnSearchButton = YES;
        CHECK([BSSChatTitleProfile openSearchForController:lazyVC routeUsed:&route]);
        CHECK([route isEqualToString:@"helper.startSearch"]);
        CHECK(lazyVC.lastInitScene == 1);
        CHECK(lazyVC.m_msgSearchHelper.startSearchCount == 1);
        CHECK(lazyVC.vcOnSearchButtonCount == 0);

        // 12. Long-press search: direct MsgSearchHelper creation + reuse via associated object
        gAllowCreateMsgSearchHelper = YES;
        gCreatedHelperStartCount = 0;
        FakeChatVC *createVC = [FakeChatVC new];
        createVC.exposeVCOnSearchButton = YES;
        CHECK([BSSChatTitleProfile openSearchForController:createVC routeUsed:&route]);
        CHECK([route isEqualToString:@"createdHelper.startSearch"]);
        CHECK(gLastCreatedHelperController == createVC);
        CHECK(gLastCreatedHelperDelegate == createVC);
        CHECK(gCreatedHelperStartCount == 1);
        CHECK(createVC.vcOnSearchButtonCount == 0);
        // Second call reuses the retained MsgSearchHelper instead of recreating
        CHECK([BSSChatTitleProfile openSearchForController:createVC routeUsed:&route]);
        CHECK([route isEqualToString:@"helper.startSearch"]);
        CHECK(gCreatedHelperStartCount == 2);
        gAllowCreateMsgSearchHelper = NO;

        // 13. Long-press search: helper throws -> falls back to delegate.openMsgSearch
        FakeLogicDelegate *searchDelegate = [FakeLogicDelegate new];
        searchDelegate.exposeOpenMsgSearch = YES;
        FakeSearchHelper *badHelper = [FakeSearchHelper new];
        badHelper.throwOnStart = YES;
        FakeChatVC *fallbackSearchVC = [FakeChatVC new];
        fallbackSearchVC.m_msgSearchHelper = badHelper;
        fallbackSearchVC.m_delegate = searchDelegate;
        CHECK([BSSChatTitleProfile openSearchForController:fallbackSearchVC routeUsed:&route]);
        CHECK([route isEqualToString:@"delegate.openMsgSearch"]);
        CHECK(searchDelegate.openSearchCount == 1);

        // 14. Last-resort VC fallback: onSearchItem and onSearchButton:
        FakeChatVC *itemSearchVC = [FakeChatVC new];
        itemSearchVC.exposeVCOnSearchItem = YES;
        CHECK([BSSChatTitleProfile openSearchForController:itemSearchVC routeUsed:&route]);
        CHECK([route isEqualToString:@"vc.onSearchItem"]);
        CHECK(itemSearchVC.vcOnSearchItemCount == 1);

        FakeChatVC *btnSearchVC = [FakeChatVC new];
        btnSearchVC.exposeVCOnSearchButton = YES;
        CHECK([BSSChatTitleProfile openSearchForController:btnSearchVC routeUsed:&route]);
        CHECK([route isEqualToString:@"vc.onSearchButton:"]);
        CHECK(btnSearchVC.vcOnSearchButtonCount == 1);

        // 15. Invalid return signatures are skipped safely
        FakeBadSigVC *badSigVC = [FakeBadSigVC new];
        badSigVC.contact = peer;
        CHECK(![BSSChatTitleProfile openDetailForController:badSigVC routeUsed:&route]);
        CHECK(route == nil);
        CHECK(![BSSChatTitleProfile openSearchForController:badSigVC routeUsed:&route]);
        CHECK(route == nil);

        printf("PASS: %lu chat title profile & search checks (MsgSearchHelper primary, reuse, fallback, exception & signature safety)\n", (unsigned long)checks);
    }
    return 0;
}
