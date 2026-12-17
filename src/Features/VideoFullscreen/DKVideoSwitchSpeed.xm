#import "DKVideoSwitchSpeed.h"
#import "DKVideoSwitchSpeedMath.h"
#import "DKVideoFeedTable.h"
#import "DKInteractionAnimations.h"
#import "DKRefreshRateCoordinator.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static char kDKVideoSwitchDriverKey;
static char kDKVideoSwitchMediaLayerBoxKey;
static char kDKVideoSwitchModalStateKey;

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

@interface DKVideoSwitchWeakLayerBox : NSObject
@property (nonatomic, weak) CALayer *layer;
@property (nonatomic, assign) BOOL searched;
@property (nonatomic, assign) NSUInteger subviewCountStamp;
@property (nonatomic, assign) CFTimeInterval lastMissTime;
@end

@implementation DKVideoSwitchWeakLayerBox
@end

static CALayer *DKVideoSwitchFindMediaLayerRecursive(UIView *node, Class mergeCls, Class richCls, Class storyCls, NSUInteger depth) {
    if (!node || depth > 5 || node.isHidden || node.alpha <= 0.01) return nil;
    if (richCls && [node.nextResponder isKindOfClass:richCls]) return node.layer;
    if (mergeCls && [node.nextResponder isKindOfClass:mergeCls]) return node.layer;
    if (storyCls && [node isKindOfClass:storyCls]) return node.layer;
    for (UIView *sub in node.subviews) {
        CALayer *found = DKVideoSwitchFindMediaLayerRecursive(sub, mergeCls, richCls, storyCls, depth + 1);
        if (found) return found;
    }
    return nil;
}

static CALayer *DKVideoSwitchMediaLayerForCell(UITableViewCell *cell) {
    if (!cell) return nil;
    NSUInteger subCount = cell.contentView.subviews.count;
    DKVideoSwitchWeakLayerBox *box = objc_getAssociatedObject(cell, &kDKVideoSwitchMediaLayerBoxKey);
    CFTimeInterval now = 0.0;
    if (box) {
        if (box.layer && box.layer.superlayer && !box.layer.isHidden && box.layer.opacity > 0.01f) return box.layer;
        if (box.searched && !box.layer && box.subviewCountStamp == subCount) {
            if (subCount == 0) return nil;
            now = CACurrentMediaTime();
            if (now - box.lastMissTime < 0.15) return nil;
        }
    }
    static Class mergeCls = Nil;
    static Class richCls = Nil;
    static Class storyCls = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
        richCls = NSClassFromString(@"RichContentContainerViewController");
        storyCls = NSClassFromString(@"AWEStoryContainerCollectionView");
    });
    CALayer *resolved = DKVideoSwitchFindMediaLayerRecursive(cell.contentView, mergeCls, richCls, storyCls, 0);
    if (!box) {
        box = [[DKVideoSwitchWeakLayerBox alloc] init];
        objc_setAssociatedObject(cell, &kDKVideoSwitchMediaLayerBoxKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.layer = resolved;
    box.searched = YES;
    box.subviewCountStamp = subCount;
    box.lastMissTime = resolved ? 0.0 : (now > 0.0 ? now : CACurrentMediaTime());
    return resolved;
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

#pragma mark - 120Hz Smooth Video Switch Transition Driver

@class DKVideoSwitchTableDriver;

@interface DKVideoSwitchDisplayLinkProxy : NSObject
@property (nonatomic, weak) DKVideoSwitchTableDriver *driver;
- (void)onTick:(CADisplayLink *)link;
@end

@interface DKVideoSwitchTableDriver : NSObject
@property (nonatomic, weak) UITableView *tableView;
@property (nonatomic, weak) id capturedDelegate;
@property (nonatomic, assign) BOOL animating;
@property (nonatomic, assign) BOOL programmaticCall;
@property (nonatomic, assign) BOOL internalSettingOffset;
@property (nonatomic, assign) CGFloat internalExpectedY;
@property (nonatomic, strong) NSIndexPath *dragOrigin;
- (void)applyTransitionMediaScalesForTable:(UITableView *)table;
- (void)restoreScaledMediaLayersSmoothly:(BOOL)smooth;
- (void)prepareDisplayLinkForTable:(UITableView *)table;
- (void)pauseDisplayLink;
- (void)invalidateDisplayLink;
- (void)onTick:(CADisplayLink *)link;
- (void)finishAtDestinationImmediately;
- (void)startTransitionFromY:(CGFloat)startY
                         toY:(CGFloat)destY
               fixedXOffset:(CGFloat)offsetX
             configuredDur:(double)configuredDur
              effectiveDur:(double)effectiveDur
              initialSlope:(double)initialSlope
             isProgrammatic:(BOOL)isProgrammatic
                   delegate:(id)delegate;
- (void)cancelActiveTransitionRestoringScale:(BOOL)smoothScale;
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

@implementation DKVideoSwitchTableDriver {
    CADisplayLink *_displayLink;
    DKVideoSwitchDisplayLinkProxy *_displayLinkProxy;
    __weak UIScreen *_configuredScreen;
    uint64_t _transitionGeneration;
    CFTimeInterval _startTime;
    BOOL _firstReleaseFrame;
    CGFloat _startY;
    CGFloat _destY;
    CGFloat _offsetX;
    double _configuredDur;
    double _effectiveDur;
    double _initialSlope;
    NSHashTable<CALayer *> *_scaledLayers;
}

- (instancetype)initWithTableView:(UITableView *)table {
    self = [super init];
    if (self) {
        _tableView = table;
        _scaledLayers = [NSHashTable weakObjectsHashTable];
    }
    return self;
}

- (void)applyTransitionMediaScalesForTable:(UITableView *)table {
    // When Interaction Animations are enabled, DKInteractionAnimations owns the synchronized
    // in-phase depth scale for both drag and custom-speed glide to avoid double-scaling.
    if (!table || !table.window || DKInteractionMotionEnabled()) return;
    CGFloat pageH = CGRectGetHeight(table.bounds);
    if (pageH < 240.0) return;
    CGFloat top = table.contentOffset.y + table.adjustedContentInset.top;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UITableViewCell *cell in table.visibleCells) {
        if (fabs(CGRectGetHeight(cell.frame) - pageH) > 2.0) continue;
        CALayer *mediaLayer = DKVideoSwitchMediaLayerForCell(cell);
        if (!mediaLayer) continue;
        CGFloat delta = CGRectGetMinY(cell.frame) - top;
        CGFloat s = (CGFloat)DKVideoSwitchTransitionMediaScale((double)delta, (double)pageH, _configuredDur);
        [mediaLayer removeAnimationForKey:@"dye.customSwitchScaleEase"];
        if (fabs(s - 1.0) < 0.0002) {
            mediaLayer.sublayerTransform = CATransform3DIdentity;
        } else {
            mediaLayer.sublayerTransform = CATransform3DMakeScale(s, s, 1.0);
            [_scaledLayers addObject:mediaLayer];
        }
    }
    [CATransaction commit];
}

- (void)restoreScaledMediaLayersSmoothly:(BOOL)smooth {
    if (_scaledLayers.count == 0) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CALayer *layer in _scaledLayers.allObjects) {
        if (!layer) continue;
        CGFloat priorS = layer.sublayerTransform.m11;
        [layer removeAnimationForKey:@"dye.customSwitchScaleEase"];
        layer.sublayerTransform = CATransform3DIdentity;
        if (smooth && isfinite(priorS) && priorS > 0.6 && priorS < 0.9985) {
            CABasicAnimation *ease = [CABasicAnimation animationWithKeyPath:@"sublayerTransform"];
            ease.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(priorS, priorS, 1.0)];
            ease.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            ease.duration = 0.16;
            ease.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
            [layer addAnimation:ease forKey:@"dye.customSwitchScaleEase"];
        }
    }
    [_scaledLayers removeAllObjects];
    [CATransaction commit];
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
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    } else if (screen && screen != _configuredScreen) {
        DKRefreshRateConfigureDisplayLink(_displayLink, DKRefreshRateClientDock, screen);
        _configuredScreen = screen;
    }
}

- (void)ensureAndResumeDisplayLinkForTable:(UITableView *)table {
    [self prepareDisplayLinkForTable:table];
    _displayLink.paused = NO;
}

- (void)cancelActiveTransitionRestoringScale:(BOOL)smoothScale {
    _transitionGeneration++;
    if (!_animating && (!_displayLink || _displayLink.paused)) return;
    _animating = NO;
    [self pauseDisplayLink];
    [self restoreScaledMediaLayersSmoothly:smoothScale];
}

- (void)startTransitionFromY:(CGFloat)startY
                         toY:(CGFloat)destY
               fixedXOffset:(CGFloat)offsetX
             configuredDur:(double)configuredDur
              effectiveDur:(double)effectiveDur
              initialSlope:(double)initialSlope
             isProgrammatic:(BOOL)isProgrammatic
                   delegate:(id)delegate {
    if (_animating && _programmaticCall && isProgrammatic && fabs(destY - _destY) <= 0.5) return;
    [self pauseDisplayLink];
    UITableView *table = _tableView;
    if (!table) return;

    _transitionGeneration++;
    uint64_t gen = _transitionGeneration;
    _capturedDelegate = delegate ?: table.delegate;
    _startY = startY;
    _destY = destY;
    _offsetX = offsetX;
    _configuredDur = configuredDur;
    _effectiveDur = effectiveDur;
    _initialSlope = initialSlope;
    _programmaticCall = isProgrammatic;
    _animating = YES;
    _firstReleaseFrame = !isProgrammatic;
    _startTime = CACurrentMediaTime();

    // 0.00s instant zero-animation switch: snap directly on the immediate next runloop turn after end-dragging returns.
    if (effectiveDur <= 0.0001) {
        __weak typeof(self) weakSelf = self;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            DKVideoSwitchTableDriver *driver = weakSelf;
            if (driver && driver.animating && driver->_transitionGeneration == gen) [driver finishAtDestinationImmediately];
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
        return;
    }

    // Halt UIKit's deceleration on the immediate same runloop turn before the first VSync so native
    // coasting never steals a frame or snaps ahead of our configured glide speed.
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
    if (!_animating || !table || !table.window) {
        [self cancelActiveTransitionRestoringScale:NO];
        if (!table || !table.window) [self invalidateDisplayLink];
        return;
    }
    DKRefreshRateRecordUIAnimationTimestamp(link.timestamp,
        DKRefreshRateHardwareMaxFPS(table.window.windowScene.screen ?: table.window.screen));
    if (_firstReleaseFrame) {
        _firstReleaseFrame = NO;
        CFTimeInterval frameStep = link.targetTimestamp - link.timestamp;
        if (!isfinite(frameStep) || frameStep < 0.002 || frameStep > 0.025) frameStep = 1.0 / 120.0;
        double rawElapsed = link.targetTimestamp - _startTime;
        // Preserve actual release-to-presentation elapsed time within [1.0, 2.5] frames so lift-off never stalls,
        // while clamping abnormally large stalls so the video never teleports.
        if (!isfinite(rawElapsed) || rawElapsed < frameStep) {
            _startTime = link.targetTimestamp - frameStep;
        } else if (rawElapsed > frameStep * 2.5) {
            _startTime = link.targetTimestamp - frameStep * 2.5;
        }
    }
    if (!_programmaticCall) {
        DKVideoSwitchStopNativeDecelerationIfNeeded(table);
    }
    // Only a new drag owns the offset. A tap or the releasing pan can still
    // report tracking while the page is between rows.
    double elapsed = MAX(0.0, link.targetTimestamp - _startTime);
    double u = (_effectiveDur > 0.0001) ? (elapsed / _effectiveDur) : 1.0;
    if (u >= 1.0) {
        [self finishAtDestinationImmediately];
        return;
    }

    double p = DKVideoSwitchInterpolateProgress(u, _initialSlope);
    CGFloat nextY = (CGFloat)((double)_startY + ((double)_destY - (double)_startY) * p);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _internalExpectedY = nextY;
    _internalSettingOffset = YES;
    [table setContentOffset:CGPointMake(_offsetX, nextY) animated:NO];
    _internalSettingOffset = NO;
    [CATransaction commit];

    [self applyTransitionMediaScalesForTable:table];
}

- (void)finishAtDestinationImmediately {
    UITableView *table = _tableView;
    BOOL wasAnimating = _animating;
    BOOL wasProgrammatic = _programmaticCall;
    id del = _capturedDelegate ?: table.delegate;

    _transitionGeneration++;
    [self pauseDisplayLink];

    if (!wasAnimating || !table) {
        _animating = NO;
        [self restoreScaledMediaLayersSmoothly:NO];
        return;
    }

    // Commit exact landing offset while _animating is still YES so DKInteractionAnimations
    // updates the synchronized scale cleanly to 1.000 AT arrival (zero post-arrival spring pop).
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _internalExpectedY = _destY;
    _internalSettingOffset = YES;
    [table setContentOffset:CGPointMake(_offsetX, _destY) animated:NO];
    _internalSettingOffset = NO;
    [CATransaction commit];

    _animating = NO;
    [self restoreScaledMediaLayersSmoothly:NO];
    DKInteractionFinishFeedMotionForTable(table);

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
    if (![scrollView isKindOfClass:UITableView.class]) return NO;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable((UITableView *)scrollView, NO);
    return drv != nil && drv.animating;
}

BOOL DKVideoSwitchSpeedIsSettlingGesture(UITableView *table) {
    DKVideoSwitchTableDriver *driver = DKVideoSwitchDriverForTable(table, NO);
    return driver.animating && !driver.programmaticCall;
}

void DKVideoSwitchSpeedCancelForTable(UIScrollView *scrollView) {
    if (![scrollView isKindOfClass:UITableView.class]) return;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable((UITableView *)scrollView, NO);
    if (drv) {
        [drv cancelActiveTransitionRestoringScale:YES];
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
    [drv prepareDisplayLinkForTable:table];
}

BOOL DKVideoSwitchSpeedInterceptRelease(UITableView *table, id delegate,
                                        CGFloat offsetVelocityPtsPerSec, CGPoint *targetContentOffset) {
    if (!NSThread.isMainThread || !targetContentOffset || !DKCustomVideoSwitchSpeedEnabled()) return NO;
    if (!DKVideoSwitchIsEligiblePagingTable(table, delegate)) return NO;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, YES);
    CGFloat startY = table.contentOffset.y;
    if (!isfinite(startY)) return NO;
    if (drv.animating && !drv.programmaticCall) {
        targetContentOffset->y = startY;
        return YES;
    }

    NSIndexPath *origin = drv.dragOrigin ?: DKVideoSwitchRowAtOffset(table, startY);
    if (!origin || origin.section >= table.numberOfSections) return NO;
    NSInteger count = [table numberOfRowsInSection:origin.section];
    if (origin.row >= count) return NO;
    CGRect base = [table rectForRowAtIndexPath:origin];
    if (CGRectIsEmpty(base)) return NO;
    CGFloat inset = table.adjustedContentInset.top;
    CGFloat baseY = CGRectGetMinY(base) - inset;
    NSInteger row = DKVideoSwitchReleaseRow(origin.row, count, startY - baseY,
                                             targetContentOffset->y - baseY,
                                             offsetVelocityPtsPerSec, CGRectGetHeight(base));
    NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:origin.section];
    CGRect rect = [table rectForRowAtIndexPath:path];
    if (CGRectIsEmpty(rect)) return NO;
    CGFloat maxY = MAX(-inset, table.contentSize.height - CGRectGetHeight(table.bounds) + table.adjustedContentInset.bottom);
    CGFloat destY = MAX(-inset, MIN(maxY, CGRectGetMinY(rect) - inset));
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
              configuredDur:cfgSec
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

static BOOL DKVideoSwitchShouldBlockCompetingOffset(UITableView *table, CGPoint proposedOffset) {
    if (!NSThread.isMainThread || !table) return NO;
    DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(table, NO);
    if (!drv || !drv.animating) return NO;
    if (drv.internalSettingOffset && isfinite(proposedOffset.y)
        && fabs(proposedOffset.y - drv.internalExpectedY) <= 0.5) {
        return NO;
    }
    if (table.dragging) return NO;
    if ([table respondsToSelector:@selector(inUpdating)] && [table inUpdating]) return NO;
    if (!isfinite(proposedOffset.y) || fabs(proposedOffset.y - table.contentOffset.y) <= 0.01) return NO;
    return YES;
}

%group DKVideoSwitchTableHooks

%hook UITableView

- (void)setContentOffset:(CGPoint)contentOffset {
    if (DKVideoSwitchShouldBlockCompetingOffset(self, contentOffset)) return;
    %orig(contentOffset);
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated {
    if (DKVideoSwitchShouldBlockCompetingOffset(self, contentOffset)) {
        if (!animated || !DKVideoSwitchDriverForTable(self, NO).programmaticCall) return;
    }
    if (animated && DKVideoSwitchSpeedIsAnimatingTable(self) && !DKVideoSwitchDriverForTable(self, NO).programmaticCall) return;
    if (animated && NSThread.isMainThread && DKCustomVideoSwitchSpeedEnabled()
        && DKVideoSwitchIsEligiblePagingTable(self, self.delegate)) {
        DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(self, YES);
        if (!drv.internalSettingOffset) {
            CGFloat startY = self.contentOffset.y;
            CGFloat deltaY = contentOffset.y - startY;
            if (isfinite(startY) && isfinite(contentOffset.y) && fabs(deltaY) > 12.0) {
                double cfgSec = (double)DKCustomVideoSwitchConfiguredDuration();
                double pageH = (double)CGRectGetHeight(self.bounds);
                double effSec = DKVideoSwitchEffectiveDuration(cfgSec, (double)deltaY, pageH);
                double s0 = DKVideoSwitchInitialNormalizedSlope(0.0, (double)deltaY, effSec, 0);
                [drv startTransitionFromY:startY
                                      toY:contentOffset.y
                            fixedXOffset:contentOffset.x
                          configuredDur:cfgSec
                           effectiveDur:effSec
                           initialSlope:s0
                          isProgrammatic:YES
                                delegate:self.delegate];
                return;
            }
        }
    }
    %orig(contentOffset, animated);
}

- (void)scrollToRowAtIndexPath:(NSIndexPath *)indexPath
              atScrollPosition:(UITableViewScrollPosition)scrollPosition
                      animated:(BOOL)animated {
    if (animated && DKVideoSwitchSpeedIsAnimatingTable(self) && !DKVideoSwitchDriverForTable(self, NO).programmaticCall) return;
    if (animated && indexPath && NSThread.isMainThread && DKCustomVideoSwitchSpeedEnabled()
        && DKVideoSwitchIsEligiblePagingTable(self, self.delegate)
        && indexPath.section >= 0 && indexPath.section < [self numberOfSections]
        && indexPath.row >= 0 && indexPath.row < [self numberOfRowsInSection:indexPath.section]) {
        CGRect rowRect = [self rectForRowAtIndexPath:indexPath];
        if (!CGRectIsEmpty(rowRect) && isfinite(CGRectGetMinY(rowRect))) {
            CGFloat destY = CGRectGetMinY(rowRect) - self.adjustedContentInset.top;
            CGFloat startY = self.contentOffset.y;
            CGFloat deltaY = destY - startY;
            if (fabs(deltaY) > 12.0) {
                DKVideoSwitchTableDriver *drv = DKVideoSwitchDriverForTable(self, YES);
                double cfgSec = (double)DKCustomVideoSwitchConfiguredDuration();
                double pageH = (double)CGRectGetHeight(self.bounds);
                double effSec = DKVideoSwitchEffectiveDuration(cfgSec, (double)deltaY, pageH);
                double s0 = DKVideoSwitchInitialNormalizedSlope(0.0, (double)deltaY, effSec, 0);
                [drv startTransitionFromY:startY
                                      toY:destY
                            fixedXOffset:self.contentOffset.x
                          configuredDur:cfgSec
                           effectiveDur:effSec
                           initialSlope:s0
                          isProgrammatic:YES
                                delegate:self.delegate];
                return;
            }
        }
    }
    %orig(indexPath, scrollPosition, animated);
}

%end

%end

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
            @"默认关闭。开启后可自定义下滑到下一个视频或上滑回上一个视频的过渡动画速度（最短 0.00 秒瞬时切换，最长 3.00 秒，支持 0.01 秒精细调节），按剩余距离衔接松手后的减速与景深动画。");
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

    %init(DKVideoSwitchTableHooks);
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
}
