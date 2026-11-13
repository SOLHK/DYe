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
#import "DKAdjustRange.h"
#import "DKProgressTime.h"
#import "DKPlaybackButtonContent.h"
#import "DKPlaybackClean.h"
#import "DKInfoLongPressCopy.h"
#import "DKPublishInfo.h"
#import "DKRelatedBarOffset.h"


static BOOL glassOn = YES;
static BOOL transparentOn;
static BOOL musicOn = YES;
static BOOL hasBar = YES;
static BOOL fullscreenOn;
static CGRect fixtureMainCapsule = {{21, 873}, {324, 62}};
static UIView *fixtureUnderline;
static UIView *fixtureRoot;
static NSUInteger checks;
static NSUInteger actions;

NSInteger DKAdjustValue(NSString *key) { return [key hasSuffix:@"Scale"] ? 100 : 0; }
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

BOOL DKGlassTabBarActive(void) { return glassOn; }
BOOL DKPrefBool(NSString *key) { return [key isEqual:DKKeyPlaybackBottomBarTransparent] ? transparentOn : YES; }
DKDisplayMode DKPrefDisplayMode(NSString *key) {
    return [key isEqual:DKKeyPlaybackMusicInfoMode] && !musicOn ? DKDisplayModeHide : DKDisplayModeShow;
}
BOOL DKPlaybackOverlayIsPureControl(UIView *view) { return NO; }
BOOL DKPlaybackOverlayActive(void) { return glassOn || fullscreenOn; }
CGRect DKGlassTabBarMainCapsuleFrame(UIViewController *page) {
    return hasBar && page.viewIfLoaded.window ? fixtureMainCapsule : CGRectNull;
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
BOOL DKPlaybackCatalogRowMode(UIView *row, DKDisplayMode *mode) { *mode = DKDisplayModeShow; return YES; }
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
@implementation AWEBaseElementView
- (id)element {
    static id leftElement, otherElement;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ leftElement = [AWEPlayInteractionLeftElement new]; otherElement = [NSObject new]; });
    return self.tag == 0 || self.tag == 400 ? leftElement : otherElement;
}
@end
@implementation AWEFeedProgressSlider
@end
@implementation AWEDProgressFeedContainer
- (UIView *)progressSliderUnderView { return fixtureUnderline; }
@end
@implementation AWEDProgressStateChangeContainer
- (UIView *)progressSliderUnderView { return fixtureUnderline; }
- (void)updateProgressSliderUnderView { fixtureUnderline.hidden = NO; }
@end
@implementation AWEDPlayerProgressContainerView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit && DKRelatedBarClaimsProgressPoint(self, point, event) ? nil : hit;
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
    expect(near(CGRectGetMinX(searchFrame), 21) && near(CGRectGetMaxX(searchFrame), 345),
           @"standalone search aligns with both edges of the main navigation capsule");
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
        expect(near(CGRectGetMinX(frame), 21) && near(CGRectGetMaxX(frame), 345) && near(CGRectGetHeight(frame), 32),
               @"all standalone bottom pills use the main navigation capsule width and shared height");
    }
    search.tag = 300;
    musicOn = YES;
    DKRelatedBarLayoutController(page);
    CGRect circle = glassFrame(music);
    searchFrame = glassFrame(search);
    expectPairedFrames(searchFrame, circle, 21, 345);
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
    expect(near(CGRectGetMinX(standaloneMusic), 21) && near(CGRectGetMaxX(standaloneMusic), 345)
           && near(CGRectGetHeight(standaloneMusic), 32), @"standalone music uses a full navigation-aligned pill");
    DKPlaybackButtonContent *musicDisplay = (id)music.subviews.lastObject;
    expect(!musicDisplay.titleLabel.hidden && [musicDisplay.titleLabel.text containsString:@"Song title"], @"standalone music keeps its song title");
    search.hidden = NO;
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 21, 345);
    for (NSInteger tag = 301; tag <= 302; tag++) {
        search.tag = tag;
        DKRelatedBarLayoutController(page);
        CGRect pill = glassFrame(search);
        CGRect pairedMusic = glassFrame(music);
        expectPairedFrames(pill, pairedMusic, 21, 345);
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
    fixtureMainCapsule = CGRectMake(25, 873, 313, 62);
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 25, 338);
    fixtureMainCapsule = CGRectMake(130, 873, 100, 62);
    DKRelatedBarLayoutController(page);
    CGRect narrowSearch = glassFrame(search), narrowMusic = glassFrame(music);
    expect(near(CGRectGetMinX(narrowSearch), 130) && near(CGRectGetMinX(narrowMusic), 130)
           && near(CGRectGetWidth(narrowSearch), 100) && near(CGRectGetWidth(narrowMusic), 100),
           @"a narrow customized dock keeps both pills aligned at the full width");
    expect(near(CGRectGetMinY(narrowSearch) - CGRectGetMaxY(narrowMusic), 8),
           @"narrow aligned pills stay separately tappable on two rows");
    fixtureMainCapsule = originalCapsule;
    fixtureRoot.frame = CGRectOffset(fixtureRoot.frame, -440, 0);
    DKRelatedBarLayoutController(page);
    expectPairedFrames(glassFrame(search), glassFrame(music), 21, 345);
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
    expectPairedFrames(glassFrame(search), glassFrame(music), 20, 300);
    search.hidden = YES;
    DKRelatedBarLayoutController(page);
    standaloneMusic = glassFrame(music);
    expect(near(CGRectGetMinX(standaloneMusic), 20) && near(CGRectGetMaxX(standaloneMusic), 300),
           @"standalone detail pill uses the same compact horizontal span");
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
