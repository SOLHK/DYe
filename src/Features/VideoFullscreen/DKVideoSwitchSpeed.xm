#import "DKVideoSwitchSpeed.h"
#import "DKVideoSwitchSpeedMath.h"
#import "DKVideoFeedTable.h"
#import "DKRefreshRateCoordinator.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <atomic>

static char kDKVideoSwitchDriverKey;
static char kDKVideoSwitchModalStateKey;
static NSString *const kDKVideoSwitchBoundsAnimKey = @"dk.videoSwitch.bounds";

@class DKVideoSwitchTableDriver;
static NSHashTable<DKVideoSwitchTableDriver *> *gTrackedDrivers = nil;
static std::atomic<int> gActiveTrackedDriverCount { 0 };

static NSIndexPath *DKVideoSwitchRowAtOffset(UITableView *table, CGFloat y);

@interface UIScrollView (DKVideoSwitchDecelStop)
- (void)_stopScrollDecelerationNotify:(BOOL)notify;
@end

@interface UITableView (DKVideoSwitchFeedUpdateState)
- (BOOL)inUpdating;
@end

static void DKVideoSwitchStopNativeDecelerationIfNeeded(UITableView *table) {
    if (!table || !table.decelerating || table.pagingEnabled) return;
    if (@available(iOS 17.4, *)) {
        [table stopScrollingAndZooming];
    } else if ([table respondsToSelector:@selector(_stopScrollDecelerationNotify:)]) {
        [table _stopScrollDecelerationNotify:NO];
    }
}

BOOL DKCustomVideoSwitchSpeedEnabled(void) {
    return DKPrefBool(DKKeyCustomVideoSwitchSpeedEnabled);
}

static NSInteger DKCustomVideoSwitchCentiseconds(void) {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:DKKeyCustomVideoSwitchSpeedCentiseconds];
    long val = [raw respondsToSelector:@selector(integerValue)]
        ? (long)[raw integerValue]
        : DK_VIDEO_SWITCH_DEFAULT_CS;
    return (NSInteger)DKVideoSwitchClampCentiseconds(val);
}

NSTimeInterval DKCustomVideoSwitchConfiguredDuration(void) {
    return (NSTimeInterval)DKVideoSwitchSecondsFromCentiseconds((long)DKCustomVideoSwitchCentiseconds());
}

// FeedNode and detail tables may forward UITableViewDelegate through a proxy.
UIViewController *DKVideoSwitchPagingController(UITableView *table, id delegate) {
    static Class safeTableCls = Nil;
    static Class feedCls = Nil;
    static Class detailCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        safeTableCls = NSClassFromString(@"AWEFeedDataSafeTableView");
        feedCls = NSClassFromString(@"AWEFeedTableViewController");
        detailCls = NSClassFromString(@"AWEAwemeDetailTableViewController");
    });
    if (!table || !safeTableCls || ![table isKindOfClass:safeTableCls]) return nil;
    if ((feedCls && [delegate isKindOfClass:feedCls]) || (detailCls && [delegate isKindOfClass:detailCls])) {
        return delegate;
    }
    for (UIResponder *r = table.nextResponder; r; r = r.nextResponder) {
        if ((feedCls && [r isKindOfClass:feedCls]) || (detailCls && [r isKindOfClass:detailCls])) {
            return [(AWEFeedTableViewController *)r tableView] == table ? (UIViewController *)r : nil;
        }
    }
    return nil;
}

static BOOL DKVideoSwitchIsEligiblePagingTable(UITableView *table, id delegate) {
    return table.window && table.scrollEnabled && CGAffineTransformIsIdentity(table.transform)
        && CGRectGetHeight(table.bounds) >= 240 && CGRectGetWidth(table.bounds) >= 160
        && DKVideoSwitchPagingController(table, delegate) != nil;
}

#pragma mark - 120Hz Render-Server Smooth Video Switch Transition Driver

@interface DKVideoSwitchDisplayLinkProxy : NSObject
@property (nonatomic, weak) DKVideoSwitchTableDriver *driver;
- (void)onTick:(CADisplayLink *)link;
@end

@interface DKVideoSwitchAnimationProxy : NSObject <CAAnimationDelegate>
@property (nonatomic, weak) DKVideoSwitchTableDriver *driver;
@property (nonatomic, assign) uint64_t generation;
@property (nonatomic, assign) uint64_t animToken;
@end

@interface DKVideoSwitchTableDriver : NSObject
@property (nonatomic, weak) UITableView *tableView;
@property (nonatomic, weak) id capturedDelegate;
@property (nonatomic, assign) BOOL animating;
@property (nonatomic, assign) BOOL layerAnimating;
@property (nonatomic, assign) BOOL caughtByTouch;
@property (nonatomic, assign) BOOL programmaticCall;
@property (nonatomic, assign) BOOL internalSettingOffset;
@property (nonatomic, assign) CGFloat internalExpectedY;
@property (nonatomic, strong) NSIndexPath *dragOrigin;
- (void)updateGlobalTrackingState;
- (void)prepareDisplayLinkForTable:(UITableView *)table;
- (void)pauseDisplayLink;
- (void)invalidateDisplayLink;
- (void)onTick:(CADisplayLink *)link;
- (void)finishAtDestinationImmediately;
- (void)handleLayerAnimationDidStopFinished:(BOOL)finished generation:(uint64_t)gen animToken:(uint64_t)token;
- (BOOL)catchLayerAnimationForTouchWithDeltaY:(CGFloat *)outDeltaOriginY;
- (void)handleTouchEndedWithoutDrag;
- (void)startTransitionFromY:(CGFloat)startY
                         toY:(CGFloat)destY
               fixedXOffset:(CGFloat)offsetX
                  startedAt:(CFTimeInterval)startedAt
              effectiveDur:(double)effectiveDur
              initialSlope:(double)initialSlope
             isProgrammatic:(BOOL)isProgrammatic
                   delegate:(id)delegate;
- (void)cancelActiveTransition;
@end

@implementation DKVideoSwitchDisplayLinkProxy
- (void)onTick:(CADisplayLink *)link {
    DKVideoSwitchTableDriver *driver = self.driver;
    if (!driver) {
        [link invalidate];
        return;
    }
    [driver onTick:link];
}
@end

@implementation DKVideoSwitchAnimationProxy
- (void)animationDidStop:(CAAnimation *)anim finished:(BOOL)flag {
    (void)anim;
    DKVideoSwitchTableDriver *driver = self.driver;
    if (!driver) return;
    [driver handleLayerAnimationDidStopFinished:flag generation:self.generation animToken:self.animToken];
}
@end

@implementation DKVideoSwitchTableDriver {
    CADisplayLink *_displayLink;
    DKVideoSwitchDisplayLinkProxy *_displayLinkProxy;
    __weak UIScreen *_configuredScreen;
    uint64_t _transitionGeneration;
    uint64_t _layerAnimToken;
    BOOL _globallyTracked;
    CFTimeInterval _startTime;
    CFTimeInterval _elapsed;
    CFTimeInterval _previousWall;
    NSInteger _screenFPS;
    CGFloat _startY;
    CGFloat _destY;
    CGFloat _offsetX;
    CGFloat _displayScale;
    CGFloat _caughtOffsetX;
    double _effectiveDur;
    double _initialSlope;
}

- (instancetype)initWithTableView:(UITableView *)table {
    self = [super init];
    if (self) {
        _tableView = table;
    }
    return self;
}

- (void)updateGlobalTrackingState {
    BOOL needTrack = (_layerAnimating || _caughtByTouch);
    if (needTrack == _globallyTracked) return;
    _globallyTracked = needTrack;
    if (needTrack) {
        if (!gTrackedDrivers) gTrackedDrivers = [NSHashTable weakObjectsHashTable];
        [gTrackedDrivers addObject:self];
        gActiveTrackedDriverCount.fetch_add(1, std::memory_order_relaxed);
    } else {
        [gTrackedDrivers removeObject:self];
        int prev = gActiveTrackedDriverCount.fetch_sub(1, std::memory_order_relaxed);
        if (prev <= 1) gActiveTrackedDriverCount.store(0, std::memory_order_relaxed);
    }
}

- (void)pauseDisplayLink {
    if (_displayLink && !_displayLink.paused) {
        _displayLink.paused = YES;
    }
}

- (void)invalidateDisplayLink {
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
    _displayLinkProxy.driver = nil;
    _displayLinkProxy = nil;
    _configuredScreen = nil;
}

- (void)prepareDisplayLinkForTable:(UITableView *)table {
    UIScreen *screen = table.window.windowScene.screen ?: table.window.screen;
    if (!_displayLink) {
        _displayLinkProxy = [[DKVideoSwitchDisplayLinkProxy alloc] init];
        _displayLinkProxy.driver = self;
        _displayLink = [CADisplayLink displayLinkWithTarget:_displayLinkProxy selector:@selector(onTick:)];
        _displayLink.paused = YES;
        DKRefreshRateConfigureDisplayLink(_displayLink, DKRefreshRateClientDock, screen);
        _configuredScreen = screen;
        _screenFPS = DKRefreshRateHardwareMaxFPS(screen);
        if (@available(iOS 15.0, *)) {
            float lockedFPS = (float)MAX(60, DKRefreshRateTargetFPS((int)_screenFPS));
            _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(lockedFPS, lockedFPS, lockedFPS);
        }
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else if (screen && screen != _configuredScreen) {
        DKRefreshRateConfigureDisplayLink(_displayLink, DKRefreshRateClientDock, screen);
        _configuredScreen = screen;
        _screenFPS = DKRefreshRateHardwareMaxFPS(screen);
        if (@available(iOS 15.0, *)) {
            float lockedFPS = (float)MAX(60, DKRefreshRateTargetFPS((int)_screenFPS));
            _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(lockedFPS, lockedFPS, lockedFPS);
        }
    }
}

- (void)ensureAndResumeDisplayLinkForTable:(UITableView *)table {
    [self prepareDisplayLinkForTable:table];
    if (@available(iOS 15.0, *)) {
        float lockedFPS = (float)MAX(60, DKRefreshRateTargetFPS((int)_screenFPS));
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(lockedFPS, lockedFPS, lockedFPS);
    }
    _displayLink.paused = NO;
}

- (BOOL)prepareRenderServerCellsFromY:(CGFloat)startY
                                  toY:(CGFloat)destY
                         fixedXOffset:(CGFloat)offsetX
                              inTable:(UITableView *)table {
    if (!table || !table.window || table.layer.speed <= 0.0f) return NO;
    CGFloat pageH = CGRectGetHeight(table.bounds);
    if (!isfinite(pageH) || pageH < 240.0) return NO;
    // Multi-page jumps (>1 page) need dynamic cell mounting along the trajectory -> use CADisplayLink fallback.
    if (fabs(destY - startY) > pageH + 1.5) return NO;
    CGFloat contentH = table.contentSize.height;
    if (!isfinite(contentH) || contentH < pageH - 1.5) return NO;

    CGFloat inset = table.adjustedContentInset.top;
    CGFloat minTop = MIN(startY, destY) + inset;
    CGFloat maxBot = MAX(startY, destY) + inset + pageH;
    CGFloat probeTop = MAX(1.0, MIN(contentH - 1.0, minTop + 2.0));
    CGFloat probeBot = MAX(1.0, MIN(contentH - 1.0, maxBot - 2.0));
    CGFloat midX = CGRectGetMidX(table.bounds);

    NSIndexPath *topPath = [table indexPathForRowAtPoint:CGPointMake(midX, probeTop)];
    NSIndexPath *botPath = [table indexPathForRowAtPoint:CGPointMake(midX, probeBot)];
    if (!topPath || !botPath || topPath.section != botPath.section) return NO;
    if (labs(botPath.row - topPath.row) > 1) return NO;

    BOOL (^cellsMounted)(void) = ^BOOL {
        UITableViewCell *topCell = [table cellForRowAtIndexPath:topPath];
        if (!topCell || topCell.hidden || !topCell.superview) return NO;
        if (![botPath isEqual:topPath]) {
            UITableViewCell *botCell = [table cellForRowAtIndexPath:botPath];
            if (!botCell || botCell.hidden || !botCell.superview) return NO;
        }
        return YES;
    };

    if (cellsMounted()) return YES;

    // Boundary start (e.g. programmatic scrollToNextVideo): invisibly nudge model contentOffset by 1..2pt
    // toward destY to mount both cells before attaching CABasicAnimation(from: startY, to: destY).
    CGFloat dir = (destY > startY) ? 1.0 : -1.0;
    CGFloat minY = -inset;
    CGFloat maxY = MAX(minY, contentH - pageH + table.adjustedContentInset.bottom);
    CGPoint prevOffset = table.contentOffset;
    uint64_t gen = _transitionGeneration;
    const CGFloat nudges[2] = { 1.0, 2.0 };
    for (int i = 0; i < 2; i++) {
        CGFloat anchorY = MAX(minY, MIN(maxY, startY + dir * nudges[i]));
        if (fabs(anchorY - startY) <= 0.25) continue;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _internalExpectedY = anchorY;
        _internalSettingOffset = YES;
        table.contentOffset = CGPointMake(offsetX, anchorY);
        _internalSettingOffset = NO;
        [table layoutIfNeeded];
        [CATransaction commit];

        if (_transitionGeneration != gen) return NO;
        if (cellsMounted()) return YES;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _internalExpectedY = prevOffset.y;
    _internalSettingOffset = YES;
    table.contentOffset = prevOffset;
    _internalSettingOffset = NO;
    [CATransaction commit];
    return NO;
}

- (void)attachBoundsAnimationForTable:(UITableView *)table generation:(uint64_t)gen elapsed:(CFTimeInterval)elapsed {
    if (!table) return;
    CGRect bounds = table.bounds;
    CGRect fromBounds = CGRectMake(_offsetX, _startY, bounds.size.width, bounds.size.height);
    CGRect toBounds = CGRectMake(_offsetX, _destY, bounds.size.width, bounds.size.height);

    float c1x = 0.0f, c1y = 0.0f, c2x = 0.0f, c2y = 0.0f;
    DKVideoSwitchBezierControlPoints(_initialSlope, _programmaticCall ? 1 : 0, &c1x, &c1y, &c2x, &c2y);

    uint64_t token = ++_layerAnimToken;
    DKVideoSwitchAnimationProxy *proxy = [[DKVideoSwitchAnimationProxy alloc] init];
    proxy.driver = self;
    proxy.generation = gen;
    proxy.animToken = token;

    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"bounds"];
    anim.fromValue = [NSValue valueWithCGRect:fromBounds];
    anim.toValue = [NSValue valueWithCGRect:toBounds];
    anim.duration = _effectiveDur;
    if (elapsed > 0.002 && _effectiveDur > 0.01) {
        CFTimeInterval clampedElapsed = MIN(elapsed, _effectiveDur * 0.85);
        CFTimeInterval layerNow = [table.layer convertTime:CACurrentMediaTime() fromLayer:nil];
        if (isfinite(layerNow)) {
            anim.beginTime = layerNow - clampedElapsed;
        }
    }
    anim.timingFunction = [CAMediaTimingFunction functionWithControlPoints:c1x :c1y :c2x :c2y];
    anim.fillMode = kCAFillModeForwards;
    anim.removedOnCompletion = NO;
    anim.delegate = proxy;

    UIScreen *screen = table.window.windowScene.screen ?: table.window.screen;
    DKRefreshRateConfigureAnimation(anim, screen);
    [table.layer addAnimation:anim forKey:kDKVideoSwitchBoundsAnimKey];
}

- (BOOL)catchLayerAnimationForTouchWithDeltaY:(CGFloat *)outDeltaOriginY {
    UITableView *table = _tableView;
    if (!_animating || !_layerAnimating || !table) return NO;

    CGFloat oldOriginY = table.bounds.origin.y;
    CALayer *pres = table.layer.presentationLayer;
    CGFloat loY = MIN(_startY, _destY);
    CGFloat hiY = MAX(_startY, _destY);
    CGFloat liveY = oldOriginY;
    if (pres && isfinite(pres.bounds.origin.y)) {
        liveY = MAX(loY, MIN(hiY, pres.bounds.origin.y));
    } else {
        CFTimeInterval elapsed = MAX(0.0, CACurrentMediaTime() - _startTime);
        double u = (_effectiveDur > 0.0001) ? MIN(1.0, elapsed / _effectiveDur) : 1.0;
        double p = DKVideoSwitchInterpolateProgress(u, _initialSlope, _programmaticCall ? 1 : 0);
        liveY = _startY + (_destY - _startY) * p;
    }

    _transitionGeneration++;
    _layerAnimToken++;
    _layerAnimating = NO;
    _caughtByTouch = YES;
    _caughtOffsetX = _offsetX;
    [self pauseDisplayLink];
    [self updateGlobalTrackingState];

    // Keep _animating = YES across table.contentOffset write so synchronous scrollViewDidScroll:
    // does not drop the captured live media scale before the pan gesture begins.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
    _internalExpectedY = liveY;
    _internalSettingOffset = YES;
    table.contentOffset = CGPointMake(_offsetX, liveY);
    _internalSettingOffset = NO;
    _animating = NO;
    [CATransaction commit];

    if (outDeltaOriginY) *outDeltaOriginY = table.bounds.origin.y - oldOriginY;
    return YES;
}

- (void)handleTouchEndedWithoutDrag {
    if (!_caughtByTouch) return;
    _caughtByTouch = NO;
    [self updateGlobalTrackingState];

    UITableView *table = _tableView;
    if (!table || !table.window || table.dragging || table.decelerating || _animating) return;

    CGFloat currentY = table.contentOffset.y;
    if (!isfinite(currentY)) return;
    NSIndexPath *nearest = DKVideoSwitchRowAtOffset(table, currentY);
    if (!nearest || nearest.section >= table.numberOfSections
        || nearest.row >= [table numberOfRowsInSection:nearest.section]) {
        return;
    }
    CGRect rect = [table rectForRowAtIndexPath:nearest];
    if (CGRectIsEmpty(rect)) {
        return;
    }
    CGFloat inset = table.adjustedContentInset.top;
    CGFloat maxY = MAX(-inset, table.contentSize.height - CGRectGetHeight(table.bounds) + table.adjustedContentInset.bottom);
    CGFloat destY = MAX(-inset, MIN(maxY, CGRectGetMinY(rect) - inset));
    CGFloat deltaY = destY - currentY;

    if (fabs(deltaY) <= 0.5) {
        id del = _capturedDelegate ?: table.delegate;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        table.contentOffset = CGPointMake(_caughtOffsetX, destY);
        [CATransaction commit];
        if ([del respondsToSelector:@selector(scrollViewDidEndDecelerating:)]) {
            [del scrollViewDidEndDecelerating:table];
        }
        return;
    }

    double cfgSec = (double)DKCustomVideoSwitchConfiguredDuration();
    double pageH = (double)CGRectGetHeight(table.bounds);
    double effSec = DKVideoSwitchReleaseDuration(cfgSec, (double)deltaY, pageH);
    double s0 = DKVideoSwitchInitialNormalizedSlope(0.0, (double)deltaY, effSec, 1);
    [self startTransitionFromY:currentY
                           toY:destY
                  fixedXOffset:_caughtOffsetX
                     startedAt:CACurrentMediaTime()
                  effectiveDur:effSec
                  initialSlope:s0
                isProgrammatic:NO
                      delegate:(_capturedDelegate ?: table.delegate)];
}

- (void)handleLayerAnimationDidStopFinished:(BOOL)finished
                                 generation:(uint64_t)gen
                                  animToken:(uint64_t)token {
    if (!_animating || !_layerAnimating || _transitionGeneration != gen || _layerAnimToken != token) return;
    UITableView *table = _tableView;
    if (finished || !table || !table.window) {
        [self finishAtDestinationImmediately];
        return;
    }
    // Unexpected external animation removal mid-flight: cleanly finish or hand off remaining travel to CADisplayLink.
    CFTimeInterval elapsed = MAX(0.0, CACurrentMediaTime() - _startTime);
    double u = (_effectiveDur > 0.0001) ? MIN(1.0, elapsed / _effectiveDur) : 1.0;
    if (u >= 0.90) {
        [self finishAtDestinationImmediately];
        return;
    }
    double p = DKVideoSwitchInterpolateProgress(u, _initialSlope, _programmaticCall ? 1 : 0);
    CGFloat liveY = _startY + (_destY - _startY) * p;
    _layerAnimating = NO;
    _layerAnimToken++;
    [self updateGlobalTrackingState];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _internalExpectedY = liveY;
    _internalSettingOffset = YES;
    table.contentOffset = CGPointMake(_offsetX, liveY);
    _internalSettingOffset = NO;
    [CATransaction commit];
    if (_transitionGeneration != gen) return;
    _elapsed = elapsed;
    _previousWall = elapsed;
    [self ensureAndResumeDisplayLinkForTable:table];
}

- (void)cancelActiveTransitionForNewDrag:(BOOL)newDrag {
    _transitionGeneration++;
    _layerAnimToken++;
    BOOL hadLayerAnim = _layerAnimating;
    _layerAnimating = NO;
    if (newDrag) _caughtByTouch = NO;
    BOOL wasActive = _animating || hadLayerAnim || (_displayLink && !_displayLink.paused);
    [self pauseDisplayLink];
    [self updateGlobalTrackingState];
    if (!wasActive) {
        _animating = NO;
        return;
    }
    UITableView *table = _tableView;
    if (hadLayerAnim && table) {
        CALayer *pres = table.layer.presentationLayer;
        CGFloat loY = MIN(_startY, _destY);
        CGFloat hiY = MAX(_startY, _destY);
        CGFloat liveY = (pres && isfinite(pres.bounds.origin.y))
            ? MAX(loY, MIN(hiY, pres.bounds.origin.y))
            : table.contentOffset.y;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
        if (newDrag && fabs(liveY - table.contentOffset.y) > 0.5) {
            _internalExpectedY = liveY;
            _internalSettingOffset = YES;
            table.contentOffset = CGPointMake(_offsetX, liveY);
            _internalSettingOffset = NO;
        }
        _animating = NO;
        [CATransaction commit];
        return;
    }
    _animating = NO;
}

- (void)startTransitionFromY:(CGFloat)startY
                         toY:(CGFloat)destY
               fixedXOffset:(CGFloat)offsetX
                  startedAt:(CFTimeInterval)startedAt
              effectiveDur:(double)effectiveDur
              initialSlope:(double)initialSlope
             isProgrammatic:(BOOL)isProgrammatic
                   delegate:(id)delegate {
    if (_animating && _programmaticCall && isProgrammatic && fabs(destY - _destY) <= 0.5) return;
    UITableView *table = _tableView;
    if (!table) return;

    [self pauseDisplayLink];
    if (_layerAnimating) {
        _layerAnimToken++;
        _layerAnimating = NO;
        [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
    }
    _caughtByTouch = NO;

    _transitionGeneration++;
    uint64_t gen = _transitionGeneration;
    _capturedDelegate = delegate ?: table.delegate;
    _startY = startY;
    _destY = destY;
    _offsetX = offsetX;
    _displayScale = table.traitCollection.displayScale;
    _effectiveDur = effectiveDur;
    _initialSlope = initialSlope;
    _programmaticCall = isProgrammatic;
    _animating = YES;
    _elapsed = 0.0;
    _previousWall = 0.0;
    _startTime = startedAt;

    // 0.00s instant zero-animation switch: snap directly on the immediate next runloop turn after end-dragging returns.
    if (effectiveDur <= 0.0001) {
        [self updateGlobalTrackingState];
        __weak typeof(self) weakSelf = self;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            DKVideoSwitchTableDriver *driver = weakSelf;
            if (driver && driver.animating && driver->_transitionGeneration == gen) [driver finishAtDestinationImmediately];
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
        return;
    }

    // Primary engine: CoreAnimation Render-Server 120Hz bounds animation — runs in backboardd at hardware-locked
    // refresh rate, 100% immune to Douyin main-thread video decode/layout hitches across all durations (0.01s..3.00s).
    if ([self prepareRenderServerCellsFromY:startY toY:destY fixedXOffset:offsetX inTable:table]) {
        _layerAnimating = YES;
        [self updateGlobalTrackingState];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self attachBoundsAnimationForTable:table generation:gen elapsed:0.0];
        [CATransaction commit];

        // Halt UIKit's deceleration on the immediate same runloop turn before CA commits to backboardd;
        // if stopScrollingAndZooming clears table.layer animations, re-attach preserving elapsed time.
        if (!isProgrammatic) {
            __weak typeof(self) weakSelf = self;
            CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
                DKVideoSwitchTableDriver *driver = weakSelf;
                if (!driver || !driver.animating || !driver->_layerAnimating || driver.programmaticCall
                    || driver->_transitionGeneration != gen) return;
                UITableView *t = driver.tableView;
                if (!t) return;
                DKVideoSwitchStopNativeDecelerationIfNeeded(t);
                if (driver.animating && driver->_layerAnimating && driver->_transitionGeneration == gen
                    && ![t.layer animationForKey:kDKVideoSwitchBoundsAnimKey]) {
                    CFTimeInterval elapsed = MAX(0.0, CACurrentMediaTime() - driver->_startTime);
                    if (elapsed >= driver->_effectiveDur - 0.008) {
                        [driver finishAtDestinationImmediately];
                        return;
                    }
                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    [driver attachBoundsAnimationForTable:t generation:gen elapsed:elapsed];
                    [CATransaction commit];
                }
            });
            CFRunLoopWakeUp(CFRunLoopGetMain());
        }

        // Safety watchdog ensures completion even if the layer is externally paused or suppressed.
        __weak typeof(self) weakSelf = self;
        int64_t watchdogNs = (int64_t)((effectiveDur + 0.18) * (double)NSEC_PER_SEC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, watchdogNs), dispatch_get_main_queue(), ^{
            DKVideoSwitchTableDriver *driver = weakSelf;
            if (driver && driver.animating && driver->_layerAnimating && driver->_transitionGeneration == gen) {
                [driver finishAtDestinationImmediately];
            }
        });
        return;
    }

    // Fallback engine (rare >1-page multi-row jumps): hardened 120Hz CADisplayLink.
    [self updateGlobalTrackingState];
    if (!isProgrammatic) {
        __weak typeof(self) weakSelf = self;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            DKVideoSwitchTableDriver *driver = weakSelf;
            if (!driver || !driver.animating || driver.programmaticCall || driver->_transitionGeneration != gen) return;
            DKVideoSwitchStopNativeDecelerationIfNeeded(driver.tableView);
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }

    [self ensureAndResumeDisplayLinkForTable:table];
}

- (void)onTick:(CADisplayLink *)link {
    UITableView *table = _tableView;
    if (!_animating || _layerAnimating || !table || !table.window) {
        if (!_layerAnimating) {
            [self cancelActiveTransitionForNewDrag:NO];
            if (!table || !table.window) [self invalidateDisplayLink];
        }
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp, _screenFPS);
    CFTimeInterval frameStep = link.targetTimestamp - link.timestamp;
    if (!isfinite(frameStep) || frameStep < 0.002 || frameStep > 0.05) frameStep = 1.0 / _screenFPS;
    if (_elapsed == 0.0) {
        if (!_programmaticCall) DKVideoSwitchStopNativeDecelerationIfNeeded(table);
        // Anchor tick 0 to exactly one display frame so release frame 0 never leaps 2 frames ahead.
        _startTime = link.targetTimestamp - frameStep;
    }
    CFTimeInterval wall = link.targetTimestamp - _startTime;
    if (wall <= _previousWall) return;
    _elapsed = DKVideoSwitchAdvanceElapsed(_elapsed, _previousWall, wall, frameStep, _effectiveDur);
    _previousWall = wall;
    double u = _elapsed / _effectiveDur;
    if (u >= 1.0) {
        [self finishAtDestinationImmediately];
        return;
    }

    double p = DKVideoSwitchInterpolateProgress(u, _initialSlope, _programmaticCall);
    CGFloat nextY = _startY + (_destY - _startY) * p;
    if (!_programmaticCall && DKVideoSwitchAtDestination(_destY - nextY, _displayScale)) {
        [self finishAtDestinationImmediately];
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _internalExpectedY = nextY;
    _internalSettingOffset = YES;
    table.contentOffset = CGPointMake(_offsetX, nextY);
    _internalSettingOffset = NO;
    [CATransaction commit];
}

- (void)finishAtDestinationImmediately {
    UITableView *table = _tableView;
    BOOL wasAnimating = _animating;
    BOOL wasProgrammatic = _programmaticCall;
    BOOL wasLayerAnimating = _layerAnimating;
    id del = _capturedDelegate ?: table.delegate;

    uint64_t gen = ++_transitionGeneration;
    _layerAnimToken++;
    _layerAnimating = NO;
    _caughtByTouch = NO;
    [self pauseDisplayLink];
    [self updateGlobalTrackingState];

    if (!wasAnimating || !table || !table.window) {
        _animating = NO;
        if (wasLayerAnimating && table) {
            [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
        }
        return;
    }

    // Land and clear the Render-Server bounds animation in one atomic commit.
    // Only the current transition can issue the playback settlement callback.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (wasLayerAnimating) {
        [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
    }
    _internalExpectedY = _destY;
    _internalSettingOffset = YES;
    table.contentOffset = CGPointMake(_offsetX, _destY);
    _internalSettingOffset = NO;
    if (_transitionGeneration == gen) {
        _animating = NO;
    }
    [CATransaction commit];
    if (_transitionGeneration != gen) return;

    // Notify Douyin's feed/detail table controller that paging settlement finished so video playback & prefetch commit.
    if (wasProgrammatic) {
        if ([del respondsToSelector:@selector(scrollViewDidEndScrollingAnimation:)]) {
            [del scrollViewDidEndScrollingAnimation:table];
        } else if ([del respondsToSelector:@selector(scrollViewDidEndDecelerating:)]) {
            [del scrollViewDidEndDecelerating:table];
        }
    } else {
        if ([del respondsToSelector:@selector(scrollViewDidEndDecelerating:)]) {
            [del scrollViewDidEndDecelerating:table];
        }
    }
}

- (void)dealloc {
    if (_globallyTracked) {
        _globallyTracked = NO;
        int prev = gActiveTrackedDriverCount.fetch_sub(1, std::memory_order_relaxed);
        if (prev <= 1) gActiveTrackedDriverCount.store(0, std::memory_order_relaxed);
    }
    [self invalidateDisplayLink];
}

@end

static DKVideoSwitchTableDriver *DKVideoSwitchDriverForTable(UITableView *table, BOOL create) {
    if (!table || ![table isKindOfClass:UITableView.class]) return nil;
    DKVideoSwitchTableDriver *drv = objc_getAssociatedObject(table, &kDKVideoSwitchDriverKey);
    if (!drv && create) {
        drv = [[DKVideoSwitchTableDriver alloc] initWithTableView:table];
        objc_setAssociatedObject(table, &kDKVideoSwitchDriverKey, drv, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return drv;
}

BOOL DKVideoSwitchSpeedIsAnimatingTable(UIScrollView *scrollView) {
    return DKVideoSwitchDriverForTable((UITableView *)scrollView, NO).animating;
}

BOOL DKVideoSwitchSpeedIsSettlingGesture(UITableView *table) {
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, NO);
    return driver.animating && !driver.programmaticCall;
}

void DKVideoSwitchSpeedCancelForTable(UIScrollView *scrollView) {
    if (![scrollView isKindOfClass:UITableView.class]) return;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable((UITableView *)scrollView, NO);
    if (drv) {
        [drv cancelActiveTransition];
    }
}

BOOL DKVideoSwitchSpeedHandleTableTouchDown(UITableView *table, UIEvent *event, CGFloat *outDeltaOriginY) {
    if (gActiveTrackedDriverCount.load(std::memory_order_relaxed) <= 0) return NO;
    if (!NSThread.isMainThread || !table || !event || event.type != UIEventTypeTouches) return NO;
    NSSet<UITouch *> *touches = event.allTouches;
    if (touches.count > 0) {
        BOOL hasBegan = NO;
        for (UITouch *touch in touches) {
            if (touch.phase == UITouchPhaseBegan) {
                hasBegan = YES;
                break;
            }
        }
        if (!hasBegan) return NO;
    }
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, NO);
    if (!drv || !drv.layerAnimating) return NO;
    return [drv catchLayerAnimationForTouchWithDeltaY:outDeltaOriginY];
}

void DKVideoSwitchSpeedObserveWindowEvent(UIWindow *window, UIEvent *event, BOOL afterOrig) {
    if (gActiveTrackedDriverCount.load(std::memory_order_relaxed) <= 0) return;
    if (!NSThread.isMainThread || !window || !event || event.type != UIEventTypeTouches) return;
    NSSet<UITouch *> *touches = [event touchesForWindow:window];
    if (touches.count == 0) return;

    NSArray<DKVideoSwitchTableDriver *> *snapshot = gTrackedDrivers.allObjects;
    if (snapshot.count == 0) return;

    if (!afterOrig) {
        for (UITouch *touch in touches) {
            if (touch.phase != UITouchPhaseBegan) continue;
            UIView *hitView = touch.view;
            if (!hitView) continue;
            for (DKVideoSwitchTableDriver *drv in snapshot) {
                UITableView *table = drv.tableView;
                if (drv.layerAnimating && table && table.window == window && [hitView isDescendantOfView:table]) {
                    [drv catchLayerAnimationForTouchWithDeltaY:NULL];
                }
            }
        }
        return;
    }

    BOOL anyActiveTouch = NO;
    for (UITouch *touch in touches) {
        UITouchPhase phase = touch.phase;
        if (phase != UITouchPhaseEnded && phase != UITouchPhaseCancelled) {
            anyActiveTouch = YES;
            break;
        }
    }
    if (anyActiveTouch) return;

    for (DKVideoSwitchTableDriver *drv in snapshot) {
        UITableView *table = drv.tableView;
        if (drv.caughtByTouch && table && table.window == window) {
            [drv handleTouchEndedWithoutDrag];
        }
    }
}

void DKVideoSwitchSpeedHandleTableDetached(UITableView *table) {
    if (!NSThread.isMainThread || !table) return;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, NO);
    if (!drv) return;
    if (drv.animating) {
        [drv finishAtDestinationImmediately];
    } else if (drv.caughtByTouch) {
        drv.caughtByTouch = NO;
        [drv updateGlobalTrackingState];
    }
    [drv invalidateDisplayLink];
}

void DKVideoSwitchSpeedHandleBoundsSizeChange(UITableView *table) {
    if (gActiveTrackedDriverCount.load(std::memory_order_relaxed) <= 0) return;
    if (!NSThread.isMainThread || !table) return;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, NO);
    if (drv && drv.layerAnimating) {
        [drv finishAtDestinationImmediately];
    }
}

static NSIndexPath *DKVideoSwitchRowAtOffset(UITableView *table, CGFloat y) {
    CGFloat center = y + table.adjustedContentInset.top + CGRectGetHeight(table.bounds) * 0.5;
    return [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), center)];
}

static void DKVideoSwitchBeginDrag(UITableView *table) {
    DKVideoSwitchSpeedCancelForTable(table);
    if (!DKCustomVideoSwitchSpeedEnabled()) return;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, YES);
    drv.dragOrigin = DKVideoSwitchRowAtOffset(table, table.contentOffset.y);
}

static BOOL DKVideoSwitchResolveReleaseDestination(UITableView *table,
                                                    DKVideoSwitchTableDriver *drv,
                                                    CGFloat startY,
                                                    CGFloat proposedTargetY,
                                                    CGFloat offsetVelocityPtsPerSec,
                                                    CGFloat *outDestY) {
    NSIndexPath *origin = drv.dragOrigin ?: DKVideoSwitchRowAtOffset(table, startY);
    if (!origin || origin.section >= table.numberOfSections) return NO;
    NSInteger count = [table numberOfRowsInSection:origin.section];
    if (origin.row >= count) return NO;
    CGRect base = [table rectForRowAtIndexPath:origin];
    if (CGRectIsEmpty(base)) return NO;
    CGFloat inset = table.adjustedContentInset.top;
    CGFloat baseY = CGRectGetMinY(base) - inset;
    NSInteger row = DKVideoSwitchReleaseRow(origin.row, count, startY - baseY,
                                             proposedTargetY - baseY,
                                             offsetVelocityPtsPerSec, CGRectGetHeight(base));
    NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:origin.section];
    CGRect rect = [table rectForRowAtIndexPath:path];
    if (CGRectIsEmpty(rect)) return NO;
    CGFloat maxY = MAX(-inset, table.contentSize.height - CGRectGetHeight(table.bounds) + table.adjustedContentInset.bottom);
    CGFloat destY = MAX(-inset, MIN(maxY, CGRectGetMinY(rect) - inset));
    if (outDestY) *outDestY = destY;
    return YES;
}

BOOL DKVideoSwitchSpeedPreviewReleaseTargetY(UITableView *table, id delegate,
                                             CGFloat offsetVelocityPtsPerSec,
                                             CGFloat proposedTargetY, CGFloat *outDestY) {
    if (!NSThread.isMainThread || !outDestY || !DKCustomVideoSwitchSpeedEnabled()) return NO;
    if (!DKVideoSwitchIsEligiblePagingTable(table, delegate)) return NO;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, YES);
    CGFloat startY = table.contentOffset.y;
    if (!isfinite(startY)) return NO;
    if (drv.animating && !drv.programmaticCall) {
        *outDestY = startY;
        return NO;
    }
    CGFloat destY = 0.0;
    if (!DKVideoSwitchResolveReleaseDestination(table, drv, startY, proposedTargetY, offsetVelocityPtsPerSec, &destY)) {
        return NO;
    }
    *outDestY = destY;
    return fabs(destY - startY) > 0.5;
}

BOOL DKVideoSwitchSpeedInterceptRelease(UITableView *table, id delegate,
                                        CFTimeInterval releasedAt, CGFloat offsetVelocityPtsPerSec,
                                        CGPoint *targetContentOffset) {
    if (!NSThread.isMainThread || !targetContentOffset || !DKCustomVideoSwitchSpeedEnabled()) return NO;
    if (!DKVideoSwitchIsEligiblePagingTable(table, delegate)) return NO;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, YES);
    CGFloat startY = table.contentOffset.y;
    if (!isfinite(startY)) return NO;
    if (drv.animating && !drv.programmaticCall) {
        targetContentOffset->y = startY;
        return YES;
    }

    CGFloat destY = 0.0;
    if (!DKVideoSwitchResolveReleaseDestination(table, drv, startY, targetContentOffset->y, offsetVelocityPtsPerSec, &destY)) {
        return NO;
    }
    CGFloat deltaY = destY - startY;
    if (fabs(deltaY) <= 0.5) {
        targetContentOffset->y = destY;
        return NO;
    }

    double cfgSec = (double)DKCustomVideoSwitchConfiguredDuration();
    double pageH = (double)CGRectGetHeight(table.bounds);
    double effSec = DKVideoSwitchReleaseDuration(cfgSec, (double)deltaY, pageH);
    double s0 = DKVideoSwitchInitialNormalizedSlope((double)offsetVelocityPtsPerSec, (double)deltaY, effSec, 1);

    // Halt UIKit's fixed-duration deceleration cleanly at startY so our 120Hz driver owns the full trajectory.
    *targetContentOffset = CGPointMake(targetContentOffset->x, startY);
    [drv startTransitionFromY:startY
                          toY:destY
                fixedXOffset:targetContentOffset->x
                 startedAt:releasedAt
               effectiveDur:effSec
               initialSlope:s0
              isProgrammatic:NO
                    delegate:(delegate ?: table.delegate)];
    return YES;
}

#pragma mark - Settings Formatting & 0.01s Precision Editor UI

static NSString *DKFormatVideoSwitchCentiseconds(NSInteger cs) {
    long clamped = DKVideoSwitchClampCentiseconds((long)cs);
    return [NSString stringWithFormat:@"%.2f 秒", (double)clamped * 0.01];
}

static NSString *DKDescribeVideoSwitchPaceNote(NSInteger cs) {
    long clamped = DKVideoSwitchClampCentiseconds((long)cs);
    if (clamped == 0) return @"瞬时切换";
    if (clamped <= 25) return @"极速利落";
    if (clamped <= 55) return @"流畅自然";
    if (clamped <= 120) return @"舒缓过渡";
    return @"超慢速流体过渡";
}

@interface DKVideoSwitchPrecisionEditorBox : NSObject
@property (nonatomic, weak) UILabel *readoutLabel;
@property (nonatomic, weak) UISlider *slider;
@property (nonatomic, copy) void (^commitBlock)(NSInteger nextCS, BOOL reloadPage);
- (void)applyCentiseconds:(NSInteger)cs updateSlider:(BOOL)updateSlider reloadPage:(BOOL)reloadPage;
- (void)onSliderChanged:(UISlider *)sender;
- (void)onStepButtonTapped:(UIButton *)sender;
@end

@implementation DKVideoSwitchPrecisionEditorBox

- (void)applyCentiseconds:(NSInteger)cs updateSlider:(BOOL)updateSlider reloadPage:(BOOL)reloadPage {
    NSInteger clamped = (NSInteger)DKVideoSwitchClampCentiseconds((long)cs);
    if (updateSlider && self.slider) {
        self.slider.value = (float)clamped;
    }
    if (self.readoutLabel) {
        NSString *valStr = DKFormatVideoSwitchCentiseconds(clamped);
        NSString *noteStr = DKDescribeVideoSwitchPaceNote(clamped);
        NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:valStr attributes:@{
            NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:16.0 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName: UIColor.labelColor,
        }];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:[@" · " stringByAppendingString:noteStr] attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:13.0],
            NSForegroundColorAttributeName: UIColor.secondaryLabelColor,
        }]];
        self.readoutLabel.attributedText = attr;
    }
    if (self.commitBlock) {
        self.commitBlock(clamped, reloadPage);
    }
}

- (void)onSliderChanged:(UISlider *)sender {
    NSInteger next = (NSInteger)lroundf(sender.value);
    [self applyCentiseconds:next updateSlider:NO reloadPage:NO];
}

- (void)onStepButtonTapped:(UIButton *)sender {
    NSInteger delta = sender.tag;
    NSInteger cur = DKCustomVideoSwitchCentiseconds();
    NSInteger next = (NSInteger)DKVideoSwitchClampCentiseconds((long)(cur + delta));
    UISelectionFeedbackGenerator *fb = [[UISelectionFeedbackGenerator alloc] init];
    [fb selectionChanged];
    [self applyCentiseconds:next updateSlider:YES reloadPage:NO];
}

@end

static void DKPresentManualSecondsInput(AWESettingItemModel *item, UIViewController *presenter) {
    if (!presenter) return;
    NSInteger cur = DKCustomVideoSwitchCentiseconds();
    UIAlertController *inputAlert = [UIAlertController alertControllerWithTitle:@"输入切换动画耗时（秒）"
                                                                        message:@"支持 0 ~ 3 秒，精确到 0.01 秒（例如 0、0.01、0.38、1.25、3.00）。"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
    [inputAlert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = UIKeyboardTypeDecimalPad;
        tf.placeholder = @"0.00 ~ 3.00";
        tf.text = [NSString stringWithFormat:@"%.2f", (double)cur * 0.01];
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [inputAlert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [inputAlert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        NSString *raw = [inputAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        raw = [raw stringByReplacingOccurrencesOfString:@"，" withString:@"."];
        raw = [raw stringByReplacingOccurrencesOfString:@"," withString:@"."];
        if (!raw.length) return;
        NSScanner *scanner = [NSScanner scannerWithString:raw];
        double parsed = 0.0;
        if ([scanner scanDouble:&parsed] && isfinite(parsed)) {
            NSInteger nextCS = (NSInteger)DKVideoSwitchCentisecondsFromSeconds(parsed);
            [NSUserDefaults.standardUserDefaults setInteger:nextCS forKey:DKKeyCustomVideoSwitchSpeedCentiseconds];
            item.detail = DKFormatVideoSwitchCentiseconds(nextCS);
            DKSettingsReloadCurrentPage();
        }
    }]];
    DKSettingsApplyAppearance(inputAlert, presenter);
    [presenter presentViewController:inputAlert animated:YES completion:nil];
}

static void DKPresentVideoSwitchPrecisionEditor(AWESettingItemModel *item, UIViewController *presenter) {
    if (!presenter || !item.isEnable) return;
    NSInteger initialCS = DKCustomVideoSwitchCentiseconds();

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"切换视频动画速度"
                                                                   message:@"调节下滑到下一个视频或上滑回上一个视频的过渡耗时（0.00 ~ 3.00 秒，步进 0.01 秒）。"
                                                            preferredStyle:UIAlertControllerStyleAlert];

    UIViewController *contentVC = [[UIViewController alloc] init];
    contentVC.preferredContentSize = CGSizeMake(260.0, 106.0);

    UILabel *readout = [[UILabel alloc] init];
    readout.textAlignment = NSTextAlignmentCenter;
    readout.translatesAutoresizingMaskIntoConstraints = NO;
    [readout setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    [contentVC.view addSubview:readout];

    UISlider *slider = [[UISlider alloc] init];
    slider.minimumValue = (float)DK_VIDEO_SWITCH_MIN_CS;
    slider.maximumValue = (float)DK_VIDEO_SWITCH_MAX_CS;
    slider.value = (float)initialCS;
    slider.continuous = YES;
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    [contentVC.view addSubview:slider];

    UIStackView *stepRow = [[UIStackView alloc] init];
    stepRow.axis = UILayoutConstraintAxisHorizontal;
    stepRow.distribution = UIStackViewDistributionFillEqually;
    stepRow.spacing = 6.0;
    stepRow.translatesAutoresizingMaskIntoConstraints = NO;
    [contentVC.view addSubview:stepRow];

    DKVideoSwitchPrecisionEditorBox *editor = [[DKVideoSwitchPrecisionEditorBox alloc] init];
    editor.readoutLabel = readout;
    editor.slider = slider;
    __weak AWESettingItemModel *weakItem = item;
    editor.commitBlock = ^(NSInteger nextCS, BOOL reloadPage) {
        [NSUserDefaults.standardUserDefaults setInteger:nextCS forKey:DKKeyCustomVideoSwitchSpeedCentiseconds];
        weakItem.detail = DKFormatVideoSwitchCentiseconds(nextCS);
        if (reloadPage) {
            DKSettingsReloadCurrentPage();
        }
    };
    objc_setAssociatedObject(alert, &kDKVideoSwitchModalStateKey, editor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSArray<NSArray *> *steps = @[
        @[ @"-0.10", @(-10) ],
        @[ @"-0.01", @(-1) ],
        @[ @"+0.01", @(1) ],
        @[ @"+0.10", @(10) ],
    ];
    for (NSArray *spec in steps) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        [btn setTitle:spec[0] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightMedium];
        btn.backgroundColor = [UIColor.secondarySystemFillColor colorWithAlphaComponent:0.85];
        btn.layer.cornerRadius = 8.0;
        btn.layer.cornerCurve = kCACornerCurveContinuous;
        btn.tag = [spec[1] integerValue];
        [btn addTarget:editor action:@selector(onStepButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [stepRow addArrangedSubview:btn];
    }

    [slider addTarget:editor action:@selector(onSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [editor applyCentiseconds:initialCS updateSlider:YES reloadPage:NO];

    [NSLayoutConstraint activateConstraints:@[
        [readout.topAnchor constraintEqualToAnchor:contentVC.view.topAnchor constant:4.0],
        [readout.leadingAnchor constraintEqualToAnchor:contentVC.view.leadingAnchor constant:12.0],
        [readout.trailingAnchor constraintEqualToAnchor:contentVC.view.trailingAnchor constant:-12.0],
        [readout.heightAnchor constraintEqualToConstant:22.0],

        [slider.topAnchor constraintEqualToAnchor:readout.bottomAnchor constant:6.0],
        [slider.leadingAnchor constraintEqualToAnchor:contentVC.view.leadingAnchor constant:14.0],
        [slider.trailingAnchor constraintEqualToAnchor:contentVC.view.trailingAnchor constant:-14.0],
        [slider.heightAnchor constraintEqualToConstant:28.0],

        [stepRow.topAnchor constraintEqualToAnchor:slider.bottomAnchor constant:8.0],
        [stepRow.leadingAnchor constraintEqualToAnchor:contentVC.view.leadingAnchor constant:12.0],
        [stepRow.trailingAnchor constraintEqualToAnchor:contentVC.view.trailingAnchor constant:-12.0],
        [stepRow.heightAnchor constraintEqualToConstant:30.0],
    ]];

    [alert setValue:contentVC forKey:@"contentViewController"];

    __weak UIViewController *weakPresenter = presenter;
    [alert addAction:[UIAlertAction actionWithTitle:@"手动输入精确秒数" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        DKSettingsReloadCurrentPage();
        UIViewController *strongPresenter = weakPresenter;
        AWESettingItemModel *strongItem = weakItem;
        if (strongPresenter && strongItem) {
            dispatch_async(dispatch_get_main_queue(), ^{
                DKPresentManualSecondsInput(strongItem, strongPresenter);
            });
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        NSInteger finalCS = (NSInteger)lroundf(slider.value);
        [editor applyCentiseconds:finalCS updateSlider:NO reloadPage:YES];
    }]];

    UIPopoverPresentationController *pop = alert.popoverPresentationController;
    if (pop) {
        pop.sourceView = presenter.view;
        pop.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1.0, 1.0);
    }
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Programmatic Scroll & Delegate Lifecycle Hooks

static BOOL DKVideoSwitchStartProgrammatic(UITableView *table, CGPoint offset) {
    CGFloat startY = table.contentOffset.y;
    CGFloat deltaY = offset.y - startY;
    if (!isfinite(deltaY) || fabs(deltaY) <= 12.0) return NO;
    double duration = DKCustomVideoSwitchConfiguredDuration();
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, YES);
    [driver startTransitionFromY:startY
                             toY:offset.y
                    fixedXOffset:offset.x
                       startedAt:CACurrentMediaTime()
                    effectiveDur:DKVideoSwitchEffectiveDuration(duration, deltaY, CGRectGetHeight(table.bounds))
                    initialSlope:0.0
                  isProgrammatic:YES
                        delegate:table.delegate];
    return YES;
}

BOOL DKVideoSwitchSpeedInterceptOffset(UITableView *table, CGPoint offset, BOOL animated) {
    if (!NSThread.isMainThread) return NO;
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, NO);
    if (!animated) {
        if (!driver.animating || table.dragging || !isfinite(offset.y)) return NO;
        if (driver.internalSettingOffset && fabs(offset.y - driver.internalExpectedY) <= 0.5) return NO;
        if ([table respondsToSelector:@selector(inUpdating)] && [table inUpdating]) return NO;
        return fabs(offset.y - table.contentOffset.y) > 0.01;
    }
    if (driver.animating && (driver.internalSettingOffset || !driver.programmaticCall)) return YES;
    if (!DKCustomVideoSwitchSpeedEnabled() || !DKVideoSwitchIsEligiblePagingTable(table, table.delegate)) return NO;
    return DKVideoSwitchStartProgrammatic(table, offset);
}

BOOL DKVideoSwitchSpeedInterceptRow(UITableView *table, NSIndexPath *path) {
    if (!NSThread.isMainThread) return NO;
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, NO);
    if (driver.animating && (driver.internalSettingOffset || !driver.programmaticCall)) return YES;
    if (!path || !DKCustomVideoSwitchSpeedEnabled() || !DKVideoSwitchIsEligiblePagingTable(table, table.delegate)
        || path.section < 0 || path.section >= table.numberOfSections
        || path.row < 0 || path.row >= [table numberOfRowsInSection:path.section]) return NO;
    CGRect row = [table rectForRowAtIndexPath:path];
    if (CGRectIsEmpty(row)) return NO;
    CGFloat destY = CGRectGetMinY(row) - table.adjustedContentInset.top;
    return DKVideoSwitchStartProgrammatic(table, CGPointMake(table.contentOffset.x, destY));
}

%group DKVideoSwitchFeedControllerHooks

%hook AWEFeedTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.tableView) {
        DKVideoSwitchBeginDrag(self.tableView);
    }
    %orig(scrollView);
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.tableView && DKVideoSwitchSpeedIsAnimatingTable(scrollView)) return;
    %orig(scrollView);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    // Keep Douyin in coasting state while the custom driver settles the remaining distance so playback does not commit early.
    if (!decelerate && scrollView == self.tableView && DKVideoSwitchSpeedIsAnimatingTable(scrollView)) {
        %orig(scrollView, YES);
        return;
    }
    %orig(scrollView, decelerate);
}

%end

%end

%group DKVideoSwitchDetailControllerHooks

%hook AWEAwemeDetailTableViewController

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.tableView) {
        DKVideoSwitchBeginDrag(self.tableView);
    }
    %orig(scrollView);
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.tableView && DKVideoSwitchSpeedIsAnimatingTable(scrollView)) return;
    %orig(scrollView);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate && scrollView == self.tableView && DKVideoSwitchSpeedIsAnimatingTable(scrollView)) {
        %orig(scrollView, YES);
        return;
    }
    %orig(scrollView, decelerate);
}

%end

%end

%ctor {
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        DKKeyCustomVideoSwitchSpeedEnabled: @NO,
        DKKeyCustomVideoSwitchSpeedCentiseconds: @(DK_VIDEO_SWITCH_DEFAULT_CS),
    }];

    DKSettingsRegister(DKKeyCustomVideoSwitchSpeedEnabled, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(
            DKKeyCustomVideoSwitchSpeedEnabled,
            @"自定义切换视频动画速度",
            @"默认关闭。开启后可自定义下滑到下一个视频或上滑回上一个视频的过渡动画速度（最短 0.00 秒瞬时切换，最长 3.00 秒，支持 0.01 秒精细调节），松手后按剩余距离减速到位，拖动时跟随手指。");
        return DKSettingsOnChange(item, ^{
            DKVideoFeedSmoothScrollRefreshTables();
        });
    });

    DKSettingsRegister(DKKeyCustomVideoSwitchSpeedCentiseconds, ^AWESettingItemModel *{
        NSString *detail = DKFormatVideoSwitchCentiseconds(DKCustomVideoSwitchCentiseconds());
        AWESettingItemModel *item = DKMakeAction(
            DKKeyCustomVideoSwitchSpeedCentiseconds,
            @"切换视频动画速度",
            detail,
            ^(AWESettingItemModel *tappedItem, UIViewController *presenter) {
                DKPresentVideoSwitchPrecisionEditor(tappedItem, presenter);
            });
        DKSettingsWithInfo(item, @"最短可设 0.00 秒，最长可设 3.00 秒，支持滑条拖动、±0.01 秒步进微调与直接输入数字。");
        return DKSettingsWithValues(
            item,
            @[ [DKSettingsValue integerWithKey:DKKeyCustomVideoSwitchSpeedCentiseconds
                                       minimum:DK_VIDEO_SWITCH_MIN_CS
                                       maximum:DK_VIDEO_SWITCH_MAX_CS] ],
            ^NSString *(NSArray *values, __unused BOOL brief) {
                NSInteger cs = (values.firstObject == nil || values.firstObject == NSNull.null)
                    ? (NSInteger)DK_VIDEO_SWITCH_DEFAULT_CS
                    : [values.firstObject integerValue];
                return DKFormatVideoSwitchCentiseconds(cs);
            });
    });

    Class feedCls = NSClassFromString(@"AWEFeedTableViewController");
    if (feedCls
        && class_getInstanceMethod(feedCls, @selector(scrollViewWillBeginDragging:))
        && class_getInstanceMethod(feedCls, @selector(scrollViewDidEndDecelerating:))
        && class_getInstanceMethod(feedCls, @selector(scrollViewDidEndDragging:willDecelerate:))) {
        %init(DKVideoSwitchFeedControllerHooks);
    }
    Class detailCls = NSClassFromString(@"AWEAwemeDetailTableViewController");
    if (detailCls
        && class_getInstanceMethod(detailCls, @selector(scrollViewWillBeginDragging:))
        && class_getInstanceMethod(detailCls, @selector(scrollViewDidEndDecelerating:))
        && class_getInstanceMethod(detailCls, @selector(scrollViewDidEndDragging:willDecelerate:))) {
        %init(DKVideoSwitchDetailControllerHooks);
    }

    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        if (gActiveTrackedDriverCount.load(std::memory_order_relaxed) <= 0) return;
        for (DKVideoSwitchTableDriver *drv in gTrackedDrivers.allObjects) {
            if (drv.animating) {
                [drv finishAtDestinationImmediately];
            } else if (drv.caughtByTouch) {
                [drv handleTouchEndedWithoutDrag];
            }
        }
    }];
}
