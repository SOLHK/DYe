#import "DKPlaybackSession.h"
#import "DKSmartPlayback.h"
#import "DKPlaybackOverlay.h"
#import "DKContentFilter.h"
#import "DKVideoQualityRuntime.h"
#import <objc/runtime.h>
#import <objc/message.h>

// Native gesture routing and scoped rate priority follow DY778Playback.m
// (JiJiang778, MIT, see THIRD_PARTY_NOTICES.md). Keep the host recognizer,
// including its left/right activation zones and forwarding to the core.
static void DKPBInstallGesture(Class cls, SEL sel) {
    if (!DKFilterMethod(cls, sel, "v", @[@"@"])) return;
    Method m = class_getInstanceMethod(cls, sel);
    IMP original = method_getImplementation(m);
    IMP hook = imp_implementationWithBlock(^(id source, id gesture) {
        DKPBHandleGesture(source, sel, gesture, original);
    });
    class_replaceMethod(cls, sel, hook, method_getTypeEncoding(m));
}

static void DKPBInstallPressCleanup(Class cls, SEL sel, BOOL hasData) {
    if (!DKFilterMethod(cls, sel, "v", hasData ? @[@"@"] : @[])) return;
    Method m = class_getInstanceMethod(cls, sel);
    IMP original = method_getImplementation(m);
    IMP hook;
    if (hasData) {
        hook = imp_implementationWithBlock(^(id owner, id data) {
            DKPBPressOwnerLeaving(owner, data);
            ((void (*)(id, SEL, id))original)(owner, sel, data);
        });
    } else {
        hook = imp_implementationWithBlock(^(id owner) {
            DKPBPressOwnerLeaving(owner, nil);
            ((void (*)(id, SEL))original)(owner, sel);
        });
    }
    class_replaceMethod(cls, sel, hook, method_getTypeEncoding(m));
}

static void DKPBInstallValue(Class cls, SEL sel) {
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) return;
    IMP original = method_getImplementation(m);
    IMP hook;
    if (DKFilterMethod(cls, sel, "d", @[])) {
        hook = imp_implementationWithBlock(^double(id owner) {
            return DKPBPressValue(owner, sel, ((double (*)(id, SEL))original)(owner, sel));
        });
    } else if (DKFilterMethod(cls, sel, "f", @[])) {
        hook = imp_implementationWithBlock(^float(id owner) {
            return (float)DKPBPressValue(owner, sel, ((float (*)(id, SEL))original)(owner, sel));
        });
    } else return;
    class_replaceMethod(cls, sel, hook, method_getTypeEncoding(m));
}

static void DKPBInstallLock(Class cls) {
    SEL sel = @selector(setIsLockSpeed:);
    if (!DKFilterMethod(cls, sel, "v", @[@"B"]) && !DKFilterMethod(cls, sel, "v", @[@"c"])) return;
    Method m = class_getInstanceMethod(cls, sel);
    IMP original = method_getImplementation(m);
    IMP hook = imp_implementationWithBlock(^(id owner, BOOL lock) {
        ((void (*)(id, SEL, BOOL))original)(owner, sel, lock);
        DKPBLockChanged(owner, lock);
    });
    class_replaceMethod(cls, sel, hook, method_getTypeEncoding(m));
}

%group DKPBLockID
%hook AFDSpeedManager
- (void)setIsLockedSpeedAwemeID:(id)key {
    id old = DKFilterObject(self, @selector(isLockedSpeedAwemeID));
    %orig;
    if (!NSThread.isMainThread) return;
    DKPlaybackSession *s = DKPBCurrentSession(nil, NO);
    if (s.speedManager == self && ([s.workID isEqual:key] || [s.workID isEqual:old]))
        DKPBLockChanged(s.pressOwner, [s.workID isEqual:key]);
}
%end
%end

%group DKPBPureExit
%hook AFDPureModePageViewController
- (void)viewWillDisappear:(BOOL)animated {
    DKPBPressOwnerLeaving(self, nil);
    %orig;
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
    // Release DYe priority before the native menu sends its first setter.
    DKPBUserSelectedNativeRate(self, rate);
    %orig;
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
    Class core = NSClassFromString(@"AWEDSpeedCoreContainer");
    Class pure = NSClassFromString(@"AFDPureModePageLongPressFastSpeedController");
    Class lock = NSClassFromString(@"AWEDSpeedLockSpeedContainer");
    Class provider = NSClassFromString(@"AWEDPlayerSpeedController");
    Class owners[] = {core, provider, classic, pure};
    for (Class owner : owners) {
        DKPBInstallPressCleanup(owner, @selector(setData:), YES);
        DKPBInstallPressCleanup(owner, @selector(reset), NO);
        DKPBInstallPressCleanup(owner, @selector(viewWillDisappear), NO);
    }
    DKPBInstallGesture(provider, @selector(handleLongPressFastSpeed:));
    DKPBInstallGesture(core, @selector(handleFastSpeed:));
    DKPBInstallGesture(classic, @selector(handleLongPressFastSpeed:));
    DKPBInstallGesture(classic, @selector(handleFastSpeed:));
    DKPBInstallGesture(pure, @selector(handleLongPressFastSpeed:));
    DKPBInstallValue(NSClassFromString(@"AWEDSpeedBasicConfig"), @selector(longPressSpeed));
    DKPBInstallValue(object_getClass(NSClassFromString(@"AFDLongPressFastSpeedHelper")), @selector(longPressFastSpeedValue));
    DKPBInstallValue(core, @selector(longPressFastSpeedValue));
    DKPBInstallValue(classic, @selector(longPressFastSpeedValue));
    DKPBInstallValue(pure, @selector(longPressFastSpeedValue));
    DKPBInstallValue(NSClassFromString(@"AWEDSpeedPortraitContainer"), @selector(longPressSpeedValue));
    DKPBInstallValue(lock, @selector(longPressSpeedValue));
    DKPBInstallLock(classic);
    DKPBInstallLock(lock);
    if (DKFilterMethod(NSClassFromString(@"AFDPureModePageViewController"), @selector(viewWillDisappear:), "v", @[@"B"])) {
        %init(DKPBPureExit);
    }
    if (DKFilterMethod(NSClassFromString(@"AFDSpeedManager"), @selector(setIsLockedSpeedAwemeID:), "v", @[@"@"])) { %init(DKPBLockID); }
    if (DKFilterMethod(fast, @selector(updateSpeedLockBottomWithText:Type:), "v", @[@"@", @"q"])
        && DKFilterMethod(fast, @selector(updateSpeedImageViewHidden:tips:), "v", @[@"B", @"@"])
        && DKFilterMethod(fast, @selector(showAndPlayAnimationOnView:speed:type:), "v", @[@"@", @"d", @"q"])) { %init(DKPBHintUpdates); }
    if (DKFilterMethod(NSClassFromString(@"AWEDSpeedPortraitContainer"), @selector(showToastWithText:), "v", @[@"@"])) { %init(DKPBPortraitToast); }
    if (DKFilterMethod(classic, @selector(showToastWithText:), "v", @[@"@"])) { %init(DKPBClassicToast); }
    if (DKFilterMethod(NSClassFromString(@"AFDRoundSpeedButton"), @selector(mapSpeed:), "@", @[@"d"])) { %init(DKPBRateBadge); }
}
