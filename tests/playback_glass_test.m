#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DouyinHeaders.h"
#import "DKRefreshRateCoordinator.h"
#import "DKRelatedBarBackground.h"
#import "DKGlassTabBar.h"
#import "DKInstagramStyle.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKHDRControls.h"
#import "DKTabBarCollapse.h"
#import "DKFeedDockTextLayout.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKFeedCardFit.h"
#import "DKAdjustRange.h"
#import "DKProgressTime.h"
#import "DKPlaybackClean.h"
#import "DKPlaybackCleanRules.h"
#import "DKPlaybackCatalog.h"
#import "DKInfoLongPressCopy.h"
#import "DKPublishInfo.h"
#import "DKInfoAppearance.h"
#import "DKInteractionAppearance.h"
#import "DKRelatedBarOffset.h"
#import "DKProgressDockGeometry.h"
#import "DKProgressOffset.h"
#import "DKSettings.h"
#import "DKSmartCleanPolicy.h"
#import "DKFeedPagingBridge.h"
#import "DKQuickClearIcon.h"
#import "DKSmartCleanChrome.h"
#import "DKTopBarGlassPadSearch.h"
#import "DKContentFilter.h"
#import <objc/message.h>

static BOOL glassOn = YES;
static BOOL transparentOn;
static BOOL fullscreenOn;
static BOOL fixtureHideVideoAIEntrance;
static BOOL fixtureHideRecognition;
static BOOL fixtureHideListen;
static __weak UITableView *fixtureImmersiveTable;
static NSUInteger fixtureRootSceneChecks;
static NSUInteger fixtureDockFrameReads;
static UIView *fixtureUnderline;
static UIView *fixtureRoot;
static NSUInteger checks;
static NSUInteger smartCleanChecks;
static NSUInteger actions;
static NSInteger manualProgressOffset;
static NSInteger manualRelatedOffset;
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
static BOOL fixtureDockEnabled;
static BOOL fixtureDockCovered;
static BOOL fixtureDockMotionBusy;
static __weak UIScrollView *fixtureSwitchingTable;
static BOOL fixtureNativeSliderRoundsY;
static CGFloat fixtureNativeTrackInset = 1.9;
static __weak UIViewController *fixtureDockPage;
static __weak UIViewController *fixtureAdjacentDockPage;
static UIView *fixtureDockVisual;

NSInteger DKAdjustValue(NSString *key) {
    if ([key isEqual:DKKeyProgressOffset]) return manualProgressOffset;
    if ([key isEqual:DKKeyRelatedBarOffset]) return manualRelatedOffset;
    if ([key isEqual:DKKeyStoryIndicatorOffset]) return manualStoryOffset;
    if ([key isEqual:DKKeyInfoOffset]) return manualInfoOffset;
    if ([key isEqual:DKKeyInteractionOffset]) return manualInteractionOffset;
    return [key hasSuffix:@"Scale"] ? 100 : 0;
}
CGFloat DKPrefFraction(NSString *key, NSInteger defaultPercent) { return 1.0; }
CGFloat DKProgressTimeLift(UIView *view) { return 0.0; }
void DKDebugInspectorUpdateWrench(void) {}
BOOL DKPublishInfoOwnsTimestampElement(id element) { return NO; }
BOOL DKTopBarMotionIsActive(void) { return NO; }
BOOL DKInstagramCleansRightAvatarMusic(void) { return NO; }
BOOL DKInstagramTopBarAutoHideActive(void) { return NO; }
BOOL DKInstagramVideoFullscreenActive(void) { return NO; }
BOOL DKInstagramBottomDockActive(void) { return NO; }
BOOL DKInstagramDockMotionBusy(void) { return NO; }
BOOL DKInstagramAuthorOverlayActive(void) { return NO; }
BOOL DKInstagramShowsRelatedBar(void) { return NO; }
BOOL DKVideoFeedTablePinHUDViewIfNeeded(__unused UIView *view) { return NO; }
BOOL DKVideoSwitchSpeedIsAnimatingTable(UIScrollView *table) { return table && table == fixtureSwitchingTable; }
BOOL DKVideoFeedSmoothScrollIsCoastingFlyBy(__unused UITableView *table) { return NO; }
void DKInstagramAuthorSyncLayoutForPage(__unused UIViewController *page) {}
void DKInstagramAuthorSyncLayoutForPageWithDockTop(__unused UIViewController *page, __unused CGFloat dockTop) {}
CGFloat DKInstagramAuthorSyncLiveDockTopForPage(__unused UIViewController *page, __unused CGFloat dockTop) { return NAN; }
CGFloat DKInstagramAuthorTargetAvatarTopForPage(__unused UIViewController *page, __unused CGFloat dockTop) { return NAN; }
void DKRefreshRateConfigureAnimation(__unused CAAnimation *animation, __unused UIScreen *screen) {}

@interface AWEPlayInteractionLeftElement : NSObject
@end
@implementation AWEPlayInteractionLeftElement
@end
@protocol AWEPlayInteractionAuthorElementProtocol <NSObject>
@end
@interface FixtureAuthorElement : AWEPlayInteractionLeftElement <AWEPlayInteractionAuthorElementProtocol>
@end
@implementation FixtureAuthorElement
@end
@implementation AWEFeedVideoButton
@end

@interface AWEPlayInteractionTagsElementV2 : NSObject
@end
@implementation AWEPlayInteractionTagsElementV2
@end

@interface AWEPadPlayInteractionAIACLearnElement : NSObject
@end
@implementation AWEPadPlayInteractionAIACLearnElement
@end

@interface AWEPlayInteractionMusicAiRefactorElement : NSObject
@end
@implementation AWEPlayInteractionMusicAiRefactorElement
@end
@implementation AWEMusicCoverButton
@end
@interface AWEPlayInteractionSingleSongMusicStyleView ()
@property (nonatomic, strong) UIView *decoration;
- (void)updatePlayInteractionDecorationHidden:(BOOL)hidden;
@end
@implementation AWEPlayInteractionSingleSongMusicStyleView
- (void)updatePlayInteractionTitle:(id)title { self.decoration.accessibilityLabel = title; }
- (void)updatePlayInteractionDecorationHidden:(BOOL)hidden { self.decoration.hidden = hidden; }
@end
@interface AWEPlayInteractionAnchorElement : NSObject @end
@implementation AWEPlayInteractionAnchorElement @end
@interface AWEFeedTemplateAnchorViewV2 : UIView
@property (nonatomic, strong) NSDictionary *templateAnchorInfo;
@end
@implementation AWEFeedTemplateAnchorViewV2 @end

@interface FixtureBadgeRow : AWEBaseElementView
@property(nonatomic, strong) id element;
@end
@implementation FixtureBadgeRow
@end

@implementation AWEAwemeDetailTableViewController
@end
@implementation AWEFeedTopBarContainer
@end
@interface AWEFeedContainerViewController ()
@property (nonatomic, readwrite, strong) AWEFeedTopBarContainer *topBarContainer;
@end
@implementation AWEFeedContainerViewController
@end
@implementation AWENormalModeTabBar
@end
@implementation AWELandscapeFeedEntryView
@end

void DKInfoLongPressCopyApplyStack(AWEElementStackView *stack) {}
void DKPublishInfoApplyStack(UIView *stack) {}
void DKSettingsRegister(NSString *key, DKSettingItemBuilder builder) {}
AWESettingItemModel *DKQuickClearIconSetting(dispatch_block_t refresh) { return nil; }
UIImage *DKQuickClearCustomIcon(dispatch_block_t ready) { return nil; }
AWESettingItemModel *DKSettingsOnChange(AWESettingItemModel *item, dispatch_block_t onChange) { return item; }
AWESettingItemModel *DKMakeSwitch(NSString *key, NSString *title, NSString *detail) { return nil; }
AWESettingItemModel *DKMakeChoice(NSString *key, NSString *title, NSArray<NSString *> *options) { return nil; }
AWESettingItemModel *DKMakeUnitSlider(NSString *key, NSString *title, NSString *message,
                                      NSInteger minimum, NSInteger maximum, NSInteger initial,
                                      NSString *unit, void (^change)(NSInteger)) { return nil; }
DKSmartFeedScene DKFeedPagingSceneForController(UIViewController *controller, id model) {
    return DKSmartFeedSceneDetail;
}
AWESettingItemModel *DKSettingsWithInfo(AWESettingItemModel *item, NSString *info) { return item; }
AWESettingItemModel *DKMakeAdjustSlider(NSString *key, NSString *title, NSString *message,
                                        void (^change)(NSInteger)) { return nil; }
AWESettingItemModel *DKMakeAdjustSliderWithNote(NSString *key, NSString *title, NSString *message,
                                                NSString *(^note)(NSInteger), void (^change)(NSInteger)) { return nil; }
void DKPlaybackOverlayLayoutProgress(UIView *container) {}
void DKProgressTimeLayoutContainer(UIView *container) {}
void DKInteractionIconsRefresh(void) {}
// Layout fixtures have no playback engine, HDR session or separate comment window.
void DKHDRAppear(__unused UIViewController *page) {}
void DKHDREnd(__unused UIViewController *page) {}
BOOL DKCommentFullPanelOnScreen(void) { return NO; }
NSInteger DKPrefInteger(NSString *key) { return [NSUserDefaults.standardUserDefaults integerForKey:key]; }
UIViewController *DKSettingsCurrentPage(void) { return nil; }
static __weak UIViewController *fixtureLastObservedPage;
UIViewController *DKFeedPagingLastObservedPage(void) { return fixtureLastObservedPage; }
id DKFilterObject(id object, SEL selector) {
    return [object respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}
BOOL DKFilterBool(id object, SEL selector) {
    return [object respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
}
BOOL DKFilterMethod(Class cls, SEL selector, const char *returnType, NSArray<NSString *> *arguments) { return NO; }
DKFilterSource DKFilterControllerSource(id controller) { return DKFilterSourceUnknown; }
NSString *DKFilterControllerReferString(id controller) { return nil; }
BOOL DKFilterIsLive(id model) { return NO; }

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
BOOL DKGlassTabBarFeedIsCovered(UIViewController *page) { return fixtureDockCovered && page == fixtureDockPage; }
CGFloat DKGlassTabBarCurrentFeedShown(void) { return 0.0; }
BOOL DKGlassTabBarFeedMotionBusy(void) { return fixtureDockMotionBusy; }
void DKGlassTabBarSetFeedPaging(__unused UITableView *table, __unused BOOL paging) {}
BOOL DKGlassTabBarFeedLineIsHidden(void) { return NO; }
DKTabBarCollapseSide DKTabBarCollapseCurrentSide(void) {
    return fixtureDockEnabled ? DKTabBarCollapseSideFeed : DKTabBarCollapseSideOff;
}
CGRect DKGlassTabBarFeedDockFrame(UIViewController *page) {
    fixtureDockFrameReads++;
    UIWindow *window = page.viewIfLoaded.window;
    if (!glassOn || !fixtureDockEnabled || DKGlassTabBarFeedIsCovered(page)
        || (page != fixtureDockPage && page != fixtureAdjacentDockPage)
        || !window || fixtureDockVisual.window != window) return CGRectNull;
    return [fixtureDockVisual convertRect:fixtureDockVisual.bounds toView:window];
}
CGFloat DKGlassTabBarCurrentMacroDockTopInWindow(UIWindow *window) {
    if (!glassOn || !fixtureDockEnabled || fixtureDockCovered || !window
        || fixtureDockVisual.window != window || CGRectIsEmpty(fixtureDockVisual.bounds)) return NAN;
    return CGRectGetMinY([fixtureDockVisual convertRect:fixtureDockVisual.bounds toView:window]);
}
BOOL DKVideoFullscreenOn(void) { return fullscreenOn; }
static __weak UIView *fixtureSearchTable;
BOOL DKVideoSearchViewportActive(UIView *table) { return table && table == fixtureSearchTable; }
BOOL DKColorIsOpaqueBlack(UIColor *color) { return [color isEqual:UIColor.blackColor]; }
BOOL DKCommentFreezeOn(void) { return NO; }
CGFloat DKGlassTabBarFallbackMacroDockTopInWindow(__unused UIWindow *window) { return NAN; }
Class DKVideoFeedTableClass(void) { return FixtureFeedTable.class; }
UIView *DKFeedTableForView(UIView *view) {
    for (UIView *candidate = view; candidate; candidate = candidate.superview) {
        if ([candidate isKindOfClass:FixtureFeedTable.class]) return candidate;
    }
    return nil;
}
BOOL DKVideoFeedTableIsSelectedRoot(UITableView *table, BOOL *waitingForMount) {
    fixtureRootSceneChecks++;
    if (waitingForMount) *waitingForMount = NO;
    return table && table == fixtureImmersiveTable;
}
NSNumber *DKVideoFeedTableOriginalHeight(UIView *table) {
    return [table isKindOfClass:FixtureFeedTable.class] ? @873 : nil;
}
BOOL DKVideoFeedTableImmersionActive(UIView *table) {
    return fullscreenOn || (glassOn && table && table == fixtureImmersiveTable);
}
BOOL DKPrefBool(NSString *key) {
    if ([key hasPrefix:@"DYKillerPlaybackClear"]) return [NSUserDefaults.standardUserDefaults boolForKey:key];
    if ([key isEqual:DKKeyPlaybackBottomBarTransparent]) return transparentOn;
    if ([key isEqual:DKKeyPlaybackHideVideoAIEntrance]) return fixtureHideVideoAIEntrance;
    if ([key isEqual:DKKeyPlaybackHidePauseRecognition]) return fixtureHideRecognition;
    if ([key isEqual:DKKeyRightListenButton]) return fixtureHideListen;
    return YES;
}
DKDisplayMode DKPrefDisplayMode(NSString *key) { return DKDisplayModeShow; }
BOOL DKPlaybackOverlayIsPureControl(UIView *view) { return pureMode; }
BOOL DKPlaybackOverlayActive(void) { return glassOn || fullscreenOn; }
UIViewController *DKPlayInteractionControllerForView(UIView *view) {
    for (UIResponder *p = view.nextResponder; p; p = p.nextResponder) {
        if ([p isKindOfClass:AWEPlayInteractionViewController.class]) return (id)p;
    }
    return nil;
}

@implementation AWEPlayInteractionViewController
@end
@interface ACCStickerContainerView : UIView
@end
@implementation ACCStickerContainerView
@end
@implementation AWEStoryContainerCollectionView
@end
@interface AWESearchFeedTagView : UIView
@property (nonatomic, strong) UILabel *titleLabel;
- (void)updatePauseTagFrame;
- (void)updateWithModel:(id)model isReverse:(BOOL)reverse;
@end
@implementation AWESearchFeedTagView
- (void)updatePauseTagFrame { self.hidden = NO; }
- (void)updateWithModel:(id)model isReverse:(BOOL)reverse {}
@end
@implementation AWEAwemeModel
@end
extern void DKFixtureFeedScroll(UITableView *table, BOOL settled);
static NSUInteger fixturePagingCallbacks;
@implementation AWEFeedTableViewController
- (void)scrollViewDidScroll:(UIScrollView *)table {
    fixturePagingCallbacks++;
    if (table == self.tableView) DKFixtureFeedScroll(self.tableView, NO);
}
- (void)scrollViewDidEndDragging:(UIScrollView *)table willDecelerate:(BOOL)decelerate {}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)table {
    fixturePagingCallbacks++;
    if (table == self.tableView) DKFixtureFeedScroll(self.tableView, YES);
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)table {}
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {}
@end
@implementation AWECommentContainerViewController
@end
@implementation AWEElementStackView
@end
@interface AWEStoryProgressSlideView () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property(nonatomic, readwrite, strong) UICollectionView *collectionView;
@property(nonatomic, readwrite) NSUInteger currentProgressIndex;
@property(nonatomic, readwrite) long long progressTotalCount;
@property(nonatomic) BOOL fixtureEmptyReload;
@end
@implementation AWEStoryProgressSlideView
- (NSInteger)collectionView:(UICollectionView *)collection numberOfItemsInSection:(NSInteger)section {
    return self.fixtureEmptyReload ? 0 : self.progressTotalCount;
}
- (CGSize)collectionView:(UICollectionView *)collection layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    return CGSizeMake(208.5, 3);
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)collection cellForItemAtIndexPath:(NSIndexPath *)path {
    return [collection dequeueReusableCellWithReuseIdentifier:@"segment" forIndexPath:path];
}
@end
@implementation AWEStoryProgressCell
@end
@implementation AWEStoryProgressContainerView
- (CGRect)currentProgressViewFrame { return self.subviews.firstObject.frame; }
@end
@interface FixtureRebindingStory : AWEStoryProgressContainerView
@property(nonatomic,strong) AWEStoryProgressSlideView *rail;
@end
@implementation FixtureRebindingStory
- (CGRect)currentProgressViewFrame { return CGRectZero; }
- (AWEStoryProgressSlideView *)slideView { return self.rail; }
@end
@implementation AWEBaseElementView
- (id)element {
    if (self.tag == 301) return [FixtureAuthorElement new];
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
- (double)posAdjustY { return fixtureNativeTrackInset; }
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
    CGFloat y = bottom - height;
    if (fixtureNativeSliderRoundsY) y = round(y);
    nativeSlider.frame = CGRectMake(12, y, 416, height);
}
@end
@implementation AWEDPlayerProgressContainerView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface FixtureSmartFeedOwner : AWEFeedTableViewController
@property (nonatomic, weak) UIViewController *currentInteractionController;
@end
@implementation FixtureSmartFeedOwner
@end

@interface FixtureCleanPlayer : NSObject
@property (nonatomic) NSUInteger playingReads;
@property (nonatomic, strong) AWEAwemeModel *model;
@property (nonatomic, getter=isPlaying) BOOL playing;
@property (nonatomic, getter=isReadyForDisplay) BOOL ready;
@property (nonatomic, getter=isPlayerInStall) BOOL stalled;
@end
@implementation FixtureCleanPlayer
@synthesize playing = _playing;
- (BOOL)isPlaying {
    self.playingReads++;
    return _playing;
}
@end
@interface FixtureCleanMerge : FixtureCleanPlayer
@property (nonatomic, strong) FixtureCleanPlayer *playerViewController;
@end
@implementation FixtureCleanMerge
@end

@interface FixtureController : AWEPlayInteractionViewController
@property (nonatomic, strong) FixtureCleanPlayer *videoDelegate;
@property (nonatomic, strong) AWEElementStackView *left;
@property (nonatomic, strong) AWEElementStackView *right;
@property (nonatomic, strong) AWEElementStackView *bottom;
@property (nonatomic) BOOL commentShowing;
@property (nonatomic, strong) AWEAwemeModel *model;
@end
@implementation FixtureController
- (UIView *)leftContainerView { return self.left; }
- (UIView *)rightContainerView { return self.right; }
- (UIView *)bottomContainerView { return self.bottom; }
- (BOOL)isCommentVCShowing { return self.commentShowing; }
- (void)tap:(id)sender { actions++; }
@end

id DKInsEffectiveModelForInteraction(UIViewController *page) {
    return [page isKindOfClass:FixtureController.class] ? ((FixtureController *)page).model : nil;
}

@interface FixtureSmartModel : AWEAwemeModel
@property (nonatomic, copy) NSString *referString;
@end
@implementation FixtureSmartModel
@end

static NSMutableArray<NSString *> *dockFailures;
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition && dockFailures) {
        if (![dockFailures containsObject:message]) [dockFailures addObject:message];
        return;
    }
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

static CGFloat dockContentBottom(UIView *surface, UIView *view) {
    CGRect drawing = [view isKindOfClass:UIImageView.class] ? view.bounds : DKFeedDockTextDrawingRect(view);
    expect(!CGRectIsEmpty(drawing), @"Dock fixture has a nonempty drawing area");
    return CGRectGetMaxY([surface convertRect:drawing fromView:view]);
}

static void expectDockSpacing(UIView *surface, UIView *slider, UIView *upper, CGFloat dockTop,
                              NSString *state) {
    CGRect track = [surface convertRect:slider.bounds fromView:slider];
    expect(near(dockTop - CGRectGetMaxY(track), DKProgressDockGap),
           [state stringByAppendingString:@": track keeps DKProgressDockGap below it to the visible Dock"]);
    expect(near(CGRectGetMinY(track) - dockContentBottom(surface, upper), DKProgressDockGap),
           [state stringByAppendingString:@": related content keeps the same DKProgressDockGap above the track"]);
}

static void runDynamicDockSpacingTests(UIViewController *host) {
    // Use the submitted 440x956 screen / 873pt native HUD rather than a full-height
    // interaction view. SiriAI's lowered controls must work outside that HUD.
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    [host.view addSubview:surface];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    table.fixtureCell.selectionStyle = UITableViewCellSelectionStyleNone;
    table.dataSource = table;
    table.rowHeight = 956;
    table.estimatedRowHeight = 0;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [surface addSubview:table];
    [table reloadData];
    [table layoutIfNeeded];
    fixtureImmersiveTable = table;
    FixtureController *page = [FixtureController new];
    [host addChildViewController:page];
    page.view.frame = CGRectMake(0, 0, 440, 873);
    page.isDisplaying = YES;
    [table.fixtureCell.contentView addSubview:page.view];
    [page didMoveToParentViewController:host];
    fixtureRoot = surface;
    fixtureDockPage = page;
    fixtureDockEnabled = NO;
    pureMode = NO;
    glassOn = YES;
    fullscreenOn = NO;
    manualProgressOffset = manualRelatedOffset = 0;

    page.bottom = stack(CGRectMake(0, 833.6666667, 440, 40), page.view);
    page.bottom.accessibilityLabel = @"bottom";
    AWEBaseElementView *search = row(40, 300, page.bottom);
    UIButton *searchButton = [UIButton buttonWithType:UIButtonTypeCustom];
    [searchButton addTarget:page action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [search addSubview:searchButton];
    UILabel *searchLabel = [[UILabel alloc] initWithFrame:CGRectMake(36, 10.3333333, 372, 19)];
    searchLabel.text = @"相关搜索 · Native search";
    [searchButton addSubview:searchLabel];

    AWEDPlayerProgressContainerView *progress = [[AWEDPlayerProgressContainerView alloc]
        initWithFrame:CGRectMake(0, 673, 440, 200)];
    [page.view addSubview:progress];
    AWEFeedProgressSlider *slider = [[AWEFeedProgressSlider alloc]
        initWithFrame:CGRectMake(12, 194.1, 416, 4)];
    [progress addSubview:slider];
    nativeSlider = slider;
    nativeEDC = [AWEArchEventDataController new];
    nativeCore = [AWEDProgressCoreContainer new];
    nativeState = [AWEDProgressStateChangeContainer new];
    nativeStrategy = [AWEDProgressLayoutFeedStrategy new];
    nativePhase = 2;
    slider.progressSliderDelegate = nativeCore;

    UIView *dockHost = [[UIView alloc] initWithFrame:CGRectMake(0, 873, 440, 83)];
    [surface addSubview:dockHost];
    fixtureDockVisual = [[UIView alloc] initWithFrame:CGRectMake(58, 0, 324, 62)];
    [dockHost addSubview:fixtureDockVisual];
    [page.view layoutIfNeeded];
    searchButton.frame = search.bounds;
    [searchButton layoutIfNeeded];
    DKRelatedBarOffsetApplyStack(page.bottom);
    DKProgressOffsetStackDidLayout(page.bottom);
    [nativeState reapplyCurrentStateAppearance];
    DKProgressOffsetLayoutContainer(progress);
    CGRect nativeTrack = [surface convertRect:slider.bounds fromView:slider];
    expect(near(CGRectGetMaxY(nativeTrack), 871.1), @"fixture reproduces the uploaded native progress bottom");
    expect(near(CGRectGetMaxY([surface convertRect:searchLabel.bounds fromView:searchLabel]), 863.0),
           @"fixture measures visible search text rather than its 40pt touch container");

    fixtureDockEnabled = YES;
    page.model = [AWEAwemeModel new];
    page.model.itemID = @"progress-handoff-a";
    nativePhase = 0;
    NSUInteger beforePreload = reapplyCount;
    DKProgressOffsetRefreshDock();
    CGAffineTransform preloadRelated = page.bottom.transform;
    expect(reapplyCount == beforePreload, @"a mounted phase-0 track keeps its native provisional frame");
    nativePhase = 2;
    DKProgressOffsetRefreshDock();
    expect(near(page.bottom.transform.ty, preloadRelated.ty),
           @"the first valid native track state preserves the space already reserved for it");
    nativePhase = 0;
    fixtureDockVisual.frame = CGRectMake(58, 69.53, 324, 2.3);
    NSUInteger priorPhaseRefresh = reapplyCount;
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY([slider convertRect:slider.bounds toView:surface]), 942.53 - DKProgressDockGap)
           && reapplyCount == priorPhaseRefresh, @"same-work provisional track follows the displayed page without forcing a native rebuild");
    page.model.itemID = @"progress-handoff-b";
    DKProgressOffsetRefreshDock();
    expect(DKAdjustDockTranslation(progress) == 0 && reapplyCount == priorPhaseRefresh,
           @"cell reuse invalidates the previous provisional transform and waits for the new native baseline");
    nativePhase = 2;

    const CGFloat tops[] = {873.0, 881.6, 942.5, 896.0, 880.0, 873.0};
    NSArray<NSString *> *names = @[@"expanded", @"TikTok compact", @"SiriAI line",
                                   @"SiriAI reverse drag", @"rebound", @"expanded again"];
    for (NSUInteger index = 0; index < sizeof(tops) / sizeof(tops[0]); index++) {
        CGFloat top = tops[index];
        fixtureDockVisual.frame = CGRectMake(58, top - 873.0, 324, index == 2 ? 2.3 : 49.6);
        DKProgressOffsetRefreshDock();
        expectDockSpacing(surface, slider, searchLabel, top, names[index]);
        CGRect firstTrack = slider.frame;
        CGAffineTransform firstRelated = page.bottom.transform;
        NSUInteger before = reapplyCount;
        for (NSInteger pass = 0; pass < 6; pass++) {
            [progress setNeedsLayout];
            [progress layoutIfNeeded];
            [page.bottom setNeedsLayout];
            [page.bottom layoutIfNeeded];
            DKProgressOffsetRefreshDock();
        }
        expect(CGRectEqualToRect(firstTrack, slider.frame)
               && CGAffineTransformEqualToTransform(firstRelated, page.bottom.transform),
               [names[index] stringByAppendingString:@": repeated native layout does not accumulate offsets"]);
        expect(reapplyCount == before,
               [names[index] stringByAppendingString:@": unchanged geometry does not reapply the native state"]);

        if (index == 2) {
            CGRect track = [surface convertRect:slider.bounds fromView:slider];
            CGPoint trackPoint = CGPointMake(CGRectGetMidX(track), CGRectGetMidY(track));
            expect(trackPoint.y > CGRectGetMaxY(page.view.frame), @"SiriAI track really lies below the native HUD");
            expect([page.view hitTest:[page.view convertPoint:trackPoint fromView:surface] withEvent:nil] == nil,
                   @"native HUD alone cannot hit the lowered progress track");
            UIView *trackHit = DKProgressOffsetDockHitTest(dockHost,
                [dockHost convertPoint:trackPoint fromView:surface], nil);
            expect(trackHit == slider || [trackHit isDescendantOfView:slider],
                   @"Dock forwards the lowered track to the original native slider");

            CGRect searchFrame = [surface convertRect:searchLabel.bounds fromView:searchLabel];
            CGPoint searchPoint = CGPointMake(CGRectGetMidX(searchFrame), CGRectGetMidY(searchFrame));
            expect(searchPoint.y > CGRectGetMaxY(page.view.frame), @"SiriAI search also lies below the native HUD");
            UIView *searchHit = DKProgressOffsetDockHitTest(dockHost,
                [dockHost convertPoint:searchPoint fromView:surface], nil);
            expect(searchHit == searchButton, @"Dock forwards lowered related content to its original native button");
            NSUInteger beforeActions = actions;
            [(UIControl *)searchHit sendActionsForControlEvents:UIControlEventTouchUpInside];
            expect(actions == beforeActions + 1, @"forwarded search retains its native action target");
            expect(DKProgressOffsetDockHitTest(dockHost, CGPointMake(220, 76), nil) == nil,
                   @"the forwarding helper leaves the actual SiriAI Dock region to the Dock");

            fixtureDockCovered = YES;
            CGRect coveredFrame = fixtureDockVisual.frame;
            fixtureDockVisual.frame = CGRectOffset(coveredFrame, 0, -20);
            DKProgressOffsetRefreshDock();
            expect(CGRectEqualToRect(slider.frame, firstTrack)
                   && CGAffineTransformEqualToTransform(page.bottom.transform, firstRelated),
                   @"native cover can arrive before the comment flag without resetting Dock contents");
            page.commentShowing = YES;
            fixtureDockCovered = NO;
            DKProgressOffsetRefreshDock();
            expect(CGRectEqualToRect(slider.frame, firstTrack)
                   && CGAffineTransformEqualToTransform(page.bottom.transform, firstRelated),
                   @"comment transition holds the current track and related-content placement");
            page.commentShowing = NO;
            DKProgressOffsetRefreshDock();
            expectDockSpacing(surface, slider, searchLabel, top - 20, @"comment dismissal uses current Dock geometry");
        }
    }

    // Manual adjustments remain independent, final user choices on top of the
    // balanced baseline. They must not be folded back into the next baseline.
    CGRect autoTrack = slider.frame;
    CGAffineTransform autoRelated = page.bottom.transform;
    manualProgressOffset = 7;
    (void)[nativeStrategy posAdjustY];
    DKProgressOffsetRefreshDock();
    expect(CGRectEqualToRect(slider.frame, autoTrack),
           @"a strategy query without a native frame write cannot change the measured baseline");
    manualRelatedOffset = 5;
    [nativeState reapplyCurrentStateAppearance];
    DKRelatedBarOffsetApplyStack(page.bottom);
    DKProgressOffsetStackDidLayout(page.bottom);
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY(slider.frame), CGRectGetMaxY(autoTrack) - 7),
           @"manual progress lift adds exactly once to the balanced baseline");
    expect(near(page.bottom.transform.ty, autoRelated.ty - 5),
           @"manual related-content lift remains independent of the progress lift");
    for (NSInteger pass = 0; pass < 5; pass++) DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY(slider.frame), CGRectGetMaxY(autoTrack) - 7)
           && near(page.bottom.transform.ty, autoRelated.ty - 5),
           @"repeated frame refresh does not absorb manual offsets into automatic baselines");

    fixtureDockEnabled = NO;
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY(slider.frame), 198.1 - 7),
           @"leaving TikTok/SiriAI removes only the automatic progress offset");
    expect(near(page.bottom.transform.ty, -5),
           @"leaving the dynamic mode preserves the user's related-content offset");
    expect(DKProgressOffsetDockHitTest(dockHost, CGPointMake(220, 30), nil) == nil,
           @"inactive dynamic mode stops forwarding native content through the Dock");
    manualProgressOffset = manualRelatedOffset = 0;
    [nativeState reapplyCurrentStateAppearance];
    DKRelatedBarOffsetApplyStack(page.bottom);
    DKProgressOffsetStackDidLayout(page.bottom);
    expect(near(CGRectGetMaxY(slider.frame), 198.1) && CGAffineTransformIsIdentity(page.bottom.transform),
           @"resetting manual offsets restores both original native positions");

    fixtureDockEnabled = YES;
    DKProgressOffsetRefreshDock();
    expectDockSpacing(surface, slider, searchLabel, 873.0, @"mode enabled again");
    glassOn = NO;
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY(slider.frame), 198.1) && CGAffineTransformIsIdentity(page.bottom.transform),
           @"turning glass off restores automatic progress and related-content placement");
    glassOn = YES;
    fixtureDockEnabled = NO;
    fixtureDockPage = nil;
    fixtureDockVisual = nil;
    fixtureImmersiveTable = nil;
    slider.progressSliderDelegate = nil;
    [page willMoveToParentViewController:nil];
    [page.view removeFromSuperview];
    [page removeFromParentViewController];
    [surface removeFromSuperview];
}

static void runPhotoRailBinding(UIViewController *host) {
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0,0,440,956)];
    [host.view addSubview:surface];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [UITableViewCell new];
    table.dataSource = table;
    table.rowHeight = 956;
    table.estimatedRowHeight = 0;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [surface addSubview:table];
    [table reloadData];
    [table layoutIfNeeded];
    FixtureController *page = [FixtureController new];
    [host addChildViewController:page];
    page.view.frame = CGRectMake(0,0,440,873);
    [table.fixtureCell.contentView addSubview:page.view];
    [page didMoveToParentViewController:host];
    page.model = [AWEAwemeModel new];
    page.model.itemID = @"6037-album";
    page.isDisplaying = YES;
    fixtureImmersiveTable = table;
    fixtureDockPage = page;
    fixtureDockEnabled = glassOn = YES;
    fixtureDockVisual = [[UIView alloc] initWithFrame:CGRectMake(58,873,324,62)];
    [surface addSubview:fixtureDockVisual];
    page.left = stack(CGRectMake(12,774.667,325,86), page.view);
    AWEBaseElementView *author = row(36, 300, page.left);
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(0,0,165,24)];
    name.text = @"@作者";
    [author addSubview:name];
    AWEBaseElementView *body = row(50, 300, page.left);
    UILabel *lastLine = [[UILabel alloc] initWithFrame:CGRectMake(0,18,52,21)];
    lastLine.text = @"剧。…";
    [body addSubview:lastLine];
    UILabel *expand = [[UILabel alloc] initWithFrame:CGRectMake(53.333,17.667,40,22)];
    expand.text = @"展开";
    [body addSubview:expand];
    [page.view layoutIfNeeded];
    FixtureRebindingStory *photo = [[FixtureRebindingStory alloc] initWithFrame:CGRectMake(0,850,440,23)];
    [page.view addSubview:photo]; // outer owner is mounted before its first segment exists
    AWEStoryProgressSlideView *rail = [[AWEStoryProgressSlideView alloc] initWithFrame:photo.bounds];
    photo.rail = rail;
    [photo addSubview:rail];
    UICollectionViewFlowLayout *flow = [UICollectionViewFlowLayout new];
    flow.itemSize = CGSizeMake(208.5, 3);
    flow.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    flow.minimumLineSpacing = 3;
    flow.minimumInteritemSpacing = 0;
    UICollectionView *collection = [[UICollectionView alloc] initWithFrame:CGRectMake(10,10,420,3) collectionViewLayout:flow];
    collection.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    rail.collectionView = collection;
    rail.progressTotalCount = 2;
    collection.dataSource = rail;
    collection.delegate = rail;
    [collection registerClass:AWEStoryProgressCell.class forCellWithReuseIdentifier:@"segment"];
    [rail addSubview:collection];
    [collection reloadData];
    [collection layoutIfNeeded];
    expect(collection.visibleCells.count >= 1, @"actual UICollectionView mounted native-style story cells");
    [rail setCurrentProgressIndex:1]; // native index callback; the current-item getter still returns zero
    CGFloat tops[] = {873, 882.667, 876.542, 873};
    for (NSUInteger i = 0; i < 4; i++) {
        fixtureDockVisual.frame = CGRectMake(58,tops[i],324,49);
        fixtureDockMotionBusy = i == 2;
        DKProgressOffsetRefreshDock();
        CGRect band = [collection convertRect:collection.bounds toView:surface];
        expect(near(CGRectGetHeight(band),3) && near(tops[i] - CGRectGetMaxY(band), DKProgressDockGap),
               @"6037 real two-segment rail keeps symmetric lower gap while the selected frame is absent");
        CGFloat textBottom = MAX(dockContentBottom(surface,lastLine), dockContentBottom(surface,expand));
        expect(near(CGRectGetMinY(band) - textBottom, DKProgressDockGap) && dockContentBottom(surface,name) < textBottom,
               @"folded description and expand action retain symmetric upper gap above the full rail across compact/open/reversal");
    }
    fixtureDockMotionBusy = NO;
    manualStoryOffset = 4;
    [rail setCurrentProgressIndex:0];
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY([collection convertRect:collection.bounds toView:surface]), 873 - (DKProgressDockGap + 4)),
           @"index rebind preserves the independent 4pt manual indicator lift");
    manualStoryOffset = 0;
    rail.fixtureEmptyReload = YES; // host retains the 2-item album, UIKit is between old/new cells
    [collection reloadData];
    [collection layoutIfNeeded];
    [rail setCurrentProgressIndex:1];
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY([collection convertRect:collection.bounds toView:surface]), 873 - DKProgressDockGap),
           @"same-work collection reload retains the previously measured 3pt rail");
    page.model.itemID = @"6037-next-work"; // no outer layout or index callback
    DKProgressOffsetRefreshDock();
    expect(DKAdjustDockTranslation(photo) == 0 &&
           near(MAX(dockContentBottom(surface,lastLine), dockContentBottom(surface,expand)), 873 - DKProgressDockGap),
           @"empty rail on a new work clears the former work's rail reservation");
    fixtureDockEnabled = NO;
    DKProgressOffsetRefreshDock();
    fixtureDockPage = nil;
    fixtureDockVisual = nil;
    fixtureImmersiveTable = nil;
    [page willMoveToParentViewController:nil];
    [page.view removeFromSuperview];
    [page removeFromParentViewController];
    [surface removeFromSuperview];
}

static void runFeedCellHandoff(UIViewController *host) {
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    [host.view addSubview:surface];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    table.rowHeight = 956 * 3;
    table.estimatedRowHeight = 0;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    table.dataSource = table;
    [surface addSubview:table];
    [table reloadData];
    [table layoutIfNeeded];
    table.contentOffset = CGPointMake(0, 450);
    AWEFeedTableViewController *delegate = [AWEFeedTableViewController new];
    delegate.tableView = (id)table;
    fixtureImmersiveTable = table;
    fixtureDockEnabled = glassOn = YES;
    fixtureDockVisual = [[UIView alloc] initWithFrame:CGRectMake(58, 873, 324, 62)];
    [surface addSubview:fixtureDockVisual];
    FixtureController *pages[2] = {[FixtureController new], [FixtureController new]};
    fixtureDockPage = pages[0];
    fixtureAdjacentDockPage = pages[1];
    UILabel *labels[2][4];
    UIView *strips[2];
    for (NSInteger i = 0; i < 2; ++i) {
        // Keep both actual UITableViewCell hierarchies mounted, as the host's
        // preload buffer does even before the second cell is visible.
        UITableViewCell *cell = [UITableViewCell new];
        cell.frame = CGRectMake(0, (i + 1) * 956, 440, 956);
        [table.fixtureCell.contentView addSubview:cell];
        FixtureController *page = pages[i];
        [host addChildViewController:page];
        page.view.frame = CGRectMake(0, 0, 440, 873);
        [cell.contentView addSubview:page.view];
        [page didMoveToParentViewController:host];
        page.left = stack(CGRectMake(12, 764, 305, 44), page.view);
        page.right = stack(CGRectMake(372, 795, 68, 22), page.view);
        page.bottom = stack(CGRectMake(0, 823, 440, 22), page.view);
        NSArray *lanes = @[page.left, page.left, page.right, page.bottom];
        NSArray *names = @[@"作者", @"原生文案", @"分享", @"相关内容"];
        for (NSInteger j = 0; j < 4; ++j) {
            AWEBaseElementView *r = row(22, j == 0 ? 301 : 300, lanes[j]);
            labels[i][j] = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 60, 20)];
            labels[i][j].text = names[j];
            if (j == 2) {
                AWEFeedVideoButton *button = [[AWEFeedVideoButton alloc] initWithFrame:CGRectMake(0, 0, 60, 22)];
                button.buttonLabel = labels[i][j];
                [button addSubview:labels[i][j]];
                [r addSubview:button];
            } else {
                [r addSubview:labels[i][j]];
            }
        }
        [page.view layoutIfNeeded];
        AWEStoryProgressContainerView *story = [[AWEStoryProgressContainerView alloc] initWithFrame:CGRectMake(0,850,440,23)];
        strips[i] = [[UIView alloc] initWithFrame:CGRectMake(10,10,420,3)];
        [story addSubview:strips[i]];
        [page.view addSubview:story];
        DKStoryIndicatorLayout(story);
    }
    DKProgressOffsetRefreshDock();
    fixtureDockVisual.frame = CGRectMake(196, 942.53, 46, 2.3);
    DKProgressOffsetRefreshDock(); // second HUD is still outside the warm viewport
    CGFloat positions[] = {1390, 1440, 1400};
    CGFloat previous[2][5] = {0};
    NSUInteger beforeCallbacks = fixturePagingCallbacks;
    for (NSInteger k = 0; k < 3; ++k) {
        table.contentOffset = CGPointMake(0, positions[k]);
        // The Dock is stationary throughout. Only a native paging callback occurs.
        [(id<UIScrollViewDelegate>)delegate scrollViewDidScroll:table];
        for (NSInteger i = 0; i < 2; ++i) {
            CGFloat trackBottom = CGRectGetMaxY([strips[i] convertRect:strips[i].bounds toView:surface]);
            CGFloat localBottom = CGRectGetMaxY([strips[i] convertRect:strips[i].bounds toView:pages[i].view]);
            expect(near(localBottom, 942.53 - DKProgressDockGap), @"incoming and outgoing pages share the settled Dock pose");
            CGRect name = [labels[i][0] convertRect:DKFeedDockTextDrawingRect(labels[i][0]) toView:surface];
            expect(near(dockContentBottom(surface, labels[i][2]), CGRectGetMinY(name)),
                   @"The share count follows the name line on both sides of a reversal");
            CGFloat maxText = -CGFLOAT_MAX;
            for (NSInteger j = 0; j < 4; ++j) {
                CGFloat bottom = dockContentBottom(surface, labels[i][j]);
                maxText = MAX(maxText, bottom);
                if (k) expect(near(bottom - previous[i][j], positions[k - 1] - positions[k]),
                              @"author, caption, right control and related row travel with their cell");
                previous[i][j] = bottom;
            }
            expect(near(trackBottom - 3 - maxText, DKProgressDockGap), @"native page travel preserves photo caption clearance");
            if (k) expect(near(trackBottom - previous[i][4], positions[k - 1] - positions[k]), @"progress follows native page travel exactly once");
            previous[i][4] = trackBottom;
        }
    }
    [(id<UIScrollViewDelegate>)delegate scrollViewDidEndDecelerating:table];
    expect(fixturePagingCallbacks == beforeCallbacks + 4, @"paging adapter forwards every native callback once");
    NSUInteger previousReads = fixtureDockFrameReads;
    DKProgressOffsetRefreshDock();
    expect(fixtureDockFrameReads == previousReads + 1, @"two visible cells resolve the current Dock outline once per frame");
    CGRect nextDock = CGRectOffset(fixtureDockVisual.frame, 0, -5);
    fixtureDockVisual.frame = nextDock;
    DKProgressOffsetRefreshDock();
    expect(fixtureDockFrameReads == previousReads + 2, @"the next frame reads the moved Dock again");
    for (NSInteger i = 0; i < 2; ++i) {
        CGRect line = [strips[i] convertRect:strips[i].bounds toView:pages[i].view];
        expect(near(CGRectGetMaxY(line), CGRectGetMinY(nextDock) - DKProgressDockGap), @"both cells consume this frame's changed outline");
    }
    for (NSInteger i = 0; i < 2; ++i) {
        [pages[i] willMoveToParentViewController:nil];
        [pages[i].view removeFromSuperview];
        [pages[i] removeFromParentViewController];
    }
    fixtureDockPage = fixtureAdjacentDockPage = nil;
    fixtureDockEnabled = NO;
    fixtureDockVisual = nil;
    fixtureImmersiveTable = nil;
    [surface removeFromSuperview];
}

static void runDynamicDockNoRelatedBarSpacingTests(UIViewController *host) {
    // Reproduce normal videos without a visible related search bar (empty bottom stack):
    // both left timestamp/caption and right music/interaction stacks must maintain the
    // exact same 12pt upper gap above the progress track as the 12pt lower gap to the Dock.
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    [host.view addSubview:surface];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    table.fixtureCell.selectionStyle = UITableViewCellSelectionStyleNone;
    table.dataSource = table;
    table.rowHeight = 956;
    table.estimatedRowHeight = 0;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [surface addSubview:table];
    [table reloadData];
    [table layoutIfNeeded];
    fixtureImmersiveTable = table;

    FixtureController *page = [FixtureController new];
    [host addChildViewController:page];
    page.view.frame = CGRectMake(0, 0, 440, 873.6666667);
    page.isDisplaying = YES;
    [table.fixtureCell.contentView addSubview:page.view];
    [page didMoveToParentViewController:host];
    fixtureRoot = surface;
    fixtureDockPage = page;
    fixtureDockEnabled = NO;
    pureMode = NO;
    glassOn = YES;
    fullscreenOn = NO;
    manualProgressOffset = manualRelatedOffset = manualInfoOffset = manualInteractionOffset = 0;

    page.bottom = stack(CGRectMake(0, 873.6666667, 440, 0), page.view);
    page.bottom.accessibilityLabel = @"bottom";

    page.left = stack(CGRectMake(12, 742.6666667, 325, 130), page.view);
    AWEBaseElementView *captionRow = row(101, 0, page.left);
    UILabel *captionLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 68, 220, 24)];
    captionLabel.text = @"@甜蜜老张 本来只是吃个瓜";
    [captionRow addSubview:captionLabel];
    AWEBaseElementView *timestampRow = row(29, 0, page.left);
    UIButton *timestampButton = [UIButton buttonWithType:UIButtonTypeCustom];
    timestampButton.frame = CGRectMake(0, 0, 260, 17);
    [timestampButton addTarget:page action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [timestampRow addSubview:timestampButton];
    UILabel *timestampLabel = [[UILabel alloc] initWithFrame:timestampButton.bounds];
    timestampLabel.text = @"2026-11-04 10:56:26 广东 阳江";
    [timestampButton addSubview:timestampLabel];

    page.right = stack(CGRectMake(372, 468.6666667, 68, 404), page.view);
    page.right.accessibilityLabel = @"right";
    AWEBaseElementView *actionRow = row(348, 500, page.right);
    UIView *actionPlaceholder = [[UIView alloc] initWithFrame:CGRectMake(12, 260, 44, 60)];
    [actionRow addSubview:actionPlaceholder];
    AWEBaseElementView *musicRow = row(56, 500, page.right);
    UIButton *musicButton = [UIButton buttonWithType:UIButtonTypeCustom];
    musicButton.frame = CGRectMake(12, 0, 44, 44);
    [musicButton addTarget:page action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [musicRow addSubview:musicButton];
    UIImageView *musicArtwork = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.note"]];
    musicArtwork.frame = musicButton.bounds;
    musicArtwork.userInteractionEnabled = NO;
    [musicButton addSubview:musicArtwork];

    AWEDPlayerProgressContainerView *progress = [[AWEDPlayerProgressContainerView alloc]
        initWithFrame:CGRectMake(0, 673, 440, 200)];
    [page.view addSubview:progress];
    AWEFeedProgressSlider *slider = [[AWEFeedProgressSlider alloc]
        initWithFrame:CGRectMake(12, 196.1, 416, 2)];
    [progress addSubview:slider];
    nativeSlider = slider;
    nativeEDC = [AWEArchEventDataController new];
    nativeCore = [AWEDProgressCoreContainer new];
    nativeState = [AWEDProgressStateChangeContainer new];
    nativeStrategy = [AWEDProgressLayoutFeedStrategy new];
    nativePhase = 1;
    slider.progressSliderDelegate = nativeCore;

    UIView *dockHost = [[UIView alloc] initWithFrame:CGRectMake(0, 873, 440, 83)];
    [surface addSubview:dockHost];
    fixtureDockVisual = [[UIView alloc] initWithFrame:CGRectMake(58, 0, 324, 62)];
    [dockHost addSubview:fixtureDockVisual];

    [page.view layoutIfNeeded];
    DKInfoAppearanceApplyStack(page.left);
    DKInteractionAppearanceApplyStack(page.right);
    DKRelatedBarOffsetApplyStack(page.bottom);
    DKProgressOffsetStackDidLayout(page.left);
    DKProgressOffsetStackDidLayout(page.right);
    DKProgressOffsetStackDidLayout(page.bottom);
    [nativeState reapplyCurrentStateAppearance];
    DKProgressOffsetLayoutContainer(progress);

    expect(near(CGRectGetMaxY([surface convertRect:timestampLabel.bounds fromView:timestampLabel]), 860.6666667),
           @"no-related-bar fixture reproduces native timestamp content bottom");
    expect(near(CGRectGetMaxY([surface convertRect:musicButton.bounds fromView:musicButton]), 860.6666667),
           @"no-related-bar fixture reproduces native music disc content bottom");
    CGFloat nativeDifference = dockContentBottom(surface, timestampLabel) - dockContentBottom(surface, musicArtwork);
    UIView *lowestDrawing = nativeDifference >= 0 ? timestampLabel : musicArtwork;

    fixtureDockEnabled = YES;
    const CGFloat tops[] = {873.0, 881.6, 942.5, 896.0, 873.0};
    NSArray<NSString *> *names = @[@"no-bar expanded", @"no-bar TikTok compact", @"no-bar SiriAI line",
                                   @"no-bar reverse drag", @"no-bar expanded again"];
    for (NSUInteger index = 0; index < sizeof(tops) / sizeof(tops[0]); index++) {
        CGFloat top = tops[index];
        fixtureDockVisual.frame = CGRectMake(58, top - 873.0, 324, index == 2 ? 2.3 : 49.6);
        DKProgressOffsetRefreshDock();
        expectDockSpacing(surface, slider, lowestDrawing, top, names[index]);
        expectDockSpacing(surface, slider, timestampLabel, top,
                          [names[index] stringByAppendingString:@": left caption aligns symmetrically above track"]);

        CGRect firstTrack = slider.frame;
        CGAffineTransform firstLeft = page.left.transform;
        CGAffineTransform firstRight = page.right.transform;
        NSUInteger before = reapplyCount;
        for (NSInteger pass = 0; pass < 6; pass++) {
            [progress setNeedsLayout];
            [progress layoutIfNeeded];
            [page.left setNeedsLayout];
            [page.left layoutIfNeeded];
            [page.right setNeedsLayout];
            [page.right layoutIfNeeded];
            DKProgressOffsetRefreshDock();
        }
        expect(CGRectEqualToRect(firstTrack, slider.frame)
               && CGAffineTransformEqualToTransform(firstLeft, page.left.transform)
               && CGAffineTransformEqualToTransform(firstRight, page.right.transform),
               [names[index] stringByAppendingString:@": repeated layouts keep left/right/track stable"]);
        expect(reapplyCount == before,
               [names[index] stringByAppendingString:@": unchanged no-bar geometry does not reapply state"]);

        if (index == 2) {
            CGRect tsFrame = [surface convertRect:timestampButton.bounds fromView:timestampButton];
            CGPoint tsPoint = CGPointMake(CGRectGetMidX(tsFrame), CGRectGetMidY(tsFrame));
            expect(tsPoint.y > CGRectGetMaxY(page.view.frame), @"SiriAI left timestamp lies below native HUD");
            UIView *tsHit = DKProgressOffsetDockHitTest(dockHost, [dockHost convertPoint:tsPoint fromView:surface], nil);
            expect(tsHit == timestampButton || [tsHit isDescendantOfView:timestampButton],
                   @"Dock forwards lowered left stack hit to its original native control");
            NSUInteger beforeActions = actions;
            [(UIControl *)timestampButton sendActionsForControlEvents:UIControlEventTouchUpInside];
            expect(actions == beforeActions + 1, @"forwarded left control retains its native action target");

            CGRect musicFrame = [surface convertRect:musicButton.bounds fromView:musicButton];
            CGPoint musicPoint = CGPointMake(CGRectGetMidX(musicFrame), CGRectGetMidY(musicFrame));
            expect(musicPoint.y > CGRectGetMaxY(page.view.frame), @"SiriAI right music button lies below native HUD");
            UIView *musicHit = DKProgressOffsetDockHitTest(dockHost, [dockHost convertPoint:musicPoint fromView:surface], nil);
            expect(musicHit == musicButton || [musicHit isDescendantOfView:musicButton],
                   @"Dock forwards lowered right stack hit to its original native control");
        }
    }

    // Manual left/right offsets stay independent on top of balanced automatic placement.
    CGAffineTransform autoLeft = page.left.transform;
    CGAffineTransform autoRight = page.right.transform;
    manualInfoOffset = 6;
    manualInteractionOffset = 9;
    DKInfoAppearanceApplyStack(page.left);
    DKInteractionAppearanceApplyStack(page.right);
    DKProgressOffsetStackDidLayout(page.left);
    DKProgressOffsetStackDidLayout(page.right);
    DKProgressOffsetRefreshDock();
    expect(near(page.left.transform.ty, autoLeft.ty - 6),
           @"manual info offset adds independently on top of dynamic Dock lift");
    expect(near(page.right.transform.ty, autoRight.ty - 9),
           @"manual interaction offset adds independently on top of dynamic Dock lift");
    for (NSInteger pass = 0; pass < 5; pass++) DKProgressOffsetRefreshDock();
    expect(near(page.left.transform.ty, autoLeft.ty - 6) && near(page.right.transform.ty, autoRight.ty - 9),
           @"repeated refresh does not absorb manual left/right offsets into baseline");

    fixtureDockEnabled = NO;
    DKProgressOffsetRefreshDock();
    expect(near(page.left.transform.ty, -6) && near(page.right.transform.ty, -9),
           @"leaving dynamic mode removes only automatic lift and preserves manual left/right offsets");
    manualInfoOffset = manualInteractionOffset = 0;
    DKInfoAppearanceApplyStack(page.left);
    DKInteractionAppearanceApplyStack(page.right);
    expect(CGAffineTransformIsIdentity(page.left.transform) && CGAffineTransformIsIdentity(page.right.transform),
           @"resetting manual left/right offsets restores native identity transforms");

    // Photo 0932: its 23pt native hit container has only 3pt of visible
    // segments. An older video slider can remain mounted when a page is reused.
    AWEStoryProgressContainerView *photo = [[AWEStoryProgressContainerView alloc] initWithFrame:CGRectMake(0, 850, 440, 23)];
    UIControl *segments = [[UIControl alloc] initWithFrame:CGRectMake(10, 10, 420, 3)];
    [photo addSubview:segments];
    [page.view addSubview:photo];
    DKStoryIndicatorLayout(photo);
    fixtureDockEnabled = YES;
    const CGFloat photoTops[] = {873.010, 917.089, 942.533, 942.779, 917.089, 873.010};
    for (size_t i = 0; i < sizeof(photoTops) / sizeof(photoTops[0]); i++) {
        fixtureDockMotionBusy = i == 1 || i == 4;
        fixtureDockVisual.frame = CGRectMake(58, photoTops[i] - 873, 324, 2.3);
        DKProgressOffsetRefreshDock();
        CGRect line = [surface convertRect:segments.bounds fromView:segments];
        expect(near(CGRectGetHeight(line), 3) && near(CGRectGetMaxY(line), photoTops[i] - DKProgressDockGap),
               @"photo segments follow open, closed, hidden-line anchor and reversing Dock");
        expect(near(dockContentBottom(surface, lowestDrawing), CGRectGetMinY(line) - DKProgressDockGap),
               @"photo captions and author lane stay above the segments while video slider remains mounted");
        expect(near(photo.bounds.size.height, 23), @"photo native hit area retains its full height");
        if (i == 2) {
            CGPoint hit = [segments convertPoint:CGPointMake(15, 1) toView:dockHost];
            expect(DKProgressOffsetDockHitTest(dockHost, hit, nil) == segments, @"compact Dock forwards native photo segment hit");
        }
    }
    fixtureDockMotionBusy = NO;
    photo.alpha = 0;
    DKProgressOffsetRefreshDock();
    expect(DKAdjustDockTranslation(photo) == 0 && near(CGRectGetMaxY([surface convertRect:slider.bounds fromView:slider]), 873.010 - DKProgressDockGap),
           @"invisible photo indicator yields to the mounted video slider");
    photo.alpha = 1;
    segments.frame = CGRectZero;
    DKStoryIndicatorLayout(photo);
    DKProgressOffsetRefreshDock();
    expect(DKAdjustDockTranslation(photo) == 0 && near(CGRectGetMaxY([surface convertRect:slider.bounds fromView:slider]), 873.010 - DKProgressDockGap),
           @"empty reused photo strip cannot claim video geometry");
    segments.frame = CGRectMake(10, 10, 420, 3);
    manualStoryOffset = 4;
    DKStoryIndicatorLayout(photo);
    DKProgressOffsetRefreshDock();
    expect(near(CGRectGetMaxY([surface convertRect:segments.bounds fromView:segments]), 873.010 - (DKProgressDockGap + 4)),
           @"manual photo lift is independent of the automatic anchor");
    FixtureController *adjacent = [FixtureController new];
    [host addChildViewController:adjacent];
    adjacent.view.frame = CGRectOffset(page.view.frame, 440, 0);
    [table.fixtureCell.contentView addSubview:adjacent.view];
    [adjacent didMoveToParentViewController:host];
    [adjacent.view addSubview:photo];
    DKStoryIndicatorLayout(photo);
    DKProgressOffsetRefreshDock();
    expect(near(photo.transform.ty, -4), @"reparenting to an adjacent page removes only the old automatic translation");
    expect(near(CGRectGetMaxY([surface convertRect:slider.bounds fromView:slider]), 873.010 - DKProgressDockGap),
           @"returning to a video reselects its own native slider");
    [photo removeFromSuperview];
    [adjacent willMoveToParentViewController:nil];
    [adjacent.view removeFromSuperview];
    [adjacent removeFromParentViewController];
    manualStoryOffset = 0;
    fixtureDockEnabled = NO;
    DKProgressOffsetRefreshDock();

    fixtureDockPage = nil;
    fixtureDockVisual = nil;
    fixtureImmersiveTable = nil;
    [page willMoveToParentViewController:nil];
    [page.view removeFromSuperview];
    [page removeFromParentViewController];
    [surface removeFromSuperview];
}

static void runDynamicDockAntiJitterTests(UIViewController *host) {
    // Reproduces real-device 120Hz sliding with Douyin's integer-rounded slider.frame:
    // 1. During active motion (DKGlassTabBarFeedMotionBusy == YES), progress container moves via pure GPU transform
    //    with ZERO reapplyCurrentStateAppearance calls, ZERO 1pt staircase jumps, and ZERO mid-drag layout storms.
    // 2. Even when Douyin rounds slider.frame.origin.y to integers on settle, anchored nativeTrackBottom prevents
    //    the 0.50pt coordinate feedback oscillation observed in beta11 probe/tabbar.txt.
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    [host.view addSubview:surface];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    table.fixtureCell.selectionStyle = UITableViewCellSelectionStyleNone;
    table.dataSource = table;
    table.rowHeight = 956;
    table.estimatedRowHeight = 0;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [surface addSubview:table];
    [table reloadData];
    [table layoutIfNeeded];
    fixtureImmersiveTable = table;

    FixtureController *page = [FixtureController new];
    [host addChildViewController:page];
    page.view.frame = CGRectMake(0, 0, 440, 873);
    page.isDisplaying = YES;
    [table.fixtureCell.contentView addSubview:page.view];
    [page didMoveToParentViewController:host];
    fixtureRoot = surface;
    fixtureDockPage = page;
    fixtureDockEnabled = NO;
    fixtureDockMotionBusy = NO;
    fixtureNativeSliderRoundsY = NO;
    pureMode = NO;
    glassOn = YES;
    fullscreenOn = NO;
    manualProgressOffset = manualRelatedOffset = manualInfoOffset = manualInteractionOffset = 0;

    page.left = stack(CGRectMake(12, 743, 325, 130), page.view);
    AWEBaseElementView *captionRow = row(130, 0, page.left);
    UILabel *captionLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 96, 220, 22)];
    captionLabel.text = @"@ anti-jitter caption";
    [captionRow addSubview:captionLabel];

    AWEDPlayerProgressContainerView *progress = [[AWEDPlayerProgressContainerView alloc]
        initWithFrame:CGRectMake(0, 673, 440, 200)];
    [page.view addSubview:progress];
    AWEFeedProgressSlider *slider = [[AWEFeedProgressSlider alloc]
        initWithFrame:CGRectMake(12, 196.1, 416, 2)];
    [progress addSubview:slider];
    nativeSlider = slider;
    nativeEDC = [AWEArchEventDataController new];
    nativeCore = [AWEDProgressCoreContainer new];
    nativeState = [AWEDProgressStateChangeContainer new];
    nativeStrategy = [AWEDProgressLayoutFeedStrategy new];
    nativePhase = 1;
    slider.progressSliderDelegate = nativeCore;

    UIView *dockHost = [[UIView alloc] initWithFrame:CGRectMake(0, 873, 440, 83)];
    [surface addSubview:dockHost];
    fixtureDockVisual = [[UIView alloc] initWithFrame:CGRectMake(58, 0, 324, 62)];
    [dockHost addSubview:fixtureDockVisual];

    [page.view layoutIfNeeded];
    DKProgressOffsetStackDidLayout(page.left);
    [nativeState reapplyCurrentStateAppearance];
    DKProgressOffsetLayoutContainer(progress);

    // Enable dynamic Dock and settle expanded rest (873.0 -> slider bottom 861.0, exact integer y=859).
    fixtureDockEnabled = YES;
    fixtureNativeSliderRoundsY = YES;
    DKProgressOffsetRefreshDock();
    expectDockSpacing(surface, slider, captionLabel, 873.0, @"anti-jitter initial rest");
    CGFloat playingBottom = dockContentBottom(surface, captionLabel);
    for (NSNumber *phase in @[@2, @1]) {
        nativePhase = phase.longLongValue;
        [nativeState reapplyCurrentStateAppearance];
        DKProgressOffsetLayoutContainer(progress);
        DKProgressOffsetRefreshDock();
        expect(near(CGRectGetHeight(slider.bounds), nativePhase == 2 ? 4 : 2)
               && near(playingBottom, dockContentBottom(surface, captionLabel)),
               @"pause and resume resize the native track without moving the caption");
    }

    // Simulate 60 frames of 120Hz active sliding across both TikTok (873->881.6) and SiriAI (881.6->942.5)
    // with continuous sub-pixel steps AND mid-drag stack layout notifications!
    fixtureDockMotionBusy = YES;
    NSUInteger reapplyBeforeDrag = reapplyCount;
    CGFloat prevTrackY = CGRectGetMaxY([surface convertRect:slider.bounds fromView:slider]);
    for (int f = 1; f <= 60; f++) {
        CGFloat top = 873.0 + (69.5 * (CGFloat)f / 60.0);
        fixtureDockVisual.frame = CGRectMake(58, top - 873.0, 324, 49.6);
        DKProgressOffsetStackDidLayout(page.left);
        DKProgressOffsetRefreshDock();
        CGRect curTrack = [surface convertRect:slider.bounds fromView:slider];
        expect(near(top - CGRectGetMaxY(curTrack), DKProgressDockGap),
               @"active 120Hz drag keeps exact sub-pixel track gap via GPU translation");
        expect(near(CGRectGetMinY(curTrack) - dockContentBottom(surface, captionLabel), DKProgressDockGap),
               @"active 120Hz drag keeps exact upper text gap in lockstep");
        expect(CGRectGetMaxY(curTrack) > prevTrackY,
               @"active 120Hz drag advances progress track strictly monotonically without staircase stalls");
        prevTrackY = CGRectGetMaxY(curTrack);
    }
    expect(reapplyCount == reapplyBeforeDrag,
           @"60 frames of 120Hz dragging trigger ZERO native reapplyCurrentStateAppearance layout passes");
    expect(!CGAffineTransformIsIdentity(progress.transform),
           @"active 120Hz dragging drives progress container via pure GPU transform");

    // Settle on a fractional top (881.6 -> ideal slider bottom 869.6, Douyin rounds y to 868 -> bottom 870.0 = +0.4pt rounding!)
    fixtureDockVisual.frame = CGRectMake(58, 881.6 - 873.0, 324, 49.6);
    fixtureDockMotionBusy = NO;
    DKProgressOffsetRefreshDock();
    expect(reapplyCount == reapplyBeforeDrag + 1,
           @"settling commits native slider appearance exactly once");
    expect(near(DKAdjustDockTranslation(progress), -0.4),
           @"the settled track retains just the subpixel correction after the native slider rounds");
    expectDockSpacing(surface, slider, captionLabel, 881.6, @"fractional compact rest");

    // Repeated layout & refresh passes after integer rounding MUST NOT accumulate or oscillate (0.50pt feedback bug!)
    CGRect settledSliderFrame = slider.frame;
    CGAffineTransform settledLeftTransform = page.left.transform;
    NSUInteger reapplyAtSettle = reapplyCount;
    for (int pass = 0; pass < 20; pass++) {
        [progress setNeedsLayout];
        [progress layoutIfNeeded];
        DKProgressOffsetStackDidLayout(page.left);
        DKProgressOffsetRefreshDock();
        expect(CGRectEqualToRect(slider.frame, settledSliderFrame),
               @"integer-rounded slider.frame never causes 0.5pt coordinate feedback oscillation");
        expect(CGAffineTransformEqualToTransform(page.left.transform, settledLeftTransform),
               @"anchored track baseline keeps caption transform motionless across repeated passes");
    }
    expect(reapplyCount == reapplyAtSettle,
           @"anchored nativeTrackBottom prevents repeated reapply oscillation after pixel rounding");

    fixtureNativeSliderRoundsY = NO;
    // 8092: a stable host layout revises the actual bottom by 2.06pt after
    // the initial slider has already supplied the automatic anchor.
    fixtureNativeTrackInset -= 2.06;
    [nativeState reapplyCurrentStateAppearance];
    for (NSNumber *edge in @[@881.6, @873.0, @942.53, @873.0]) {
        CGFloat top = edge.doubleValue;
        fixtureDockVisual.frame = CGRectMake(58, top - 873.0, 324, 49.6);
        DKProgressOffsetRefreshDock();
        expectDockSpacing(surface, slider, captionLabel, top, @"revised native inset at rest");
        NSUInteger settledCalls = reapplyCount;
        DKProgressOffsetRefreshDock();
        expect(reapplyCount == settledCalls, @"native inset correction is idempotent");
    }
    fixtureNativeTrackInset = 1.9;
    fixtureDockMotionBusy = NO;
    fixtureDockEnabled = NO;
    DKProgressOffsetRefreshDock();
    expect(near(DKAdjustDockTranslation(progress), 0), @"disabling the Dock releases its optical correction");
    fixtureDockPage = nil;
    fixtureDockVisual = nil;
    fixtureImmersiveTable = nil;
    slider.progressSliderDelegate = nil;
    [page willMoveToParentViewController:nil];
    [page.view removeFromSuperview];
    [page removeFromParentViewController];
    [surface removeFromSuperview];
}

static void runSmartCleanPolicyTests(void) {
    NSString *suiteName = [@"dev.dye.clean-fixture." stringByAppendingString:NSUUID.UUID.UUIDString];
    NSUserDefaults *store = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
    [store setInteger:35 forKey:DKKeyDescriptionAlpha];
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.promotion").visibility
           == DKSmartCleanVisibilityInherit, @"legacy defaults without a Smart schema never opt in");
    [store setBool:YES forKey:DKSmartCleanEnabledKey];
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.promotion").visibility
           == DKSmartCleanVisibilityInherit, @"Smart Clean native mode adds no rule");

    // Mode <-> Master Switch consistency: choosing Light/Immersive/Custom auto-enables SmartClean and records lastActiveMode.
    [store setBool:NO forKey:DKSmartCleanEnabledKey];
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeLight);
    expect([store boolForKey:DKSmartCleanEnabledKey]
           && [store integerForKey:DKSmartCleanModeKey] == DKSmartCleanModeLight
           && [store integerForKey:DKSmartCleanLastActiveModeKey] == DKSmartCleanModeLight,
           @"selecting Light automatically turns master switch ON and saves lastActiveMode");
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeNative);
    DKSmartCleanApplyMasterEnabled(store, NO);
    DKSmartCleanApplyMasterEnabled(store, YES);
    expect([store boolForKey:DKSmartCleanEnabledKey]
           && [store integerForKey:DKSmartCleanModeKey] == DKSmartCleanModeLight,
           @"re-enabling master switch from Native restores lastActiveMode instead of staying no-op");

    // Distinct Light vs Native vs Immersive Base vs Immersive Core vs Custom matrices + catalog identity mapping.
    expect([DKSmartCleanCategoryForCatalogIdentifier(@"microapp_anchor") isEqualToString:@"feed.external-diversion"]
           && [DKSmartCleanCategoryForCatalogIdentifier(@"microapp_anchor:youku") isEqualToString:@"feed.external-diversion"]
           && [DKSmartCleanCategoryForCatalogIdentifier(@"ec_shop") isEqualToString:@"feed.promotion"]
           && [DKSmartCleanCategoryForCatalogIdentifier(@"related_search_anchor") isEqualToString:@"feed.related-search"]
           && DKSmartCleanCategoryForCatalogIdentifier(@"unknown_future_anchor") == nil,
           @"catalog identifier mapping covers real-device microapp_anchor & promotions while preserving unknown anchors");

    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeLight);
    DKSmartCleanRule lightPromo = DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.promotion");
    FixtureBadgeRow *badge = [FixtureBadgeRow new];
    badge.element = [AWEPlayInteractionTagsElementV2 new];
    UILabel *label = [UILabel new];
    [badge addSubview:label];
    for (NSString *count in @[@"共 1195 人推荐", @"共9人推荐", @"共 1.2 万人推荐"]) {
        label.text = count;
        expect([DKCleanSmartBadgeComponentForRow(badge) isEqual:@"feed.recommend-count"],
               @"variable recommendation counts keep their tag identity");
    }
    UILabel *sibling = [UILabel new];
    sibling.text = @"朋友分享";
    UIControl *recommendChip = [UIControl new];
    [recommendChip addSubview:label];
    [badge addSubview:recommendChip];
    [badge addSubview:sibling];
    expect(!DKCleanSmartBadgeComponentForRow(badge), @"mixed V2 rows cannot be collapsed by label matching");
    __block NSUInteger matchedChips = 0;
    DKCleanEnumerateMixedBadgeControls(badge, ^(UIControl *chip, NSString *component) {
        if (chip == recommendChip && [component isEqual:@"feed.recommend-count"]) matchedChips++;
    });
    expect(matchedChips == 1, @"only the independent count chip is suppressed inside a mixed row");
    [sibling removeFromSuperview];
    badge.element = [AWEPlayInteractionLeftElement new];
    expect(!DKCleanSmartBadgeComponentForRow(badge), @"identical words in an author's caption are preserved");
    expect([DKSmartCleanCategoryForCatalogIdentifier(@"poi_poi") isEqual:@"feed.location"]
           && !DKSmartCleanCategoryForCatalogIdentifier(@"无锡市 | 贡湖湾湿地公园")
           && !DKSmartCleanCategoryForCatalogIdentifier(@"广州市 | 白云山风景区"),
           @"POI uses its catalog identity across cities, never matches names in a caption");
    for (NSString *component in @[@"feed.recommend-count", @"feed.featured-recommendation", @"feed.location"]) {
        DKSmartCleanApplyModeSelection(store, DKSmartCleanModeNative);
        expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, component).visibility == DKSmartCleanVisibilityInherit,
               @"Native preserves all requested feed badges");
        for (NSNumber *mode in @[@(DKSmartCleanModeLight), @(DKSmartCleanModeImmersive)]) {
            DKSmartCleanApplyModeSelection(store, mode.integerValue);
            for (NSNumber *active in @[@NO, @YES]) {
                DKSmartCleanRule rule = DKSmartCleanResolveWithStoreForState(store, DKSmartCleanSceneHome, component, active.boolValue);
                expect(rule.visibility == DKSmartCleanVisibilityHide && rule.collapsesLayout,
                       @"both clean presets collapse the requested badges, including temporary reveal");
            }
        }
    }
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeLight);
    DKSmartCleanRule lightDiv = DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.external-diversion");
    DKSmartCleanRule lightTs = DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.timestamp");
    expect(lightPromo.visibility == DKSmartCleanVisibilityHide && lightPromo.collapsesLayout
           && lightDiv.visibility == DKSmartCleanVisibilityHide && lightDiv.collapsesLayout
           && lightTs.visibility == DKSmartCleanVisibilityHide && lightTs.collapsesLayout,
           @"Light hides confirmed promotions, external diversion (microapp_anchor), and timestamp with layout collapse");
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.comment").visibility
           == DKSmartCleanVisibilityInherit
           && DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.author").visibility
           == DKSmartCleanVisibilityInherit,
           @"Light preserves core author and interactions");
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneFollowing, @"feed.location").visibility
           == DKSmartCleanVisibilityHide, @"a confirmed following feed collapses location badges in Light");
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneUnknown, @"feed.location").visibility
           == DKSmartCleanVisibilityInherit, @"an unknown scene never receives the feed preset");

    for (NSNumber *mode in @[@(DKSmartCleanModeLight), @(DKSmartCleanModeImmersive)]) {
        DKSmartCleanApplyModeSelection(store, mode.integerValue);
        for (int mask = 0; mask < 4; ++mask) {
            [store setBool:(mask & 1) != 0 forKey:DKKeyPublishTimeEnabled];
            [store setBool:(mask & 2) != 0 forKey:DKKeyPublishLocationEnabled];
            DKSmartCleanRule photo = DKSmartCleanResolveWithStore(store, DKSmartCleanScenePhoto, @"feed.timestamp");
            expect(mask ? (photo.visibility == DKSmartCleanVisibilityInherit && !photo.collapsesLayout)
                        : (photo.visibility == DKSmartCleanVisibilityHide && photo.collapsesLayout),
                   @"photo publish options take priority over preset collapse");
        }
    }
    NSString *photoTime = DKSmartCleanVisibilityKey(DKSmartCleanScenePhoto, @"feed.timestamp");
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeCustom);
    [store setInteger:DKSmartCleanVisibilityHide forKey:photoTime];
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanScenePhoto, @"feed.timestamp").collapsesLayout,
           @"explicit custom photo hiding still wins");
    [store removeObjectForKey:photoTime];
    [store removeObjectForKey:DKKeyPublishTimeEnabled];
    [store removeObjectForKey:DKKeyPublishLocationEnabled];
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeLight);

    // Strict preset vs Custom separation: writing Custom storage NEVER silently cancels Light or Immersive presets!
    NSString *showPromotion = DKSmartCleanVisibilityKey(DKSmartCleanSceneHome, @"feed.promotion");
    [store setInteger:DKSmartCleanVisibilityShow forKey:showPromotion];
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.promotion").visibility
           == DKSmartCleanVisibilityHide, @"Custom Show value never leaks into or cancels the Light preset");
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeImmersive);
    expect(DKSmartCleanResolveWithStoreForState(store, DKSmartCleanSceneHome, @"feed.promotion", YES).visibility
           == DKSmartCleanVisibilityHide
           && DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.author-tags").visibility
           == DKSmartCleanVisibilityInherit,
           @"immersed video hides clutter and restores ordinary labels on reveal");
    // Immersive Core layer: stays Inherit before 2.5s safe-watching, hides core controls only when immersiveCoreActive=YES on video scenes,
    // while Photo stays conservative static (never auto-hides core interactions).
    for (NSString *coreComponent in @[@"feed.author", @"feed.caption", @"feed.like", @"feed.comment", @"feed.share", @"feed.favorite"]) {
        expect(DKSmartCleanResolveWithStoreForState(store, DKSmartCleanSceneHome, coreComponent, NO).visibility
               == DKSmartCleanVisibilityInherit, @"Immersive keeps core controls visible before safe-watching timer");
        expect(DKSmartCleanResolveWithStoreForState(store, DKSmartCleanSceneHome, coreComponent, YES).visibility
               == DKSmartCleanVisibilityHide, @"Immersive hides core controls when safe-watching core layer is active");
        expect(DKSmartCleanResolveWithStoreForState(store, DKSmartCleanScenePhoto, coreComponent, YES).visibility
               == DKSmartCleanVisibilityInherit, @"Photo stays conservative static even if immersiveCoreActive=YES");
    }
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"search.camera").visibility
           == DKSmartCleanVisibilityInherit, @"an unregistered scene and component pair has no rule");

    // Custom mode honors Custom overrides without leaking across scenes.
    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeCustom);
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.promotion").visibility
           == DKSmartCleanVisibilityShow
           && DKSmartCleanResolveWithStore(store, DKSmartCleanScenePhoto, @"feed.promotion").visibility
           == DKSmartCleanVisibilityInherit,
           @"Custom mode applies Home override without leaking into Photo");

    // Schema v1 -> v2 idempotent migration test: preserves Show/Hide/Inherit & opacity into Custom zone.
    NSString *migSuite = [suiteName stringByAppendingString:@".migrate"];
    NSUserDefaults *migStore = [[NSUserDefaults alloc] initWithSuiteName:migSuite];
    [migStore setInteger:1 forKey:@"DYKillerSmartClean.schemaVersion"];
    [migStore setBool:YES forKey:DKSmartCleanEnabledKey];
    [migStore setInteger:DKSmartCleanModeCustom forKey:DKSmartCleanModeKey];
    [migStore setInteger:DKSmartCleanVisibilityShow forKey:DKSmartCleanLegacyVisibilityKey(DKSmartCleanSceneHome, @"feed.promotion")];
    [migStore setInteger:DKSmartCleanVisibilityHide forKey:DKSmartCleanLegacyVisibilityKey(DKSmartCleanSceneHome, @"feed.music")];
    [migStore setInteger:45 forKey:DKSmartCleanLegacyOpacityKey(DKSmartCleanSceneHome, @"feed.timestamp")];
    BOOL didMigrate = DKSmartCleanMigrateStoreIfNeeded(migStore);
    BOOL secondMigrate = DKSmartCleanMigrateStoreIfNeeded(migStore);
    expect(didMigrate && !secondMigrate
           && [migStore integerForKey:@"DYKillerSmartClean.schemaVersion"] == 2
           && DKSmartCleanResolveWithStore(migStore, DKSmartCleanSceneHome, @"feed.promotion").visibility == DKSmartCleanVisibilityShow
           && DKSmartCleanResolveWithStore(migStore, DKSmartCleanSceneHome, @"feed.music").visibility == DKSmartCleanVisibilityHide
           && near(DKSmartCleanResolveWithStore(migStore, DKSmartCleanSceneHome, @"feed.timestamp").opacity, 0.45),
           @"v1 -> v2 schema migration is idempotent and preserves all legacy custom visibility and opacity values");
    [migStore removePersistentDomainForName:migSuite];

    NSString *timestampKey = DKSmartCleanOpacityKey(DKSmartCleanSceneHome, @"feed.timestamp");
    [store setInteger:32 forKey:timestampKey];
    [store setInteger:0 forKey:DKSmartCleanOpacityKey(DKSmartCleanSceneHome, @"feed.comment")];
    expect(near(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.timestamp").opacity, 0.32)
           && DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.comment").opacity == 1.0,
           @"opacity only applies to registered decorations");
    NSString *searchCameraKey = DKSmartCleanVisibilityKey(DKSmartCleanSceneSearch, @"search.camera");
    [store setInteger:DKSmartCleanVisibilityHide forKey:searchCameraKey];
    expect(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneSearch, @"search.camera").visibility
           == DKSmartCleanVisibilityHide, @"automatic selection applies the search override in search");
    [store setInteger:1 forKey:DKSmartCleanSelectionKey];
    [store setInteger:1 forKey:DKSmartCleanManualSceneKey];
    expect(near(DKSmartCleanResolveWithStore(store, DKSmartCleanSceneHome, @"feed.timestamp").opacity, 0.32)
           && DKSmartCleanResolveWithStore(store, DKSmartCleanSceneSearch, @"search.camera").visibility
              == DKSmartCleanVisibilityInherit,
           @"manual selection still requires a matching runtime scene");

    NSString *schemaKey = @"DYKillerSmartClean.schemaVersion";
    [store setInteger:2 forKey:schemaKey];
    NSUserDefaults *reopened = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
    expect(near(DKSmartCleanResolveWithStore(reopened, DKSmartCleanSceneHome, @"feed.timestamp").opacity, 0.32),
           @"a new defaults instance reads the persisted Smart value");
    NSString *restoredName = [suiteName stringByAppendingString:@".restored"];
    NSUserDefaults *restored = [[NSUserDefaults alloc] initWithSuiteName:restoredName];
    [restored setInteger:55 forKey:DKKeyDescriptionAlpha];
    for (DKSettingsValue *value in DKSmartCleanBackupValues()) {
        [value writeValue:[value currentValueInStore:reopened] toStore:restored];
    }
    expect(near(DKSmartCleanResolveWithStore(restored, DKSmartCleanSceneHome, @"feed.timestamp").opacity, 0.32)
           && [restored integerForKey:searchCameraKey] == DKSmartCleanVisibilityHide
           && [restored integerForKey:DKKeyDescriptionAlpha] == 55,
           @"backup values restore Smart rules without overwriting older independent settings");
    [restored setBool:NO forKey:DKSmartCleanEnabledKey];
    expect(DKSmartCleanResolveWithStore(restored, DKSmartCleanSceneHome, @"feed.timestamp").opacity == 1
           && [restored integerForKey:timestampKey] == 32, @"turning off Smart restores native presentation and retains configuration");
    [restored setBool:YES forKey:DKSmartCleanEnabledKey];
    [restored setDouble:17.5 forKey:timestampKey];
    [restored setInteger:90 forKey:showPromotion];
    expect(DKSmartCleanResolveWithStore(restored, DKSmartCleanSceneHome, @"feed.timestamp").opacity == 1
           && DKSmartCleanResolveWithStore(restored, DKSmartCleanSceneHome, @"feed.promotion").visibility
              == DKSmartCleanVisibilityInherit,
           @"fractional opacity and out-of-range visibility fall back to native defaults");
    [restored setInteger:DKSmartCleanVisibilityHide forKey:showPromotion];
    [restored setInteger:999 forKey:schemaKey];
    expect(DKSmartCleanResolveWithStore(restored, DKSmartCleanSceneHome, @"feed.promotion").visibility
           == DKSmartCleanVisibilityInherit, @"an unsupported schema leaves host rules alone");
    [restored removePersistentDomainForName:restoredName];
    [store removePersistentDomainForName:suiteName];
}

static void runSmartCleanPresentationTests(UIView *host) {
    UIView *region = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 120, 60)];
    UIButton *target = [[UIButton alloc] initWithFrame:CGRectMake(5, 5, 40, 40)];
    UIButton *sibling = [[UIButton alloc] initWithFrame:CGRectMake(65, 5, 40, 40)];
    [host addSubview:region];
    [region addSubview:target];
    [region addSubview:sibling];
    target.alpha = 0.6;
    DKSmartCleanSetPassthroughForOwner(target, @"fixture.one", YES);
    DKSmartCleanSetPassthroughForOwner(target, @"fixture.one", YES);
    DKSmartCleanSetPassthroughForOwner(target, @"fixture.two", YES);
    expect(!target.userInteractionEnabled && target.accessibilityElementsHidden && near(target.alpha, 0.6),
           @"passthrough leaves the original alpha and geometry under the appearance owner");
    expect(DKSmartCleanSuppressesFallbackHit(region, region, CGPointMake(15, 15)),
           @"an empty placeholder over the hidden action gives up the touch");
    expect(!DKSmartCleanSuppressesFallbackHit(region, sibling, CGPointMake(80, 15))
           && [region hitTest:CGPointMake(80, 15) withEvent:nil] == sibling,
           @"the unaffected native control remains interactive");
    DKSmartCleanSetPassthroughForOwner(target, @"fixture.one", NO);
    expect(!target.userInteractionEnabled, @"releasing one owner retains the other owner's rule");
    DKSmartCleanSetPassthroughForOwner(target, @"fixture.two", NO);
    expect(target.userInteractionEnabled && !target.accessibilityElementsHidden && near(target.alpha, 0.6),
           @"the last release restores original hit and accessibility state");
    target.userInteractionEnabled = NO;
    target.accessibilityElementsHidden = YES;
    DKSmartCleanSetPassthrough(target, YES);
    DKSmartCleanSetPassthrough(target, NO);
    expect(!target.userInteractionEnabled && target.accessibilityElementsHidden,
           @"restore respects an originally disabled native control");

    UITableViewCell *nextCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"smart"];
    nextCell.frame = region.frame;
    [host addSubview:nextCell];
    target.userInteractionEnabled = YES;
    target.accessibilityElementsHidden = NO;
    DKAdjustPresentationAlpha(target, 0.0);
    DKSmartCleanSetPassthrough(target, YES);
    [nextCell.contentView addSubview:target];
    expect(!DKSmartCleanSuppressesFallbackHit(region, region, CGPointMake(15, 15)),
           @"a reparented target cannot suppress a hit in its old region");
    target.alpha = 0.42;
    DKAdjustPresentationAlpha(target, 0.0);
    DKAdjustPresentationAlpha(target, 1.0);
    DKSmartCleanSetPassthrough(target, NO);
    expect(near(target.alpha, 0.42) && target.userInteractionEnabled && !target.accessibilityElementsHidden,
           @"a reused control restores its latest host opacity and allows interaction again");
    [nextCell removeFromSuperview];
    [region removeFromSuperview];

    UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 230, 140)];
    UIView *left = [[UIView alloc] initWithFrame:CGRectMake(0, 40, 160, 80)];
    UILabel *timestamp = [[UILabel alloc] initWithFrame:CGRectMake(10, 45, 140, 25)];
    timestamp.text = @"2026-12-02";
    timestamp.alpha = 0.6;
    [root addSubview:left];
    [left addSubview:timestamp];
    DKFeedDockTextLayout *layout = [DKFeedDockTextLayout new];
    DKAdjustPresentationAlpha(timestamp, 0.0);
    DKAdjustPresentationAlpha(timestamp, 0.0);
    [layout measureInRoot:root left:left right:nil related:nil];
    CGFloat initiallyHiddenBottom = layout.contentBottom;
    expect(timestamp.alpha == 0.0 && near(DKAdjustLayoutAlpha(timestamp), 0.6) && isfinite(initiallyHiddenBottom),
           @"a timestamp hidden before its first layout reserves its native text geometry");
    DKAdjustPresentationAlpha(timestamp, 1.0);
    [layout measureInRoot:root left:left right:nil related:nil];
    expect(near(timestamp.alpha, 0.6) && near(layout.contentBottom, initiallyHiddenBottom),
           @"restoring the drawing alpha leaves the Dock spacing anchor in place");

    // Explicit layout collapse vs transient fade + multi-owner presentation alpha composition.
    UILabel *upperCaption = [[UILabel alloc] initWithFrame:CGRectMake(10, 5, 140, 22)];
    upperCaption.text = @"caption";
    [left addSubview:upperCaption];
    DKAdjustSetSmartCollapsed(timestamp, YES);
    DKAdjustPresentationAlphaForOwner(timestamp, @"feed.info", 0.0);
    [layout measureInRoot:root left:left right:nil related:nil];
    expect(layout.contentBottom < initiallyHiddenBottom - 10.0,
           @"explicit SmartCollapsed auxiliary row reclaims layout space instead of leaving a ghost gap");
    DKAdjustSetSmartCollapsed(timestamp, NO);
    DKAdjustPresentationAlphaForOwner(timestamp, @"feed.info", 1.0);
    [layout measureInRoot:root left:left right:nil related:nil];
    expect(near(layout.contentBottom, initiallyHiddenBottom),
           @"un-collapsing restores exact baseline spacing");
    [layout measureConservativeInRoot:root left:left right:nil related:nil];
    CGFloat expectedBottom = CGRectGetMaxY([timestamp convertRect:timestamp.bounds toView:root]);
    expect(near(layout.contentBottom, expectedBottom),
           @"conservative layout uses the lowest label, not the last added subview");
    [left bringSubviewToFront:timestamp];
    [layout measureInRoot:root left:left right:nil related:nil];
    expect(near(layout.contentBottom, initiallyHiddenBottom),
           @"changing draw order alone does not move the spacing anchor");

    upperCaption.alpha = 0.8;
    DKAdjustPresentationAlphaForOwner(upperCaption, @"owner.one", 0.5);
    expect(near(upperCaption.alpha, 0.4) && near(DKAdjustLayoutAlpha(upperCaption), 0.8),
           @"multi-owner alpha scales host baseline while preserving layout alpha");
    DKAdjustPresentationAlphaForOwner(upperCaption, @"owner.two", 0.0);
    expect(upperCaption.alpha == 0.0, @"second owner multiplies presentation alpha to zero");
    DKAdjustPresentationAlphaForOwner(upperCaption, @"owner.one", 1.0);
    expect(upperCaption.alpha == 0.0, @"releasing one owner never prematurely restores alpha held by another owner");
    DKAdjustPresentationAlphaForOwner(upperCaption, @"owner.two", 1.0);
    expect(near(upperCaption.alpha, 0.8), @"releasing the final owner restores exact host alpha");
}

static void mountSmartSceneController(UIViewController *controller, UIViewController *parent, UIView *container) {
    [parent addChildViewController:controller];
    controller.view.frame = container.bounds;
    [container addSubview:controller.view];
    [controller didMoveToParentViewController:parent];
}

static void unmountSmartSceneController(UIViewController *controller) {
    [controller willMoveToParentViewController:nil];
    [controller.view removeFromSuperview];
    [controller removeFromParentViewController];
}

// Exercise the real setIsDisplaying: hook, row mount/bind and text observers.
static void runLightweightPagingTests(FixtureSmartFeedOwner *owner, FixtureFeedTable *table,
                                      FixtureController *oldPage, FixtureBadgeRow *oldBadge) {
    oldPage.model.itemID = @"991";
    FixtureController *next = [FixtureController new];
    next.model = [FixtureSmartModel new];
    next.model.itemID = @"992";
    next.isPreload = YES;
    mountSmartSceneController(next, owner, table);
    next.bottom = [[AWEElementStackView alloc] initWithFrame:CGRectMake(0, 0, 220, 90)];
    [next.view addSubview:next.bottom];
    FixtureBadgeRow *badge = [FixtureBadgeRow new];
    badge.element = [AWEPlayInteractionTagsElementV2 new];
    UILabel *title = [UILabel new];
    [badge addSubview:title];
    [next.bottom addArrangedSubview:badge];
    title.text = @"推荐抖音精选内容";
    expect(badge.hidden && oldBadge.hidden
           && DKSmartCleanPlaybackPageInWindow(table.window) == oldPage,
           @"late binding in an incoming cell hides its matching badge before playback ownership changes");

    FixtureBadgeRow *mixed = [FixtureBadgeRow new];
    mixed.element = [AWEPlayInteractionTagsElementV2 new];
    UILabel *other = [UILabel new];
    other.text = @"普通作者标签";
    [mixed addSubview:other];
    UIControl *chip = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, 110, 24)];
    UILabel *count = [[UILabel alloc] initWithFrame:chip.bounds];
    [chip addSubview:count];
    [mixed addSubview:chip];
    [next.bottom addArrangedSubview:mixed];
    count.text = @"共 8 人推荐";
    expect(!mixed.hidden && other.alpha == 1 && chip.alpha == 0,
           @"a mixed incoming row masks only the confirmed count chip");
    chip.alpha = 0.7;
    CAPropertyAnimation *hold = (id)[chip.layer animationForKey:@"DYe.cleanLeafOpacity"];
    expect(hold.isAdditive && !mixed.hidden && other.alpha == 1,
           @"native alpha writes cannot remove the presentation hold from a mixed chip");
    DKSmartCleanApplyModeSelection(NSUserDefaults.standardUserDefaults, DKSmartCleanModeImmersive);
    DKPlaybackCleanApplyStack(next.bottom);
    expect(badge.hidden && [chip.layer animationForKey:@"DYe.cleanLeafOpacity"]
           && DKSmartCleanRuleForView(badge, @"feed.like").visibility == DKSmartCleanVisibilityInherit
           && DKSmartCleanRuleForView(badge, @"feed.caption").visibility == DKSmartCleanVisibilityInherit
           && !DKSmartCleanIsImmersiveCoreActiveForPage(next),
           @"only persistent badges extend to an immersive neighbour, never its caption or like action");
    oldPage.isDisplaying = NO;
    expect(oldBadge.hidden && badge.hidden, @"leaving an immersive cell preserves persistent badges");
    oldPage.isDisplaying = YES;
    DKSmartCleanApplyModeSelection(NSUserDefaults.standardUserDefaults, DKSmartCleanModeLight);
    oldPage.isDisplaying = NO;
    expect(oldBadge.hidden && badge.hidden, @"outgoing hide notification preserves both badges immediately");
    DKSmartCleanFeedSetTransitioning(table, YES);
    DKPlaybackCleanRowDidLayout(badge);
    DKPlaybackCleanRowDidLayout(oldBadge);
    oldPage.isDisplaying = YES; // cancelled swipe
    DKSmartCleanFeedSetTransitioning(table, NO);
    expect(oldBadge.hidden && badge.hidden && DKSmartCleanPlaybackPageInWindow(table.window) == oldPage,
           @"cancelled paging keeps matching rows hidden and preserves native ownership");

    DKSmartCleanFeedSetTransitioning(table, YES);
    oldPage.isDisplaying = NO;
    owner.currentInteractionController = next;
    next.isPreload = NO;
    next.isDisplaying = YES;
    fixtureSwitchingTable = table;
    DKSmartCleanFeedSetTransitioning(table, NO);
    DKSmartCleanFeedOwnerDidSettle(owner);
    expect(DKSmartCleanPlaybackPageInWindow(table.window) == oldPage,
           @"native deceleration ending during a custom glide must not commit the next page");
    fixtureSwitchingTable = nil;
    DKSmartCleanFeedSetTransitioning(table, NO);
    expect(oldBadge.hidden && badge.hidden && DKSmartCleanPlaybackPageInWindow(table.window) == next,
           @"committed paging keeps outgoing and incoming row presentation while changing active ownership");
    count.text = @"朋友分享";
    title.text = @"作者置顶";
    expect(!badge.hidden && !mixed.hidden && ![chip.layer animationForKey:@"DYe.cleanLeafOpacity"]
           && near(chip.alpha, 0.7), @"legitimate label reuse restores the latest native chip value");
    ((FixtureSmartModel *)oldPage.model).referString = @"general_search";
    DKPlaybackCleanRowDidLayout(oldBadge);
    expect(!oldBadge.hidden, @"an ineligible bound model in the same table restores its former badge");
    ((FixtureSmartModel *)oldPage.model).referString = nil;
    DKPlaybackCleanRowDidLayout(oldBadge);
    expect(oldBadge.hidden, @"the previous cell can rejoin the verified feed policy");
    unmountSmartSceneController(next);
    owner.currentInteractionController = oldPage;
    oldPage.isDisplaying = YES;
}

static void runSmartCleanSceneTests(UIViewController *host) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSString *domain = NSBundle.mainBundle.bundleIdentifier;
    NSDictionary *saved = [store persistentDomainForName:domain];
    AWEFeedContainerViewController *feed = [AWEFeedContainerViewController new];
    mountSmartSceneController(feed, host, host.view);
    FixtureSmartFeedOwner *owner = [FixtureSmartFeedOwner new];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:host.view.bounds style:UITableViewStylePlain];
    owner.view = table;
    owner.tableView = (id)table;
    mountSmartSceneController(owner, feed, feed.view);
    FixtureController *page = [FixtureController new];
    mountSmartSceneController(page, owner, table);
    FixtureSmartModel *model = [FixtureSmartModel new];
    AWECommentContainerViewController *comment = [AWECommentContainerViewController new];
    UIView *target = [[UIView alloc] initWithFrame:CGRectMake(12, 12, 70, 30)];
    [page.view addSubview:target];
    owner.currentInteractionController = page;
    fixtureLastObservedPage = page;
    page.isDisplaying = YES;
    page.model = model;
    fixtureImmersiveTable = table;

    @try {
        DKSmartCleanPolicyResetAll();
        [store setBool:YES forKey:DKSmartCleanEnabledKey];
        [store setInteger:DKSmartCleanModeImmersive forKey:DKSmartCleanModeKey];
        [store setInteger:DKSmartCleanVisibilityShow
                  forKey:DKSmartCleanVisibilityKey(DKSmartCleanScenePhoto, @"feed.promotion")];
        [store setInteger:41 forKey:DKKeyDescriptionAlpha];
        DKSmartCleanPolicyEnsureSchema();
        DKSmartCleanPolicyInvalidate();

        expect(DKSmartCleanRuleForView(target, @"feed.promotion").visibility == DKSmartCleanVisibilityInherit,
               @"a selected table without a positive source does not inherit the Home preset");
        owner.referString = @"homepage_hot";
        [page.view layoutIfNeeded];
        DKSmartCleanPlaybackDidChange(page, YES);
        expect(DKSmartCleanCurrentScene() == DKSmartCleanSceneHome
               && DKSmartCleanRuleForView(target, @"feed.featured-recommendation").visibility == DKSmartCleanVisibilityHide,
               @"a displaying video in the selected recommended table resolves as Home");

        feed.topBarContainer = [AWEFeedTopBarContainer new];
        [feed.view addSubview:feed.topBarContainer];
        AWEElementStackView *clearControls = [AWEElementStackView new];
        AWEElementStackView *alreadyHidden = [AWEElementStackView new];
        clearControls.alpha = 0.42;
        alreadyHidden.hidden = YES;
        [page.view addSubview:clearControls];
        [page.view addSubview:alreadyHidden];
        AWEDPlayerProgressContainerView *clearProgress = [AWEDPlayerProgressContainerView new];
        [page.view addSubview:clearProgress];
        [store setBool:YES forKey:DKKeyPlaybackClearRemoveProgress];
        [store setBool:YES forKey:DKKeyPlaybackClearButton];
        [store setInteger:32 forKey:DKKeyPlaybackClearButtonSize];
        DKSmartCleanPlaybackDidChange(page, YES);
        UIButton *clearButton = nil;
        for (UIView *view in host.view.window.subviews) {
            if ([view isKindOfClass:NSClassFromString(@"DKClearScreenButton")]) clearButton = (UIButton *)view;
        }
        expect(clearButton && !clearButton.hidden && [clearButton.currentTitle isEqualToString:@"隐藏"],
               @"the clear-screen button is a reachable text toggle");
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        clearControls.hidden = NO;
        expect(clearProgress.hidden && clearControls.hidden && feed.topBarContainer.hidden && !target.hidden
               && [clearButton.currentTitle isEqualToString:@"显示"],
               @"clearing hides playback chrome and leaves video content visible");
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        expect(!clearControls.hidden && near(clearControls.alpha, 0.42) && alreadyHidden.hidden
               && !feed.topBarContainer.hidden && [clearButton.currentTitle isEqualToString:@"隐藏"],
               @"restoring shows only the controls owned by the toggle and keeps their original alpha");
        expect(near(clearButton.bounds.size.width, 32) && [clearButton pointInside:CGPointMake(-4, 16) withEvent:nil],
               @"small clear buttons keep a 44 point hit region");
        [store setBool:NO forKey:DKKeyPlaybackClearRemoveProgress];
        [store setBool:YES forKey:DKKeyPlaybackClearHideProgress];
        [store setBool:YES forKey:DKKeyPlaybackClearHideButton];
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        expect(!clearProgress.hidden && clearProgress.userInteractionEnabled && clearProgress.alpha > 0.01
               && [clearProgress.layer animationForKey:@"DYe.quickClear.progress"] && !clearButton.hidden
               && !clearButton.currentTitle.length && !clearButton.currentImage, @"invisible controls keep native touch targets");
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        expect(![clearProgress.layer animationForKey:@"DYe.quickClear.progress"] &&
               [clearButton.currentTitle isEqualToString:@"隐藏"], @"a second tap restores the progress and button");
        [store setBool:NO forKey:DKKeyPlaybackClearHideProgress];
        [store setBool:NO forKey:DKKeyPlaybackClearHideButton];
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        expect(!clearProgress.hidden && clearControls.hidden, @"keep progress leaves the slider available");
        mountSmartSceneController(comment, host, host.view);
        DKSmartCleanCommentDidChange(comment, YES);
        clearControls.hidden = NO;
        feed.topBarContainer.hidden = NO;
        expect(clearButton.hidden && clearControls.hidden && feed.topBarContainer.hidden && !clearProgress.hidden,
               @"The comment sheet hides only the toggle, leaving the cleared feed intact");
        unmountSmartSceneController(comment);
        DKSmartCleanCommentDidChange(comment, NO);
        expect(!clearButton.hidden && clearControls.hidden && feed.topBarContainer.hidden && !clearProgress.hidden,
               @"First frame after comment dismissal retains quick clear");
        UITableViewCell *incoming = [UITableViewCell new];
        AWEElementStackView *incomingControls = [AWEElementStackView new];
        [incoming.contentView addSubview:incomingControls];
        DKSmartCleanQuickClearCell(owner, incoming, YES);
        expect(incomingControls.hidden && clearControls.hidden, @"both pages are clear before display");
        DKSmartCleanQuickClearCell(owner, incoming, NO);
        expect(!incomingControls.hidden && clearControls.hidden, @"cancelled swipe restores only the retired cell");
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        AWEAwemeDetailTableViewController *profile = [AWEAwemeDetailTableViewController new];
        mountSmartSceneController(profile, host, host.view);
        FixtureController *detailPage = [FixtureController new];
        mountSmartSceneController(detailPage, profile, profile.view);
        detailPage.isDisplaying = YES;
        detailPage.model = model;
        AWEElementStackView *detailControls = [AWEElementStackView new];
        [detailPage.view addSubview:detailControls];
        AWEStoryProgressContainerView *story = [AWEStoryProgressContainerView new];
        [detailPage.view addSubview:story];
        profile.referString = @"general_search";
        DKSmartCleanPlaybackDidChange(detailPage, YES);
        expect(clearButton.hidden, @"an unrelated search result does not adopt profile quick clear");
        profile.referString = @"others_homepage";
        DKSmartCleanPlaybackDidChange(detailPage, YES);
        expect(!clearButton.hidden && !detailControls.hidden, @"another user's work starts with a reachable button");
        [store setBool:YES forKey:DKKeyPlaybackClearHideSlider];
        [clearButton sendActionsForControlEvents:UIControlEventTouchUpInside];
        expect(detailControls.hidden && story.hidden && !clearControls.hidden && !feed.topBarContainer.hidden,
               @"profile quick clear hides its own controls and slider without touching the background feed");
        DKSmartCleanQuickClearFeedDidDisappear(profile);
        expect(!detailControls.hidden && !story.hidden && clearButton.hidden, @"leaving a profile restores its controls");
        DKSmartCleanPageDidDisappear(detailPage);
        unmountSmartSceneController(detailPage);
        unmountSmartSceneController(profile);
        [store removeObjectForKey:DKKeyPlaybackClearHideSlider];
        [clearProgress removeFromSuperview];
        [store removeObjectForKey:DKKeyPlaybackClearRemoveProgress];
        [store removeObjectForKey:DKKeyPlaybackClearHideProgress];
        [store removeObjectForKey:DKKeyPlaybackClearHideButton];
        [store removeObjectForKey:DKKeyPlaybackClearButtonSize];
        [store removeObjectForKey:DKKeyPlaybackClearButton];
        DKSmartCleanPlaybackDidChange(page, YES);
        [clearControls removeFromSuperview];
        [alreadyHidden removeFromSuperview];

        UIView *search = [UIView new];
        [feed.topBarContainer addSubview:search];
        CGAffineTransform hostTransform = CGAffineTransformMakeTranslation(3, -6);
        feed.topBarContainer.transform = hostTransform;
        DKFeedTopChromeApplyDockPose(target.window, target, 0.5, 0);
        CGFloat topLift = UIAccessibilityIsReduceMotionEnabled() ? 0 : 1.5;
        expect(near(feed.topBarContainer.transform.ty, -6 + topLift)
               && search.alpha == 1 && feed.topBarContainer.alpha == 1,
               @"top navigation follows the same Dock sample without changing brightness");
        DKFeedTopChromeApplyDockPose(target.window, target, 1, 0);
        expect(CGAffineTransformEqualToTransform(hostTransform, feed.topBarContainer.transform),
               @"compact endpoint restores native navigation coordinates");
        DKFeedTopChromeApplyDockPose(target.window, target, 0.5, -2);
        feed.isRefreshDragging = YES;
        DKFeedTopChromeApplyDockPose(target.window, target, 0.5, -2);
        expect(CGAffineTransformEqualToTransform(hostTransform, feed.topBarContainer.transform),
               @"native pull-to-refresh immediately resumes ownership of the header");
        feed.isRefreshDragging = NO;
        DKFeedTopChromeApplyDockPose(target.window, target, 0.5, 2);
        DKFeedTopChromeApplyDockPose(target.window, nil, 0, 0);
        expect(CGAffineTransformEqualToTransform(hostTransform, feed.topBarContainer.transform),
               @"tearing down the Dock restores the host transform");

        DKSmartCleanApplyModeSelection(store, DKSmartCleanModeLight);
        AWEElementStackView *lateStack = [[AWEElementStackView alloc] initWithFrame:CGRectMake(0, 0, 150, 30)];
        [page.view addSubview:lateStack];
        expect(!DKPlaybackCatalogStackIsBottom(lateStack), @"unassigned stack has no bottom role");
        page.bottom = lateStack;
        expect(DKPlaybackCatalogStackIsBottom(lateStack), @"late assignment supersedes the previous role");
        FixtureBadgeRow *lateRow = [FixtureBadgeRow new];
        lateRow.element = [AWEPlayInteractionTagsElementV2 new];
        UILabel *lateLabel = [UILabel new];
        [lateRow addSubview:lateLabel];
        [lateStack addArrangedSubview:lateRow];
        [lateStack layoutIfNeeded];
        lateLabel.text = @"共 42 人推荐";
        [lateRow setNeedsLayout];
        [lateRow layoutIfNeeded];
        expect(lateRow.hidden, @"a late-bound badge collapses on its own layout in Lightweight");
        // A typical right-hand stack in the host capture contains six rows.
        // Count the actual fixture table ownership getter, not elapsed wall time.
        void (^evaluateSix)(void) = ^{
            for (NSUInteger index = 0; index < 6; index++) {
                DKSmartCleanRule rule = DKSmartCleanRuleForView(lateRow, @"feed.recommend-count");
                expect(rule.visibility == DKSmartCleanVisibilityHide, @"scoped and unscoped row policy agree");
                DKSmartCleanReportOutcome(lateRow, DKSmartCleanSceneUnknown, @"feed.recommend-count", @"fixture.layout",
                                          DKSmartCleanOutcomeHiddenBySmart, @"FixtureBadgeRow", @"reused", @"");
            }
        };
        NSUInteger baselineChecks = fixtureRootSceneChecks;
        evaluateSix();
        baselineChecks = fixtureRootSceneChecks - baselineChecks;
        NSUInteger scopedChecks = fixtureRootSceneChecks;
        DKSmartCleanPerformLayoutPass(lateStack, evaluateSix);
        scopedChecks = fixtureRootSceneChecks - scopedChecks;
        expect(baselineChecks == 12 && scopedChecks == 1,
               @"six policy and outcome pairs use one source lookup during a layout pass");
        DKSmartCleanBeginAdapterPass(@"fixture.layout", lateStack.window);
        void (^flushUI)(void) = ^{
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.025]];
        };
        for (NSNumber *choice in @[@(DKSmartCleanModeImmersive), @(DKSmartCleanModeNative), @(DKSmartCleanModeLight)]) {
            DKSmartCleanApplyModeSelection(store, choice.integerValue);
            flushUI();
            expect(lateRow.hidden == (choice.integerValue != DKSmartCleanModeNative),
                   [NSString stringWithFormat:@"mounted badge after mode %ld, effective %ld, scene %ld, hidden %d",
                    (long)choice.integerValue, (long)DKSmartCleanCurrentMode(), (long)DKSmartCleanCurrentScene(), lateRow.hidden]);
        }
        DKSmartCleanApplyMasterEnabled(store, NO);
        flushUI();
        expect(!lateRow.hidden, @"turning Lightweight off restores the mounted badge");
        DKSmartCleanApplyMasterEnabled(store, YES);
        flushUI();
        expect(lateRow.hidden, @"turning Lightweight on applies the stored mode");
        runLightweightPagingTests(owner, table, page, lateRow);
        DKSmartCleanPageDidDisappear(page);
        DKSmartCleanFeedOwnerDidSettle(owner);
        mountSmartSceneController(comment, host, host.view);
        DKSmartCleanCommentDidChange(comment, YES);
        unmountSmartSceneController(comment);
        DKSmartCleanCommentDidChange(comment, NO);
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationWillResignActiveNotification object:nil];
        [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
        flushUI();
        expect(lateRow.hidden && DKSmartCleanPlaybackPageInWindow(table.window) == page,
               @"Lightweight returns to the current cell after page, comment and foreground transitions");
        NSString *(^actualRows)(void) = ^{
            return [DKSmartCleanActualDetailsForCurrentScene() componentsSeparatedByString:@"— 规则策略预览 —"].firstObject;
        };
        NSString *badgeTitle = DKSmartCleanComponentTitle(@"feed.recommend-count");
        expect([actualRows() containsString:badgeTitle], @"the in-window badge has a measured result");
        lateLabel.text = @"朋友分享";
        DKPlaybackCleanRowDidLayout(lateRow);
        expect(!lateRow.hidden && ![actualRows() containsString:badgeTitle],
               @"row reuse restores visibility and removes the former badge outcome");
        lateLabel.text = @"共 42 人推荐";
        DKPlaybackCleanRowDidLayout(lateRow);
        expect([actualRows() containsString:badgeTitle], @"the reclassified target is recorded again");
        [lateStack removeFromSuperview];
        expect(![actualRows() containsString:badgeTitle], @"an unmounted badge has no current-page outcome");
        page.bottom = nil;
        DKSmartCleanApplyModeSelection(store, DKSmartCleanModeImmersive);

        page.isPreload = YES;
        expect(DKSmartCleanRuleForView(target, @"feed.promotion").visibility == DKSmartCleanVisibilityInherit,
               @"a preloaded cell never receives the active feed rules");
        page.isPreload = NO;
        model.referString = @"homepage_follow";
        expect(DKSmartCleanRuleForView(target, @"feed.location").visibility == DKSmartCleanVisibilityInherit,
               @"conflicting source evidence does not use the Home preset");
        owner.referString = @"homepage_follow";
        DKSmartCleanPlaybackDidChange(page, YES);
        expect(DKSmartCleanCurrentScene() == DKSmartCleanSceneFollowing
               && DKSmartCleanRuleForView(target, @"feed.location").visibility == DKSmartCleanVisibilityHide
               && DKSmartCleanRuleForView(target, @"feed.recommend-count").visibility == DKSmartCleanVisibilityHide,
               @"a confirmed following work hides both badges before immersion");
        owner.referString = @"homepage_hot";
        model.referString = nil;
        model.awemeType = 68;
        DKSmartCleanPlaybackDidChange(page, YES);
        expect(DKSmartCleanCurrentScene() == DKSmartCleanScenePhoto
               && DKSmartCleanRuleForView(target, @"feed.promotion").visibility == DKSmartCleanVisibilityHide
               && DKSmartCleanRuleForView(target, @"feed.like").visibility == DKSmartCleanVisibilityInherit,
               @"Immersive Photo uses static preset without being overwritten by Custom storage");
        [store setInteger:DKSmartCleanModeCustom forKey:DKSmartCleanModeKey];
        DKSmartCleanPolicyInvalidate();
        expect(DKSmartCleanRuleForView(target, @"feed.promotion").visibility == DKSmartCleanVisibilityShow,
               @"Custom mode honors the Photo promotion override");
        DKSmartCleanPolicyResetScene(DKSmartCleanScenePhoto);
        [store setInteger:DKSmartCleanModeImmersive forKey:DKSmartCleanModeKey];
        DKSmartCleanPolicyInvalidate();
        expect(DKSmartCleanRuleForView(target, @"feed.promotion").visibility == DKSmartCleanVisibilityHide
               && [store integerForKey:DKKeyDescriptionAlpha] == 41,
               @"a scene reset restores its preset without removing an independent preference");

        // Exercise the production run-loop timer with the same input edges as the host.
        model.awemeType = 0;
        model.itemID = @"101";
        FixtureCleanPlayer *player = [FixtureCleanPlayer new];
        player.model = model;
        page.videoDelegate = player;
        DKSmartCleanSetImmersiveDelay(0.08);
        void (^advance)(double) = ^(double seconds) {
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
        };
        DKSmartCleanPlaybackDidChange(page, YES);
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"unknown playback stays visible");
        player.playing = YES;
        DKSmartCleanPagePlayerEvent(page, player, NO, NO);
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"first frame is required");
        player.ready = YES;
        NSUInteger readsBeforeReady = player.playingReads;
        DKSmartCleanPagePlayerEvent(page, player, NO, YES);
        expect(player.playingReads == readsBeforeReady + 1,
               @"a stable binding samples playback once per ready event");
        advance(0.12);
        expect(DKSmartCleanIsImmersiveCoreActiveForView(target)
               && DKSmartCleanRuleForView(target, @"feed.like").visibility == DKSmartCleanVisibilityHide,
               @"confirmed playing and idle enters immersion");
        DKSmartCleanRule searchRule = DKSmartCleanRuleForView(search, @"feed.search");
        expect(feed.topBarContainer.alpha == 0 && search.alpha == 1
               && DKSmartCleanInheritsChromeFade(search, searchRule, @"feed.search"),
               @"immersive search inherits exactly one fade from the mounted top bar");
        DKSmartCleanRule badgeRule = DKSmartCleanRuleForView(lateRow, @"feed.recommend-count");
        expect(!DKSmartCleanInheritsChromeFade(lateRow, badgeRule, @"feed.recommend-count"),
               @"persistent chip protection remains independent of immersive reveal");
        AWEDPlayerProgressContainerView *chromeProgress = [AWEDPlayerProgressContainerView new];
        AWELandscapeFeedEntryView *fullscreen = [AWELandscapeFeedEntryView new];
        UIView *subtitle = [UIView new];
        [page.view addSubview:chromeProgress];
        [page.view addSubview:fullscreen];
        [page.view addSubview:subtitle];
        expect(chromeProgress.alpha == 0 && fullscreen.alpha == 0 && subtitle.alpha == 1,
               @"late-mounted progress and fullscreen controls follow immersion while video content stays visible");
        fullscreen.alpha = 0.65;
        expect(fullscreen.alpha == 0, @"host opacity writes cannot flash a currently suppressed control");
        DKSmartCleanWindowSetTouching(target.window, YES);
        expect(DKSmartCleanStateForPage(page) == DKCleanTemporarilyRevealed, @"touch-down reveals immediately");
        [chromeProgress setNeedsLayout];
        [chromeProgress layoutIfNeeded];
        expect(chromeProgress.alpha == 0 && DKSmartCleanChromeTransitionPending(),
               @"a native layout between touch and coordinated reveal cannot flash the progress track");
        DKSmartCleanWindowSetTouching(target.window, NO);
        advance(0.05);
        expect(chromeProgress.alpha == 1 && fabs(fullscreen.alpha - 0.65) < 0.001 && subtitle.alpha == 1,
               @"touch restores the host's latest fullscreen alpha and progress presentation");
        DKSmartCleanWindowSetTouching(target.window, YES);
        DKSmartCleanWindowSetTouching(target.window, NO);
        advance(0.05);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"second tap invalidates first deadline");
        advance(0.06);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"idle after second tap enters");
        player.playing = NO;
        DKSmartCleanPagePlayerEvent(page, player, YES, NO);
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"pause reveals and keeps UI visible");
        player.playing = YES;
        DKSmartCleanPagePlayerEvent(page, player, NO, NO);
        advance(0.12);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"resume starts a fresh deadline");
        for (NSString *work in @[@"102", @"101"]) {
            DKSmartCleanFeedSetTransitioning(table, YES);
            expect(DKSmartCleanStateForPage(page) == DKCleanTransitioning, @"paging reveals immediately");
            model.itemID = work;
            DKSmartCleanPageDidSwitchWork(page, work);
            DKSmartCleanPagePlayerEvent(page, player, NO, YES);
            advance(0.12);
            expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"no hiding while new work is moving");
            DKSmartCleanFeedSetTransitioning(table, NO);
            advance(0.12);
            expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"settled playing work gets its own timer");
        }
        DKSmartCleanWindowSetTouching(target.window, YES);
        DKSmartCleanWindowSetTouching(target.window, NO);
        advance(0.05);
        DKSmartCleanFeedSetTransitioning(table, YES);
        model.itemID = @"103";
        DKSmartCleanPageDidSwitchWork(page, model.itemID);
        player.ready = NO;
        DKSmartCleanFeedSetTransitioning(table, NO);
        FixtureCleanPlayer *oldPlayer = [FixtureCleanPlayer new];
        oldPlayer.model = [FixtureSmartModel new];
        oldPlayer.model.itemID = @"101";
        oldPlayer.playing = oldPlayer.ready = YES;
        DKSmartCleanPagePlayerEvent(page, oldPlayer, NO, YES);
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"old timer and playback callback cannot hide next work");
        player.ready = YES;
        DKSmartCleanPagePlayerEvent(page, player, NO, YES);
        player.stalled = YES;
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"deadline checks the live player for stalls");
        player.stalled = NO;
        DKSmartCleanPagePlayerEvent(page, player, NO, NO);
        advance(0.12);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"stable new player enters on its own deadline");
        FixtureCleanMerge *merge = [FixtureCleanMerge new];
        merge.model = model;
        merge.playing = merge.ready = YES;
        merge.playerViewController = player;
        page.videoDelegate = merge;
        DKSmartCleanPagePlayerEvent(page, player, NO, YES);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"new merge starts its own interval");
        advance(0.04);
        FixtureCleanPlayer *replacement = [FixtureCleanPlayer new];
        replacement.model = model;
        replacement.playing = YES;
        merge.playerViewController = replacement;
        // No callback. The old deadline must discover same-work leaf replacement itself.
        advance(0.06);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"unready replacement cannot use prior leaf or merge readiness");
        DKSmartCleanPagePlayerEvent(page, player, NO, YES);
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"late same-work old leaf cannot supply the new first frame");
        replacement.ready = YES;
        DKSmartCleanPagePlayerEvent(page, replacement, NO, YES);
        advance(0.04);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"new ready leaf waits the full interval");
        advance(0.06);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"replacement ready leaf can enter");
        DKSmartCleanWindowSetTouching(target.window, YES);
        DKSmartCleanWindowSetTouching(target.window, NO);
        advance(0.04);
        merge.playerViewController = player;
        advance(0.06);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"silent ready-to-ready replacement invalidates previous deadline");
        advance(0.12);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"replacement deadline re-arms without another event");
        page.videoDelegate = player;
        // A real 41.2 dump lost the window's playback owner while the feed stayed selected.
        DKSmartCleanPageDidDisappear(page);
        expect(!DKSmartCleanPlaybackPageInWindow(target.window)
               && ![DKSmartCleanCurrentSceneReason() containsString:@"正向来源确认"],
               @"a released session cannot report the former source as a current match");
        page.isDisplaying = NO;
        DKSmartCleanPagePlayerEvent(page, player, NO, YES);
        expect(DKSmartCleanPlaybackPageInWindow(target.window) == page && DKSmartCleanCurrentScene() == DKSmartCleanSceneHome,
               @"a current native player event rebinds the mounted page before its isDisplaying flag arrives");
        FixtureController *neighbor = [FixtureController new];
        neighbor.model = [FixtureSmartModel new];
        neighbor.model.itemID = @"104";
        neighbor.isDisplaying = YES;
        mountSmartSceneController(neighbor, owner, table);
        DKSmartCleanPlaybackDidChange(neighbor, YES);
        DKSmartCleanPageDidDisappear(neighbor);
        expect(DKSmartCleanPlaybackPageInWindow(target.window) == page,
               @"late callbacks from another mounted feed cell cannot displace the selected work");
        advance(0.12);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page), @"rebound current work enters after idle");
        DKSmartCleanPageDidDisappear(page);
        DKSmartCleanFeedSetTransitioning(table, YES);
        DKSmartCleanFeedSetTransitioning(table, NO);
        expect(DKSmartCleanPlaybackPageInWindow(target.window) == page,
               @"native scrolling completion recovers missing window binding");
        DKSmartCleanPageDidDisappear(page);
        DKSmartCleanConfigurationDidChange();
        expect(DKSmartCleanPlaybackPageInWindow(target.window) == page,
               @"an enabled mode recovers an already-mounted table without another preference toggle");
        DKSmartCleanFeedSetTransitioning(table, YES);
        DKSmartCleanPageDidDisappear(page);
        NSUInteger configBeforeReturn = DKSmartCleanConfigVersion();
        DKSmartCleanPlaybackEnvironmentDidChange();
        advance(0.12);
        expect(DKSmartCleanIsImmersiveCoreActiveForPage(page) && DKSmartCleanConfigVersion() == configBeforeReturn,
               @"returning to the settled table clears an interrupted drag and uses the already-loaded configuration");
        unmountSmartSceneController(neighbor);
        page.isDisplaying = YES;
        DKSmartCleanPageSetProgressSliding(page, YES);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"progress tracking reveals");
        DKSmartCleanPageSetProgressSliding(page, NO);
        DKSmartCleanPageDidDisappear(page);
        advance(0.12);
        expect(!DKSmartCleanIsImmersiveCoreActiveForPage(page), @"leaving cancels queued hiding");
        DKSmartCleanSetImmersiveDelay(2.5);
        DKSmartCleanPlaybackDidChange(page, YES);

        // Real-outcome telemetry distinguishes hidden vs already-hidden vs deferred vs unadapted.
        DKSmartCleanBeginAdapterPass(@"test.adapter", target.window);
        UIView *promotionTarget = [UIView new], *unknownTarget = [UIView new];
        [page.view addSubview:promotionTarget];
        [page.view addSubview:unknownTarget];
        DKSmartCleanReportOutcome(target, DKSmartCleanSceneUnknown, @"feed.external-diversion", @"test.adapter",
                                  DKSmartCleanOutcomeHiddenBySmart, @"AWEBaseElementView", @"microapp_anchor", @"collapsed");
        DKSmartCleanReportOutcome(promotionTarget, DKSmartCleanSceneUnknown, @"feed.promotion", @"test.adapter",
                                  DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent, @"AWEBaseElementView", @"ec_shop", @"");
        DKSmartCleanReportOutcome(unknownTarget, DKSmartCleanSceneUnknown, nil, @"test.adapter",
                                  DKSmartCleanOutcomeUnadapted, @"AWEBaseElementView", @"novel_anchor", @"unmapped");
        NSString *actualSummary = DKSmartCleanActualSummaryForCurrentScene();
        NSString *actualDetails = DKSmartCleanActualDetailsForCurrentScene();
        expect([actualSummary containsString:@"已精简 1 项"]
               && [actualSummary containsString:@"1 项原已隐藏"]
               && [actualSummary containsString:@"1 项尚未适配"]
               && [actualDetails containsString:@"microapp_anchor"],
               @"real-outcome summary & details accurately report adapter outcomes without conflating rule previews");

        model.awemeType = 0;
        DKSmartCleanPlaybackDidChange(page, YES);
        for (NSUInteger opening = 0; opening < 2; opening++) {
            mountSmartSceneController(comment, host, host.view);
            UIWindow *window = comment.view.window;
            expect(!DKSmartCleanCommentIsActiveInWindow(window)
                   && DKSmartCleanRuleForView(comment.view, @"comments.search-tag").visibility == DKSmartCleanVisibilityInherit,
                   @"a mounted comment-shaped view is native until the active session opens");
            DKSmartCleanCommentDidChange(comment, YES);
            expect(DKSmartCleanCommentIsActiveInWindow(window) && DKSmartCleanCurrentScene() == DKSmartCleanSceneComments
                   && DKSmartCleanRuleForView(comment.view, @"comments.search-tag").visibility == DKSmartCleanVisibilityHide,
                   @"an opened comment owner has its own scene and tag preset");
            comment.view.hidden = YES;
            expect(!DKSmartCleanCommentIsActiveInWindow(window), @"a hidden comment view does not own the current scene");
            comment.view.hidden = NO;
            if (opening == 0) {
                DKSmartCleanCommentDidChange(comment, NO);
                expect(!DKSmartCleanCommentIsActiveInWindow(window)
                       && DKSmartCleanRuleForView(comment.view, @"comments.search-tag").visibility == DKSmartCleanVisibilityInherit,
                       @"closing comments releases presentation even before its view detaches");
                unmountSmartSceneController(comment);
            } else {
                unmountSmartSceneController(comment);
                expect(!DKSmartCleanCommentIsActiveInWindow(window), @"a detached comment view releases the window immediately");
                DKSmartCleanCommentDidChange(comment, NO);
            }
            expect(DKSmartCleanCurrentScene() == DKSmartCleanSceneHome,
                   @"closing comments restores the mounted feed as the current scene");
        }
        DKSmartCleanPolicyResetAll();
        DKSmartCleanPolicyInvalidate();
        expect(!DKSmartCleanEnabled() && [store integerForKey:DKKeyDescriptionAlpha] == 41
               && DKSmartCleanRuleForView(target, @"feed.promotion").visibility == DKSmartCleanVisibilityInherit,
               @"reset all restores the native feed without resetting a separate DYe setting");
    } @finally {
        if (saved) [store setPersistentDomain:saved forName:domain];
        else [store removePersistentDomainForName:domain];
        DKSmartCleanPolicyInvalidate();
        DKSmartCleanCommentDidChange(comment, NO);
        if (comment.parentViewController) unmountSmartSceneController(comment);
        page.isDisplaying = NO;
        DKSmartCleanPlaybackDidChange(page, NO);
        fixtureImmersiveTable = nil;
        unmountSmartSceneController(page);
        unmountSmartSceneController(owner);
        unmountSmartSceneController(feed);
    }
}

static void runSmartCleanTabReturnTests(UIViewController *host) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    NSString *domain = NSBundle.mainBundle.bundleIdentifier;
    NSDictionary *saved = [store persistentDomainForName:domain];
    UITabBarController *tabs = [UITabBarController new];
    FixtureSmartFeedOwner *feed = [FixtureSmartFeedOwner new];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:host.view.bounds style:UITableViewStylePlain];
    feed.view = table;
    feed.tableView = (id)table;
    feed.referString = @"homepage_hot";
    UIViewController *profile = [UIViewController new];
    tabs.viewControllers = @[feed, profile];
    mountSmartSceneController(tabs, host, host.view);
    FixtureController *page = [FixtureController new];
    mountSmartSceneController(page, feed, table);
    page.model = [FixtureSmartModel new];
    page.model.itemID = @"tab-return";
    feed.currentInteractionController = page;
    fixtureImmersiveTable = table;
    fixtureLastObservedPage = page;
    @try {
        DKSmartCleanPolicyResetAll();
        for (NSNumber *choice in @[@(DKSmartCleanModeLight), @(DKSmartCleanModeImmersive), @(DKSmartCleanModeNative)]) {
            DKSmartCleanPageDidDisappear(page);
            tabs.selectedIndex = 1;
            [tabs.view layoutIfNeeded];
            DKSmartCleanApplyModeSelection(store, choice.integerValue);
            expect(tabs.selectedViewController == profile && !DKSmartCleanPlaybackPageInWindow(tabs.view.window),
                   @"changing settings on Profile cannot give the offscreen feed visibility ownership");
            tabs.selectedIndex = 0;
            [tabs.view layoutIfNeeded];
            DKSmartCleanFeedOwnerDidSettle(feed);
            BOOL hides = choice.integerValue != DKSmartCleanModeNative;
            expect(DKSmartCleanPlaybackPageInWindow(tabs.view.window) == page
                   && (DKSmartCleanRuleForView(page.view, @"feed.location").visibility == DKSmartCleanVisibilityHide) == hides,
                   @"returning from Profile applies the persisted feed preset without a settings toggle");
        }
    } @finally {
        DKSmartCleanPageDidDisappear(page);
        fixtureLastObservedPage = nil;
        fixtureImmersiveTable = nil;
        unmountSmartSceneController(tabs);
        if (saved) [store setPersistentDomain:saved forName:domain];
        else [store removePersistentDomainForName:domain];
        DKSmartCleanPolicyInvalidate();
    }
}

static void runFeedPrewarmAndConservativeFallbackTests(UIViewController *host) {
    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    [host.view addSubview:surface];
    FixtureFeedTable *table = [[FixtureFeedTable alloc] initWithFrame:surface.bounds style:UITableViewStylePlain];
    table.fixtureCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    table.rowHeight = 956 * 4;
    table.estimatedRowHeight = 0;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    table.dataSource = table;
    [surface addSubview:table];
    [table reloadData];
    [table layoutIfNeeded];
    table.contentOffset = CGPointMake(0, 0);

    AWEFeedTableViewController *delegate = [AWEFeedTableViewController new];
    delegate.tableView = (id)table;
    fixtureImmersiveTable = table;
    fixtureDockEnabled = glassOn = YES;
    fixtureDockMotionBusy = NO;
    fixtureDockVisual = [[UIView alloc] initWithFrame:CGRectMake(58, 873, 324, 62)];
    [surface addSubview:fixtureDockVisual];

    // Cell 0 (on-screen), Cell 1 (preloaded offscreen below, distinct shorter caption),
    // Cell 2 (un-prewarmed new work entering mid-motion with taller 3-line caption).
    FixtureController *pageA = [FixtureController new];
    FixtureController *pageB = [FixtureController new];
    pageA.model = [AWEAwemeModel new]; pageA.model.itemID = @"prewarm-A";
    pageB.model = [AWEAwemeModel new]; pageB.model.itemID = @"prewarm-B";
    fixtureDockPage = pageA;
    fixtureAdjacentDockPage = pageB;

    UITableViewCell *cellA = [UITableViewCell new];
    cellA.frame = CGRectMake(0, 0, 440, 956);
    [table.fixtureCell.contentView addSubview:cellA];
    [host addChildViewController:pageA];
    pageA.view.frame = CGRectMake(0, 0, 440, 873);
    [cellA.contentView addSubview:pageA.view];
    [pageA didMoveToParentViewController:host];
    pageA.left = stack(CGRectMake(12, 740, 300, 44), pageA.view);
    AWEBaseElementView *rowA = row(44, 300, pageA.left);
    UILabel *labelA = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 260, 40)];
    labelA.numberOfLines = 2;
    labelA.text = @"当前作品文案第一行\n第二行";
    [rowA addSubview:labelA];
    [pageA.view layoutIfNeeded];
    DKProgressOffsetStackDidLayout(pageA.left);

    UITableViewCell *cellB = [UITableViewCell new];
    cellB.frame = CGRectMake(0, 1040, 440, 956);
    [table.fixtureCell.contentView addSubview:cellB];
    [host addChildViewController:pageB];
    pageB.view.frame = CGRectMake(0, 0, 440, 873);
    [cellB.contentView addSubview:pageB.view];
    [pageB didMoveToParentViewController:host];
    pageB.left = stack(CGRectMake(12, 790, 300, 40), pageB.view);
    AWEBaseElementView *rowB = row(40, 300, pageB.left);
    UILabel *labelB = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 260, 40)];
    labelB.numberOfLines = 2;
    labelB.text = @"相邻预热作品第一行\n第二行";
    [rowB addSubview:labelB];
    [pageB.view layoutIfNeeded];
    DKProgressOffsetStackDidLayout(pageB.left);

    DKProgressOffsetRefreshDock();

    // 1. Idle prewarm measures offscreen cellB before it enters viewport.
    DKFeedDockTextLayoutResetMetrics();
    NSUInteger warmed = DKProgressOffsetPrewarmIdleNow(2);
    DKFeedDockTextLayoutMetrics afterWarm = DKFeedDockTextLayoutGetMetrics();
    expect(warmed >= 1 && afterWarm.prewarmMeasures >= 1,
           @"idle prewarm measures adjacent offscreen cell while Dock is idle");

    // 2. Scroll cellB into viewport while Dock motion is busy: zero sync TextKit, exact prewarm hit!
    fixtureDockMotionBusy = YES;
    table.contentOffset = CGPointMake(0, 1040);
    [(id<UIScrollViewDelegate>)delegate scrollViewDidScroll:table];
    DKFeedDockTextLayoutMetrics afterEnterB = DKFeedDockTextLayoutGetMetrics();
    expect(afterEnterB.prewarmHits == afterWarm.prewarmHits + 1,
           @"prewarmed cell entering during motion hits cached prewarm geometry");
    expect(afterEnterB.textKitExecutions == afterWarm.textKitExecutions
           && afterEnterB.fullMeasures == afterWarm.fullMeasures,
           @"prewarmed cell triggers zero synchronous TextKit measurement on entry");
    expect(near(dockContentBottom(surface, labelB), 873.0 - DKProgressDockGap),
           @"prewarmed cell lands at exact DKProgressDockGap clearance on first frame");

    // 3. Un-prewarmed brand-new cellC enters mid-motion: measures exact glyph ink on frame 1 so
    //    it never borrows cellB's geometry AND never snaps down 14-28pt after motion settles.
    FixtureController *pageC = [FixtureController new];
    pageC.model = [AWEAwemeModel new]; pageC.model.itemID = @"uncached-C";
    fixtureAdjacentDockPage = pageC;
    UITableViewCell *cellC = [UITableViewCell new];
    cellC.frame = CGRectMake(0, 2080, 440, 956);
    [table.fixtureCell.contentView addSubview:cellC];
    [host addChildViewController:pageC];
    pageC.view.frame = CGRectMake(0, 0, 440, 873);
    [cellC.contentView addSubview:pageC.view];
    [pageC didMoveToParentViewController:host];
    pageC.left = stack(CGRectMake(12, 700, 300, 96), pageC.view);
    AWEBaseElementView *rowC = row(96, 300, pageC.left);
    UILabel *labelC = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 260, 68)];
    labelC.numberOfLines = 3;
    labelC.text = @"未预热新作品第一行\n第二行\n第三行较长文字";
    [rowC addSubview:labelC];
    [pageC.view layoutIfNeeded];
    DKProgressOffsetStackDidLayout(pageC.left);

    DKFeedDockTextLayoutMetrics beforeEnterC = DKFeedDockTextLayoutGetMetrics();
    table.contentOffset = CGPointMake(0, 2080);
    [(id<UIScrollViewDelegate>)delegate scrollViewDidScroll:table];
    DKFeedDockTextLayoutMetrics afterEnterC = DKFeedDockTextLayoutGetMetrics();
    expect(afterEnterC.fullMeasures > beforeEnterC.fullMeasures,
           @"uncached new cell entering mid-motion performs exact glyph measurement on frame 1");
    CGFloat firstBottomC = dockContentBottom(surface, labelC);
    expect(near(firstBottomC, 873.0 - DKProgressDockGap),
           @"uncached new cell lands at exact glyph clearance on frame 1 without conservative over-lift");

    // Motion settles -> zero post-swipe caption snap!
    fixtureDockMotionBusy = NO;
    DKProgressOffsetFlushDeferredLayout();
    CGFloat settledBottomC = dockContentBottom(surface, labelC);
    expect(fabs(settledBottomC - firstBottomC) < 0.5,
           @"settling motion causes zero post-swipe caption snap on uncached cells");
    expect(near(settledBottomC, 873.0 - DKProgressDockGap),
           @"settled uncached cell retains exact clearance");

    for (FixtureController *p in @[pageA, pageB, pageC]) {
        [p willMoveToParentViewController:nil];
        [p.view removeFromSuperview];
        [p removeFromParentViewController];
    }
    fixtureDockEnabled = NO;
    fixtureDockMotionBusy = NO;
    DKProgressOffsetRefreshDock();
    fixtureDockPage = fixtureAdjacentDockPage = nil;
    fixtureDockVisual = nil;
    fixtureImmersiveTable = nil;
    [surface removeFromSuperview];
}

static void runPadSearchGlassTests(UIViewController *host) {
    UIView *slot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 309, 44)];
    UIView *circle = [[UIView alloc] initWithFrame:CGRectMake(253, 0, 44, 44)];
    circle.userInteractionEnabled = NO;
    UIButton *nativeEntrance = [UIButton buttonWithType:UIButtonTypeSystem];
    nativeEntrance.frame = CGRectMake(192, 6, 166, 32);
    [nativeEntrance setTitle:@"Native hot word" forState:UIControlStateNormal];
    __block NSUInteger searches = 0;
    [nativeEntrance addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        searches++;
    }] forControlEvents:UIControlEventTouchUpInside];
    [slot addSubview:nativeEntrance];
    [slot addSubview:circle];
    [host.view addSubview:slot];

    DKTopBarGlassUpdatePadSearch(circle, nativeEntrance, UIColor.whiteColor);
    expect(circle.subviews.count == 1 && [circle.subviews.firstObject isKindOfClass:UIImageView.class],
           @"iPad glass installs exactly one search glyph");
    UIImageView *glyph = (UIImageView *)circle.subviews.firstObject;
    expect(glyph.image != nil && !glyph.userInteractionEnabled && [glyph.tintColor isEqual:UIColor.whiteColor],
           @"iPad search glyph follows the glass ink and passes input through");
    expect(near(glyph.center.x, 22) && near(glyph.center.y, 22) && near(CGRectGetWidth(glyph.bounds), 22),
           @"glyph is centered in the 44pt glass circle");
    expect(near(DKAdjustFadeFactor(nativeEntrance), 0) && nativeEntrance.alpha == 1 && !nativeEntrance.hidden,
           @"166pt native hot-word capsule is visually masked without hiding the control");
    UIView *hit = [slot hitTest:circle.center withEvent:nil];
    expect(hit == nativeEntrance, @"glass center hits the original iPad search control");
    [(UIControl *)hit sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(searches == 1, @"center tap dispatches exactly one native search action");

    circle.bounds = CGRectMake(0, 0, 60, 60);
    nativeEntrance.frame = CGRectMake(180, 6, 190, 32);
    DKTopBarGlassUpdatePadSearch(circle, nativeEntrance, UIColor.blackColor);
    expect(circle.subviews.count == 1 && circle.subviews.firstObject == glyph
           && near(glyph.center.x, 30) && near(glyph.center.y, 30) && near(CGRectGetWidth(glyph.bounds), 30),
           @"glass resize keeps one centered glyph after native hot-word layout changes");
    expect([glyph.tintColor isEqual:UIColor.blackColor] && near(DKAdjustFadeFactor(nativeEntrance), 0)
           && CGRectContainsRect(nativeEntrance.layer.mask.frame, nativeEntrance.bounds),
           @"theme and capsule size updates leave native artwork fully masked");

    UIView *replacement = [[UIView alloc] initWithFrame:nativeEntrance.frame];
    [slot insertSubview:replacement belowSubview:circle];
    DKTopBarGlassUpdatePadSearch(circle, replacement, UIColor.blackColor);
    expect(nativeEntrance.layer.mask == nil && near(DKAdjustFadeFactor(replacement), 0) && circle.subviews.count == 1,
           @"replacing the native search restores its old mask and reuses one glyph");
    DKTopBarGlassUpdatePadSearch(circle, nil, UIColor.blackColor);
    expect(replacement.layer.mask == nil && circle.subviews.count == 0,
           @"disabling iPad glass restores native capsule rendering and removes its glyph");
    [slot removeFromSuperview];
}

static void runVideoAIEntranceTests(UIViewController *host) {
    FixtureController *page = [FixtureController new];
    mountSmartSceneController(page, host, host.view);
    page.right = stack(CGRectMake(200, 0, 80, 133), page.view);

    FixtureBadgeRow *ai = [FixtureBadgeRow new];
    ai.element = [AWEPadPlayInteractionAIACLearnElement new];
    UIControl *aiButton = [[UIControl alloc] initWithFrame:CGRectMake(8, 4, 53, 53)];
    [ai addSubview:aiButton];
    [page.right addArrangedSubview:ai];
    NSLayoutConstraint *aiHeight = [ai.heightAnchor constraintEqualToConstant:61];
    aiHeight.priority = UILayoutPriorityDefaultHigh;
    aiHeight.active = YES;

    FixtureBadgeRow *music = [FixtureBadgeRow new];
    music.element = [AWEPlayInteractionMusicAiRefactorElement new];
    [page.right addArrangedSubview:music];
    NSLayoutConstraint *musicHeight = [music.heightAnchor constraintEqualToConstant:72];
    musicHeight.priority = UILayoutPriorityDefaultHigh;
    musicHeight.active = YES;
    [page.right layoutIfNeeded];

    UIButton *recognition = [UIButton buttonWithType:UIButtonTypeSystem];
    recognition.frame = CGRectMake(40, 160, 110, 32);
    [recognition setTitle:@"识别画面" forState:UIControlStateNormal];
    [page.view addSubview:recognition];
    DKPlaybackRecognitionSetPaused(page, YES);
    expect(recognition.alpha == 1 && recognition.userInteractionEnabled, @"native recognition entry is on by default");
    fixtureHideRecognition = YES;
    DKPlaybackCleanRefresh();
    expect(recognition.alpha == 0 && !recognition.userInteractionEnabled && recognition.accessibilityElementsHidden
           && !ai.hidden && !music.hidden, @"pause setting hides only the recognition tap target");
    fixtureHideRecognition = NO;
    DKPlaybackCleanRefresh();
    expect(recognition.alpha == 1 && recognition.userInteractionEnabled && !recognition.accessibilityElementsHidden,
           @"enabling the option restores the native button while still paused");
    [recognition removeFromSuperview];

    DKPlaybackInstallPauseTagHooks();
    AWESearchFeedTagView *tag = [[AWESearchFeedTagView alloc] initWithFrame:CGRectMake(213, 403, 98, 44)];
    UITextField *secure = [[UITextField alloc] initWithFrame:tag.bounds];
    secure.secureTextEntry = YES;
    [tag addSubview:secure];
    [page.view addSubview:tag];
    CGPoint tap = CGPointMake(40, 22);
    expect(!tag.hidden && [tag pointInside:tap withEvent:nil], @"native search sticker visible by default");
    fixtureHideRecognition = YES;
    DKPlaybackCleanRefresh();
    expect(tag.hidden && ![tag pointInside:tap withEvent:nil], @"block secure search sticker without reading text");
    AWESearchFeedTagView *late = [[AWESearchFeedTagView alloc] initWithFrame:CGRectMake(194, 468, 152, 44)];
    [page.view addSubview:late];
    [late updatePauseTagFrame];
    late.hidden = NO;
    expect(late.hidden && ![late hitTest:tap withEvent:nil], @"late pause tag stays hidden after native redisplay");
    tag.hidden = YES;
    fixtureHideRecognition = NO;
    DKPlaybackCleanRefresh();
    expect(tag.hidden && !late.hidden && [late pointInside:tap withEvent:nil], @"restore last host state per sticker");
    fixtureHideRecognition = YES;
    DKPlaybackRecognitionSetPaused(page, NO);
    [late updatePauseTagFrame];
    expect(late.hidden, @"pause-specific frame can precede pause notification");
    [late updateWithModel:nil isReverse:NO];
    expect(!late.hidden, @"reuse as a non-pause sticker releases suppression");
    [late removeFromSuperview];
    [tag removeFromSuperview];
    DKPlaybackRecognitionSetPaused(page, YES);
    DKPlaybackRecognitionDidLayout(page);
    [page.view addSubview:recognition];
    DKPlaybackRecognitionDidLayout(page);
    expect(recognition.alpha == 0, @"a late native insertion follows pause visibility");
    DKPlaybackRecognitionSetPaused(page, NO);
    expect(recognition.alpha == 1 && recognition.userInteractionEnabled, @"no suppression survives reuse");

    // In a photo post the sticker and the interaction controller are siblings inside the horizontal collection.
    UITableViewCell *photo = [[UITableViewCell alloc] initWithFrame:host.view.bounds];
    [host.view addSubview:photo];
    AWEStoryContainerCollectionView *story = [[AWEStoryContainerCollectionView alloc]
        initWithFrame:photo.bounds collectionViewLayout:[UICollectionViewFlowLayout new]];
    [photo.contentView addSubview:story];
    FixtureController *photoPage = [FixtureController new];
    mountSmartSceneController(photoPage, host, story);
    ACCStickerContainerView *stickers = [[ACCStickerContainerView alloc] initWithFrame:photo.bounds];
    [story addSubview:stickers];
    AWESearchFeedTagView *product = [[AWESearchFeedTagView alloc] initWithFrame:tag.frame];
    product.titleLabel = [UILabel new];
    [stickers addSubview:product];
    expect(!product.hidden && !DKPlayInteractionControllerForView(product), @"photo sticker has no interaction ancestor");
    product.titleLabel.text = @"搜同款";
    [product setNeedsLayout];
    [product layoutIfNeeded];
    expect(product.hidden && ![product pointInside:tap withEvent:nil], @"late product title blocks before pause callback");
    product.titleLabel.text = @"商品名称";
    [product updateWithModel:nil isReverse:NO];
    expect(!product.hidden, @"reuse releases the prior product title");
    [product updatePauseTagFrame];
    expect(product.hidden, @"photo sticker honors pause-specific layout without an interaction ancestor");
    [product updateWithModel:nil isReverse:NO];
    [page.view addSubview:tag];
    tag.hidden = NO;
    UIButton *same = [UIButton buttonWithType:UIButtonTypeSystem];
    same.frame = recognition.frame;
    [same setTitle:@"搜同款" forState:UIControlStateNormal];
    [story addSubview:same];
    UIButton *shoot = [UIButton buttonWithType:UIButtonTypeSystem];
    shoot.frame = recognition.frame;
    [shoot setTitle:@"拍同款" forState:UIControlStateNormal];
    [story addSubview:shoot];
    DKPlaybackRecognitionSetPaused(photoPage, YES);
    product.hidden = NO;
    expect(product.hidden && ![product hitTest:tap withEvent:nil] && !tag.hidden,
           @"only the paused cell blocks dynamic photo tags, even after native redisplay");
    expect(same.alpha == 0 && !same.userInteractionEnabled && shoot.alpha == 0 && !shoot.userInteractionEnabled,
           @"one preference blocks simultaneous search and shoot buttons");
    [same setTitle:@"合拍" forState:UIControlStateNormal];
    DKPlaybackRecognitionDidLayout(photoPage);
    expect(same.alpha == 1 && same.userInteractionEnabled && shoot.alpha == 0,
           @"reusing one control for duet restores only that control");
    [same setTitle:@"搜同款" forState:UIControlStateNormal];
    DKPlaybackRecognitionDidLayout(photoPage);
    fixtureHideRecognition = NO;
    DKPlaybackCleanRefresh();
    expect(!product.hidden && [product pointInside:tap withEvent:nil] && same.alpha == 1 && same.userInteractionEnabled
           && shoot.alpha == 1 && shoot.userInteractionEnabled,
           @"switching off restores photo controls and hit targets");
    DKPlaybackRecognitionSetPaused(photoPage, NO);
    [tag removeFromSuperview];
    unmountSmartSceneController(photoPage);
    [photo removeFromSuperview];

    AWEPlayInteractionSingleSongMusicStyleView *style = [AWEPlayInteractionSingleSongMusicStyleView new];
    style.decoration = [UIView new];
    [style addSubview:style.decoration];
    [music addSubview:style];
    [style updatePlayInteractionTitle:@"拍同款"];
    FixtureBadgeRow *anchor = [FixtureBadgeRow new];
    anchor.element = [AWEPlayInteractionAnchorElement new];
    AWEFeedTemplateAnchorViewV2 *chip = [AWEFeedTemplateAnchorViewV2 new];
    [anchor addSubview:chip];
    chip.templateAnchorInfo = @{@"name": @"prop_effect "};
    expect(!music.hidden && !DKPlaybackCleanRowRemoved(anchor), @"default settings allow the shoot action");
    fixtureHideRecognition = YES;
    DKPlaybackCleanRefresh();
    expect(music.hidden && DKPlaybackCleanRowRemoved(anchor), @"one switch removes the music shoot row and effect tag");
    chip.templateAnchorInfo = @{@"name": @"prop_template"};
    expect(DKPlaybackCleanRowRemoved(anchor), @"template shoot action also removed");
    chip.templateAnchorInfo = @{@"name": @"music_star"};
    expect(!DKPlaybackCleanRowRemoved(anchor), @"independent music tag preserved");
    [style updatePlayInteractionDecorationHidden:YES];
    expect(!music.hidden, @"hidden shoot decoration leaves normal music usable");
    [style updatePlayInteractionDecorationHidden:NO];
    expect(music.hidden, @"shoot decoration restored while blocked");
    [style updatePlayInteractionTitle:@"听抖音"];
    expect(!music.hidden, @"reuse restores the normal music action during playback");
    [style updatePlayInteractionTitle:@"拍同款"];
    AWEMusicCoverButton *cover = [[AWEMusicCoverButton alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    cover.accessibilityLabel = @"音乐详情";
    style.frame = cover.frame;
    __block NSUInteger musicTaps = 0;
    [cover addAction:[UIAction actionWithHandler:^(__unused UIAction *action) { musicTaps++; }]
        forControlEvents:UIControlEventTouchUpInside];
    [style addSubview:cover];
    UILabel *badge = [UILabel new];
    badge.text = @"拍同款";
    [style addSubview:badge];
    expect(!music.hidden && !DKPlaybackCleanRowRemoved(music) && !cover.hidden && cover.userInteractionEnabled
           && cover.alpha == 1 && style.decoration.alpha == 0 && badge.alpha == 0,
           @"Late cover restores the record row and only the shoot mask and title are suppressed");
    expect([style hitTest:CGPointMake(22, 22) withEvent:nil] == cover, @"The record receives the native tap");
    [cover sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(musicTaps == 1, @"The native music action remains connected");
    badge.text = @"听抖音";
    [style updatePlayInteractionTitle:@"听抖音"];
    expect(!music.hidden && badge.alpha == 1 && style.decoration.alpha == 1,
           @"Reuse as Listen restores both decorations without touching the music action");
    fixtureHideListen = YES;
    DKPlaybackCleanRefresh();
    expect(music.hidden, @"Explicitly disabled Listen still collapses its row");
    badge.text = @"拍同款";
    [style updatePlayInteractionTitle:@"拍同款"];
    expect(!music.hidden && !cover.hidden, @"Listen suppression releases the row when the record returns");
    fixtureHideListen = NO;
    music.hidden = YES;
    [style updatePlayInteractionDecorationHidden:NO];
    expect(music.hidden, @"The record respects host visibility");
    music.hidden = NO;
    fixtureHideRecognition = NO;
    DKPlaybackCleanRefresh();
    expect(!music.hidden && style.decoration.alpha == 1 && badge.alpha == 1,
           @"Switch off restores the record overlay and caption");
    [style removeFromSuperview];

    CGPoint buttonPoint = CGPointMake(20, 20);
    expect(!ai.hidden && [ai hitTest:buttonPoint withEvent:nil] == aiButton,
           @"video AI remains visible and tappable by default");
    fixtureHideVideoAIEntrance = YES;
    DKPlaybackCleanRefresh();
    expect(ai.hidden && [ai hitTest:buttonPoint withEvent:nil] == nil && !music.hidden,
           @"switch removes the exact video AI row and tap target while keeping the music row");
    ai.hidden = NO;
    expect(ai.hidden, @"host visibility writes cannot show the AI row while its switch removes it");

    fixtureHideVideoAIEntrance = NO;
    DKPlaybackCleanRefresh();
    expect(!ai.hidden && [ai hitTest:buttonPoint withEvent:nil] == aiButton && !music.hidden,
           @"turning off the switch restores the original tappable AI row");

    fixtureHideVideoAIEntrance = YES;
    DKPlaybackCleanRefresh();
    ai.hidden = YES;
    fixtureHideVideoAIEntrance = NO;
    DKPlaybackCleanRefresh();
    expect(ai.hidden && !music.hidden, @"disabling the switch preserves a native hidden request");

    unmountSmartSceneController(page);
}

@interface AWESearchGeometryFixtureController : UIViewController
@end
@implementation AWESearchGeometryFixtureController
@end

static void runSearchPlaybackGeometryTests(void) {
    AWESearchGeometryFixtureController *search = [AWESearchGeometryFixtureController new];
    AWEPlayInteractionViewController *player = [AWEPlayInteractionViewController new];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:search];
    [navigation setViewControllers:@[search, player] animated:NO];
    expect(DKVideoUsesNativeSearchGeometry(player.view, nil),
           @"a player pushed directly from search keeps the host geometry");

    UIViewController *profile = [UIViewController new];
    [navigation setViewControllers:@[search, profile, player] animated:NO];
    expect(!DKVideoUsesNativeSearchGeometry(player.view, player),
           @"a profile player does not inherit search scope from an older route");

    AWEPlayInteractionViewController *preloaded = [AWEPlayInteractionViewController new];
    preloaded.referString = @"general_search";
    expect(DKVideoUsesNativeSearchGeometry(nil, preloaded),
           @"search provenance protects a player before navigation attaches it");
    preloaded.referString = @"homepage_hot";
    expect(!DKVideoUsesNativeSearchGeometry(nil, preloaded),
           @"a recycled player on the home feed leaves search scope");
}

static void runTests(UIViewController *host) {
    UIView *motionSurface = [[UIView alloc] initWithFrame:CGRectMake(0,0,360,260)];
    UIButton *motionButton = [[UIButton alloc] initWithFrame:CGRectMake(100,110,64,44)];
    [motionSurface addSubview:motionButton];
    motionButton.transform = CGAffineTransformMakeScale(0.9, 0.9);
    CGAffineTransform motionBase = motionButton.transform;
    DKAdjustSetDockTranslation(motionButton, -12);
    CGAffineTransform gravityPose = CGAffineTransformMakeRotation(0.012);
    gravityPose.tx = 8; gravityPose.ty = 3;
    for (NSInteger frame = 0; frame < 120; frame++) DKAdjustSetPose(motionButton, gravityPose);
    expect(near(motionButton.transform.tx, 8) && near(motionButton.transform.ty, -9) && near(DKAdjustDockTranslation(motionButton), -12),
           @"gravity and Dock translations stay independent without drift");
    CGPoint posePoint = [motionButton convertPoint:CGPointMake(62,20) toView:motionSurface];
    expect([motionSurface hitTest:posePoint withEvent:nil] == motionButton, @"gravity moves actual hit region");
    DKAdjustSetDockTranslation(motionButton, 0);
    expect(near(motionButton.transform.tx, 8) && near(motionButton.transform.ty, 3), @"Dock release retains posture");
    DKAdjustSetPose(motionButton, CGAffineTransformIdentity);
    expect(CGAffineTransformEqualToTransform(motionButton.transform,motionBase), @"motion teardown restores host transform");
    CGRect originalFrame = DKAdjustLayoutFrame(motionButton);
    DKAdjustSetPose(motionButton, gravityPose);
    CGAffineTransform compact = CGAffineTransformMake(0.78, 0, 0, 0.88, -22, -6);
    for (NSInteger frame = 0; frame < 20; frame++) {
        DKAdjustApplyPosedGeometry(motionButton, compact);
        DKAdjustSetPose(motionButton, gravityPose);
    }
    expect(CGRectEqualToRect(DKAdjustLayoutFrame(motionButton), originalFrame) &&
           near(motionButton.transform.tx, -14) && near(motionButton.transform.ty, -3),
           @"repeated compact Dock layouts retain tilt without accumulating translation");
    DKAdjustSetPose(motionButton, CGAffineTransformIdentity);
    expect(CGAffineTransformEqualToTransform(motionButton.transform, compact) &&
           !DKAdjustApplyPosedGeometry(motionButton, motionBase), @"teardown restores the latest dynamic Dock geometry");
    runSearchPlaybackGeometryTests();
    runPadSearchGlassTests(host);
    runVideoAIEntranceTests(host);
    UIStackView *scaleStack = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, 120, 32)];
    UIView *scaleRow = [[UIView alloc] initWithFrame:scaleStack.bounds];
    [scaleStack addArrangedSubview:scaleRow];
    __block NSUInteger textMeasurements = 0;
    CGFloat (^bottom)(UIView *) = ^CGFloat(UIView *row) {
        textMeasurements++;
        return CGRectGetMaxY(row.bounds) - 3;
    };
    DKAdjustSetDockTranslation(scaleRow, -8);
    DKAdjustStackRows(scaleStack, DKStackEdgeLeft, ^CGFloat(UIView *row) { return 0.85; }, bottom);
    expect(textMeasurements == 1 && near(scaleRow.transform.a, 0.85), @"custom sizing measures and scales the row");
    for (NSUInteger i = 0; i < 30; i++) {
        DKAdjustStackRows(scaleStack, DKStackEdgeLeft, ^CGFloat(UIView *row) { return 1.0; }, bottom);
    }
    expect(textMeasurements == 1 && near(scaleRow.transform.a, 1.0) && near(scaleRow.transform.ty, -8),
           @"native-size rows skip text measurements and restore independent Dock translation");
    NSUInteger beforeSmartClean = checks;
    runSmartCleanPolicyTests();
    runSmartCleanPresentationTests(host.view);
    runSmartCleanSceneTests(host);
    runSmartCleanTabReturnTests(host);
    smartCleanChecks = checks - beforeSmartClean;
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
    FixtureFeedTable *searchTable = [[FixtureFeedTable alloc] initWithFrame:CGRectMake(0, 0, 440, 956) style:UITableViewStylePlain];
    fixtureSearchTable = searchTable;
    FixtureController *seekPage = [FixtureController new];
    seekPage.view.frame = CGRectMake(0, 0, 440, 873);
    [searchTable addSubview:seekPage.view];
    AWEElementStackView *captionStack = [AWEElementStackView new];
    AWEDPlayerProgressContainerView *seekTrack = [AWEDPlayerProgressContainerView new];
    [seekPage.view addSubview:captionStack];
    [seekPage.view addSubview:seekTrack];
    for (NSUInteger n = 0; n < 3; ++n) {
        captionStack.frame = CGRectMake(12, 868.667, 325, 87);
        seekTrack.frame = CGRectMake(0, 756, 440, 200);
        expect(near(CGRectGetMaxY(captionStack.frame), 872.667) && near(seekTrack.frame.origin.y, 673),
               @"Full-height post-seek writes do not escape a pinned search HUD");
        captionStack.center = CGPointMake(captionStack.center.x, 912.167);
        seekTrack.center = CGPointMake(220, 856);
        expect(near(CGRectGetMaxY(captionStack.frame), 872.667) && near(seekTrack.frame.origin.y, 673),
               @"Constraint position updates keep both search anchors");
    }
    seekPage.commentShowing = YES;
    seekTrack.frame = CGRectMake(0, 756, 440, 200);
    expect(near(seekTrack.frame.origin.y, 756), @"Host owns the comment transition");
    [seekPage.view removeFromSuperview];
    UIView *searchProgress = [[UIView alloc] initWithFrame:CGRectMake(0, 673, 440, 200)];
    [searchTable addSubview:searchProgress];
    UIView *backing = [[UIView alloc] initWithFrame:CGRectMake(0, 198.1, 440, 2)];
    backing.backgroundColor = UIColor.blackColor;
    [searchProgress addSubview:backing];
    DKProgressUnderlineLayoutPureContainer(searchProgress);
    expect([backing.backgroundColor isEqual:UIColor.clearColor], @"search backing clears without a slider or global fullscreen");
    fixtureSearchTable = nil;
    DKProgressUnderlineLayoutPureContainer(searchProgress);
    expect([backing.backgroundColor isEqual:UIColor.blackColor], @"reused progress backing restores outside search");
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
    // The mock's native core has one active video, matching the host. Detach the
    // previous page before installing the second fixture's core and EDC.
    slider.progressSliderDelegate = nil;
    [page willMoveToParentViewController:nil];
    [page.view removeFromSuperview];
    [page removeFromParentViewController];
    // Keep the complete list of failed assertions across independent Dock fixtures.
    dockFailures = [NSMutableArray array];
    runDynamicDockSpacingTests(host);
    runDynamicDockNoRelatedBarSpacingTests(host);
    runFeedCellHandoff(host);
    runPhotoRailBinding(host);
    runDynamicDockAntiJitterTests(host);
    runFeedPrewarmAndConservativeFallbackTests(host);
    if (dockFailures.count) @throw [NSException exceptionWithName:@"Regression"
        reason:[dockFailures componentsJoinedByString:@"\nFAIL "] userInfo:nil];
    dockFailures = nil;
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
    // These tests pump UIKit's run loop. Running inside a main-queue block
    // would prevent that loop from servicing the app's queued refresh callbacks.
    [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:NO block:^(__unused NSTimer *timer) {
        NSString *result;
        @try {
            NSArray *args = NSProcessInfo.processInfo.arguments;
            NSUInteger marker = [args indexOfObject:@"--clean-relaunch"];
            if (marker != NSNotFound && marker + 1 < args.count) {
                NSString *stage = args[marker + 1];
                NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
                if ([stage isEqual:@"seed"]) {
                    DKSmartCleanPolicyResetAll();
                    DKSmartCleanApplyModeSelection(store, DKSmartCleanModeLight);
                } else {
                    NSArray *modes = @[@"native", @"light", @"immersive"];
                    NSUInteger expected = [modes indexOfObject:stage];
                    expect(expected != NSNotFound && DKSmartCleanEnabled() && DKSmartCleanCurrentMode() == (NSInteger)expected,
                           @"a cold process reads the persisted preset");
                    DKSmartCleanRule badge = DKSmartCleanResolve(DKSmartCleanSceneHome, @"feed.recommend-count");
                    expect((badge.visibility == DKSmartCleanVisibilityHide) == (expected != DKSmartCleanModeNative),
                           @"a cold process resolves visibility without opening settings");
                    if (expected == DKSmartCleanModeLight) DKSmartCleanApplyModeSelection(store, DKSmartCleanModeImmersive);
                    if (expected == DKSmartCleanModeImmersive) DKSmartCleanApplyModeSelection(store, DKSmartCleanModeNative);
                }
                result = [@"PASS cold launch " stringByAppendingString:stage];
            } else {
                runTests(host);
                result = [NSString stringWithFormat:@"PASS %lu UIKit playback layout and hit checks (%lu Smart Clean)",
                          (unsigned long)checks, (unsigned long)smartCleanChecks];
            }
        }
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
    }];
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestDelegate.class)); }
}
