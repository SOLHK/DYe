#import <UIKit/UIKit.h>
#import "DouyinHeaders.h"
#import "DKRelatedBarBackground.h"
#import "DKGlassTabBar.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKFeedCardFit.h"
#import "DKAdjustRange.h"
#import "DKProgressTime.h"
#import "DKPlaybackClean.h"
#import "DKInfoLongPressCopy.h"
#import "DKPublishInfo.h"
#import "DKRelatedBarOffset.h"
#import "DKProgressOffset.h"
#import "DKSettings.h"

static BOOL glassOn = YES;
static BOOL transparentOn;
static BOOL fullscreenOn;
static __weak UITableView *fixtureImmersiveTable;
static UIView *fixtureUnderline;
static UIView *fixtureRoot;
static NSUInteger checks;
static NSUInteger actions;
static NSInteger manualProgressOffset;
static NSInteger manualStoryOffset;
static NSInteger manualInfoOffset;
static NSInteger manualInteractionOffset;
static BOOL pureMode;
static AWEFeedProgressSlider *nativeSlider;
static AWEArchEventDataController *nativeEDC;
static AWEDProgressCoreContainer *nativeCore;
static AWEDProgressStateChangeContainer *nativeState;
static AWEDProgressLayoutFeedStrategy *nativeStrategy;
static long long nativePhase = 1;
static NSUInteger reapplyCount;

NSInteger DKAdjustValue(NSString *key) {
    if ([key isEqual:DKKeyProgressOffset]) return manualProgressOffset;
    if ([key isEqual:DKKeyStoryIndicatorOffset]) return manualStoryOffset;
    if ([key isEqual:DKKeyInfoOffset]) return manualInfoOffset;
    if ([key isEqual:DKKeyInteractionOffset]) return manualInteractionOffset;
    return [key hasSuffix:@"Scale"] ? 100 : 0;
}
CGFloat DKPrefFraction(NSString *key, NSInteger defaultPercent) { return 1.0; }
CGFloat DKProgressTimeLift(UIView *view) { return 0.0; }
BOOL DKPublishInfoOwnsTimestampElement(id element) { return NO; }

@interface AWEPlayInteractionLeftElement : NSObject
@end
@implementation AWEPlayInteractionLeftElement
@end

void DKPlaybackCleanApplyStack(AWEElementStackView *stack) {}
void DKInfoLongPressCopyApplyStack(AWEElementStackView *stack) {}
void DKPublishInfoApplyStack(UIView *stack) {}
void DKRelatedBarOffsetApplyStack(UIView *stack) {}
NSString *DKRelatedBarOffsetStatus(void) { return @""; }
void DKSettingsRegister(NSString *key, DKSettingItemBuilder builder) {}
AWESettingItemModel *DKSettingsWithInfo(AWESettingItemModel *item, NSString *info) { return item; }
AWESettingItemModel *DKMakeAdjustSlider(NSString *key, NSString *title, NSString *message,
                                        void (^change)(NSInteger)) { return nil; }
AWESettingItemModel *DKMakeAdjustSliderWithNote(NSString *key, NSString *title, NSString *message,
                                                NSString *(^note)(NSInteger), void (^change)(NSInteger)) { return nil; }
void DKPlaybackOverlayLayoutProgress(UIView *container) {}
void DKProgressTimeLayoutContainer(UIView *container) {}
void DKInteractionIconsRefresh(void) {}

@interface FixtureFeedTable : UITableView <UITableViewDataSource>
@property (nonatomic, strong) UITableViewCell *fixtureCell;
@end
@implementation FixtureFeedTable
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.fixtureCell;
}
@end

BOOL DKGlassTabBarActive(void) { return glassOn; }
BOOL DKVideoFullscreenOn(void) { return fullscreenOn; }
Class DKVideoFeedTableClass(void) { return FixtureFeedTable.class; }
NSNumber *DKVideoFeedTableOriginalHeight(UIView *table) {
    return [table isKindOfClass:FixtureFeedTable.class] ? @873 : nil;
}
BOOL DKVideoFeedTableImmersionActive(UIView *table) {
    return fullscreenOn || (glassOn && table && table == fixtureImmersiveTable);
}
BOOL DKPrefBool(NSString *key) { return [key isEqual:DKKeyPlaybackBottomBarTransparent] ? transparentOn : YES; }
DKDisplayMode DKPrefDisplayMode(NSString *key) { return DKDisplayModeShow; }
BOOL DKPlaybackOverlayIsPureControl(UIView *view) { return pureMode; }
BOOL DKPlaybackOverlayActive(void) { return glassOn || fullscreenOn; }
BOOL DKPlaybackCatalogStackIsBottom(UIView *stack) {
    return [stack.accessibilityLabel isEqualToString:@"bottom"];
}
id DKCleanRowElement(UIView *row) { return row.tag >= 300 ? row : nil; }
UIViewController *DKPlayInteractionControllerForView(UIView *view) {
    for (UIResponder *p = view.nextResponder; p; p = p.nextResponder) {
        if ([p isKindOfClass:AWEPlayInteractionViewController.class]) return (id)p;
    }
    return nil;
}

@implementation AWEPlayInteractionViewController
@end
@implementation AWEElementStackView
@end
@implementation AWEStoryProgressContainerView
- (CGRect)currentProgressViewFrame { return self.subviews.firstObject.frame; }
@end
@implementation AWEBaseElementView
- (id)element {
    static id leftElement, otherElement;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ leftElement = [AWEPlayInteractionLeftElement new]; otherElement = [NSObject new]; });
    return self.tag == 0 || self.tag == 400 ? leftElement : otherElement;
}
@end
@implementation AWEFeedProgressSlider
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, 0, -8), point);
}
@end
@implementation AWEArchEventDataController
@end
@implementation AWEDProgressLayoutFeedStrategy
- (AWEArchEventDataController *)edc { return nativeEDC; }
- (double)posAdjustY { return 1.9; }
@end
@implementation AWEDProgressCoreContainer
- (AWEFeedProgressSlider *)progressSlider { return nativeSlider; }
- (AWEArchEventDataController *)edc { return nativeEDC; }
- (AWEDProgressStateChangeContainer *)stateChangeContainer { return nativeState; }
@end
@implementation AWEDProgressFeedContainer
- (UIView *)progressSliderUnderView { return fixtureUnderline; }
@end
@implementation AWEDProgressStateChangeContainer
- (UIView *)progressSliderUnderView { return fixtureUnderline; }
- (void)updateProgressSliderUnderView { fixtureUnderline.hidden = NO; }
- (long long)currentState { return nativePhase; }
- (void)reapplyCurrentStateAppearance {
    if (!nativeSlider) return;
    reapplyCount++;
    CGFloat height = nativePhase == 2 ? 4 : 2;
    CGFloat bottom = CGRectGetHeight(nativeSlider.superview.bounds) - [nativeStrategy posAdjustY];
    nativeSlider.frame = CGRectMake(12, bottom - height, 416, height);
}
@end
@implementation AWEDPlayerProgressContainerView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface FixtureController : AWEPlayInteractionViewController
@property (nonatomic, strong) AWEElementStackView *left;
@property (nonatomic, strong) AWEElementStackView *right;
@property (nonatomic, strong) AWEElementStackView *bottom;
@end
@implementation FixtureController
- (UIView *)leftContainerView { return self.left; }
- (UIView *)rightContainerView { return self.right; }
- (UIView *)bottomContainerView { return self.bottom; }
- (void)tap:(id)sender { actions++; }
@end

static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"Regression" reason:message userInfo:nil];
}
static BOOL near(CGFloat a, CGFloat b) { return fabs(a - b) < 0.05; }
static AWEElementStackView *stack(CGRect frame, UIView *parent) {
    AWEElementStackView *view = [[AWEElementStackView alloc] initWithFrame:frame];
    view.axis = UILayoutConstraintAxisVertical;
    [parent addSubview:view];
    return view;
}
static AWEBaseElementView *row(CGFloat height, NSInteger tag, UIStackView *stack) {
    AWEBaseElementView *view = [AWEBaseElementView new];
    view.tag = tag;
    [stack addArrangedSubview:view];
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
    return view;
}

static void runFeedCardLayoutTests(UIViewController *host, BOOL constrained) {
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    table.fixtureCell.selectionStyle = UITableViewCellSelectionStyleNone;
    table.dataSource = table;
    table.rowHeight = 956;
    table.estimatedRowHeight = 0;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [surface addSubview:table];
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(21, 873, 398, 62)];
    [surface addSubview:dock];
    [host.view addSubview:surface];
    [table reloadData];
    [table layoutIfNeeded];

    UIView *content = table.fixtureCell.contentView;
    UIView *card = [[UIView alloc] initWithFrame:content.bounds];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [content addSubview:card];
    NSLayoutConstraint *bottom = nil;
    if (constrained) {
        card.translatesAutoresizingMaskIntoConstraints = NO;
        bottom = [card.bottomAnchor constraintEqualToAnchor:content.bottomAnchor];
        [NSLayoutConstraint activateConstraints:@[
            [card.topAnchor constraintEqualToAnchor:content.topAnchor],
            [card.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
            [card.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
            bottom,
        ]];
    }
    UIButton *purchase = [UIButton buttonWithType:UIButtonTypeCustom];
    purchase.frame = CGRectMake(226, 862, 198, 44);
    purchase.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    [card addSubview:purchase];
    [content layoutIfNeeded];

    expect(near(CGRectGetHeight(card.bounds), 956)
           && [surface hitTest:CGPointMake(325, 884) withEvent:nil] == dock,
           @"full-height special card reproduces the dock covering the native purchase button");
    expect(DKFeedCardImmersionInset(content) == 0,
           @"glass leaves feed cards outside the root immersion scope at native size");

    fixtureImmersiveTable = table;
    CGFloat inset = DKFeedCardImmersionInset(content);
    expect(near(inset, 83), @"glass-only immersion reserves the original 873-point viewport");
    expect(DKFeedCardFitContainer(card, inset, DKFeedCardTypeLynxSpecial),
           @"Lynx special card fits with glass enabled and fullscreen disabled");
    [content layoutIfNeeded];
    CGRect action = [surface convertRect:purchase.bounds fromView:purchase];
    UIView *hit = [surface hitTest:CGPointMake(CGRectGetMidX(action), CGRectGetMidY(action)) withEvent:nil];
    expect(near(CGRectGetHeight(card.bounds), 873) && near(CGRectGetMaxY(action), 823)
           && (hit == purchase || [hit isDescendantOfView:purchase]),
           @"the native purchase button remains hittable above the dock after fitting");

    for (NSInteger layout = 0; layout < 4; layout++) {
        DKFeedCardFitContainer(card, DKFeedCardImmersionInset(content), DKFeedCardTypeLynxSpecial);
        [content layoutIfNeeded];
    }
    expect(near(CGRectGetHeight(card.bounds), 873), @"repeated layouts preserve the fitted viewport");

    fullscreenOn = YES;
    DKFeedCardFitContainer(card, DKFeedCardImmersionInset(content), DKFeedCardTypeLynxSpecial);
    fullscreenOn = NO;
    DKFeedCardRestore();
    [content layoutIfNeeded];
    expect(DKFeedCardContainerIsFitted(card) && near(CGRectGetHeight(card.bounds), 873),
           @"disabling fullscreen keeps the fit while glass immersion is active");

    glassOn = NO;
    DKFeedCardRestore();
    [content layoutIfNeeded];
    expect(!DKFeedCardContainerIsFitted(card) && DKFeedCardImmersionInset(content) == 0
           && near(CGRectGetHeight(card.bounds), 956) && near(CGRectGetMinY(purchase.frame), 862),
           @"disabling glass restores the native viewport and action position");
    if (bottom) {
        bottom.constant = -20;
        [content layoutIfNeeded];
        glassOn = YES;
        DKFeedCardFitContainer(card, DKFeedCardImmersionInset(content), DKFeedCardTypeLynxSpecial);
        [content layoutIfNeeded];
        expect(near(CGRectGetHeight(card.bounds), 873),
               @"an existing native bottom gap counts toward glass clearance");
        glassOn = NO;
        DKFeedCardRestore();
        expect(near(bottom.constant, -20), @"disabling glass restores the original native bottom gap");
    }
    glassOn = YES;
    fixtureImmersiveTable = nil;
    [surface removeFromSuperview];
}

static void runTests(UIViewController *host) {
    FixtureController *page = [FixtureController new];
    [host addChildViewController:page];
    page.view.frame = CGRectMake(0, 0, 440, 873.6666667);
    [host.view addSubview:page.view];
    [page didMoveToParentViewController:host];
    fixtureRoot = page.view;
    fixtureRoot.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    page.left = stack(CGRectMake(12, 660, 325, 172), fixtureRoot);
    page.right = stack(CGRectMake(360, 400, 80, 432), fixtureRoot);
    page.bottom = stack(CGRectMake(0, 833.6666667, 440, 40), fixtureRoot);
    page.bottom.accessibilityLabel = @"bottom";
    page.right.accessibilityLabel = @"right";

    AWEBaseElementView *rightRow = row(432, 500, page.right);
    UIButton *rightButton = [UIButton buttonWithType:UIButtonTypeSystem];
    rightButton.frame = CGRectMake(29, 380, 44, 44);
    [rightRow addSubview:rightButton];

    AWEBaseElementView *caption = row(146, 0, page.left);
    UILabel *captionLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 80, 325, 60)];
    captionLabel.text = @"Native caption and timestamp";
    captionLabel.textColor = UIColor.whiteColor;
    [caption addSubview:captionLabel];

    AWEBaseElementView *search = row(40, 300, page.bottom);
    UIButton *searchContent = [UIButton buttonWithType:UIButtonTypeSystem];
    UIColor *nativeSearchColor = [UIColor colorWithWhite:0.2 alpha:1];
    searchContent.backgroundColor = nativeSearchColor;
    [searchContent setTitle:@"相关搜索 · Search topic" forState:UIControlStateNormal];
    [searchContent addTarget:page action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [search addSubview:searchContent];

    AWEDPlayerProgressContainerView *progress = [[AWEDPlayerProgressContainerView alloc] initWithFrame:CGRectMake(0, 673, 440, 200)];
    [fixtureRoot addSubview:progress];
    AWEFeedProgressSlider *slider = [[AWEFeedProgressSlider alloc] initWithFrame:CGRectMake(12, 196.1, 416, 2)];
    slider.backgroundColor = UIColor.whiteColor;
    [progress addSubview:slider];
    fixtureUnderline = [[UIView alloc] initWithFrame:CGRectMake(0, 198.1, 440, 2)];
    fixtureUnderline.backgroundColor = UIColor.blackColor;
    [progress insertSubview:fixtureUnderline belowSubview:slider];

    AWEDProgressFeedContainer *feed = [AWEDProgressFeedContainer new];
    AWEDProgressStateChangeContainer *progressState = [AWEDProgressStateChangeContainer new];
    [feed progressSliderUnderView];
    [progressState updateProgressSliderUnderView];
    for (int settings = 0; settings < 4; settings++) {
        glassOn = (settings & 1) != 0;
        fullscreenOn = (settings & 2) != 0;
        DKProgressUnderlineRefresh();
        expect(fixtureUnderline.hidden == (glassOn || fullscreenOn), @"native fixtureUnderline hook follows both switches");
        expect(near(DKAdjustFadeFactor(fixtureUnderline), settings ? 0 : 1), @"native fixtureUnderline material clears and restores");
        expect(!slider.hidden && slider.alpha == 1 && DKAdjustFadeFactor(slider) == 1, @"progress track remains visible");
    }
    fullscreenOn = NO;
    glassOn = YES;
    DKProgressUnderlineRefresh();
    [fixtureRoot layoutIfNeeded];
    searchContent.frame = search.bounds;
    [searchContent layoutIfNeeded];

    // 1. Upstream related bar behavior: never replaces native row with a lifted glass pill;
    //    only toggles opaque backdrop clearing when DKKeyPlaybackBottomBarTransparent is enabled.
    transparentOn = NO;
    [page.bottom setNeedsLayout];
    [page.bottom layoutIfNeeded];
    expect(search.subviews.count == 1 && search.subviews.firstObject == searchContent,
           @"upstream layout does not inject glass pills into the bottom related bar");
    expect(CGAffineTransformIsIdentity(searchContent.transform) && CGRectEqualToRect(searchContent.frame, search.bounds),
           @"bottom related bar stays in its native frame and transform");
    expect([searchContent.backgroundColor isEqual:nativeSearchColor],
           @"bottom related bar keeps native background when transparency is off");

    transparentOn = YES;
    [page.bottom setNeedsLayout];
    [page.bottom layoutIfNeeded];
    expect(CGColorGetAlpha(searchContent.backgroundColor.CGColor) == 0.0,
           @"bottom related bar clears opaque background when transparency is on");
    expect(CGAffineTransformIsIdentity(searchContent.transform) && CGRectEqualToRect(searchContent.frame, search.bounds),
           @"transparent related bar preserves native frame and touch geometry");
    UIView *hit = [fixtureRoot hitTest:CGPointMake(200, 853) withEvent:nil];
    expect(hit == searchContent, @"native related search button remains directly hittable at native position");
    [((UIControl *)hit) sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(actions == 1, @"native related search button fires its native action");

    transparentOn = NO;
    [page.bottom setNeedsLayout];
    [page.bottom layoutIfNeeded];
    expect([searchContent.backgroundColor isEqual:nativeSearchColor],
           @"disabling transparency restores native background color");

    // 2. Upstream left caption & right interaction stacks: zero automatic dock lift and zero
    //    jitter across repeated layout passes (such as comment open/close transitions).
    [page.left setNeedsLayout];
    [page.left layoutIfNeeded];
    [page.right setNeedsLayout];
    [page.right layoutIfNeeded];
    expect(CGAffineTransformIsIdentity(page.left.transform),
           @"left caption stack stays at native position with zero automatic lift");
    expect(CGAffineTransformIsIdentity(page.right.transform),
           @"right interaction stack stays at native position with zero automatic lift");

    nativeSlider = slider;
    nativeEDC = [AWEArchEventDataController new];
    nativeCore = [AWEDProgressCoreContainer new];
    nativeState = [AWEDProgressStateChangeContainer new];
    nativeStrategy = [AWEDProgressLayoutFeedStrategy new];
    slider.progressSliderDelegate = nativeCore;
    [nativeState reapplyCurrentStateAppearance];
    CGRect baselineSlider = slider.frame;
    expect(near(CGRectGetMaxY(baselineSlider), 200.0 - 1.9),
           @"progress bar stays at native Douyin position without automatic dock lift");

    // Simulate comment panel opening/closing (Dock hiding/showing + repeated layout passes):
    // progress bar and caption must remain 100% motionless with zero re-applies.
    NSUInteger reappBefore = reapplyCount;
    for (int cycle = 0; cycle < 10; cycle++) {
        glassOn = (cycle % 2 == 0);
        [progress setNeedsLayout];
        [progress layoutIfNeeded];
        [page.left setNeedsLayout];
        [page.left layoutIfNeeded];
        [page.bottom setNeedsLayout];
        [page.bottom layoutIfNeeded];
        expect(CGRectEqualToRect(slider.frame, baselineSlider),
               @"progress slider never jitters across comment open/close layout cycles");
        expect(CGAffineTransformIsIdentity(page.left.transform),
               @"caption stack never jitters across comment open/close layout cycles");
    }
    expect(reapplyCount == reappBefore,
           @"layout passes never trigger automatic progress state re-application");
    glassOn = YES;

    // 3. Manual offsets still work accurately when configured by the user.
    manualProgressOffset = 20;
    [nativeState reapplyCurrentStateAppearance];
    expect(near(CGRectGetMaxY(slider.frame), 200.0 - 21.9),
           @"manual progress offset raises the slider by the exact configured amount");
    manualProgressOffset = 0;
    [nativeState reapplyCurrentStateAppearance];
    expect(CGRectEqualToRect(slider.frame, baselineSlider),
           @"resetting manual progress offset restores native position");

    manualInfoOffset = 12;
    [page.left setNeedsLayout];
    [page.left layoutIfNeeded];
    expect(near(page.left.transform.ty, -12.0), @"manual caption offset moves left stack as configured");
    manualInfoOffset = 0;
    [page.left setNeedsLayout];
    [page.left layoutIfNeeded];
    expect(CGAffineTransformIsIdentity(page.left.transform), @"resetting manual caption offset restores native position");

    AWEStoryProgressContainerView *story = [[AWEStoryProgressContainerView alloc] initWithFrame:CGRectMake(0, 810, 440, 23)];
    UIButton *segment = [[UIButton alloc] initWithFrame:CGRectMake(10, 10, 420, 3)];
    [story addSubview:segment];
    [fixtureRoot addSubview:story];
    DKStoryIndicatorLayout(story);
    expect(near(story.transform.ty, 0.0), @"story indicator stays at native position when manual offset is 0");
    manualStoryOffset = 15;
    DKStoryIndicatorLayout(story);
    expect(near(story.transform.ty, -15.0), @"story indicator applies manual offset cleanly");
    manualStoryOffset = 0;
    DKStoryIndicatorLayout(story);
    expect(near(story.transform.ty, 0.0), @"story indicator restores native position cleanly");
    [story removeFromSuperview];

    runFeedCardLayoutTests(host, NO);
    runFeedCardLayoutTests(host, YES);
}

@interface TestDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation TestDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *host = [UIViewController new];
    self.window.rootViewController = host;
    [self.window makeKeyAndVisible];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSString *result;
        @try { runTests(host); result = [NSString stringWithFormat:@"PASS %lu UIKit playback layout and hit checks", (unsigned long)checks]; }
        @catch (NSException *error) { result = [@"FAIL " stringByAppendingString:error.description]; }
        NSLog(@"%@", result);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
            if ([result hasPrefix:@"PASS"] && fixtureRoot) {
                UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:fixtureRoot.bounds];
                UIImage *shot = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                    [fixtureRoot drawViewHierarchyInRect:fixtureRoot.bounds afterScreenUpdates:YES];
                }];
                [UIImagePNGRepresentation(shot) writeToFile:[documents stringByAppendingPathComponent:@"playback-glass.png"] atomically:YES];
            }
            [result writeToFile:[documents stringByAppendingPathComponent:@"result.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        });
    });
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestDelegate.class)); }
}
