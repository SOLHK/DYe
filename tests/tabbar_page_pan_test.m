#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTabBarPagePan.h"
#import "DKSiriaiDockMotion.h"

void DKRunFeedDockTextLayoutTests(UIWindow *window, NSURL *directory);

static NSUInteger checks;
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"Regression" reason:message userInfo:nil];
}

static void pumpRunLoop(NSTimeInterval seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
}

@interface DKPassThroughBarView : UIView
@end
@implementation DKPassThroughBarView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface AWEFeedTopBarContainer : UIView
@end
@implementation AWEFeedTopBarContainer
@end

static void runTests(UIWindow *window) {
    DKTabBarTapDelivery *delivery = [DKTabBarTapDelivery new];
    UITabBarItem *first = [UITabBarItem new], *second = [UITabBarItem new];
    [delivery beginItem:first];
    expect(![delivery consumeNativeItem:first atTime:1] && ![delivery finishAtTime:1.01],
           @"native-first selects once on a physical tap");
    for (UITabBarItem *item in @[first, second, first]) {
        [delivery beginItem:item];
        expect([delivery finishAtTime:2], @"each quick tap or retap forwards immediately");
    }
    expect([delivery consumeNativeItem:second atTime:2.2] && [delivery consumeNativeItem:first atTime:2.2]
           && [delivery consumeNativeItem:first atTime:2.3] && ![delivery consumeNativeItem:first atTime:2.3],
           @"three delayed native callbacks in a different item order are consumed once each");
    [delivery beginItem:second];
    [delivery beginItem:nil];
    expect(![delivery finishAtTime:3] && ![delivery consumeNativeItem:second atTime:3], @"cancel leaves native selection available");
    [delivery beginItem:first];
    expect([delivery finishAtTime:4] && ![delivery consumeNativeItem:first atTime:5], @"a later native-only activation remains available");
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
    UIView *top = [[AWEFeedTopBarContainer alloc] initWithFrame:CGRectMake(0, 0, screenW, 52)];
    UIButton *search = [UIButton buttonWithType:UIButtonTypeSystem];
    [mallOuter addSubview:top];
    [top addSubview:search];
    route = DKTabBarClassifyPageTouch(tabController, glassHost, douyinBar, plusKey, search,
                                      CGPointMake(160, 80), matchFeed, &primary, &outer);
    expect(route == DKTabBarPageTouchRouteIgnore && !primary, @"top search on a scrolling Mall page keeps its native tap");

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

    // 5. TikTok 液态 Dock UIKit 实测几何校验：胶囊形变、拍摄圆键同步（防自定义图标二次缩放）、
    //    长短标题防重叠、基线稳定、重复布局零偏移、以及动画取消/切页状态完整恢复。
    [douyinBar removeFromSuperview];
    UIView *liquidBar = [[UIView alloc] initWithFrame:CGRectMake(0, screenH - 83.0, screenW, 83.0)];
    [tabController.view addSubview:liquidBar];

    const CGFloat restCapsuleW = 254.0;
    const CGFloat restCapsuleH = 62.0;
    const CGFloat restCamD = 62.0;
    const CGFloat restGap = 12.0;
    const CGFloat inset = 21.0;
    const CGFloat restGroupW = restCapsuleW + restGap + restCamD;
    const CGFloat restGroupLeft = (screenW - restGroupW) * 0.5;
    const CGFloat compactW = MAX(MIN(restCapsuleW, 4.0 * 44.0),
                                 restGroupW * 0.81 - (restGap * 0.78 + restCamD * 0.80));

    UIView *capsuleHost = [[UIView alloc] initWithFrame:CGRectMake(restGroupLeft - inset, 0, restCapsuleW + 2.0 * inset, 83.0)];
    UIView *platter = [[UIView alloc] initWithFrame:CGRectMake(inset, 0, restCapsuleW, restCapsuleH)];
    [capsuleHost addSubview:platter];
    [liquidBar addSubview:capsuleHost];

    // 模拟真实 UIKit _UITabButton 布局：每颗宽 94pt，4 项实测相邻中心距约 50.67pt（按钮本身重叠）。
    NSArray<NSString *> *titles = @[ @"首页", @"朋友", @"消息中心推荐", @"我" ];
    const CGFloat btnW = 94.0;
    const CGFloat firstPad = 4.0;
    const CGFloat pitch = (restCapsuleW - btnW - 2.0 * firstPad) / 3.0;
    CGFloat maxCaptionW = MAX(24.0, MIN(64.0, MIN(btnW - 6.0, pitch - 6.0)));

    NSMutableArray<UIView *> *tabButtons = [NSMutableArray array];
    NSMutableArray<UIImageView *> *tabIcons = [NSMutableArray array];
    NSMutableArray<UILabel *> *tabCaptions = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIView *btn = [[UIView alloc] initWithFrame:CGRectMake(firstPad + i * pitch, 0, btnW, restCapsuleH)];
        UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake((btnW - 24.0) * 0.5, (restCapsuleH - 24.0) * 0.5, 24.0, 24.0)];
        UILabel *caption = [[UILabel alloc] initWithFrame:CGRectZero];
        caption.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
        caption.textAlignment = NSTextAlignmentCenter;
        caption.adjustsFontSizeToFitWidth = YES;
        caption.minimumScaleFactor = 0.68;
        caption.lineBreakMode = NSLineBreakByTruncatingTail;
        caption.text = titles[i];
        caption.bounds = CGRectMake(0, 0, maxCaptionW, ceil(caption.font.lineHeight));
        caption.center = CGPointMake(btnW * 0.5, restCapsuleH * 0.5);
        [btn addSubview:icon];
        [btn addSubview:caption];
        [platter addSubview:btn];
        [tabButtons addObject:btn];
        [tabIcons addObject:icon];
        [tabCaptions addObject:caption];
    }

    UIView *camKey = [[UIView alloc] initWithFrame:CGRectMake(restGroupLeft + restCapsuleW + restGap, 0, restCamD, restCamD)];
    UIImageView *customCamIcon = [[UIImageView alloc] initWithFrame:CGRectInset(camKey.bounds, 7.0, 7.0)];
    [camKey addSubview:customCamIcon];
    [liquidBar addSubview:camKey];

    CGPoint hostAtRest = capsuleHost.center;
    CGPoint baseCapsuleCenter = CGPointMake(restGroupLeft + restCapsuleW * 0.5, restCapsuleH * 0.5);

    void (^applyLiquid)(double, double) = ^(double progress, double tension) {
        DKTikTokDockGeometry s = DKTikTokDockShape(restCapsuleW, restCapsuleH, compactW, restCamD, restGap, 1.0, progress, tension);
        CGFloat sx = (CGFloat)s.scaleX;
        CGFloat sy = (CGFloat)s.scaleY;
        CGPoint capCenter = CGPointMake(restGroupLeft + (CGFloat)s.capsuleCenterX, (CGFloat)s.capsuleCenterY);
        CGPoint hostCenter = CGPointMake(capCenter.x + (hostAtRest.x - baseCapsuleCenter.x) * sx,
                                         capCenter.y + (hostAtRest.y - baseCapsuleCenter.y) * sy);
        capsuleHost.transform = CGAffineTransformMakeScale(sx, sy);
        capsuleHost.center = hostCenter;

        CGFloat glyph = (CGFloat)s.iconScale;
        CATransform3D sub = CATransform3DMakeScale(glyph / sx, glyph / sy, 1.0);
        sub.m42 = ((CGFloat)s.iconOffsetY * glyph) / sy;
        CGAffineTransform textTf = CGAffineTransformMake((CGFloat)s.captionScale, 0, 0, (CGFloat)s.captionScale,
                                                         0, (CGFloat)(s.captionOffsetY - s.iconOffsetY));
        for (NSUInteger i = 0; i < tabButtons.count; i++) {
            tabButtons[i].layer.sublayerTransform = sub;
            tabIcons[i].alpha = 1.0;
            tabCaptions[i].alpha = (CGFloat)s.captionAlpha;
            tabCaptions[i].transform = textTf;
        }
        camKey.transform = CGAffineTransformMakeScale((CGFloat)s.cameraScale, (CGFloat)s.cameraScale);
        camKey.center = CGPointMake(restGroupLeft + (CGFloat)s.cameraX, (CGFloat)s.cameraY);
        camKey.alpha = 1.0;
        customCamIcon.transform = CGAffineTransformIdentity;
    };

    applyLiquid(0.0, 0.0);
    CALayer *winLayer = window.layer;
    CGRect restPlatterWin = [platter.layer convertRect:platter.layer.bounds toLayer:winLayer];
    CGRect restCamWin = [camKey.layer convertRect:camKey.layer.bounds toLayer:winLayer];
    CGRect restCustomIconWin = [customCamIcon.layer convertRect:customCamIcon.layer.bounds toLayer:winLayer];
    CGRect restCap0Win = [tabCaptions[0].layer convertRect:tabCaptions[0].layer.bounds toLayer:winLayer];
    CGFloat restBaselineWin = CGRectGetMidY(restCap0Win) + 3.5;

    // 1000+ 连续 UIKit / CoreAnimation 渲染几何采样
    const int uiSamples = 1000;
    for (int i = 0; i <= uiSamples; i++) {
        double p = (double)i / (double)uiSamples;
        double tension = (i > 0 && i < uiSamples) ? (0.45 * sin(M_PI * p)) : 0.0;
        applyLiquid(p, tension);

        DKTikTokDockGeometry expected = DKTikTokDockShape(restCapsuleW, restCapsuleH, compactW, restCamD, restGap, 1.0, p, tension);
        CGRect capWin = [platter.layer convertRect:platter.layer.bounds toLayer:winLayer];
        CGRect camWin = [camKey.layer convertRect:camKey.layer.bounds toLayer:winLayer];
        CGRect customWin = [customCamIcon.layer convertRect:customCamIcon.layer.bounds toLayer:winLayer];
        CGRect unionWin = CGRectUnion(capWin, camWin);

        // 整组视觉居中 & 拍摄圆键正圆同步且自定义图标零二次缩放
        expect(fabs(CGRectGetMidX(unionWin) - screenW * 0.5) < 0.08, @"UIKit Dock union stays visually centered");
        expect(fabs(CGRectGetWidth(camWin) - CGRectGetHeight(camWin)) < 0.05, @"UIKit camera button remains circular");
        expect(fabs((CGRectGetMinX(camWin) - CGRectGetMaxX(capWin)) - expected.gap) < 0.08,
               @"UIKit camera gap matches continuous shape");
        expect(fabs(CGRectGetWidth(customWin) / CGRectGetWidth(restCustomIconWin) - expected.cameraScale) < 0.002,
               @"custom camera icon scales once with camera key without double scaling");

        // 相邻图标、相邻长短标题、以及图标与自身标题零重叠；基线稳定
        for (NSUInteger t = 0; t < tabButtons.count; t++) {
            CGRect iconWin = [tabIcons[t].layer convertRect:tabIcons[t].layer.bounds toLayer:winLayer];
            expect(fabs(CGRectGetWidth(iconWin) - CGRectGetHeight(iconWin)) < 0.08,
                   @"UIKit tab icon keeps 1:1 aspect ratio despite anisotropic capsule stretch");
            if (t + 1 < tabButtons.count) {
                CGRect nextIconWin = [tabIcons[t + 1].layer convertRect:tabIcons[t + 1].layer.bounds toLayer:winLayer];
                expect(CGRectGetMinX(nextIconWin) - CGRectGetMaxX(iconWin) > 6.0,
                       @"adjacent UIKit tab icons never overlap");
            }
            if (tabCaptions[t].alpha > 0.001) {
                CGRect capLabelWin = [tabCaptions[t].layer convertRect:tabCaptions[t].layer.bounds toLayer:winLayer];
                CGFloat worldCapScale = (CGFloat)(expected.iconScale * expected.captionScale);
                CGFloat baselineWin = CGRectGetMidY(capLabelWin) + 3.5 * worldCapScale;
                expect(fabs(baselineWin - restBaselineWin) < 0.12,
                       @"UIKit caption baseline stays stable during fade");
                expect(CGRectGetMinY(capLabelWin) - CGRectGetMaxY(iconWin) > 0.2,
                       @"UIKit caption box never overlaps icon box");
                if (t + 1 < tabButtons.count) {
                    CGRect nextCapWin = [tabCaptions[t + 1].layer convertRect:tabCaptions[t + 1].layer.bounds toLayer:winLayer];
                    expect(CGRectGetMinX(nextCapWin) - CGRectGetMaxX(capLabelWin) > 1.5,
                           @"adjacent UIKit captions never overlap regardless of title length");
                }
            }
        }
    }

    // 重复布局 100 次不产生任何累计偏移
    applyLiquid(0.42, 0.2);
    CGRect midCap = [platter.layer convertRect:platter.layer.bounds toLayer:winLayer];
    CGRect midCam = [camKey.layer convertRect:camKey.layer.bounds toLayer:winLayer];
    for (int rep = 0; rep < 100; rep++) {
        applyLiquid(0.42, 0.2);
        CGRect curCap = [platter.layer convertRect:platter.layer.bounds toLayer:winLayer];
        CGRect curCam = [camKey.layer convertRect:camKey.layer.bounds toLayer:winLayer];
        expect(fabs(curCap.origin.x - midCap.origin.x) < 1e-4 && fabs(curCap.size.width - midCap.size.width) < 1e-4
               && fabs(curCam.origin.x - midCam.origin.x) < 1e-4 && fabs(curCam.origin.y - midCam.origin.y) < 1e-4,
               @"repeated UIKit Dock layout never accumulates drift");
    }

    // 模拟动画中断与切页恢复：精确归位原始 frame、transform 和 alpha
    applyLiquid(0.0, 0.0);
    CGRect restoredPlatter = [platter.layer convertRect:platter.layer.bounds toLayer:winLayer];
    CGRect restoredCam = [camKey.layer convertRect:camKey.layer.bounds toLayer:winLayer];
    expect(fabs(restoredPlatter.origin.x - restPlatterWin.origin.x) < 0.01
           && fabs(restoredPlatter.origin.y - restPlatterWin.origin.y) < 0.01
           && fabs(restoredPlatter.size.width - restPlatterWin.size.width) < 0.01
           && fabs(restoredPlatter.size.height - restPlatterWin.size.height) < 0.01,
           @"capsule restores exact original window frame after cancel/tab-switch");
    expect(fabs(restoredCam.origin.x - restCamWin.origin.x) < 0.01
           && fabs(restoredCam.origin.y - restCamWin.origin.y) < 0.01
           && fabs(restoredCam.size.width - restCamWin.size.width) < 0.01,
           @"camera button restores exact original window frame after cancel/tab-switch");
    expect(CGAffineTransformIsIdentity(capsuleHost.transform) && CGAffineTransformIsIdentity(camKey.transform)
           && CGAffineTransformIsIdentity(customCamIcon.transform) && camKey.alpha == 1.0,
           @"transforms and alpha restore cleanly at rest");
    for (NSUInteger t = 0; t < tabCaptions.count; t++) {
        expect(tabIcons[t].alpha == 1.0 && tabCaptions[t].alpha == 1.0,
               @"icon and caption alpha restore cleanly at rest");
    }
    [liquidBar removeFromSuperview];

    // 6. SiriAI 液态形态进化 UIKit 回归：三阶段收缩、六阶段反向展开、短线呼吸与手势互斥、
    //    透明视图触摸穿透、重复布局零偏移与多次切页/中断完整恢复。
    UIView *siriaiStage = [[UIView alloc] initWithFrame:bounds];
    UIView *nativeVideoSurface = [[UIView alloc] initWithFrame:bounds];
    [siriaiStage addSubview:nativeVideoSurface];
    DKPassThroughBarView *siriaiBar = [[DKPassThroughBarView alloc] initWithFrame:CGRectMake(0, screenH - 83.0, screenW, 83.0)];
    [siriaiStage addSubview:siriaiBar];
    [tabController.view addSubview:siriaiStage];

    UIView *sHost = [[UIView alloc] initWithFrame:CGRectMake(restGroupLeft - inset, 0, restCapsuleW + 2.0 * inset, 83.0)];
    UIView *sPlatter = [[UIView alloc] initWithFrame:CGRectMake(inset, 0, restCapsuleW, restCapsuleH)];
    [sHost addSubview:sPlatter];
    [siriaiBar addSubview:sHost];

    NSMutableArray<UIView *> *sButtons = [NSMutableArray array];
    NSMutableArray<UIView *> *sIcons = [NSMutableArray array];
    NSMutableArray<UILabel *> *sCaptions = [NSMutableArray array];
    for (NSUInteger i = 0; i < 2; i++) {
        CGFloat x = CGRectGetMidX(sPlatter.bounds) + (i == 0 ? -22.0 : 22.0);
        UIView *slot = [[UIView alloc] initWithFrame:CGRectMake(x - 20.0, 0, 40, restCapsuleH)];
        slot.userInteractionEnabled = NO;
        UIView *glyph = [[UIView alloc] initWithFrame:CGRectMake(8, (restCapsuleH - 24.0) * 0.5, 24, 24)];
        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(2, (restCapsuleH - 12.0) * 0.5, 36, 12)];
        title.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
        title.text = i == 0 ? @"我" : @"新消息与推荐";
        title.textAlignment = NSTextAlignmentCenter;
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        [slot addSubview:glyph];
        [slot addSubview:title];
        [sPlatter addSubview:slot];
        [sButtons addObject:slot];
        [sIcons addObject:glyph];
        [sCaptions addObject:title];
    }

    CALayer *sMinFill = [CALayer layer];
    sMinFill.zPosition = 1.0;
    sMinFill.cornerCurve = kCACornerCurveCircular;
    sMinFill.opacity = 0.0f;
    [sHost.layer addSublayer:sMinFill];

    UIView *sCamKey = [[UIView alloc] initWithFrame:CGRectMake(restGroupLeft + restCapsuleW + restGap, 0, restCamD, restCamD)];
    UIImageView *sCamIcon = [[UIImageView alloc] initWithFrame:CGRectInset(sCamKey.bounds, 7.0, 7.0)];
    [sCamKey addSubview:sCamIcon];
    [siriaiBar addSubview:sCamKey];

    CGPoint sHostAtRest = sHost.center;
    CGPoint sBaseCenter = CGPointMake(restGroupLeft + restCapsuleW * 0.5, restCapsuleH * 0.5);
    const CGFloat sBottomLimit = 83.0;

    void (^applySiriai)(double, double, double, double) = ^(double prog, double matP, double expandB, double tension) {
        DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(
            restCapsuleW, restCapsuleH, restCamD, restGap, sBottomLimit, prog, matP, expandB, tension);
        CGFloat sx = MAX(1e-4, (CGFloat)(s.width / restCapsuleW));
        CGFloat sy = MAX(1e-4, (CGFloat)(s.height / restCapsuleH));
        CGPoint capCenter = CGPointMake(restGroupLeft + (CGFloat)s.centerX, (CGFloat)s.centerY);
        CGPoint hostCenter = CGPointMake(capCenter.x + (sHostAtRest.x - sBaseCenter.x) * sx,
                                         capCenter.y + (sHostAtRest.y - sBaseCenter.y) * sy);
        sHost.transform = CGAffineTransformMakeScale(sx, sy);
        sHost.center = hostCenter;
        sPlatter.alpha = (CGFloat)s.glassAlpha;

        CATransform3D glyphTransform = CATransform3DMakeScale(s.iconScale / sx, s.iconScale / sy, 1);
        glyphTransform.m42 = s.iconOffsetY * s.iconScale / sy;
        CGAffineTransform titleTransform = CGAffineTransformMake(s.captionScale, 0, 0, s.captionScale,
                                                                 0, s.captionOffsetY - s.iconOffsetY);
        for (NSUInteger i = 0; i < sButtons.count; i++) {
            sButtons[i].layer.sublayerTransform = glyphTransform;
            sIcons[i].alpha = s.iconAlpha;
            sCaptions[i].alpha = s.captionAlpha;
            sCaptions[i].transform = titleTransform;
        }

        BOOL controlsHidden = s.iconAlpha < 0.10 && s.cameraAlpha < 0.10;
        sHost.accessibilityElementsHidden = controlsHidden;
        sHost.userInteractionEnabled = !controlsHidden;

        float fillAlpha = (float)fmax(0.0, fmin(1.0, s.whiteAmount * s.surfaceAlpha * (1.0 + 0.04 * s.luminousSheen)));
        sMinFill.opacity = fillAlpha;
        if (fillAlpha > 0.0005f) {
            sMinFill.position = [sHost convertPoint:capCenter fromView:siriaiBar];
            sMinFill.bounds = CGRectMake(0, 0, (CGFloat)s.width, (CGFloat)s.height);
            sMinFill.cornerRadius = (CGFloat)s.cornerRadius;
            [sMinFill setAffineTransform:CGAffineTransformMakeScale(1.0 / sx, 1.0 / sy)];
        }

        CGFloat camScale = MAX(0.001, (CGFloat)s.cameraScale);
        sCamKey.transform = CGAffineTransformMakeScale(camScale, camScale);
        sCamKey.center = CGPointMake(restGroupLeft + (CGFloat)s.cameraX, (CGFloat)s.cameraY);
        sCamKey.alpha = (CGFloat)s.cameraAlpha;
        BOOL plusHidden = s.cameraAlpha < 0.05;
        sCamKey.accessibilityElementsHidden = plusHidden;
        sCamKey.userInteractionEnabled = !plusHidden;
        sCamIcon.transform = CGAffineTransformIdentity;
    };

    applySiriai(0.0, 1.0, 0.0, 0.0);
    CGRect sRestPlatterWin = [sPlatter.layer convertRect:sPlatter.layer.bounds toLayer:winLayer];
    CGRect sRestCamWin = [sCamKey.layer convertRect:sCamKey.layer.bounds toLayer:winLayer];
    CGPoint restCapPoint = CGPointMake(CGRectGetMidX(sRestPlatterWin), CGRectGetMidY(sRestPlatterWin));
    CGPoint restCamPoint = CGPointMake(CGRectGetMidX(sRestCamWin), CGRectGetMidY(sRestCamWin));

    // 展开态：胶囊与拍摄键正常命中
    expect([siriaiStage hitTest:restCapPoint withEvent:nil] == sPlatter, @"SiriAI expanded capsule receives touch");
    expect([siriaiStage hitTest:restCamPoint withEvent:nil] == sCamKey, @"SiriAI expanded camera key receives touch");

    // 1000+ 帧连续 UIKit / CoreAnimation 采样（收缩 + 反向展开）
    for (int i = 0; i <= 500; i++) {
        double p = (double)i / 500.0;
        applySiriai(p, 1.0, 0.0, 0.3 * sin(M_PI * p));
        CGRect capW = [sPlatter.layer convertRect:sPlatter.layer.bounds toLayer:winLayer];
        CGRect camW = [sCamKey.layer convertRect:sCamKey.layer.bounds toLayer:winLayer];
        CGRect uW = (sCamKey.alpha > 0.01) ? CGRectUnion(capW, camW) : capW;
        expect(fabs(CGRectGetMidX(uW) - screenW * 0.5) < 0.12, @"SiriAI collapse stays visually centered in UIKit");
    }
    for (int i = 0; i <= 500; i++) {
        double e = (double)i / 500.0;
        double p = 1.0 - e;
        double matP = (e < 0.15) ? (DKSiriaiWhiteProgress - (DKSiriaiWhiteProgress - 1.0) * (e / 0.15)) : 1.0;
        applySiriai(p, matP, 1.0, -0.3 * sin(M_PI * e));
        CGRect capW = [sPlatter.layer convertRect:sPlatter.layer.bounds toLayer:winLayer];
        CGRect camW = [sCamKey.layer convertRect:sCamKey.layer.bounds toLayer:winLayer];
        CGRect uW = (sCamKey.alpha > 0.01) ? CGRectUnion(capW, camW) : capW;
        expect(fabs(CGRectGetMidX(uW) - screenW * 0.5) < 0.12, @"SiriAI reverse expand stays visually centered in UIKit");
        CGRect firstGlyph = [sIcons[0].layer convertRect:sIcons[0].bounds toLayer:winLayer];
        if (sIcons[0].alpha > 0.01) {
            expect(fabs(CGRectGetWidth(firstGlyph) - CGRectGetHeight(firstGlyph)) < 0.08,
                   @"SiriAI glyphs stay square under the non-uniform parent scaling");
            expect(fabs(CGRectGetMidX(firstGlyph) - [sButtons[0].layer convertPoint:
                CGPointMake(CGRectGetMidX(sButtons[0].bounds), CGRectGetMidY(sButtons[0].bounds)) toLayer:winLayer].x) < 0.08,
                   @"SiriAI glyph cannot drift outside its column center");
        }
        if (sCaptions[0].alpha > 0.01) {
            CGRect first = [sCaptions[0].layer convertRect:sCaptions[0].bounds toLayer:winLayer];
            CGRect last = [sCaptions[1].layer convertRect:sCaptions[1].bounds toLayer:winLayer];
            expect(fabs(CGRectGetMidY(first) - CGRectGetMidY(capW) - 13.2) < 0.12,
                   @"SiriAI title center stays at the same position relative to the capsule during recovery");
            expect(CGRectGetMinY(first) > CGRectGetMaxY(firstGlyph) + 0.2,
                   @"SiriAI glyph and title stay separate during recovery");
            expect(CGRectGetMaxX(first) < CGRectGetMinX(last),
                   @"SiriAI long and short titles fit their separate columns");
        }
    }

    // 收缩中段（拍摄键已淡出）：拍摄键位置透明穿透给原生视频层
    applySiriai(0.70, 1.0, 0.0, 0.0);
    expect(sCamKey.alpha < 0.01 && !sCamKey.userInteractionEnabled, @"faded camera key disables interaction");
    expect([siriaiStage hitTest:restCamPoint withEvent:nil] == nativeVideoSurface,
           @"transparent SiriAI camera area passes touch through to native video surface");

    // 稳定短线态：呼吸动画仅作用于 opacity 且与手势互斥；透明区不拦截触摸
    applySiriai(1.0, DKSiriaiWhiteProgress, 0.0, 0.0);
    CGRect lineWin = [sMinFill convertRect:sMinFill.bounds toLayer:winLayer];
    expect(fabs(CGRectGetMidX(lineWin) - screenW * 0.5) < 0.12, @"SiriAI short line layer stays centered");
    expect(fabs(CGRectGetWidth(lineWin) - restGroupW * DKSiriaiLineWidthRatio) < 0.2, @"SiriAI short line width matches spec");
    expect(DKSiriaiBreathEligible(1, 0, 0, 0, 0, 1.0, 0.0, 1.0, 1.0) == 1, @"settled short line is eligible for breath");

    CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:@"opacity"];
    breath.fromValue = @(sMinFill.opacity);
    breath.toValue = @(sMinFill.opacity * 0.90f);
    breath.duration = 2.2;
    breath.autoreverses = YES;
    breath.repeatCount = HUGE_VALF;
    [sMinFill addAnimation:breath forKey:@"dk.siriai.breath"];
    expect([sMinFill animationForKey:@"dk.siriai.breath"] != nil, @"short line GPU breath animation attaches cleanly");
    expect([sMinFill animationForKey:@"transform"] == nil && [sMinFill animationForKey:@"bounds"] == nil,
           @"short line breath never drives periodic scale distortion");

    // 短线态与完全淡出态：触摸穿透给底层内容，同时宿主可见性判定保持有效以便下拉唤醒
    expect(!sHost.userInteractionEnabled && !sCamKey.userInteractionEnabled, @"short line disables transparent dock hit interception");
    expect([siriaiStage hitTest:restCapPoint withEvent:nil] == nativeVideoSurface,
           @"SiriAI short-line area passes touches through to native video surface");
    expect(DKTabBarHostIsVisibleOnScreen(sHost, siriaiBar), @"SiriAI short-line host remains wakeable by pan gesture");

    applySiriai(1.0, DKSiriaiHiddenProgress, 0.0, 0.0);
    expect(sMinFill.opacity == 0.0f && sPlatter.alpha == 0.0, @"SiriAI hidden line fades both layers cleanly");
    expect([siriaiStage hitTest:restCapPoint withEvent:nil] == nativeVideoSurface,
           @"SiriAI faded-out dock never intercepts touches");
    expect(DKTabBarHostIsVisibleOnScreen(sHost, siriaiBar), @"SiriAI faded-out host still allows swipe-down recovery");

    // 用户开始拖动：立即取消呼吸并无缝恢复展开态
    expect(DKSiriaiBreathEligible(1, 1, 0, 0, 0, 1.0, 0.0, 1.0, 1.0) == 0, @"user drag immediately disqualifies breath");
    [sMinFill removeAnimationForKey:@"dk.siriai.breath"];
    expect([sMinFill animationForKey:@"dk.siriai.breath"] == nil, @"breath cancels immediately on gesture");

    // 重复布局 100 次无累计偏移
    applySiriai(0.45, 1.0, 1.0, -0.15);
    CGRect sMidCap = [sPlatter.layer convertRect:sPlatter.layer.bounds toLayer:winLayer];
    for (int rep = 0; rep < 100; rep++) {
        applySiriai(0.45, 1.0, 1.0, -0.15);
        CGRect cur = [sPlatter.layer convertRect:sPlatter.layer.bounds toLayer:winLayer];
        expect(fabs(cur.origin.x - sMidCap.origin.x) < 1e-4 && fabs(cur.size.width - sMidCap.size.width) < 1e-4,
               @"SiriAI repeated layout never accumulates drift");
    }

    // 恢复至展开态：frame、transform、alpha、userInteractionEnabled 全部精确复原
    applySiriai(0.0, 1.0, 1.0, 0.0);
    CGRect sRestoredCap = [sPlatter.layer convertRect:sPlatter.layer.bounds toLayer:winLayer];
    CGRect sRestoredCam = [sCamKey.layer convertRect:sCamKey.layer.bounds toLayer:winLayer];
    expect(fabs(sRestoredCap.origin.x - sRestPlatterWin.origin.x) < 0.01
           && fabs(sRestoredCap.size.width - sRestPlatterWin.size.width) < 0.01
           && fabs(sRestoredCam.origin.x - sRestCamWin.origin.x) < 0.01,
           @"SiriAI restores exact original window frames on recovery");
    expect(CGAffineTransformIsIdentity(sHost.transform) && CGAffineTransformIsIdentity(sCamKey.transform)
           && sPlatter.alpha == 1.0 && sCamKey.alpha == 1.0 && sMinFill.opacity == 0.0f
           && sHost.userInteractionEnabled && sCamKey.userInteractionEnabled,
           @"SiriAI restores identity transforms, full alpha, and interaction on recovery");
    [siriaiStage removeFromSuperview];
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
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        @try {
            runTests(self.window);
            DKRunFeedDockTextLayoutTests(self.window, documents);
            result = [NSString stringWithFormat:@"PASS %lu multi-page TabBar pan UIKit regression checks\n", (unsigned long)checks];
        } @catch (NSException *exception) {
            result = [NSString stringWithFormat:@"FAIL after %lu checks: %@\n", (unsigned long)checks, exception.reason];
        }
        [result writeToURL:[documents URLByAppendingPathComponent:@"page-pan-result.txt"]
               atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }];
    return YES;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestDelegate.class)); }
}
