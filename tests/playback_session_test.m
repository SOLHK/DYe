// Run the production Logos adapters on an isolated UIKit host. Media progress is synthetic.
#import "DKPlaybackSession.h"
#import "DKPlaybackOverlay.h"
#import "DKSmartPlayback.h"
#import "DKContentFilter.h"
#import "DKFeedPagingBridge.h"
#import "DKPrompt.h"
#import "DKProgressTime.h"
#import "DKLongPressMenu.h"
#import "DKSmartFeedFilterModel.h"
#import "DKGlassMotion.h"

static AWEPlayInteractionViewController *page;
static AWEPlayVideoViewController *leaf;
static AWEAwemeModel *work;
static BOOL playing = YES, capped, slowed, live, fail;
static NSUInteger jumps, starts;
static double position, lastWall, rate = 1.35, configured = 1.35;
static NSMutableString *report;
static void check(BOOL ok, NSString *name) {
    if (!ok) fail = YES;
    [report appendFormat:@"%@ %@\n", ok ? @"PASS" : @"FAIL", name];
}

@implementation AWEAwemeModel
@end

@interface AWEVideoPlayerController : NSObject
- (double)currentPlaybackTime;
- (void)play;
@end
@implementation AWEVideoPlayerController
- (double)currentPlaybackTime {
    double now = CACurrentMediaTime();
    if (lastWall && playing) position += (now - lastWall) * rate;
    lastWall = now;
    return position;
}
- (float)playbackRate { return configured; }
- (void)play { starts++; playing = YES; }
@end
// The same rate can be accepted at the outer layer but rejected by the live
// TT kernel. Updating the preparation flag alone must not pass this fixture.
@interface TTVideoEngineOwnPlayer : NSObject
@property BOOL enablePlaySpeedExtend, runningExtended;
- (void)setPlayerPlaybackSpeed:(double)value;
@end
@implementation TTVideoEngineOwnPlayer
- (void)setIntValue:(int)value forKey:(int)key {
    check(key == 347, @"only the TT speed range is changed");
    if (key == 347) _runningExtended = _enablePlaySpeedExtend = value != 0;
}
- (void)setPlayerPlaybackSpeed:(double)value {
    if (value > 3 && !_runningExtended) return;
    rate = capped ? fmin(value, 2) : (slowed ? value * .85 : value);
}
@end
static TTVideoEngineOwnPlayer *kernel;
@interface TestVideoEngine : NSObject
@property(nonatomic, strong) TTVideoEngineOwnPlayer *player;
@end
@implementation TestVideoEngine
- (void)setPlaybackSpeed:(double)value {
    configured = value;
    [_player setPlayerPlaybackSpeed:value];
}
- (double)playbackSpeed { return configured; }
@end
@interface TestPlayerBackend : NSObject
@property(nonatomic, strong) TestVideoEngine *player;
@end
@implementation TestPlayerBackend
- (double)playbackRate { return configured; }
- (double)realPlaybackRate { return rate; }
@end
@interface ALMVideoPlayerWrapper : NSObject
@property(nonatomic, strong) TestPlayerBackend *player;
@end
@implementation ALMVideoPlayerWrapper
@end
@interface BDSimProxyPlayer : NSObject
@property(nonatomic, strong) ALMVideoPlayerWrapper *player;
@end
@implementation BDSimProxyPlayer
- (double)playbackRate { return configured; }
- (double)realPlaybackRate { return rate; }
@end
@interface BDSimMediaPlayer : AWEVideoPlayerController
@property(nonatomic, strong) BDSimProxyPlayer *playerController;
- (void)playOpt:(BOOL)option;
@end
@implementation BDSimMediaPlayer
- (void)play { [super play]; }
- (void)playOpt:(BOOL)option { starts++; playing = YES; }
@end
static BDSimMediaPlayer *decoder;

@interface AWEPlayInteractionViewController (Host)
- (BOOL)onVideoPlayerViewSingleClicked:(id)gesture;
@end
@interface AWEPlayVideoViewController (Host)
- (void)setModel:(id)model;
- (void)updatePlaybackRate:(double)value;
- (void)resumePlayVideo;
- (void)setPlayerSeekTime:(double)t completion:(void (^)(BOOL))done;
- (void)player:(id)player didChangePlaybackRate:(double)value;
@end
@implementation AWEPlayVideoViewController
- (id)model { return work; }
- (void)setModel:(id)model { work = model; }
- (id)playerController { return decoder; }
- (BOOL)isPlaying { return playing; }
- (void)playStatusDidChangeForIsPlaying:(BOOL)value loop:(BOOL)loop { playing = value; }
- (BOOL)videoShouldPlay { return YES; }
- (BOOL)forbidResumePlayFromBackground { return NO; }
- (void)playOrResumeVideo:(NSInteger)source { [decoder play]; }
- (void)onApplicationWillEnterForeground { [self resumePlayVideo]; }
- (void)resumePlayVideo { [decoder play]; }
- (BOOL)play { [decoder play]; return YES; }
- (BOOL)pause { playing = NO; return YES; }
- (void)playerWillLoopPlaying:(id)player {}
- (void)player:(id)player didChangePlaybackRate:(double)value {}
- (void)player:(id)player realSpeedDidChange:(double)value {}
- (void)updatePlaybackRate:(double)value {
    [decoder currentPlaybackTime];
    configured = value;
    [kernel setPlayerPlaybackSpeed:value];
    [self player:decoder didChangePlaybackRate:rate];
}
- (double)getPlayerVideoDuration { return 120; }
- (void)setPlayerSeekTime:(double)t completion:(void (^)(BOOL))done {
    jumps++;
    position = t;
    lastWall = CACurrentMediaTime();
    configured = rate = 1;
    if (jumps > 1) done(YES); // first landing must be detected without a callback
}
@end

@implementation AWEDPlayerViewController_Merge
- (id)playerViewController { return leaf; }
- (BOOL)isPlaying { return playing; }
- (BOOL)play { return [leaf play]; }
- (BOOL)pause { return [leaf pause]; }
- (BOOL)videoShouldPlay { return YES; }
- (BOOL)forbidResumePlayFromBackground { return NO; }
- (void)playOrResumeVideo:(NSInteger)source { [decoder play]; }
- (void)onPlayerSingleClick:(BOOL)value { [leaf play]; }
@end

@implementation AWEPlayInteractionViewController
- (id)model { return work; }
- (BOOL)onVideoPlayerViewSingleClicked:(id)gesture { return [leaf play]; }
@end

@interface AWEDSpeedLockSpeedContainer : NSObject
@property BOOL isLockSpeed;
@end
@implementation AWEDSpeedLockSpeedContainer
- (id)model { return work; }
@end
@interface AWEDSpeedCoreContainer : NSObject
@property(nonatomic, strong) AWEDSpeedLockSpeedContainer *lockSpeedContainer;
@end
@implementation AWEDSpeedCoreContainer
- (id)model { return work; }
- (double)longPressFastSpeedValue { return 2; }
- (void)handleLongPressFastSpeedStart:(id)gesture { [leaf updatePlaybackRate:self.longPressFastSpeedValue]; }
- (void)handleLongPressFastSpeedEnd:(CGPoint)point {
    if (!_lockSpeedContainer.isLockSpeed) [leaf updatePlaybackRate:1];
}
@end
@implementation AFDFastSpeedView
@end

// Unrelated host services are inert. The policy, session, timer, seek, rate and guard hooks are real.
@implementation DKPromptContent
@end
UIViewController *DKFeedPagingLastObservedPage(void) { return page; }
id DKFeedPagingCurrentAwemeModel(void) { return work; }
DKSmartFeedScene DKFeedPagingCurrentScene(void) { return DKSmartFeedSceneRecommend; }
DKSmartFeedScene DKFeedPagingSceneForController(UIViewController *vc, id model) { return DKFeedPagingCurrentScene(); }
BOOL DKFeedPagingHasBlockingUI(UIViewController *vc, NSString **reason) { return NO; }
void DKFeedPagingScheduleExecution(DKFeedPagingTicket *t, UIViewController *p, void (^cb)(BOOL,DKFeedPagingStopReason)) {}
void DKSmartFeedNotifyWorkCompleted(id model) {}
DKSmartFeedWorkSnapshot *DKSmartFeedSnapshotFromAweme(id model, DKSmartFeedScene scene) { return nil; }
NSString *DKVideoQualityAwemeID(AWEAwemeModel *model) { return model.itemID; }
BOOL DKFilterIsArticle(id model) { return NO; }
BOOL DKFilterSpecialCard(id model, DKFilterCardKind *kind) { return NO; }
BOOL DKFilterIsLive(id model) { return live; }
BOOL DKCommentFullPanelOnScreen(void) { return NO; }
BOOL DKSmartCleanCommentIsActiveInWindow(UIWindow *win) { return NO; }
BOOL DKGlassOSAvailable(void) { return YES; }
void DKGlassMotionPage(UIViewController *vc, UIViewController *hud, BOOL playingNow) {}
void DKGlassMotionPageHidden(UIViewController *vc) {}
void DKGlassMotionPlaying(UIViewController *vc, BOOL playingNow) {}
void DKInsPlayerNotifyPause(UIViewController *vc, id player) {}
NSString *DKGlassMotionDiagnostics(void) { return @""; }
UIViewController *DKPlayInteractionControllerForView(UIView *v) { return page; }
void DKProgressTimeRegisterObserver(NSString *key, DKProgressTimeObserver observer) {}
void DKLongPressMenuRegisterFeedProvider(NSString *identifier, DKFeedLongPressItemsProvider provider) {}
void DKSettingsApplyAppearance(UIViewController *controller, UIViewController *presenter) {}
void DKPromptDismissOwner(NSString *owner, UIWindowScene *scene) {}
UIWindowScene *DKPromptSceneForResponder(UIResponder *responder) { return nil; }
DKPromptSession *DKPromptPostResult(DKPromptContent *content, UIWindowScene *scene, NSString *owner) { return nil; }
void DKDiagnosticRecordVideoEvent(NSString *event, NSString *key, NSDictionary *fields) {
    if (report) {
        if (key) fail = YES;
        [report appendFormat:@"%@ %@\n", event, fields ?: @{}];
    }
}

static void waitFor(double seconds, dispatch_block_t next) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), dispatch_get_main_queue(), next);
}

static void run(void) {
    report = [NSMutableString string];
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    [[DKSmartPlaybackEngine shared] resetAllSettings];
    [prefs setBool:YES forKey:DKSmartPlaybackEnabledKey];
    [prefs setInteger:300 forKey:DKSmartPlaybackDefaultSpeedX100Key];
    [prefs setBool:YES forKey:DKPBSegmentsKey];
    [prefs setBool:YES forKey:DKPBKeepPausedKey];
    AWEDSpeedCoreContainer *press = [AWEDSpeedCoreContainer new];
    press.lockSpeedContainer = [AWEDSpeedLockSpeedContainer new];
    AFDFastSpeedView *hint = [AFDFastSpeedView new];
    hint.bottomTextView = [UILabel new];
    hint.bottomTextView.text = @"下滑松手锁定 2 倍速";
    [page.view addSubview:hint];
    [press handleLongPressFastSpeedStart:nil];
    DKPBUpdateSpeedView(hint);
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    check(s.pressing && rate == 3 && !s.confirmed && ![hint.bottomTextView.text containsString:@"3 倍速"], @"setter alone is not proof");
    slowed = YES;
    [leaf updatePlaybackRate:2];
    waitFor(5.7, ^{
        check(s.engineTried && s.engineInput > 3 && s.confirmed == 3 && DKRateMatches(s.measured, 3)
              && [hint.bottomTextView.text isEqual:@"下滑松手锁定 3 倍速"], @"3x survives overwrite and corrects measured 2.55x on the active engine");
        slowed = NO;
        [press handleLongPressFastSpeedEnd:CGPointZero];
        check(fabs(rate - 1.35) < 0.001 && !kernel.runningExtended, @"release restores actual pre-press rate and range");
        [prefs setInteger:1000 forKey:DKPBPressRateKey];
        [prefs setInteger:1 forKey:DKPBPressModeKey];
        slowed = YES;
        [press handleLongPressFastSpeedStart:nil];
        check(kernel.runningExtended && configured == 10 && rate == 8.5, @"extension active on first write through the ALM wrapper");
        press.lockSpeedContainer.isLockSpeed = YES;
        [press handleLongPressFastSpeedEnd:CGPointZero];
        waitFor(2.5, ^{
            check(s.locked && configured == 10 && s.confirmed == 10 && DKRateMatches(s.measured,10),
                  @"10x lock corrects 8.5x without rewriting the selected rate");
            slowed = NO;
            press.lockSpeedContainer.isLockSpeed = NO;
            check(!s.locked && fabs(rate - 1.35) < 0.001 && !kernel.runningExtended, @"unlock restores actual rate and range");
            capped = YES;
            kernel.enablePlaySpeedExtend = kernel.runningExtended = YES;
            [press handleLongPressFastSpeedStart:nil];
                waitFor(2.5, ^{
                check(s.failure.length && DKRateMatches(s.measured, 2) && s.confirmed != 10, @"2x decoder clamp is reported");
                [press handleLongPressFastSpeedEnd:CGPointZero];
                check(kernel.runningExtended, @"host-owned speed range remains enabled");
                capped = NO;
                if (s) {
                    s->segment = (DKSegmentClock){.a = 10, .b = 20};
                    s.duration = 120;
                    playing = NO;
                    position = 15;
                    DKPBStartSegment(s);
                }
                waitFor(0.75, ^{
                    check(playing && jumps == 1 && position >= 10 && position < 12 && fabs(rate - 1.35) < .001, @"paused mid-range starts at A with rate restored");
                    check(DKPBBlocksPaging(@"42"), @"active segment owns end behavior");
                    [leaf playerWillLoopPlaying:decoder];
                    check(jumps == 2 && position == 10, @"end callback returns to A once");
                    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
                    [nc postNotificationName:UIApplicationWillResignActiveNotification object:nil];
                    check(!DKPBHeld(leaf), @"transient inactivity does not arm");
                    [nc postNotificationName:UIApplicationDidEnterBackgroundNotification object:nil];
                    [nc postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
                    [nc postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
                    NSUInteger before = starts;
                    [leaf resumePlayVideo];
                    [decoder play];
                    [decoder playOpt:YES];
                    check(DKPBHeld(leaf) && DKPBReturnHeldOnPage(page) && ![leaf play] && starts == before, @"no resume entry reaches decoder");
                    [leaf playStatusDidChangeForIsPlaying:YES loop:NO];
                    check(!playing, @"late playback status re-applies the hold");
                    [page onVideoPlayerViewSingleClicked:nil];
                    check(!DKPBHeld(leaf) && starts == before + 1, @"explicit tap plays");
                    AWEAwemeModel *next = [AWEAwemeModel new];
                    next.itemID = @"43";
                    [nc postNotificationName:UIApplicationDidEnterBackgroundNotification object:nil];
                    [nc postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
                    [nc postNotificationName:UIApplicationDidBecomeActiveNotification object:nil];
                    check(DKPBHeld(leaf), @"second return holds the same work until a swipe");
                    [leaf setModel:next];
                    check(!DKPBHeld(leaf) && [leaf play] && playing, @"reused player may play the next work");
                    check(!s.timer && !DKPBBlocksPaging(@"42"), @"reuse cancels old timer and paging guard");
                    check(DKPBCurrentSession(@"43", YES) != nil, @"new video independently eligible");
                    live = YES;
                    check(!DKPBCurrentSession(@"43", YES), @"live stream exempt");
                    [report appendString:fail ? @"FAILED\n" : @"PASSED\n"];
                    [report writeToFile:[NSHomeDirectory() stringByAppendingString:@"/Documents/result.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                });
            });
        });
    });
}

@interface SessionApp : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation SessionApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    [[DKSmartPlaybackEngine shared] resetAllSettings];
    _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *root = [UIViewController new];
    _window.rootViewController = root;
    work = [AWEAwemeModel new];
    work.itemID = @"42";
    decoder = [BDSimMediaPlayer new];
    decoder.playerController = [BDSimProxyPlayer new];
    decoder.playerController.player = [ALMVideoPlayerWrapper new];
    decoder.playerController.player.player = [TestPlayerBackend new];
    decoder.playerController.player.player.player = [TestVideoEngine new];
    kernel = [TTVideoEngineOwnPlayer new];
    decoder.playerController.player.player.player.player = kernel;
    leaf = [AWEPlayVideoViewController new];
    page = [AWEPlayInteractionViewController new];
    page.isDisplaying = YES;
    AWEDPlayerViewController_Merge *merge = [AWEDPlayerViewController_Merge new];
    [root addChildViewController:merge];
    [root.view addSubview:merge.view];
    [merge addChildViewController:leaf];
    [merge.view addSubview:leaf.view];
    [root addChildViewController:page];
    [root.view addSubview:page.view];
    [_window makeKeyAndVisible];
    waitFor(.6, ^{ run(); });
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(SessionApp.class)); }
}
