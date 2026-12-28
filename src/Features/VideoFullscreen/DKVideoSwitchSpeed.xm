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

static void DKVideoSwitchStopNativeDecelerationIfNeeded(UITableView *table, DKVideoSwitchTableDriver *driver);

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
    static Class detailTableCls = Nil;
    static Class feedCls = Nil;
    static Class detailCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        safeTableCls = NSClassFromString(@"AWEFeedDataSafeTableView");
        detailTableCls = NSClassFromString(@"AWEAwemeDetailTableView");
        feedCls = NSClassFromString(@"AWEFeedTableViewController");
        detailCls = NSClassFromString(@"AWEAwemeDetailTableViewController");
    });
    if (!table) return nil;
    BOOL isFeedTable = (safeTableCls && [table isKindOfClass:safeTableCls])
        || (detailTableCls && [table isKindOfClass:detailTableCls]);
    if (!isFeedTable) return nil;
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
@property (nonatomic, assign) CGFloat dragTouchDownY;
@property (nonatomic, assign) BOOL hasDragTouchDownY;
- (void)updateGlobalTrackingState;
- (void)prepareDisplayLinkForTable:(UITableView *)table;
- (void)pauseDisplayLink;
- (void)invalidateDisplayLink;
- (void)onTick:(CADisplayLink *)link;
- (void)finishAtDestinationImmediately;
- (BOOL)catchLayerAnimationForTouchWithDeltaY:(CGFloat *)outDeltaOriginY;
- (BOOL)hasActiveTouchCatch;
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
- (void)cancelActiveTransitionForNewDrag:(BOOL)newDrag;
@end

static void DKVideoSwitchStopNativeDecelerationIfNeeded(UITableView *table, DKVideoSwitchTableDriver *driver) {
    if (!table || !table.decelerating) return;
    CGPoint cur = table.contentOffset;
    BOOL prevInternal = driver ? driver.internalSettingOffset : NO;
    CGFloat prevExpected = driver ? driver.internalExpectedY : 0.0;
    if (driver) {
        driver.internalExpectedY = cur.y;
        driver.internalSettingOffset = YES;
    }
    if (@available(iOS 17.4, *)) {
        [table stopScrollingAndZooming];
    } else if ([table respondsToSelector:@selector(_stopScrollDecelerationNotify:)]) {
        [table _stopScrollDecelerationNotify:NO];
    } else if (isfinite(cur.x) && isfinite(cur.y)) {
        [table setContentOffset:cur animated:NO];
    }
    if (driver) {
        driver.internalSettingOffset = prevInternal;
        driver.internalExpectedY = prevExpected;
    }
}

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

@implementation DKVideoSwitchTableDriver {
    CADisplayLink *_displayLink;
    DKVideoSwitchDisplayLinkProxy *_displayLinkProxy;
    __weak UIScreen *_configuredScreen;
    uint64_t _transitionGeneration;
    BOOL _globallyTracked;
    CFTimeInterval _startTime;
    CFTimeInterval _elapsed;
    CFTimeInterval _caughtAtTime;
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
    BOOL needTrack = (_animating || _layerAnimating || _caughtByTouch);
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
        DKRefreshRateResetUIAnimationClock();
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
    if (_displayLink.paused) {
        DKRefreshRateResetUIAnimationClock();
        _displayLink.paused = NO;
    }
}

// Keep changing the real table offset for cell reuse, playback and scroll callbacks.
// Only interpolate the visible Y between callbacks when the whole path is mounted.
// This animation never owns completion and cannot start a second glide.
- (void)interpolateMountedRowsInTable:(UITableView *)table {
    CGFloat height = CGRectGetHeight(table.bounds);
    CGFloat currentY = table.contentOffset.y;
    if (table.layer.speed != 1.0f || fabs(_destY - currentY) > height + 0.5) return;
    if ([table respondsToSelector:@selector(inUpdating)] && table.inUpdating) return;

    CGFloat inset = table.adjustedContentInset.top;
    CGFloat top = MIN(currentY, _destY) + inset;
    CGFloat bottom = MAX(currentY, _destY) + inset + height;
    CGFloat x = CGRectGetMidX(table.bounds);
    NSIndexPath *first = [table indexPathForRowAtPoint:CGPointMake(x, top + 0.5)];
    NSIndexPath *last = [table indexPathForRowAtPoint:CGPointMake(x, bottom - 0.5)];
    if (!first || !last || first.section != last.section || labs(last.row - first.row) > 1) return;
    UITableViewCell *a = [table cellForRowAtIndexPath:first];
    UITableViewCell *b = [first isEqual:last] ? a : [table cellForRowAtIndexPath:last];
    if (a.window != table.window || b.window != table.window || a.hidden || b.hidden
        || a.alpha <= 0.01 || b.alpha <= 0.01) return;

    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"bounds.origin.y"];
    move.fromValue = @(_startY);
    move.toValue = @(_destY);
    // Initial cell mounting is synchronous. Charge it to preparation, not visible travel.
    // If a later tick acquires the layer, stay on the running display-link timeline.
    if (_elapsed == 0.0) _startTime = MAX(_startTime, CACurrentMediaTime());
    move.beginTime = [table.layer convertTime:_startTime fromLayer:nil];
    move.duration = _effectiveDur;
    float c1x = 0.33333334f, c1y = 0.60f, c2x = 0.66666669f, c2y = 1.0f;
    DKVideoSwitchBezierControlPoints(_initialSlope, &c1x, &c1y, &c2x, &c2y);
    move.timingFunction = [CAMediaTimingFunction functionWithControlPoints:c1x :c1y :c2x :c2y];
    // Keep the last frame visible until the table commits the landing.
    move.fillMode = kCAFillModeForwards;
    move.removedOnCompletion = NO;
    DKRefreshRateConfigureAnimation(move, _configuredScreen);
    [table.layer addAnimation:move forKey:kDKVideoSwitchBoundsAnimKey];
    _layerAnimating = YES;
}

- (BOOL)catchLayerAnimationForTouchWithDeltaY:(CGFloat *)outDeltaOriginY {
    UITableView *table = _tableView;
    if (!_animating || !table) return NO;

    CGFloat oldOriginY = table.bounds.origin.y;
    BOOL hadLayerAnim = _layerAnimating;
    CGFloat liveY = table.contentOffset.y;
    if (hadLayerAnim) {
        CALayer *pres = table.layer.presentationLayer;
        CGFloat loY = MIN(_startY, _destY);
        CGFloat hiY = MAX(_startY, _destY);
        if (pres && isfinite(pres.bounds.origin.y)) {
            liveY = MAX(loY, MIN(hiY, pres.bounds.origin.y));
        }
    }

    uint64_t gen = ++_transitionGeneration;
    _caughtByTouch = YES;
    _caughtAtTime = CACurrentMediaTime();
    _caughtOffsetX = _offsetX;
    _dragTouchDownY = liveY;
    _hasDragTouchDownY = isfinite(liveY);
    [self pauseDisplayLink];
    DKVideoSwitchStopNativeDecelerationIfNeeded(table, self);
    if (_transitionGeneration != gen) return NO;
    _layerAnimating = NO;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (hadLayerAnim) {
        [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
        _internalExpectedY = liveY;
        _internalSettingOffset = YES;
        table.contentOffset = CGPointMake(_offsetX, liveY);
        _internalSettingOffset = NO;
    }
    if (_transitionGeneration == gen) _animating = NO;
    [CATransaction commit];
    if (_transitionGeneration != gen) return NO;
    [self updateGlobalTrackingState];

    if (outDeltaOriginY) *outDeltaOriginY = table.bounds.origin.y - oldOriginY;
    return YES;
}

- (BOOL)hasActiveTouchCatch {
    if (!_caughtByTouch) return NO;
    UITableView *table = _tableView;
    if (!table || !table.window) {
        _caughtByTouch = NO;
        [self updateGlobalTrackingState];
        return NO;
    }
    if (!table.tracking && !table.dragging && (CACurrentMediaTime() - _caughtAtTime) > 0.65) {
        // 自愈兜底：跨窗口焦点抢占导致未收到原窗口抬手通知时，自动收敛回最近完整行，杜绝卡在半页或锁死滚动。
        [self handleTouchEndedWithoutDrag];
        return NO;
    }
    return _caughtByTouch;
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
    double slope = DKVideoSwitchResolveInitialSlope(0.0, (double)deltaY, effSec, 0);
    [self startTransitionFromY:currentY
                           toY:destY
                  fixedXOffset:_caughtOffsetX
                     startedAt:CACurrentMediaTime()
                  effectiveDur:effSec
                  initialSlope:slope
                isProgrammatic:NO
                      delegate:(_capturedDelegate ?: table.delegate)];
}

- (void)cancelActiveTransition {
    [self cancelActiveTransitionForNewDrag:NO];
}

- (void)cancelActiveTransitionForNewDrag:(BOOL)newDrag {
    uint64_t gen = ++_transitionGeneration;
    BOOL hadLayerAnim = _layerAnimating;
    _layerAnimating = NO;
    if (newDrag) _caughtByTouch = NO;
    BOOL wasActive = _animating || hadLayerAnim || (_displayLink && !_displayLink.paused);
    [self pauseDisplayLink];
    if (!wasActive) {
        _animating = NO;
        [self updateGlobalTrackingState];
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
        if (_transitionGeneration == gen) _animating = NO;
        [CATransaction commit];
        [self updateGlobalTrackingState];
        return;
    }
    _animating = NO;
    [self updateGlobalTrackingState];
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
        _layerAnimating = NO;
        [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
    }
    _caughtByTouch = NO;
    _hasDragTouchDownY = NO;

    _transitionGeneration++;
    uint64_t gen = _transitionGeneration;
    _capturedDelegate = delegate ?: table.delegate;
    _startY = startY;
    _destY = destY;
    _offsetX = offsetX;
    _displayScale = table.traitCollection.displayScale;
    _effectiveDur = effectiveDur;
    _initialSlope = isfinite(initialSlope) ? initialSlope
        : (isProgrammatic ? DK_VIDEO_SWITCH_PROGRAMMATIC_SLOPE : DK_VIDEO_SWITCH_BASE_SLOPE);
    _programmaticCall = isProgrammatic;
    _animating = YES;
    _elapsed = 0.0;
    CFTimeInterval now = CACurrentMediaTime();
    _startTime = (startedAt > 0.0 && fabs(now - startedAt) < 0.030) ? startedAt : now;

    // 0.00s instant zero-animation switch: halt native deceleration and snap directly on the next runloop turn.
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

    [self updateGlobalTrackingState];
    if (!isProgrammatic) {
        DKVideoSwitchStopNativeDecelerationIfNeeded(table, self);
        if (_transitionGeneration != gen) return;
        __weak typeof(self) weakSelf = self;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            DKVideoSwitchTableDriver *driver = weakSelf;
            if (!driver || !driver.animating || driver.programmaticCall || driver->_transitionGeneration != gen) return;
            DKVideoSwitchStopNativeDecelerationIfNeeded(driver.tableView, driver);
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }

    // 第 0 帧直连 GPU RenderServer：在松手/启动当帧即刻预挂载目标视频 Cell 并提交 bounds.origin.y 硬件动画，
    // 彻底根除滑行第 2~3 帧才首次出队实例化新视频 Cell 导致的起手顿挫！
    if (table.window && fabs(destY - startY) > 1.5) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self interpolateMountedRowsInTable:table];
        if (!_layerAnimating && _transitionGeneration == gen
            && (![table respondsToSelector:@selector(inUpdating)] || !table.inUpdating)) {
            CGFloat nudgeY = startY + (destY > startY ? 1.0 : -1.0);
            _internalExpectedY = nudgeY;
            _internalSettingOffset = YES;
            table.contentOffset = CGPointMake(offsetX, nudgeY);
            _internalSettingOffset = NO;
            // A scroll delegate can synchronously replace the page or start another glide.
            if (_transitionGeneration == gen && table.window) [table layoutIfNeeded];
            if (_transitionGeneration == gen && table.window) {
                [self interpolateMountedRowsInTable:table];
            }
        }
        [CATransaction commit];
    }

    if (_transitionGeneration == gen) [self ensureAndResumeDisplayLinkForTable:table];
}

- (void)onTick:(CADisplayLink *)link {
    UITableView *table = _tableView;
    if (!_animating || !table.window) {
        [self cancelActiveTransitionForNewDrag:NO];
        if (!table.window) [self invalidateDisplayLink];
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp, _screenFPS);
    if (!_programmaticCall && table.decelerating) {
        uint64_t gen = _transitionGeneration;
        DKVideoSwitchStopNativeDecelerationIfNeeded(table, self);
        if (_transitionGeneration != gen) return;
    }
    BOOL hasLiveLayer = _layerAnimating && [table.layer animationForKey:kDKVideoSwitchBoundsAnimKey] != nil;
    // Do not count synchronous release/row preparation as already displayed motion unless RenderServer
    // CABasicAnimation is already pinned to _startTime.
    BOOL firstFrame = (_elapsed == 0.0);
    if (firstFrame && !hasLiveLayer) _startTime = MAX(_startTime, link.timestamp);
    CFTimeInterval elapsed = link.targetTimestamp - _startTime;
    BOOL layerCoversEnd = elapsed >= _effectiveDur && hasLiveLayer;
    DKVideoSwitchFrameAction action = DKVideoSwitchFrameAtTime(link.timestamp - _startTime, elapsed,
                                                             _elapsed, _effectiveDur, layerCoversEnd);
    if (action == DKVideoSwitchFinish) {
        [self finishAtDestinationImmediately];
        return;
    }
    if (action == DKVideoSwitchWaitForDisplay) {
        // Commit the final model offset on the last display frame while the forward-filled layer
        // holds _destY, so cell layout settles one frame before scrollViewDidEndDecelerating: fires.
        if (_elapsed < _effectiveDur && fabs(_destY - table.contentOffset.y) > 0.01) {
            _elapsed = _effectiveDur;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            _internalExpectedY = _destY;
            _internalSettingOffset = YES;
            table.contentOffset = CGPointMake(_offsetX, _destY);
            _internalSettingOffset = NO;
            [CATransaction commit];
        }
        return;
    }
    if (elapsed <= _elapsed) return;

    _elapsed = elapsed;
    double progress = DKVideoSwitchSmoothProgress(elapsed, _effectiveDur, _initialSlope);
    CGFloat nextY = progress >= 1.0 ? _destY : _startY + (_destY - _startY) * progress;
    // Engage GPU RenderServer interpolation on the very frame the incoming cell mounts.
    BOOL needLayer = progress < 0.92 && !hasLiveLayer;
    if (progress < 1.0 && !needLayer
        && !DKVideoSwitchShouldSyncModelOffset((double)table.contentOffset.y, (double)nextY,
                                               (double)_startY, (double)_destY,
                                               (double)CGRectGetHeight(table.bounds),
                                               progress, hasLiveLayer ? 1 : 0, (double)_displayScale)) {
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    uint64_t gen = _transitionGeneration;
    _internalExpectedY = nextY;
    _internalSettingOffset = YES;
    table.contentOffset = CGPointMake(_offsetX, nextY);
    _internalSettingOffset = NO;
    if (needLayer && _transitionGeneration == gen && table.window) {
        [self interpolateMountedRowsInTable:table];
    }
    [CATransaction commit];
}

- (void)finishAtDestinationImmediately {
    UITableView *table = _tableView;
    BOOL wasAnimating = _animating;
    BOOL wasProgrammatic = _programmaticCall;
    id del = _capturedDelegate ?: table.delegate;

    uint64_t gen = ++_transitionGeneration;
    _caughtByTouch = NO;
    [self pauseDisplayLink];

    if (!wasAnimating || !table || !table.window) {
        _animating = NO;
        if (_layerAnimating) {
            [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
            _layerAnimating = NO;
        }
        [self updateGlobalTrackingState];
        return;
    }

    // Ensure UIKit's native deceleration is completely halted before releasing ownership so it
    // can never jump contentOffset back out on the frame after landing.
    DKVideoSwitchStopNativeDecelerationIfNeeded(table, self);
    if (_transitionGeneration != gen) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_layerAnimating) {
        [table.layer removeAnimationForKey:kDKVideoSwitchBoundsAnimKey];
        _layerAnimating = NO;
    }
    CGPoint destination = CGPointMake(_offsetX, _destY);
    if (!CGPointEqualToPoint(table.contentOffset, destination)) {
        _internalExpectedY = _destY;
        _internalSettingOffset = YES;
        table.contentOffset = destination;
        _internalSettingOffset = NO;
    }
    if (_transitionGeneration == gen) {
        _animating = NO;
    }
    [CATransaction commit];
    [self updateGlobalTrackingState];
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
    if (!drv || !drv.animating) return NO;
    return [drv catchLayerAnimationForTouchWithDeltaY:outDeltaOriginY];
}

void DKVideoSwitchSpeedObserveWindowEvent(UIWindow *window, NSSet<UITouch *> *touches, BOOL afterOrig) {
    if (gActiveTrackedDriverCount.load(std::memory_order_relaxed) <= 0) return;
    NSArray<DKVideoSwitchTableDriver *> *snapshot = gTrackedDrivers.allObjects;
    if (snapshot.count == 0) return;

    if (!afterOrig) {
        for (UITouch *touch in touches) {
            if (touch.phase != UITouchPhaseBegan) continue;
            UIView *hitView = touch.view;
            if (!hitView) continue;
            for (DKVideoSwitchTableDriver *drv in snapshot) {
                UITableView *table = drv.tableView;
                if (drv.animating && table && table.window == window && [hitView isDescendantOfView:table]) {
                    [drv catchLayerAnimationForTouchWithDeltaY:NULL];
                }
            }
        }
        return;
    }

    // 分发入口仅在最后一指离开时进入此分支；即使弹窗切走当前窗口也确保清理残留接管态。
    for (DKVideoSwitchTableDriver *drv in snapshot) {
        UITableView *table = drv.tableView;
        if (drv.caughtByTouch && table && (table.window == window || (!table.tracking && !table.dragging))) {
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
    if (drv && drv.animating) {
        [drv finishAtDestinationImmediately];
    }
}

static NSIndexPath *DKVideoSwitchRowAtOffset(UITableView *table, CGFloat y) {
    CGFloat center = y + table.adjustedContentInset.top + CGRectGetHeight(table.bounds) * 0.5;
    return [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), center)];
}

static void DKVideoSwitchBeginDrag(UITableView *table) {
    DKVideoSwitchTableDriver *existing = DKVideoSwitchDriverForTable(table, NO);
    BOOL hadCaughtY = existing && existing.hasDragTouchDownY;
    CGFloat caughtY = hadCaughtY ? existing.dragTouchDownY : 0.0;
    if (existing) [existing cancelActiveTransitionForNewDrag:YES];
    if (!DKCustomVideoSwitchSpeedEnabled()) return;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, YES);
    CGFloat curY = table.contentOffset.y;
    CGFloat touchY = (hadCaughtY && isfinite(caughtY)) ? caughtY : curY;
    drv.dragTouchDownY = touchY;
    drv.hasDragTouchDownY = isfinite(touchY);
    drv.dragOrigin = DKVideoSwitchRowAtOffset(table, touchY);
    [drv prepareDisplayLinkForTable:table];
}

static BOOL DKVideoSwitchResolveReleaseDestination(UITableView *table,
                                                    DKVideoSwitchTableDriver *drv,
                                                    CGFloat startY,
                                                    CGFloat proposedTargetY,
                                                    CGFloat offsetVelocityPtsPerSec,
                                                    CGFloat *outDestY,
                                                    BOOL *outSameRow) {
    NSIndexPath *origin = drv.dragOrigin ?: DKVideoSwitchRowAtOffset(table, startY);
    if (!origin || origin.section >= table.numberOfSections) return NO;
    NSInteger count = [table numberOfRowsInSection:origin.section];
    if (origin.row >= count) return NO;
    CGRect base = [table rectForRowAtIndexPath:origin];
    if (CGRectIsEmpty(base)) return NO;
    CGFloat inset = table.adjustedContentInset.top;
    CGFloat baseY = CGRectGetMinY(base) - inset;
    CGFloat rowH = CGRectGetHeight(base);
    CGFloat touchY = drv.hasDragTouchDownY ? drv.dragTouchDownY : baseY;

    // Detect if touch-down caught an in-flight transition straddling two adjacent rows:
    NSIndexPath *topPath = [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), touchY + inset + 2.0)];
    NSIndexPath *botPath = [table indexPathForRowAtPoint:CGPointMake(CGRectGetMidX(table.bounds), touchY + inset + MAX(4.0, CGRectGetHeight(table.bounds) - 2.0))];
    NSInteger row = origin.row;
    BOOL wasStraddling = (topPath && botPath && topPath.section == origin.section && botPath.section == origin.section
                          && botPath.row == topPath.row + 1);
    if (wasStraddling) {
        CGRect topRect = [table rectForRowAtIndexPath:topPath];
        CGFloat topMinY = CGRectGetMinY(topRect) - inset;
        CGFloat effH = CGRectGetHeight(topRect) > 1.0 ? CGRectGetHeight(topRect) : rowH;
        if (touchY > topMinY + 2.0 && touchY < topMinY + effH - 2.0) {
            row = (NSInteger)DKVideoSwitchResolveStraddlingRow(
                (long)topPath.row, (long)count, (double)topMinY, (double)effH,
                (double)touchY, (double)startY, (double)offsetVelocityPtsPerSec);
        } else {
            wasStraddling = NO;
        }
    }
    if (!wasStraddling) {
        row = (NSInteger)DKVideoSwitchReleaseRow((long)origin.row, (long)count, (double)(startY - baseY),
                                                 (double)(proposedTargetY - baseY),
                                                 (double)offsetVelocityPtsPerSec, (double)rowH);
    }
    NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:origin.section];
    CGRect rect = [table rectForRowAtIndexPath:path];
    if (CGRectIsEmpty(rect)) return NO;
    CGFloat maxY = MAX(-inset, table.contentSize.height - CGRectGetHeight(table.bounds) + table.adjustedContentInset.bottom);
    CGFloat destY = MAX(-inset, MIN(maxY, CGRectGetMinY(rect) - inset));
    if (outDestY) *outDestY = destY;
    if (outSameRow) *outSameRow = (!wasStraddling && row == origin.row);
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
    if (!DKVideoSwitchResolveReleaseDestination(table, drv, startY, proposedTargetY, offsetVelocityPtsPerSec, &destY, NULL)) {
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
    BOOL sameRow = NO;
    if (!DKVideoSwitchResolveReleaseDestination(table, drv, startY, targetContentOffset->y, offsetVelocityPtsPerSec, &destY, &sameRow)) {
        return NO;
    }
    CGFloat deltaY = destY - startY;
    if (fabs(deltaY) <= 0.5) {
        targetContentOffset->y = destY;
        return NO;
    }

    double cfgSec = (double)DKCustomVideoSwitchConfiguredDuration();
    double pageH = (double)CGRectGetHeight(table.bounds);
    double effSec = sameRow
        ? DKVideoSwitchCancelReturnDuration(cfgSec, (double)deltaY, pageH)
        : DKVideoSwitchReleaseDuration(cfgSec, (double)deltaY, pageH);
    double slope = DKVideoSwitchResolveInitialSlope((double)offsetVelocityPtsPerSec, (double)deltaY, effSec, 0);

    // Halt UIKit's fixed-duration deceleration cleanly at startY so our 120Hz driver owns the full trajectory.
    *targetContentOffset = CGPointMake(targetContentOffset->x, startY);
    [drv startTransitionFromY:startY
                          toY:destY
                fixedXOffset:targetContentOffset->x
                 startedAt:releasedAt
               effectiveDur:effSec
               initialSlope:slope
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
                                                                   message:@"设置匀速滑过一整页的耗时（0.00 ~ 3.00 秒，步进 0.01 秒）。松手后只计算剩余距离。"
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
    double effDur = DKVideoSwitchReleaseDuration(duration, deltaY, CGRectGetHeight(table.bounds));
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, YES);
    [driver startTransitionFromY:startY
                             toY:offset.y
                    fixedXOffset:offset.x
                       startedAt:CACurrentMediaTime()
                    effectiveDur:effDur
                    initialSlope:DKVideoSwitchResolveInitialSlope(0.0, (double)deltaY, effDur, 1)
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
    if ([driver hasActiveTouchCatch] || (driver.animating && (driver.internalSettingOffset || !driver.programmaticCall))) return YES;
    if (!DKCustomVideoSwitchSpeedEnabled() || !DKVideoSwitchIsEligiblePagingTable(table, table.delegate)) return NO;
    return DKVideoSwitchStartProgrammatic(table, offset);
}

BOOL DKVideoSwitchSpeedInterceptRow(UITableView *table, NSIndexPath *path) {
    if (!NSThread.isMainThread) return NO;
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, NO);
    if ([driver hasActiveTouchCatch] || (driver.animating && (driver.internalSettingOffset || !driver.programmaticCall))) return YES;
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
    // Immediately kill UIKit's native deceleration once the custom 120Hz driver owns the glide,
    // and report decelerate=YES so Douyin stays in coasting state until finishAtDestinationImmediately lands.
    if (scrollView == self.tableView && DKVideoSwitchSpeedIsAnimatingTable(scrollView)) {
        DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(self.tableView, NO);
        DKVideoSwitchStopNativeDecelerationIfNeeded(self.tableView, drv);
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
    if (scrollView == self.tableView && DKVideoSwitchSpeedIsAnimatingTable(scrollView)) {
        DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(self.tableView, NO);
        DKVideoSwitchStopNativeDecelerationIfNeeded(self.tableView, drv);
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
            @"默认关闭。开启后可自定义下滑到下一个视频或上滑回上一个视频的过渡动画速度（最短 0.00 秒瞬时切换，最长 3.00 秒，支持 0.01 秒精细调节），拖动时跟随手指，松手后按设定的整页耗时匀速滑过剩余距离。");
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
