#import "DKPlaybackSession.h"
#import "DKSmartPlayback.h"
#import "DKPlaybackOverlay.h"
#import "DKContentFilter.h"
#import "DKVideoQualityRuntime.h"
#import <objc/runtime.h>
#import <objc/message.h>

// The host owns hit zones, drag thresholds, haptics and the decision to lock.
%group DKPBCorePress
%hook AWEDSpeedCoreContainer
- (void)handleLongPressFastSpeedStart:(id)gesture {
    DKPBPressBegan(self);
    %orig;
    DKPBPressApplied(self);
}
- (double)longPressFastSpeedValue { return DKPBPressValue(self, %orig); }
- (void)handleLongPressFastSpeedEnd:(CGPoint)point {
    %orig;
    id lock = DKFilterObject(self, @selector(lockSpeedContainer));
    DKPBPressEnded(self, DKFilterBool(lock, @selector(isLockSpeed)));
}
%end
%end

%group DKPBClassicPress
%hook AWEPlayInteractionSpeedController
- (void)handleLongPressFastSpeedStart:(CGPoint)point {
    DKPBPressBegan(self);
    %orig;
    DKPBPressApplied(self);
}
- (double)longPressFastSpeedValue { return DKPBPressValue(self, %orig); }
- (void)handleLongPressFastSpeedEnd:(CGPoint)point {
    %orig;
    DKPBPressEnded(self, DKFilterBool(self, @selector(isLockSpeed)));
}
- (void)setIsLockSpeed:(BOOL)lock { %orig; DKPBLockChanged(self, lock); }
%end
%end

%group DKPBPurePress
%hook AFDPureModePageLongPressFastSpeedController
- (void)handleLongPressFastSpeedStart:(CGPoint)point {
    DKPBPressBegan(self);
    %orig;
    DKPBPressApplied(self);
}
- (double)longPressFastSpeedValue { return DKPBPressValue(self, %orig); }
- (void)handleLongPressFastSpeedEnd:(CGPoint)point {
    %orig;
    DKPBPressEnded(self, DKPBCurrentSession(nil, NO).locked);
}
%end
%end

%group DKPBLock
%hook AWEDSpeedLockSpeedContainer
- (void)setIsLockSpeed:(BOOL)lock { %orig; DKPBLockChanged(self, lock); }
%end
%end

%group DKPBLockID
%hook AFDSpeedManager
- (void)setIsLockedSpeedAwemeID:(id)key {
    id old = DKFilterObject(self, @selector(isLockedSpeedAwemeID));
    %orig;
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (s.pressOwner && ([s.workID isEqual:key] || [s.workID isEqual:old]))
        DKPBLockChanged(s.pressOwner, [s.workID isEqual:key]);
}
%end
%end

static NSString *DKPBHint(NSString *text, DKPlaybackSession *s) {
    if (![text isKindOfClass:NSString.class] || !(s.pressing || s.locked)) return text;
    static NSRegularExpression *numbers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        numbers = [NSRegularExpression regularExpressionWithPattern:@"(?:\\d+(?:\\.\\d+)?|两|二)\\s*(?:倍速?|[xX×])" options:0 error:NULL];
    });
    NSString *replacement = s.confirmed > 0 ? [DKPBRateText(s.confirmed) stringByAppendingString:@" 倍速"] :
        (s.failure ? @"倍速（未验证）" : @"倍速（核验中）");
    if ([text isEqual:@"2"] || [text isEqual:@"2.0"]) return s.confirmed > 0 ? DKPBRateText(s.confirmed) : @"…";
    return [numbers stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:replacement];
}

static char kOriginalHint, kAppliedHint;
static __weak UIView *gRateBadge;
static __weak UIView *gRateSegment;
static void DKPBUpdateLabel(UILabel *label, DKPlaybackSession *s) {
    if (![label isKindOfClass:UILabel.class]) return;
    NSString *old = objc_getAssociatedObject(label, &kOriginalHint);
    NSString *written = objc_getAssociatedObject(label, &kAppliedHint);
    NSString *source = [label.text isEqual:written] ? old : label.text;
    NSString *text = DKPBHint(source, s);
    if (![text isEqual:label.text] && text) {
        label.text = text;
        [label invalidateIntrinsicContentSize];
    }
    BOOL changed = text && ![text isEqual:source];
    objc_setAssociatedObject(label, &kOriginalHint, changed ? source : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(label, &kAppliedHint, changed ? text : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

void DKPBUpdateSpeedView(AFDFastSpeedView *view) {
    if (!view || !NSThread.isMainThread) return;
    if (![DKSmartPlaybackEngine shared].isEnabled &&
        !objc_getAssociatedObject(view.bottomTextView, &kAppliedHint) &&
        !objc_getAssociatedObject(view.bottomSpeedTextView, &kAppliedHint)) return;
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (s && view.window != s.leaf.viewIfLoaded.window) s = nil;
    if (s.pressing || s.locked) s.speedView = view;
    DKPBUpdateLabel(view.bottomTextView, s);
    DKPBUpdateLabel(view.bottomSpeedTextView, s);
    DKPBUpdateLabel(DKFilterObject(view, @selector(foldableBackgroundLeftText)), s);
}

%group DKPBHintUpdates
%hook AFDFastSpeedView
- (void)updateSpeedLockBottomWithText:(id)text Type:(NSInteger)type { %orig; DKPBUpdateSpeedView(self); }
- (void)updateSpeedImageViewHidden:(BOOL)hidden tips:(id)tips { %orig; DKPBUpdateSpeedView(self); }
- (void)showAndPlayAnimationOnView:(id)view speed:(double)rate type:(NSInteger)type {
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if ((s.pressing || s.locked) && s.confirmed > 0) rate = s.confirmed;
    %orig(view, rate, type);
    DKPBUpdateSpeedView(self);
}
%end
%end

%group DKPBPortraitToast
%hook AWEDSpeedPortraitContainer
- (void)showToastWithText:(id)text { %orig(DKPBHint(text, DKPBCurrentSession(nil, NO))); }
%end
%end
%group DKPBClassicToast
%hook AWEPlayInteractionSpeedController
- (void)showToastWithText:(id)text { %orig(DKPBHint(text, DKPBCurrentSession(nil, NO))); }
%end
%end

// Match the numeric labels the host actually installed. Do not invent a native
// index for a custom rate or let an out-of-range index reach the host.
static void DKPBCollectButtons(UIView *root, NSMutableArray<UIButton *> *buttons) {
    for (UIView *child in root.subviews) {
        if ([child isKindOfClass:UIButton.class]) [buttons addObject:(UIButton *)child];
        else DKPBCollectButtons(child, buttons);
    }
}

static double DKPBButtonRate(UIButton *button) {
    NSString *label = button.currentTitle ?: button.titleLabel.text;
    if ([label isEqual:@"正常"] || [label isEqual:@"原速"]) return 1;
    return DKPBParseSpeed([label stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"xX×倍速 "]]);
}

void DKPBRefreshBadges(DKPlaybackSession *session) {
    if (!session || !(session.requested > 0)) return;
    UIView *badge = gRateBadge, *segment = gRateSegment;
    if (badge.window && badge.window == session.leaf.viewIfLoaded.window &&
        DKFilterMethod(object_getClass(badge), @selector(changeSpeed:), "v", @[@"d"]) && session.confirmed > 0) {
        ((void (*)(id, SEL, double))objc_msgSend)(badge, @selector(changeSpeed:), session.confirmed);
    }
    if (!segment.window || segment.window != session.leaf.viewIfLoaded.window) return;
    NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
    DKPBCollectButtons(segment, buttons);
    for (UIButton *button in buttons) {
        double value = DKPBButtonRate(button);
        if (isfinite(value)) button.selected = session.confirmed > 0 && fabs(value - session.confirmed) < 0.005;
    }
}

%group DKPBMenuSelection
%hook AWEModernLongPressPanelSpeedSegmentView
- (void)setDefaultSelectIndex:(NSInteger)index {
    %orig;
    gRateSegment = (UIView *)self;
    DKPBRefreshBadges(DKPBCurrentSession(nil, NO));
}
- (void)didMoveToWindow {
    %orig;
    UIView *v = (UIView *)self;
    if (v.window) { gRateSegment = v; DKPBRefreshBadges(DKPBCurrentSession(nil, NO)); }
}
%end
%end

%group DKPBNativeRateSelection
%hook AWELongPressPanelSpeedViewModel
- (void)speedControlModelClick:(double)rate {
    %orig;
    DKPBUserSelectedNativeRate(rate);
}
%end
%end

%group DKPBRateBadge
%hook AFDRoundSpeedButton
- (id)mapSpeed:(double)rate {
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    gRateBadge = (UIView *)self;
    if (s && s.requested > 0) return s.confirmed > 0 ? [DKPBRateText(s.confirmed) stringByAppendingString:@"x"] : (s.failure ? @"未验证" : @"核验中");
    return %orig;
}
%end
%end

static BOOL DKPBPressABI(Class cls, NSString *startType) {
    return DKFilterMethod(cls, @selector(handleLongPressFastSpeedStart:), "v", @[startType])
        && DKFilterMethod(cls, @selector(handleLongPressFastSpeedEnd:), "v", @[@"{CGPoint=dd}"])
        && DKFilterMethod(cls, @selector(longPressFastSpeedValue), "d", @[]);
}

%ctor {
    Class segment = NSClassFromString(@"AWEModernLongPressPanelSpeedSegmentView");
    if ([segment isSubclassOfClass:UIView.class] && DKFilterMethod(segment, @selector(setDefaultSelectIndex:), "v", @[@"q"])) {
        %init(DKPBMenuSelection);
    }
    if (DKFilterMethod(NSClassFromString(@"AWELongPressPanelSpeedViewModel"), @selector(speedControlModelClick:), "v", @[@"d"])) {
        %init(DKPBNativeRateSelection);
    }
    Class classic = NSClassFromString(@"AWEPlayInteractionSpeedController");
    Class fast = NSClassFromString(@"AFDFastSpeedView");
    if (DKPBPressABI(NSClassFromString(@"AWEDSpeedCoreContainer"), @"@")) { %init(DKPBCorePress); }
    if (DKPBPressABI(classic, @"{CGPoint=dd}") && DKFilterMethod(classic, @selector(setIsLockSpeed:), "v", @[@"B"])) {
        %init(DKPBClassicPress);
    }
    if (DKPBPressABI(NSClassFromString(@"AFDPureModePageLongPressFastSpeedController"), @"{CGPoint=dd}")) { %init(DKPBPurePress); }
    if (DKFilterMethod(NSClassFromString(@"AWEDSpeedLockSpeedContainer"), @selector(setIsLockSpeed:), "v", @[@"B"])) { %init(DKPBLock); }
    if (DKFilterMethod(NSClassFromString(@"AFDSpeedManager"), @selector(setIsLockedSpeedAwemeID:), "v", @[@"@"])) { %init(DKPBLockID); }
    if (DKFilterMethod(fast, @selector(updateSpeedLockBottomWithText:Type:), "v", @[@"@", @"q"])
        && DKFilterMethod(fast, @selector(updateSpeedImageViewHidden:tips:), "v", @[@"B", @"@"])
        && DKFilterMethod(fast, @selector(showAndPlayAnimationOnView:speed:type:), "v", @[@"@", @"d", @"q"])) { %init(DKPBHintUpdates); }
    if (DKFilterMethod(NSClassFromString(@"AWEDSpeedPortraitContainer"), @selector(showToastWithText:), "v", @[@"@"])) { %init(DKPBPortraitToast); }
    if (DKFilterMethod(classic, @selector(showToastWithText:), "v", @[@"@"])) { %init(DKPBClassicToast); }
    if (DKFilterMethod(NSClassFromString(@"AFDRoundSpeedButton"), @selector(mapSpeed:), "@", @[@"d"])) { %init(DKPBRateBadge); }
}
