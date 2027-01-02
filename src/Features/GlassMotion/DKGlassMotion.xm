#import "DKGlassMotion.h"
#import "DKGlassMotionMath.h"
#import "DKSettings.h"
#import "DKViewAdjust.h"
#import "DKGlassGuard.h"
#import "DKGlassTabBar.h"
#import "DKTopBarGlass.h"
#import "DKInstagramStyle.h"
#import "DKInstagramAuthorView.h"
#import "DKInstagramPlayerControlsView.h"
#import "DKInfoAppearance.h"
#import "DKRefreshRateCoordinator.h"
#import "DKContentFilter.h"
#import "DKPlaybackSession.h"
#import "DKDiagnosticRecorder.h"
#import <CoreMotion/CoreMotion.h>

NSString *const DKGlassMotionSettingsKey = @"DYKillerGlassMotion.settings";
static NSString *const kEnabled = @"DYKillerGlassMotion.enabled";
static NSString *const kMode = @"DYKillerGlassMotion.mode";
static NSString *const kSensitivity = @"DYKillerGlassMotion.sensitivity";
static NSString *const kOffset = @"DYKillerGlassMotion.offset";
static NSString *const kAngle = @"DYKillerGlassMotion.angleTenths";
static NSString *const kResponse = @"DYKillerGlassMotion.response";
static NSString *const kIgnoreTouches = @"DYKillerGlassMotion.ignoreTouches";
static NSString *const kAllowLowPower = @"DYKillerGlassMotion.allowLowPower";
static const NSInteger kDefaultOffset = 7, kDefaultAngle = 12, kDefaultResponse = 14;

static NSArray<NSString *> *DKPoseNames(void) {
    return @[@"顶部导航栏", @"底部导航栏", @"拍摄圆键", @"右侧互动控件", @"作者头像",
             @"昵称与文案", @"发布时间与地区", @"视频进度条", @"相关搜索及底部栏目", @"其他玻璃控件"];
}

static NSString *DKPoseExcluded(NSUInteger index) {
    return [NSString stringWithFormat:@"DYKillerGlassMotion.excluded.%lu", (unsigned long)index];
}

static NSArray<DKSettingsValue *> *DKPoseValues(void) {
    NSMutableArray *values = [@[
        [DKSettingsValue boolWithKey:kEnabled], [DKSettingsValue integerWithKey:kMode minimum:0 maximum:1],
        [DKSettingsValue integerWithKey:kSensitivity minimum:20 maximum:200],
        [DKSettingsValue integerWithKey:kOffset minimum:0 maximum:10],
        [DKSettingsValue integerWithKey:kAngle minimum:0 maximum:20],
        [DKSettingsValue integerWithKey:kResponse minimum:3 maximum:24],
        [DKSettingsValue boolWithKey:kIgnoreTouches], [DKSettingsValue boolWithKey:kAllowLowPower],
    ] mutableCopy];
    for (NSUInteger i = 0; i < DKPoseNames().count; i++) [values addObject:[DKSettingsValue boolWithKey:DKPoseExcluded(i)]];
    return values;
}

@interface DKGlassMotion : NSObject
@property(nonatomic, weak) UIViewController *leaf, *hud;
@property(nonatomic, weak) UIView *dock, *camera;
@property(nonatomic, strong) CMMotionManager *motion;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic, strong) NSHashTable<UIView *> *targets;
@property(nonatomic) BOOL playing, touching, calibrated, frozen, enabled, pausesForTouch;
@property(nonatomic) NSUInteger generation;
@property(nonatomic) UIInterfaceOrientation orientation;
@property(nonatomic) CMAcceleration neutral;
@property(nonatomic) DKPose position, lead, target;
@property(nonatomic) double offset, angle, gain, response, previous;
@property(nonatomic, copy) NSString *status;
- (void)reconcile;
- (void)stop:(NSString *)reason;
- (void)collect;
@end

static DKGlassMotion *gMotion;

@implementation DKGlassMotion

- (void)stop:(NSString *)reason {
    _generation++;
    BOOL running = _motion.deviceMotionActive;
    [_motion stopDeviceMotionUpdates];
    [_link invalidate];
    _link = nil;
    for (UIView *view in _targets) DKAdjustSetPose(view, CGAffineTransformIdentity);
    [_targets removeAllObjects];
    _dock = _camera = nil;
    _position = _lead = _target = (DKPose){0, 0};
    _previous = 0;
    _calibrated = _frozen = NO;
    _status = reason;
    if (running) DKDiagnosticRecordVideoEvent(@"glass_motion_stop", nil, @{@"reason":reason});
}

static BOOL DKPoseHasAvatar(UIView *row) {
    if (DKFilterIsClass(row, @"AWEPlayInteractionUserProfileContainerView")) return YES;
    for (UIView *v in row.subviews) if (DKPoseHasAvatar(v)) return YES;
    return NO;
}

- (void)addView:(UIView *)v group:(NSUInteger)group {
    if (!v || v.window != _hud.viewIfLoaded.window || group == NSNotFound ||
        [NSUserDefaults.standardUserDefaults boolForKey:DKPoseExcluded(group)]) return;
    if (!CATransform3DIsAffine(v.layer.transform)) return;
    for (UIView *p = v.superview; p; p = p.superview) if ([_targets containsObject:p]) return;
    [_targets addObject:v];
}

- (void)collectHUD:(UIView *)root depth:(NSUInteger)depth {
    if (!depth) return;
    for (UIView *v in root.subviews) {
        if ([v isKindOfClass:DKInstagramAuthorView.class]) {
            DKInstagramAuthorView *card = (DKInstagramAuthorView *)v;
            for (UIView *item in card.subviews) [self addView:item group:[card motionGroupForSubview:item]];
        } else if ([v isKindOfClass:DKInstagramPlayerControlsView.class]) {
            DKInstagramPlayerControlsView *controls = (DKInstagramPlayerControlsView *)v;
            [self addView:controls.playButton group:9];
            [self addView:controls.muteButton group:9];
        } else if (DKFilterIsClass(v, @"AWEDPlayerProgressContainerView")) {
            [self addView:v group:7];
        } else if (DKFilterIsClass(v, @"AFDRoundRectangleBoxView") || DKFilterIsClass(v, @"AWELandscapeFeedEntryView")) {
            [self addView:v group:9];
        } else if (!DKFilterIsClass(v, @"AWEElementStackView") && ![v isKindOfClass:UIVisualEffectView.class]) {
            [self collectHUD:v depth:depth - 1];
        }
    }
}

- (void)collect {
    NSHashTable<UIView *> *previous = _targets;
    _targets = [NSHashTable weakObjectsHashTable];
    UIWindow *window = _hud.viewIfLoaded.window;
    UIView *top = DKInstagramTopBarContainerCurrent();
    [self addView:top.window == window ? top : DKTopBarGlassForWindow(window) group:0];
    UIView *dock = DKInstagramDockViewCurrent();
    _dock = dock.window == window ? dock : DKGlassBarHostCurrent();
    _camera = DKGlassPlusKeyCurrent();
    [self addView:_dock group:1];
    [self addView:_camera group:2];
    UIView *right = DKFilterObject(_hud, @selector(rightContainerView));
    UIView *left = DKFilterObject(_hud, @selector(leftContainerView));
    for (UIView *v in right.subviews) [self addView:v group:DKPoseHasAvatar(v) ? 4 : 3];
    for (UIView *v in left.subviews) {
        id element = DKInfoRowElement(v);
        if (element) [self addView:v group:DKFilterIsClass(element, @"AWEPlayInteractionTimestampElement") ? 6 : 5];
    }
    [self addView:DKFilterObject(_hud, @selector(bottomContainerView)) group:8];
    [self collectHUD:_hud.viewIfLoaded depth:5];
    for (UIView *v in previous) if (![_targets containsObject:v]) DKAdjustSetPose(v, CGAffineTransformIdentity);
}

static CGAffineTransform DKPoseTransform(DKPose pose, double offset, double angle) {
    CGAffineTransform t = CGAffineTransformMakeRotation(angle * pose.x);
    t = CGAffineTransformScale(t, cos(angle * pose.x), cos(angle * pose.y));
    t.tx = pose.x * offset;
    t.ty = pose.y * offset;
    return t;
}

- (void)tick:(CADisplayLink *)link {
    double dt = _previous > 0 ? link.timestamp - _previous : link.targetTimestamp - link.timestamp;
    _previous = link.timestamp;
    _position = DKPoseStep(_position, &_lead, _target, dt, _response);
    CGAffineTransform t = DKPoseTransform(_position, _offset, _angle);
    CGAffineTransform dockPose = DKPoseTransform(DKPoseDock(_position), _offset, _angle);
    UIView *dock = _dock, *camera = _camera;
    UIWindow *window = _hud.viewIfLoaded.window;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *v in _targets) {
        if (v.window != window) DKAdjustSetPose(v, CGAffineTransformIdentity);
        else DKAdjustSetPose(v, v == dock || v == camera ? dockPose : t);
    }
    [CATransaction commit];
    if (_position.x == _target.x && _position.y == _target.y) {
        link.paused = YES;
        _previous = 0;
    }
}

static CMAcceleration DKPoseOrient(CMAcceleration gravity, UIInterfaceOrientation orientation) {
    double x = gravity.x, y = gravity.y;
    if (orientation == UIInterfaceOrientationLandscapeLeft) { gravity.x = y; gravity.y = -x; }
    else if (orientation == UIInterfaceOrientationLandscapeRight) { gravity.x = -y; gravity.y = x; }
    else if (orientation == UIInterfaceOrientationPortraitUpsideDown) { gravity.x = -x; gravity.y = -y; }
    return gravity;
}

- (void)sample:(CMDeviceMotion *)motion {
    UIWindow *window = _hud.viewIfLoaded.window;
    if (!window || !_leaf.viewIfLoaded.window || window.windowScene.activationState != UISceneActivationStateForegroundActive) {
        [self stop:@"离开播放页"];
        return;
    }
    UIInterfaceOrientation orientation = window.windowScene.interfaceOrientation;
    if ([_hud respondsToSelector:@selector(isDisplaying)] && !DKFilterBool(_hud, @selector(isDisplaying))) {
        [self stop:@"视频已不可见"];
        return;
    }
    CMAcceleration gravity = DKPoseOrient(motion.gravity, orientation);
    if (!_calibrated || _orientation != orientation) {
        if (_calibrated) [self collect];
        _orientation = orientation;
        _neutral = gravity;
        _calibrated = YES;
        _lead = _position;
        _target = (DKPose){0, 0};
        _link.paused = _frozen;
        return;
    }
    DKPose tilt = DKPoseTilt(_neutral.x, _neutral.y, _neutral.z, gravity.x, gravity.y, gravity.z);
    DKPose target = DKPoseTarget(tilt.x, tilt.y, _gain);
    // Always deliver the last step to identity, even below the jitter threshold.
    if (target.x == 0 && target.y == 0) {
        if (_target.x == 0 && _target.y == 0) return;
    } else if (hypot(target.x - _target.x, target.y - _target.y) < 0.008) return;
    _target = target;
    if (!_link) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        DKRefreshRateConfigureDisplayLink(_link, DKRefreshRateClientUIOverride, window.screen);
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    // Track the latest attitude without moving the controls under the finger.
    _link.paused = _frozen;
}

- (void)reconcile {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    if (!_enabled || !DKGlassOSAvailable()) { [self stop:@"关闭或系统不支持"]; return; }
    if (UIAccessibilityIsReduceMotionEnabled()) { [self stop:@"减少动态效果"]; return; }
    if (NSProcessInfo.processInfo.lowPowerModeEnabled && ![prefs boolForKey:kAllowLowPower]) { [self stop:@"低功耗模式"]; return; }
    if (_playing && ![prefs integerForKey:kMode]) { [self stop:@"仅暂停时启用"]; return; }
    if (!_hud.viewIfLoaded.window || !_leaf.viewIfLoaded.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        DKPBSelectedLeaf(nil) != _leaf) { [self stop:@"无可见播放页"]; return; }
    if (!_offset && !_angle) { [self stop:@"位移和倾斜均为零"]; return; }
    if (_motion.deviceMotionActive) return;
    [self collect];
    if (!_targets.count) { [self stop:@"没有参与控件"]; return; }
    if (!_motion) _motion = [CMMotionManager new];
    if (!_motion.deviceMotionAvailable) { [self stop:@"设备姿态不可用"]; return; }
    _motion.deviceMotionUpdateInterval = 1.0 / 30;
    NSUInteger token = ++_generation;
    _status = @"采样中";
    _frozen = _touching && _pausesForTouch;
    __weak DKGlassMotion *weak = self;
    [_motion startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *data, NSError *error) {
        DKGlassMotion *live = weak;
        if (!live || token != live.generation) return;
        if (error || !data) { [live stop:@"系统停止提供姿态"]; return; }
        [live sample:data];
    }];
    DKDiagnosticRecordVideoEvent(@"glass_motion_start", nil, @{@"targets":@(_targets.count), @"playing":@(_playing),
        @"dock":(_dock && [_targets containsObject:_dock]) ? NSStringFromClass(_dock.class) : @"none"});
}
@end

static NSInteger DKPoseRead(NSString *key, NSInteger fallback, NSInteger lo, NSInteger hi) {
    NSNumber *n = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return n ? MIN(hi, MAX(lo, n.integerValue)) : fallback;
}

void DKGlassMotionReload(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    if (!gMotion) gMotion = [DKGlassMotion new];
    [gMotion stop:@"配置变化"];
    gMotion.enabled = [prefs boolForKey:kEnabled];
    gMotion.pausesForTouch = ![prefs boolForKey:kIgnoreTouches];
    gMotion.gain = DKPoseRead(kSensitivity, 90, 20, 200) / 20.0;
    gMotion.offset = DKPoseRead(kOffset, kDefaultOffset, 0, 10);
    gMotion.angle = DKPoseRead(kAngle, kDefaultAngle, 0, 20) * M_PI / 1800.0;
    gMotion.response = DKPoseRead(kResponse, kDefaultResponse, 3, 24);
    [gMotion reconcile];
}

void DKGlassMotionPage(UIViewController *leaf, UIViewController *hud, BOOL playing) {
    if (!gMotion) DKGlassMotionReload();
    if (leaf != gMotion.leaf || hud != gMotion.hud) {
        BOOL continuous = gMotion.motion.deviceMotionActive && hud.viewIfLoaded.window &&
            gMotion.hud.viewIfLoaded.window == hud.viewIfLoaded.window;
        if (gMotion.enabled && !continuous) [gMotion stop:@"切换作品"];
        gMotion.leaf = leaf;
        gMotion.hud = hud;
        if (continuous) {
            [gMotion collect];
            gMotion.link.paused = gMotion.frozen;
        }
    }
    gMotion.playing = playing;
    if (gMotion.enabled) [gMotion reconcile];
}

void DKGlassMotionPlaying(UIViewController *leaf, BOOL playing) {
    if (leaf != gMotion.leaf || gMotion.playing == playing) return;
    gMotion.playing = playing;
    if (gMotion.enabled) [gMotion reconcile];
}

void DKGlassMotionPageHidden(UIViewController *leaf) {
    if (leaf != gMotion.leaf) return;
    [gMotion stop:@"页面隐藏"];
    gMotion.leaf = gMotion.hud = nil;
    gMotion.touching = NO;
}

void DKGlassMotionDockChanged(void) {
    if (!gMotion.enabled || !gMotion.hud.viewIfLoaded.window) return;
    if (!gMotion.motion.deviceMotionActive) { [gMotion reconcile]; return; }
    [gMotion collect];
    if (!gMotion.frozen) gMotion.link.paused = NO;
}

void DKGlassMotionTouch(UIWindow *window, BOOL down) {
    if (!gMotion.enabled || window != gMotion.hud.viewIfLoaded.window || !gMotion.pausesForTouch) return;
    gMotion.touching = down;
    gMotion.frozen = down;
    if (down) { gMotion.link.paused = YES; gMotion.previous = 0; gMotion.lead = gMotion.position; }
    else if (gMotion.motion.deviceMotionActive) {
        [gMotion collect];
        gMotion.link.paused = NO;
    }
}

NSString *DKGlassMotionDiagnostics(void) {
    return [NSString stringWithFormat:@"液态玻璃重力感应=%@ 参与控件=%lu 触摸冻结=%d 刷新=%d",
        gMotion.status ?: @"关闭", (unsigned long)gMotion.targets.count, gMotion.frozen, gMotion.link && !gMotion.link.paused];
}

static void DKPoseSettings(UIViewController *vc) {
    dispatch_block_t apply = ^{ DKGlassMotionReload(); };
    void (^slider)(NSInteger) = ^(NSInteger value) { DKGlassMotionReload(); };
    NSMutableArray *controls = [NSMutableArray array];
    [DKPoseNames() enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
        [controls addObject:DKSettingsOnChange(DKMakeInvertedSwitch(DKPoseExcluded(i), title, nil), apply)];
    }];
    DKSettingsPushNotedSections(vc, @"液态玻璃重力感应",
        @"左右倾斜或前后转动手机，播放页控件随之移动，视频画面保持固定。系统开启减少动态效果时停用。其他玻璃控件包括播放、静音和全屏入口。",
        @[DKSettingsMakeSection(@"感应", nil, @[
            DKSettingsOnChange(DKMakeSwitch(kEnabled, @"液态玻璃重力感应", @"开启后以当前握持角度为基准。"), apply),
            DKSettingsOnChange(DKMakeChoice(kMode, @"生效模式", @[@"仅视频暂停时启用", @"播放及暂停时均启用"]), apply),
            DKSettingsOnChange(DKMakeInvertedSwitch(kIgnoreTouches, @"触摸时暂停感应", nil), apply),
            DKSettingsOnChange(DKMakeInvertedSwitch(kAllowLowPower, @"低功耗模式自动停用", nil), apply)]),
          DKSettingsMakeSection(@"幅度与响应", nil, @[
            DKMakeUnitSlider(kSensitivity, @"感应灵敏度", nil, 20, 200, 90, @"%", slider),
            DKMakeUnitSlider(kOffset, @"最大偏移幅度", nil, 0, 10, kDefaultOffset, @" pt", slider),
            DKMakeUnitSlider(kAngle, @"最大倾斜幅度", @"每格 0.1 度", 0, 20, kDefaultAngle, @" ×0.1°", slider),
            DKMakeUnitSlider(kResponse, @"回弹速度", @"数值越高，响应越快。", 3, 24, kDefaultResponse, @"", slider)]),
          DKSettingsMakeSection(@"参与控件", nil, controls)]);
}

%ctor {
    DKSettingsRegister(DKGlassMotionSettingsKey, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeAction(DKGlassMotionSettingsKey, @"液态玻璃重力感应",
            [NSUserDefaults.standardUserDefaults boolForKey:kEnabled] ? @"开启" : @"关闭",
            ^(AWESettingItemModel *row, UIViewController *vc) { DKPoseSettings(vc); });
        DKSettingsWithInfo(item, [@"生效模式、感应灵敏度、最大偏移幅度、最大倾斜幅度、回弹速度、触摸时暂停感应、低功耗模式自动停用、"
                                  stringByAppendingString:[DKPoseNames() componentsJoinedByString:@"、"]]);
        DKSettingsWithValues(item, DKPoseValues(), ^NSString *(NSArray *values, BOOL brief) {
            return [values.firstObject isEqual:@YES] ? @"开启" : @"关闭";
        });
        return DKSettingsOnChange(item, ^{ DKGlassMotionReload(); });
    });
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UIApplicationWillResignActiveNotification, UIApplicationDidEnterBackgroundNotification,
         UIApplicationDidBecomeActiveNotification, NSProcessInfoPowerStateDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification]) {
        [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if (!gMotion.enabled) return;
            if ([name isEqual:UIApplicationWillResignActiveNotification] || [name isEqual:UIApplicationDidEnterBackgroundNotification]) {
                gMotion.touching = NO;
                [gMotion stop:@"非前台"];
            } else [gMotion reconcile];
        }];
    }
}
