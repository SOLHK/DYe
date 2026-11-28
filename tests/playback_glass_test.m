#import <UIKit/UIKit.h>
#import "DouyinHeaders.h"
#import "DKRelatedBarBackground.h"
#import "DKMusicEntryGlass.h"
#import "DKGlassFlexView.h"
#import "DKGlassTabBar.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKVideoFullscreen.h"
#import "DKVideoFeedTable.h"
#import "DKFeedCardFit.h"
#import "DKAdjustRange.h"
#import "DKProgressTime.h"
#import "DKPlaybackButtonContent.h"
#import "DKPlaybackClean.h"
#import "DKInfoLongPressCopy.h"
#import "DKPublishInfo.h"
#import "DKRelatedBarOffset.h"
#import "DKProgressOffset.h"
#import "DKSettings.h"


static BOOL glassOn = YES;
static BOOL transparentOn;
static BOOL musicOn = YES;
static DKDisplayMode fixtureMixMode = DKDisplayModeShow;
static BOOL hasBar = YES;
static BOOL fullscreenOn;
static __weak UITableView *fixtureImmersiveTable;
static CGRect fixtureMainCapsule = {{21, 873}, {324, 62}};
static CGRect fixtureRestingDock;
static BOOL fixtureFeedCompact;
static UIView *fixtureUnderline;
static UIView *fixtureRoot;
static NSUInteger checks;
static NSUInteger actions;
static NSInteger manualProgressOffset;
static NSInteger manualStoryOffset;
static BOOL pureMode;
static UIVisualEffectView *fixtureCamera;
static AWEFeedProgressSlider *nativeSlider;
static AWEArchEventDataController *nativeEDC;
static AWEDProgressCoreContainer *nativeCore;
static AWEDProgressStateChangeContainer *nativeState;
static AWEDProgressLayoutFeedStrategy *nativeStrategy;
static long long nativePhase = 1;
static NSUInteger reapplyCount;
static NSUInteger progressInvalidations;

NSInteger DKAdjustValue(NSString *key) {
    if ([key isEqual:DKKeyProgressOffset]) return manualProgressOffset;
    if ([key isEqual:DKKeyStoryIndicatorOffset]) return manualStoryOffset;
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
BOOL DKGlassTabBarUsesMatte(void) { return NO; }
BOOL DKGlassTabBarUsesPinkMistGlass(void) { return NO; }
BOOL DKGlassTabBarFeedCompact(void) { return fixtureFeedCompact; }
BOOL DKVideoFullscreenOn(void) { return fullscreenOn; }
Class DKVideoFeedTableClass(void) { return FixtureFeedTable.class; }
NSNumber *DKVideoFeedTableOriginalHeight(UIView *table) {
    return [table isKindOfClass:FixtureFeedTable.class] ? @873 : nil;
}
BOOL DKVideoFeedTableImmersionActive(UIView *table) {
    return fullscreenOn || (glassOn && table && table == fixtureImmersiveTable);
}
BOOL DKPrefBool(NSString *key) { return [key isEqual:DKKeyPlaybackBottomBarTransparent] ? transparentOn : YES; }
DKDisplayMode DKPrefDisplayMode(NSString *key) {
    return [key isEqual:DKKeyPlaybackMusicInfoMode] && !musicOn ? DKDisplayModeHide : DKDisplayModeShow;
}
BOOL DKPlaybackOverlayIsPureControl(UIView *view) { return pureMode; }
UIVisualEffectView *DKGlassPlusKeyCurrent(void) { return fixtureCamera; }
BOOL DKPlaybackOverlayActive(void) { return glassOn || fullscreenOn; }
CGRect DKGlassTabBarMainCapsuleFrame(UIViewController *page) {
    return hasBar && page.viewIfLoaded.window ? fixtureMainCapsule : CGRectNull;
}
CGRect DKGlassTabBarMainRestFrame(UIViewController *page) {
    return !CGRectIsEmpty(fixtureRestingDock) && page.viewIfLoaded.window ? fixtureRestingDock : CGRectNull;
}
UIGlassEffect *DKGlassTabBarMakeEffect(UIUserInterfaceStyle style, BOOL interactive) {
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear];
    effect.interactive = interactive;
    return effect;
}
id DKCleanRowElement(UIView *row) { return row.tag >= 300 ? row : nil; }
NSString *DKCleanKeyForRow(UIView *row) {
    switch (row.tag) {
        case 300: return DKKeyPlaybackRelatedSearchMode;
        case 301: return DKKeyPlaybackVideoCollectionMode;
        case 302: return DKKeyPlaybackHotspotMode;
        case 400: return DKKeyPlaybackMusicInfoMode;
        default: return nil;
    }
}
BOOL DKPlaybackCatalogRowMode(UIView *row, DKDisplayMode *mode) {
    *mode = row.tag == 303 ? fixtureMixMode : DKDisplayModeShow;
    return YES;
}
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
@interface AWETemplateCompilationView : UIControl
@end
@implementation AWETemplateCompilationView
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
- (void)setNeedsLayout { progressInvalidations++; [super setNeedsLayout]; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit && DKRelatedBarClaimsProgressPoint(self, point, event) ? nil : hit;
}
@end

@interface FixtureProgressGesture : UILongPressGestureRecognizer
@property (nonatomic) UIGestureRecognizerState fixtureState;
@end
@implementation FixtureProgressGesture
- (UIGestureRecognizerState)state { return self.fixtureState; }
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
static UIView *material(UIView *row) {
    for (UIView *view in row.subviews) if ([view isKindOfClass:DKGlassFlexView.class]) return view;
    return nil;
}
static CGRect glassFrame(UIView *row) { return [fixtureRoot convertRect:material(row).bounds fromView:material(row)]; }
static void expectPairedFrames(CGRect pill, CGRect circle, CGFloat leading, CGFloat trailing) {
    expect(near(CGRectGetMinX(pill), leading) && near(CGRectGetMaxX(circle), trailing),
           @"paired row spans the same horizontal bounds as a standalone pill");
    expect(near(CGRectGetWidth(circle), 32) && near(CGRectGetHeight(circle), 32), @"paired music is circular");
    expect(near(CGRectGetHeight(pill), 32) && near(CGRectGetMidY(pill), CGRectGetMidY(circle)),
           @"pill and circle have the same height and vertical center");
    expect(near(CGRectGetMinX(circle) - CGRectGetMaxX(pill), 8), @"circle follows the pill with an eight-point gap");
}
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
    page.bottom.clipsToBounds = YES;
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
    AWEBaseElementView *music = row(26, 400, page.left);
    UIButton *badge = [UIButton buttonWithType:UIButtonTypeSystem];
    [badge setTitle:@"去汽水听" forState:UIControlStateNormal];
    [badge addTarget:page action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [music addSubview:badge];
    UILabel *song = [[UILabel alloc] initWithFrame:CGRectMake(72, 2, 250, 22)];
    song.text = @"Song title";
    [music addSubview:song];
    AWEBaseElementView *search = row(40, 300, page.bottom);
    UIButton *searchContent = [UIButton buttonWithType:UIButtonTypeSystem];
    searchContent.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1];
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
    badge.frame = CGRectMake(0, -4, 66, 22);
    searchContent.frame = search.bounds;
    musicOn = NO;
    DKRelatedBarLayoutController(page);
    CGRect searchFrame = glassFrame(search);
    expect(near(CGRectGetMinX(searchFrame), 12) && near(CGRectGetMaxX(searchFrame), 292),
           @"standalone search aligns its leading edge with the author and caption column");
    expect(near(searchFrame.size.height, 32), @"shared button height");
    expect(near(869.1 - CGRectGetMaxY(searchFrame), 14), @"progress gap follows real slider position");
    expect(DKRelatedBarStackLift(page.left) > 0, @"caption clears raised buttons");
    expect(!page.bottom.clipsToBounds, @"raised glass is visible beyond native stack bounds");
    CGRect captionRect = [fixtureRoot convertRect:caption.bounds fromView:caption];
    expect(CGRectGetMaxY(captionRect) <= searchFrame.origin.y - 8, @"first layout reserves caption space immediately");
    page.left.transform = CGAffineTransformIdentity;
    page.right.transform = CGAffineTransformIdentity;
    DKRelatedBarLayoutController(page);
    captionRect = [fixtureRoot convertRect:caption.bounds fromView:caption];
    expect(CGRectGetMaxY(captionRect) <= searchFrame.origin.y - 8, @"late native reset is corrected in the same layout");
    expect(CGRectGetMaxY([fixtureRoot convertRect:rightRow.bounds fromView:rightRow]) <= searchFrame.origin.y - 8,
           @"right controls reserve space immediately");
    for (int i = 0; i < 40; i++) {
        page.left.frame = CGRectMake(12, 660, 325, 172);
        page.right.frame = CGRectMake(360, 400, 80, 432);
    }
    captionRect = [fixtureRoot convertRect:caption.bounds fromView:caption];
    expect(CGRectGetMaxY(captionRect) <= searchFrame.origin.y - 8, @"repeated native frame writes keep the caption clear");
    expect(DKRelatedBarStackLift(page.left) < 30, @"native frame rewrites do not accumulate lift");
    DKPlaybackButtonContent *searchDisplay = (id)search.subviews.lastObject;
    expect([searchDisplay isKindOfClass:DKPlaybackButtonContent.class] && near(searchDisplay.titleLabel.font.pointSize, 14),
           @"pills retain readable unscaled type");
    expect([searchDisplay.titleLabel.text containsString:@"Search topic"], @"native search wording appears in the pill");
    CGPoint center = CGPointMake(CGRectGetMidX(searchFrame), CGRectGetMidY(searchFrame));
    UIView *hit = [fixtureRoot hitTest:center withEvent:nil];
    expect(hit == searchContent, @"expanded scrubber defers to native search control");
    [((UIControl *)hit) sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(actions == 1, @"search keeps the native action");
    expect(!DKRelatedBarClaimsProgressPoint(progress, [progress convertPoint:CGPointMake(200, 865) fromView:fixtureRoot], nil), @"button gap stays outside button touch region");
    expect(!DKRelatedBarClaimsProgressPoint(progress, [progress convertPoint:CGPointMake(200, 870) fromView:fixtureRoot], nil), @"scrubber keeps its track");
    for (NSInteger tag = 301; tag <= 302; tag++) {
        search.tag = tag;
        DKRelatedBarLayoutController(page);
        expect(material(search) != nil, @"collection and social ranking use glass");
        CGRect frame = glassFrame(search);
        expect(near(CGRectGetMinX(frame), 12)
               && near(CGRectGetMaxX(frame), 292) && near(CGRectGetHeight(frame), 32),
               @"collection and ranking share the author-aligned left column");
    }
    search.tag = 300;
    musicOn = YES;
    DKRelatedBarLayoutController(page);
    CGRect circle = glassFrame(music);
    searchFrame = glassFrame(search);
    expectPairedFrames(searchFrame, circle, 12, 292);
    expect([fixtureRoot hitTest:CGPointMake(CGRectGetMidX(searchFrame), CGRectGetMidY(searchFrame)) withEvent:nil] == searchContent,
           @"search keeps its tap target when sharing the row with music");
    CGPoint pairGap = CGPointMake(CGRectGetMaxX(searchFrame) + 4, CGRectGetMidY(searchFrame));
    expect(!DKRelatedBarClaimsProgressPoint(progress, [progress convertPoint:pairGap fromView:fixtureRoot], nil),
           @"touches between the paired buttons are outside both targets");
    expect(DKAdjustFadeFactor(badge) == 0 && DKAdjustFadeFactor(song) == 0 && badge.alpha == 1, @"native music text is replaced by a centered icon");
    UIView *icon = music.subviews.lastObject;
    expect([icon isKindOfClass:DKPlaybackButtonContent.class], @"music content sits above material");
    CGRect iconFrame = [fixtureRoot convertRect:icon.bounds fromView:icon];
    expect(near(CGRectGetMidY(iconFrame), CGRectGetMidY(circle)), @"music icon is vertically centered");
    hit = [fixtureRoot hitTest:CGPointMake(CGRectGetMidX(circle), CGRectGetMidY(circle)) withEvent:nil];
    expect(hit == badge || [hit isDescendantOfView:badge], [NSString stringWithFormat:@"music hit reaches native button, actual=%@ badge=%@ alpha=%.2f frame=%@", hit, badge, badge.alpha, NSStringFromCGRect([fixtureRoot convertRect:badge.bounds fromView:badge])]);
    [badge sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(actions == 2, @"music keeps native action");
    expect([music.accessibilityElements isEqual:@[badge]], @"music accessibility exposes the visible button");
    search.hidden = YES;
    DKRelatedBarLayoutController(page);
    CGRect standaloneMusic = glassFrame(music);
    expect(near(CGRectGetMinX(standaloneMusic), 12) && near(CGRectGetMaxX(standaloneMusic), 292)
           && near(CGRectGetHeight(standaloneMusic), 32), @"standalone music aligns with the author and caption column");
    DKPlaybackButtonContent *musicDisplay = (id)music.subviews.lastObject;
    expect(!musicDisplay.titleLabel.hidden && [musicDisplay.titleLabel.text containsString:@"Song title"], @"standalone music keeps its song title");
    search.hidden = NO;
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
    for (NSInteger tag = 301; tag <= 302; tag++) {
        search.tag = tag;
        DKRelatedBarLayoutController(page);
        CGRect pill = glassFrame(search);
        CGRect pairedMusic = glassFrame(music);
        expectPairedFrames(pill, pairedMusic, 12, 292);
        expect([fixtureRoot hitTest:CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill)) withEvent:nil] == searchContent,
               @"paired collection and ranking keep their native tap target");
        hit = [fixtureRoot hitTest:CGPointMake(CGRectGetMidX(pairedMusic), CGRectGetMidY(pairedMusic)) withEvent:nil];
        expect(hit == badge || [hit isDescendantOfView:badge],
               @"music retains its separate native tap target beside collection and ranking");
    }
    search.tag = 300;
    DKRelatedBarLayoutController(page);
    circle = glassFrame(music);
    CGRect originalCapsule = fixtureMainCapsule;
    // The mix_bar template has its own catalog preference and no legacy collection key.
    search.tag = 303;
    [searchContent removeFromSuperview];
    UIView *wrapper = [[UIView alloc] initWithFrame:search.bounds];
    AWETemplateCompilationView *compilation = [[AWETemplateCompilationView alloc] initWithFrame:wrapper.bounds];
    UILabel *mixTitle = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, 150, 24)];
    mixTitle.text = @"合集 · 测试标题";
    [compilation addSubview:mixTitle];
    UIButton *works = [UIButton buttonWithType:UIButtonTypeCustom];
    works.frame = CGRectMake(352, 4, 72, 32);
    [works setTitle:@"11个作品" forState:UIControlStateNormal];
    [compilation addSubview:works];
    [wrapper addSubview:compilation];
    [search addSubview:wrapper];
    fixtureMainCapsule = CGRectMake(197.158, 942.533, 45.684, 2.294);
    DKRelatedBarLayoutController(page);
    CGRect mixPill = glassFrame(search);
    CGRect mixMusic = glassFrame(music);
    expectPairedFrames(mixPill, mixMusic, 12, 292);
    DKPlaybackButtonContent *mixDisplay = (id)search.subviews.lastObject;
    expect([mixDisplay.titleLabel.text containsString:mixTitle.text] && [mixDisplay.titleLabel.text containsString:works.currentTitle],
           @"template collection displays the native title and item count");
    expect([fixtureRoot hitTest:CGPointMake(CGRectGetMidX(mixPill), CGRectGetMidY(mixPill)) withEvent:nil] == compilation,
           @"template collection uses the original compilation control");
    hit = [fixtureRoot hitTest:CGPointMake(CGRectGetMidX(mixMusic), CGRectGetMidY(mixMusic)) withEvent:nil];
    expect(hit == badge || [hit isDescendantOfView:badge], @"paired music retains its own tap target");
    CGPoint countCenter = [fixtureRoot convertPoint:CGPointMake(CGRectGetMidX(works.bounds), CGRectGetMidY(works.bounds)) fromView:works];
    hit = [fixtureRoot hitTest:countCenter withEvent:nil];
    expect(hit == works || [hit isDescendantOfView:works], @"collection count retains its own native tap");
    fixtureMixMode = DKDisplayModeHide;
    DKRelatedBarLayoutController(page);
    expect(!DKRelatedBarOwnsRow(search), @"the mix-specific visibility setting still controls the template");
    fixtureMixMode = DKDisplayModeShow;
    fixtureMainCapsule = CGRectMake(130, 873, 100, 62);
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
    [wrapper removeFromSuperview];
    [search addSubview:searchContent];
    search.tag = 301;
    fixtureMainCapsule = CGRectMake(25, 873, 313, 62);
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
    CGPoint originalRightCenter = page.right.center;
    page.right.center = CGPointMake(124.0 + CGRectGetWidth(page.right.bounds) / 2.0, originalRightCenter.y);
    DKRelatedBarLayoutController(page);
    CGRect narrowSearch = glassFrame(search), narrowMusic = glassFrame(music);
    expect(near(CGRectGetMinX(narrowSearch), 12) && near(CGRectGetMinX(narrowMusic), 12)
           && near(CGRectGetWidth(narrowSearch), 100) && near(CGRectGetWidth(narrowMusic), 100),
           @"a narrow available column keeps both pills left-aligned at the available width");
    expect(near(CGRectGetMinY(narrowSearch) - CGRectGetMaxY(narrowMusic), 8),
           @"narrow aligned pills stay separately tappable on two rows");
    page.right.center = originalRightCenter;
    search.tag = 300;
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
    fixtureMainCapsule = originalCapsule;
    fixtureRoot.frame = CGRectOffset(fixtureRoot.frame, -440, 0);
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
    fixtureRoot.frame = CGRectOffset(fixtureRoot.frame, 440, 0);
    DKRelatedBarLayoutController(page);
    for (int i = 0; i < 50; i++) {
        DKRelatedBarPrepareRow(search);
        DKRelatedBarPrepareRow(music);
        searchContent.frame = search.bounds;
        badge.frame = CGRectMake(i % 2 ? 170 : 0, -4, 66, 22);
        DKRelatedBarLayoutController(page);
    }
    CGRect badgeFrame = [fixtureRoot convertRect:badge.bounds fromView:badge];
    expect(near(badgeFrame.origin.x, circle.origin.x) && near(badgeFrame.origin.y, circle.origin.y), @"native layout rewrites do not accumulate offsets");
    expect(near(badgeFrame.size.width, 32) && near(badgeFrame.size.height, 32), @"music native target still fills the circle after reuse");
    CGFloat lift = DKRelatedBarStackLift(page.left);
    DKAdjustTransform(page.left, CGAffineTransformMakeTranslation(0, -lift));
    DKRelatedBarLayoutController(page);
    expect(near(lift, DKRelatedBarStackLift(page.left)), @"caption lift does not accumulate");
    badgeFrame = [fixtureRoot convertRect:badge.bounds fromView:badge];
    expect(near(badgeFrame.origin.y, circle.origin.y), @"music stays aligned when caption moves");
    slider.frame = CGRectOffset(slider.frame, 0, -20);
    DKRelatedBarLayoutController(page);
    expect(near(849.1 - CGRectGetMaxY(glassFrame(search)), 14), @"configured progress offset keeps the safety gap");
    hasBar = NO;
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
    search.hidden = YES;
    DKRelatedBarLayoutController(page);
    standaloneMusic = glassFrame(music);
    expect(near(CGRectGetMinX(standaloneMusic), 12) && near(CGRectGetMaxX(standaloneMusic), 292),
           @"standalone detail pill uses the same author-aligned horizontal span");
    search.hidden = NO;
    DKRelatedBarLayoutController(page);
    glassOn = NO;
    DKRelatedBarLayoutController(page);
    expect(!material(search) && !material(music), @"disabling removes both materials");
    expect(CGAffineTransformEqualToTransform(badge.transform, CGAffineTransformIdentity), @"music transform restored");
    expect(CGAffineTransformEqualToTransform(searchContent.transform, CGAffineTransformIdentity), @"search transform restored");
    expect(DKAdjustFadeFactor(badge) == 1 && DKAdjustFadeFactor(song) == 1, @"native music visuals restored");
    expect(page.bottom.clipsToBounds, @"original stack clipping restored");
    expect(DKRelatedBarStackLift(page.left) == 0, @"caption reservation cleared");
    expect(searchContent.backgroundColor != UIColor.clearColor, @"native backdrop restored");
    expect(music.accessibilityElements == nil, @"native music accessibility restored");
    [badge removeFromSuperview];
    UIView *gestureTarget = [[UIView alloc] initWithFrame:CGRectMake(170, -4, 66, 22)];
    UILabel *gestureLabel = [[UILabel alloc] initWithFrame:gestureTarget.bounds];
    gestureLabel.text = @"去汽水听";
    [gestureTarget addSubview:gestureLabel];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:page action:@selector(tap:)];
    [gestureTarget addGestureRecognizer:tap];
    [music addSubview:gestureTarget];
    glassOn = YES;
    DKRelatedBarLayoutController(page);
    expect(DKMusicEntryTarget(music) == gestureTarget, @"gesture-backed music entry resolved");
    circle = glassFrame(music);
    hit = [fixtureRoot hitTest:CGPointMake(CGRectGetMidX(circle), CGRectGetMidY(circle)) withEvent:nil];
    expect(hit == gestureTarget && tap.view == gestureTarget, @"music retains its original tap recognizer and view");
    musicOn = NO;
    DKRelatedBarLayoutController(page);
    expect(!material(music) && DKAdjustFadeFactor(gestureTarget) == 0, @"hiding music keeps native content hidden");
    musicOn = YES;
    DKAdjustFade(gestureTarget, 1, CGSizeZero);
    DKAdjustFade(song, 1, CGSizeZero);
    DKRelatedBarLayoutController(page);
    [gestureTarget removeFromSuperview];
    expect(CGAffineTransformEqualToTransform(gestureTarget.transform, CGAffineTransformIdentity), @"detached native target geometry restored");
    expect(DKAdjustFadeFactor(gestureTarget) == 1, @"detached native target visibility restored");
    DKRelatedBarLayoutController(page);
    expect(!material(music), @"missing native action leaves no inert circle");
    badge.frame = CGRectMake(0, -4, 66, 22);
    [music addSubview:badge];
    hasBar = YES;
    slider.frame = CGRectMake(12, 196.1, 416, 2);
    DKRelatedBarLayoutController(page);
    DKAdjustTransform(page.left, CGAffineTransformMakeTranslation(0, -DKRelatedBarStackLift(page.left)));
    DKAdjustTransform(page.right, CGAffineTransformMakeTranslation(0, -DKRelatedBarStackLift(page.right)));
    DKRelatedBarLayoutController(page);

    // Exercise the production posAdjustY hook with a native-style state machine.
    // The earlier fixture checks did not supply an edc, matching unsupported native layouts.
    nativeSlider = slider;
    nativeEDC = [AWEArchEventDataController new];
    nativeCore = [AWEDProgressCoreContainer new];
    nativeState = [AWEDProgressStateChangeContainer new];
    nativeStrategy = [AWEDProgressLayoutFeedStrategy new];
    slider.progressSliderDelegate = nativeCore;
    [nativeState reapplyCurrentStateAppearance];
    DKRelatedBarLayoutController(page);
    CGFloat automatic = DKProgressOffsetAutomaticLift(progress);
    CGRect line = [fixtureRoot convertRect:slider.bounds fromView:slider];
    expect(automatic >= 16.09 && automatic < 17.1, @"the observed 1.9-point gap gets a small pixel-aligned lift");
    expect(CGRectGetMinY(fixtureMainCapsule) - CGRectGetMaxY(line) >= 17.99, @"progress clears the actual dock by eighteen points");
    expect(near(CGRectGetMinY(line) - CGRectGetMaxY(glassFrame(search)), 14), @"related search follows the raised real progress line");
    CGPoint linePoint = CGPointMake(200, CGRectGetMidY(line));
    expect([fixtureRoot hitTest:linePoint withEvent:nil] == slider, @"the raised progress line retains its native touch target");
    CGPoint lowerHotZone = CGPointMake(200, CGRectGetMaxY(line) + 7);
    expect([fixtureRoot hitTest:lowerHotZone withEvent:nil] == slider
           && lowerHotZone.y < CGRectGetMinY(fixtureMainCapsule), @"drag hot zone is above the dock and still reaches the slider");
    for (NSInteger tag = 300; tag <= 302; tag++) {
        search.tag = tag;
        DKRelatedBarLayoutController(page);
        CGRect pill = glassFrame(search), musicCircle = glassFrame(music);
        expect(near(CGRectGetMinY(line) - CGRectGetMaxY(pill), 14), @"search, collection and ranking preserve the progress gap");
        expect([fixtureRoot hitTest:CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill)) withEvent:nil] == searchContent,
               @"raised related entries keep their native action");
        hit = [fixtureRoot hitTest:CGPointMake(CGRectGetMidX(musicCircle), CGRectGetMidY(musicCircle)) withEvent:nil];
        expect(hit == badge || [hit isDescendantOfView:badge], @"raised music circle keeps its own native action");
    }
    search.tag = 300;
    search.hidden = YES;
    musicOn = NO;
    DKRelatedBarLayoutController(page);
    expect(near(DKRelatedBarStackLift(page.left), automatic) && near(DKRelatedBarStackLift(page.right), automatic),
           @"without related rows, caption and timestamp follow only the small new automatic lift");
    search.hidden = NO;
    musicOn = YES;
    DKRelatedBarLayoutController(page);
    CGFloat stableBottom = CGRectGetMaxY(line);
    progressInvalidations = 0;
    for (int iteration = 0; iteration < 50; iteration++) {
        [nativeState reapplyCurrentStateAppearance];
        DKProgressOffsetLayoutContainer(progress);
    }
    expect(near(DKProgressOffsetAutomaticLift(progress), automatic), @"repeated native layouts do not accumulate the automatic lift");
    expect(progressInvalidations == 0, @"same-frame native writes do not keep the progress container dirty");
    nativePhase = 2;
    [nativeState reapplyCurrentStateAppearance];
    DKProgressOffsetLayoutContainer(progress);
    expect(near(CGRectGetMaxY([fixtureRoot convertRect:slider.bounds fromView:slider]), stableBottom),
           @"pause thickens the line without moving its bottom edge");
    nativePhase = 1;
    [nativeState reapplyCurrentStateAppearance];

    // Query the new setting before the old frame changes, reproducing stale-getter metadata.
    manualProgressOffset = 20;
    [nativeStrategy posAdjustY];
    DKProgressOffsetLayoutContainer(progress);
    expect(near(DKProgressOffsetAutomaticLift(progress), 0)
           && near(CGRectGetMaxY([fixtureRoot convertRect:slider.bounds fromView:slider]), 851.1),
           @"manual twenty-point lift is retained without double-applying old automatic spacing");
    manualProgressOffset = 0;
    [nativeStrategy posAdjustY];
    DKProgressOffsetLayoutContainer(progress);
    expect(near(DKProgressOffsetAutomaticLift(progress), automatic), @"manual reset restores automatic dock spacing");

    fixtureRestingDock = fixtureMainCapsule;
    for (NSInteger tag = 300; tag <= 302; tag++) {
        search.tag = tag;
        musicOn = NO;
        DKRelatedBarLayoutController(page);
        CGRect anchored = glassFrame(search);
        expect(near(CGRectGetMinX(anchored), 12) && near(CGRectGetWidth(anchored), 280),
               @"search, collection and ranking share the author-aligned reading margin on the feed");
        expect(near(DKRelatedBarStackLift(page.right), 0), @"the right rail beside a left pill keeps its native height");
        CGRect actualLine = [fixtureRoot convertRect:slider.bounds fromView:slider];
        expect(fabs(CGRectGetMinY(actualLine) - CGRectGetMaxY(anchored) - 8) <= 1.0 / fixtureRoot.window.screen.scale,
               @"feed pill keeps a compact gap to the actual progress line");
        fixtureMainCapsule = CGRectMake(151, 906, 138, 28);
        DKRelatedBarLayoutController(page);
        expect(CGRectEqualToRect(glassFrame(search), anchored), @"feed accessories stay put while the finger moves the dock");
        hasBar = NO;
        slider.alpha = 0;
        DKRelatedBarLayoutController(page);
        CGRect noTrack = glassFrame(search);
        expect(near(CGRectGetMinX(noTrack), CGRectGetMinX(anchored)) && near(noTrack.size.width, anchored.size.width)
               && near(CGRectGetMinY(fixtureRestingDock) - CGRectGetMaxY(noTrack), 8),
               @"without a visible track the anchored pill only clears the open dock itself");
        expect([fixtureRoot hitTest:CGPointMake(CGRectGetMidX(noTrack), CGRectGetMidY(noTrack)) withEvent:nil] == searchContent,
               @"left-anchored entries keep their native touch targets");
        musicOn = YES;
        fixtureFeedCompact = YES;
        DKRelatedBarLayoutController(page);
        expectPairedFrames(glassFrame(search), glassFrame(music), 12, 292);
        expect(CGRectGetMinY(glassFrame(search)) > CGRectGetMinY(anchored) + 10.0
               && CGRectGetMaxY(glassFrame(search)) <= CGRectGetMinY(fixtureRestingDock) - 7.0,
               @"hidden dock frees space below the expanded position while keeping the buttons clear");
        expect(near(DKRelatedBarStackLift(page.right), 0), @"compact page does not raise the unobstructed rail");
        search.hidden = YES;
        DKRelatedBarLayoutController(page);
        CGRect musicOnly = glassFrame(music);
        expect(near(CGRectGetMinX(musicOnly), 12) && near(CGRectGetMaxX(musicOnly), 292),
               @"a standalone music pill shares the author-aligned reading column");
        search.hidden = NO;
        fixtureFeedCompact = NO;
        slider.alpha = 1;
        hasBar = YES;
        fixtureMainCapsule = fixtureRestingDock;
    }
    fixtureRestingDock = CGRectZero;
    search.tag = 300;
    DKRelatedBarLayoutController(page);

    CGRect restingPage = fixtureRoot.frame;
    NSUInteger beforeMoving = reapplyCount;
    for (NSNumber *offset in @[@956, @478, @(-956), @(-478)]) {
        fixtureRoot.frame = CGRectOffset(restingPage, 0, offset.doubleValue);
        DKProgressOffsetLayoutContainer(progress);
        expect(near(DKProgressOffsetAutomaticLift(progress), automatic), @"prefetched and moving pages retain a bounded cached lift");
    }
    expect(reapplyCount == beforeMoving, @"scrolling does not chase the page with new native progress frames");
    fixtureRoot.frame = restingPage;

    fixtureCamera = [[UIVisualEffectView alloc] initWithEffect:nil];
    fixtureCamera.frame = CGRectMake(357, 855, 62, 80);
    [host.view addSubview:fixtureCamera];
    DKProgressOffsetLayoutContainer(progress);
    expect(855 - CGRectGetMaxY([fixtureRoot convertRect:slider.bounds fromView:slider]) >= 17.99,
           @"a taller customized camera key also receives eighteen points of clearance");
    fixtureCamera.hidden = YES;
    DKProgressOffsetLayoutContainer(progress);
    expect(near(DKProgressOffsetAutomaticLift(progress), automatic), @"hidden camera key no longer reserves space");
    [fixtureCamera removeFromSuperview];
    fixtureCamera = nil;

    FixtureProgressGesture *drag = [[FixtureProgressGesture alloc] initWithTarget:nil action:nil];
    [slider addGestureRecognizer:drag];
    drag.fixtureState = UIGestureRecognizerStateChanged;
    fixtureMainCapsule = CGRectOffset(fixtureMainCapsule, 0, -20);
    DKProgressOffsetLayoutContainer(progress);
    expect(near(DKProgressOffsetAutomaticLift(progress), automatic), @"active scrubbing does not move the track under the finger");
    drag.fixtureState = UIGestureRecognizerStateEnded;
    DKProgressOffsetLayoutContainer(progress);
    expect(DKProgressOffsetAutomaticLift(progress) >= automatic + 19.9, @"pending dock geometry applies after scrubbing ends");
    [slider removeGestureRecognizer:drag];
    fixtureMainCapsule = CGRectOffset(fixtureMainCapsule, 0, 20);
    DKProgressOffsetLayoutContainer(progress);

    slider.alpha = 0;
    DKRelatedBarLayoutController(page);
    expect(CGRectGetMaxY(glassFrame(search)) <= DKProgressOffsetDockBottom(page) - 15.99,
           @"short videos without a visible line retain the same safe related-entry baseline");
    slider.alpha = 1;
    hasBar = NO;
    DKProgressOffsetLayoutContainer(progress);
    expect(DKProgressOffsetAutomaticLift(progress) == 0, @"detail pages and native cover takeover release the automatic lift");
    hasBar = YES;
    DKProgressOffsetLayoutContainer(progress);
    pureMode = YES;
    DKProgressOffsetLayoutContainer(progress);
    expect(DKProgressOffsetAutomaticLift(progress) == 0, @"pure mode leaves positioning to its own layout");
    pureMode = NO;
    DKProgressOffsetLayoutContainer(progress);
    glassOn = NO;
    manualProgressOffset = 7;
    DKProgressOffsetRefresh();
    expect(DKProgressOffsetAutomaticLift(progress) == 0
           && near(CGRectGetMaxY([fixtureRoot convertRect:slider.bounds fromView:slider]), 864.1),
           @"turning glass off restores native positioning plus the user's saved offset");
    manualProgressOffset = 0;
    glassOn = YES;
    DKProgressOffsetRefresh();
    DKRelatedBarLayoutController(page);

    // A 23pt native story handle is constrained above a 40pt managed bottom row.
    // Only the real 3pt track determines the target, and the whole tap area follows.
    fixtureRestingDock = fixtureMainCapsule = CGRectMake(58, 873, 324, 62);
    AWEStoryProgressContainerView *story = [[AWEStoryProgressContainerView alloc] initWithFrame:CGRectMake(0, 810, 440, 23)];
    UIButton *segment = [[UIButton alloc] initWithFrame:CGRectMake(10, 10, 420, 3)];
    [story addSubview:segment];
    [fixtureRoot addSubview:story];
    DKStoryIndicatorAlignRows(story, page, 40);
    CGRect actualTrack = [fixtureRoot convertRect:segment.bounds fromView:segment];
    expect(near(CGRectGetMaxY(actualTrack), 855), @"reclaimed story line ends eighteen points above the open dock");
    expect([fixtureRoot hitTest:CGPointMake(220, CGRectGetMidY(actualTrack)) withEvent:nil] == segment,
           @"the original segment receives touches at its relocated position");
    DKStoryIndicatorAlignRows(story, page, 40);
    expect(near(story.transform.ty, 32), @"repeated layout does not add the reserved row twice");
    manualStoryOffset = 28;
    DKStoryIndicatorAlignRows(story, page, 40);
    expect(near(story.transform.ty, 12), @"a manual story offset still lowers the available bottom limit");
    manualStoryOffset = 0;
    hasBar = NO;
    DKStoryIndicatorAlignRows(story, page, 40);
    expect(near(story.transform.ty, 40), @"the hidden dock leaves the native no-row baseline available");
    DKStoryIndicatorAlignRows(story, page, 0);
    expect(near(story.transform.ty, 0), @"unmanaged native rows keep their original story reservation");
    hasBar = YES;
    [segment removeFromSuperview];
    DKStoryIndicatorAlignRows(story, page, 40);
    expect(near(story.transform.ty, 0), @"a story placeholder with no drawn segments is not moved");
    [story removeFromSuperview];
    fixtureRestingDock = CGRectZero;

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
