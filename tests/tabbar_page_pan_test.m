#import <UIKit/UIKit.h>
#import "DKTabBarPagePan.h"

static NSUInteger checks;
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"Regression" reason:message userInfo:nil];
}

static void pumpRunLoop(NSTimeInterval seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
}

static void runTests(UIWindow *window) {
    UITabBarController *tabController = [[UITabBarController alloc] init];
    UIViewController *homeRoot = [[UIViewController alloc] init];
    UIViewController *messageRoot = [[UIViewController alloc] init];
    UIViewController *profileRoot = [[UIViewController alloc] init];
    UINavigationController *homeNav = [[UINavigationController alloc] initWithRootViewController:homeRoot];
    UINavigationController *messageNav = [[UINavigationController alloc] initWithRootViewController:messageRoot];
    UINavigationController *profileNav = [[UINavigationController alloc] initWithRootViewController:profileRoot];
    homeNav.navigationBarHidden = YES;
    messageNav.navigationBarHidden = YES;
    profileNav.navigationBarHidden = YES;
    tabController.viewControllers = @[ homeNav, messageNav, profileNav ];
    tabController.tabBar.hidden = YES;

    window.rootViewController = tabController;
    [window makeKeyAndVisible];
    [tabController.view setNeedsLayout];
    [tabController.view layoutIfNeeded];
    pumpRunLoop(0.05);

    CGRect bounds = window.bounds;
    CGFloat screenW = CGRectGetWidth(bounds);
    CGFloat screenH = CGRectGetHeight(bounds);

    UIView *douyinBar = [[UIView alloc] initWithFrame:CGRectMake(0, screenH - 83.0, screenW, 83.0)];
    UIView *glassHost = [[UIView alloc] initWithFrame:CGRectMake(36, 0, screenW - 72, 83.0)];
    UIView *plusKey = [[UIView alloc] initWithFrame:CGRectMake(screenW - 76, 0, 62, 62)];
    [douyinBar addSubview:glassHost];
    [douyinBar addSubview:plusKey];
    [tabController.view addSubview:douyinBar];

    expect(DKTabBarControllerForView(douyinBar) == tabController, @"resolves owning UITabBarController");
    expect(DKTabBarHostIsVisibleOnScreen(glassHost, douyinBar), @"visible on-screen glass dock passes visibility check");

    // 1. 首页：横向频道分页容器内含 推荐(AWEFeedTableView) 与 商城(嵌套滚动 / Lynx 正文) + 顶栏频道条。
    tabController.selectedIndex = 0;
    [homeRoot.view layoutIfNeeded];

    UIScrollView *homePager = [[UIScrollView alloc] initWithFrame:homeRoot.view.bounds];
    homePager.pagingEnabled = YES;
    homePager.contentSize = CGSizeMake(screenW * 3.0, screenH);
    [homeRoot.view addSubview:homePager];

    UITableView *feedTable = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, screenW, screenH) style:UITableViewStylePlain];
    feedTable.contentSize = CGSizeMake(screenW, screenH * 5.0);
    UIView *feedCellBody = [[UIView alloc] initWithFrame:CGRectMake(0, 0, screenW, screenH)];
    [feedTable addSubview:feedCellBody];
    [homePager addSubview:feedTable];

    // 商城双层嵌套滚动：外层商城容器 + 内层商品瀑布流 UICollectionView。
    UIScrollView *mallOuter = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, screenW, screenH)];
    mallOuter.contentSize = CGSizeMake(screenW, screenH + 300.0);
    [homePager addSubview:mallOuter];
    UICollectionViewFlowLayout *mallLayout = [[UICollectionViewFlowLayout alloc] init];
    mallLayout.scrollDirection = UICollectionViewScrollDirectionVertical;
    UICollectionView *mallInner = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 120, screenW, screenH - 120)
                                                     collectionViewLayout:mallLayout];
    mallInner.contentSize = CGSizeMake(screenW, screenH * 2.0);
    UIView *mallCard = [[UIView alloc] initWithFrame:CGRectMake(12, 20, 180, 240)];
    [mallInner addSubview:mallCard];
    [mallOuter addSubview:mallInner];

    // 商城 Lynx 自定义非 UIScrollView 正文容器。
    UIView *mallLynxBody = [[UIView alloc] initWithFrame:CGRectMake(0, 140, screenW, 420)];
    [homePager addSubview:mallLynxBody];

    // 首页顶栏横向频道条（高度 44pt）。
    UIScrollView *topBarStrip = [[UIScrollView alloc] initWithFrame:CGRectMake(120, 62, 160, 44)];
    topBarStrip.contentSize = CGSizeMake(240, 44);
    UIView *topBarTab = [[UIView alloc] initWithFrame:CGRectMake(10, 0, 50, 44)];
    [topBarStrip addSubview:topBarTab];
    [homeRoot.view addSubview:topBarStrip];

    BOOL (^matchFeed)(UITableView *) = ^BOOL(UITableView *table) {
        return table == feedTable;
    };

    expect(!DKTabBarScrollViewIsVerticalCandidate(homePager), @"horizontal home pager is rejected");
    expect(!DKTabBarScrollViewIsVerticalCandidate(topBarStrip), @"top bar horizontal segment strip is rejected");
    expect(DKTabBarScrollViewIsVerticalCandidate(mallOuter), @"mall outer vertical scroll view is accepted");
    expect(DKTabBarScrollViewIsVerticalCandidate(mallInner), @"mall inner vertical collection view is accepted");

    UIScrollView *primary = nil;
    UIScrollView *outer = nil;
    DKTabBarPageTouchRoute route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, feedCellBody, CGPointMake(200, 400),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteNativeFeedTable && primary == nil && outer == nil,
           @"native AWEFeedTableView yields to feed pan without double-firing");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, mallCard, CGPointMake(100, 320),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageScroll && primary == mallInner && outer == mallOuter,
           @"nested Mall scroll views resolve both inner primary and outer container");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, mallLynxBody, CGPointMake(200, 360),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageBody && primary == nil && outer == nil,
           @"Mall Lynx non-scroll body falls back to PageBody route");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, topBarTab, CGPointMake(160, 80),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"top bar strip touch is ignored");

    // 2. 消息页：短聊天列表 UITableView + 内部横向好友头像行 UICollectionView + 空态兜底。
    tabController.selectedIndex = 1;
    [tabController.view layoutIfNeeded];
    [messageRoot.view layoutIfNeeded];

    UITableView *chatTable = [[UITableView alloc] initWithFrame:CGRectMake(0, 106, screenW, screenH - 106) style:UITableViewStylePlain];
    chatTable.alwaysBounceVertical = NO;
    chatTable.contentSize = CGSizeMake(screenW, 180.0); // 短列表（仅 2 条会话）
    UIView *chatCell = [[UIView alloc] initWithFrame:CGRectMake(0, 140, screenW, 72)];
    [chatTable addSubview:chatCell];

    UICollectionViewFlowLayout *avatarFlow = [[UICollectionViewFlowLayout alloc] init];
    avatarFlow.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    UICollectionView *avatarRow = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, screenW, 136)
                                                     collectionViewLayout:avatarFlow];
    avatarRow.contentSize = CGSizeMake(screenW * 2.0, 136);
    UIView *avatarCell = [[UIView alloc] initWithFrame:CGRectMake(12, 12, 64, 96)];
    [avatarRow addSubview:avatarCell];
    [chatTable addSubview:avatarRow];
    [messageRoot.view addSubview:chatTable];

    expect(!DKTabBarScrollViewIsVerticalCandidate(avatarRow), @"message horizontal avatar row is rejected");
    expect(DKTabBarScrollViewIsVerticalCandidate(chatTable), @"short message chat table is accepted even with alwaysBounceVertical=NO");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, chatCell, CGPointMake(180, 320),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageScroll && primary == chatTable && outer == nil,
           @"message chat list routes to PageScroll");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, avatarCell, CGPointMake(40, 180),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageScroll && primary == chatTable && outer == nil,
           @"touch on horizontal avatar row skips avatar row and binds enclosing vertical chat table");

    UIView *messageEmpty = [[UIView alloc] initWithFrame:CGRectMake(0, 106, screenW, screenH - 106)];
    [messageRoot.view addSubview:messageEmpty];
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, messageEmpty, CGPointMake(200, 380),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageBody, @"message empty-state body routes to PageBody");

    // 3. 个人主页（我）：完全复刻 debug_dump_2 实机树（横向分页 + contentInset.top=541 单作品短列表 + 禁用内层头表 + 横向分段条）。
    tabController.selectedIndex = 2;
    [tabController.view layoutIfNeeded];
    [profileRoot.view layoutIfNeeded];

    UIScrollView *profilePager = [[UIScrollView alloc] initWithFrame:profileRoot.view.bounds];
    profilePager.pagingEnabled = YES;
    profilePager.contentSize = CGSizeMake(screenW * 6.0, screenH);
    [profileRoot.view addSubview:profilePager];

    UICollectionViewFlowLayout *profileLayout = [[UICollectionViewFlowLayout alloc] init];
    profileLayout.scrollDirection = UICollectionViewScrollDirectionVertical;
    UICollectionView *profileCV = [[UICollectionView alloc] initWithFrame:profileRoot.view.bounds
                                                     collectionViewLayout:profileLayout];
    profileCV.alwaysBounceVertical = NO;
    profileCV.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    profileCV.contentInset = UIEdgeInsetsMake(541.0, 0.0, 127.0, 0.0);
    profileCV.contentSize = CGSizeMake(screenW, 200.33);
    profileCV.contentOffset = CGPointMake(0.0, -541.0);
    [profilePager addSubview:profileCV];

    UICollectionViewFlowLayout *headerLayout = [[UICollectionViewFlowLayout alloc] init];
    UICollectionView *disabledHeaderCV = [[UICollectionView alloc] initWithFrame:CGRectMake(0, -425, screenW, 385)
                                                            collectionViewLayout:headerLayout];
    disabledHeaderCV.scrollEnabled = NO;
    UIView *headerBio = [[UIView alloc] initWithFrame:CGRectMake(16, 120, 300, 40)];
    [disabledHeaderCV addSubview:headerBio];
    [profileCV addSubview:disabledHeaderCV];

    UIScrollView *profileTabStrip = [[UIScrollView alloc] initWithFrame:CGRectMake(0, -40, screenW, 40)];
    profileTabStrip.contentSize = CGSizeMake(screenW + 40.0, 40.0);
    UIView *profileTabButton = [[UIView alloc] initWithFrame:CGRectMake(12, 0, 80, 40)];
    [profileTabStrip addSubview:profileTabButton];
    [profileCV addSubview:profileTabStrip];

    expect(!DKTabBarScrollViewIsVerticalCandidate(profilePager), @"profile horizontal pager is rejected");
    expect(!DKTabBarScrollViewIsVerticalCandidate(disabledHeaderCV), @"disabled header collection view is rejected");
    expect(!DKTabBarScrollViewIsVerticalCandidate(profileTabStrip), @"profile 40pt horizontal tab strip is rejected");
    expect(DKTabBarScrollViewIsVerticalCandidate(profileCV),
           @"profile single-video collection view with contentInset.top=541 is accepted");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, headerBio, CGPointMake(120, 260),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageScroll && primary == profileCV && outer == nil,
           @"profile header touch skips disabled header CV and binds main vertical profile CV");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, profileTabButton, CGPointMake(40, 520),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRoutePageScroll && primary == profileCV && outer == nil,
           @"profile tab strip touch skips 40pt strip and binds main vertical profile CV");

    // 4. 误触与安全边界校验：底栏、圆键、滑块、推页、弹窗、覆盖层、侧栏滑出屏幕。
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, glassHost, CGPointMake(200, screenH - 40),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"touch inside glass Dock is ignored");

    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, plusKey, CGPointMake(screenW - 45, screenH - 40),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"touch inside camera plusKey is ignored");

    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(20, 40, 200, 30)];
    [profileCV addSubview:slider];
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, slider, CGPointMake(100, 600),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"touch inside UISlider is ignored");
    [slider removeFromSuperview];

    UIView *tabOverlay = [[UIView alloc] initWithFrame:tabController.view.bounds];
    [tabController.view insertSubview:tabOverlay belowSubview:douyinBar];
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, tabOverlay, CGPointMake(200, 400),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"overlay above selected root VC is ignored");
    [tabOverlay removeFromSuperview];

    // 侧栏滑出超过一半屏幕宽 → 拒绝。
    CGRect origBarFrame = douyinBar.frame;
    douyinBar.frame = CGRectOffset(origBarFrame, screenW * 0.75, 0);
    expect(!DKTabBarHostIsVisibleOnScreen(glassHost, douyinBar), @"offscreen sidebar-shifted dock is rejected");
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, headerBio, CGPointMake(120, 260),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"touch while dock is slid offscreen is ignored");
    douyinBar.frame = origBarFrame;

    // 隐藏底栏 → 拒绝。
    douyinBar.hidden = YES;
    expect(!DKTabBarHostIsVisibleOnScreen(glassHost, douyinBar), @"hidden dock is rejected");
    douyinBar.hidden = NO;

    // Push 二级详情页 → 拒绝。
    UIViewController *detailVC = [[UIViewController alloc] init];
    [profileNav pushViewController:detailVC animated:NO];
    [detailVC.view layoutIfNeeded];
    UIScrollView *detailScroll = [[UIScrollView alloc] initWithFrame:detailVC.view.bounds];
    detailScroll.contentSize = CGSizeMake(screenW, screenH * 2.0);
    [detailVC.view addSubview:detailScroll];
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, detailScroll, CGPointMake(200, 400),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"pushed detail VC is ignored");
    [profileNav popToRootViewControllerAnimated:NO];

    // 模态弹窗 → 拒绝。
    UIViewController *modalVC = [[UIViewController alloc] init];
    modalVC.modalPresentationStyle = UIModalPresentationOverFullScreen;
    [tabController presentViewController:modalVC animated:NO completion:nil];
    pumpRunLoop(0.05);
    route = DKTabBarClassifyPageTouch(
        tabController, glassHost, douyinBar, plusKey, headerBio, CGPointMake(120, 260),
        matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore, @"presented modal blocks page Dock pan");
    [tabController dismissViewControllerAnimated:NO completion:nil];
    pumpRunLoop(0.05);
}

@interface TestDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation TestDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;
    (void)options;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:NO block:^(__unused NSTimer *timer) {
        NSString *result;
        @try {
            runTests(self.window);
            result = [NSString stringWithFormat:@"PASS %lu multi-page TabBar pan UIKit regression checks\n", (unsigned long)checks];
        } @catch (NSException *exception) {
            result = [NSString stringWithFormat:@"FAIL after %lu checks: %@\n", (unsigned long)checks, exception.reason];
        }
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        [result writeToURL:[documents URLByAppendingPathComponent:@"page-pan-result.txt"]
               atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestDelegate.class)); }
}
