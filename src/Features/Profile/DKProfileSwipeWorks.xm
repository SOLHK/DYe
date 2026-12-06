//
//  DKProfileSwipeWorks.xm
//  DYKiller / Dye
//
//  「左滑进入主页默认作品页」实现。
//

#import "DKProfileSwipeWorks.h"
#import "DKInstagramStyle.h"
#import "DKContentFilter.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import "DKVideoFeedTable.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static DKProfileSwipeWorksState gDKSwipeState = { 0, -10.0, -10.0, DKProfileEntrySourceUnknown, 0, 1 };
static __weak UITouch *gDKTrackTouch = nil;
static CGPoint gDKTrackOrigin = { 0.0, 0.0 };
static CGPoint gDKTrackLast = { 0.0, 0.0 };
static NSTimeInterval gDKTrackLastTime = 0.0;
static CGFloat gDKTrackVelX = 0.0;
static BOOL gDKTrackActiveLeftSwipe = NO;

static char kDKSwipeVisitHandledKey;
static NSUInteger gDKSwipeRedirectHits = 0;
static NSString *gDKSwipeLastDetail = @"none";

static id DKSwipeSafeKVC(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static BOOL DKSwipeTouchIsOnRootFeed(UIView *touchView, UIWindow *window) {
    if (!touchView || !window || window.windowLevel != UIWindowLevelNormal) return NO;
    // 排除 Dock / 顶栏 / 控件 / 进度条 / 评论与分享浮层
    for (UIView *v = touchView; v && v != window; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        if ([v isKindOfClass:UIControl.class]
            || [cls isEqualToString:@"AWENormalModeTabBar"]
            || [cls isEqualToString:@"DKInstagramDockView"]
            || [cls isEqualToString:@"AWEFeedTopBarContainer"]
            || [cls isEqualToString:@"AWEFeedProgressSlider"]
            || [cls isEqualToString:@"AWEDPlayerProgressContainerView"]
            || [cls isEqualToString:@"AWEStoryProgressContainerView"]) {
            return NO;
        }
        if ([v isKindOfClass:UITableView.class] && [cls isEqualToString:@"AWEFeedTableView"]) {
            BOOL waiting = NO;
            return DKVideoFeedTableIsSelectedRoot((UITableView *)v, &waiting);
        }
    }
    return NO;
}

void DKProfileSwipeObserveWindowEvent(UIWindow *window, UIEvent *event) {
    gDKSwipeState.enabled = DKLeftSwipeProfileDefaultWorksEnabled() ? 1 : 0;
    if (event.type != UIEventTypeTouches || !window) return;
    NSSet<UITouch *> *all = [event touchesForWindow:window];

    if (gDKTrackTouch) {
        UITouch *t = gDKTrackTouch;
        if (all.count > 1) {
            gDKTrackTouch = nil;
            gDKTrackActiveLeftSwipe = NO;
            return;
        }
        UITouchPhase ph = t.phase;
        if (ph == UITouchPhaseStationary) return;
        CGPoint cur = [t locationInView:window];
        NSTimeInterval dt = t.timestamp - gDKTrackLastTime;
        if (dt > 0.0005) {
            gDKTrackVelX = (cur.x - gDKTrackLast.x) / dt;
            gDKTrackLast = cur;
            gDKTrackLastTime = t.timestamp;
        }
        double dx = cur.x - gDKTrackOrigin.x;
        double dy = cur.y - gDKTrackOrigin.y;
        if (DKProfileSwipeIsFeedLeftSwipeGesture(dx, dy, gDKTrackVelX)) {
            gDKTrackActiveLeftSwipe = YES;
            if (gDKSwipeState.enabled) {
                DKProfileSwipeRecordFeedLeftSwipe(&gDKSwipeState, 0, CACurrentMediaTime());
            }
        }
        if (ph == UITouchPhaseEnded || ph == UITouchPhaseCancelled) {
            if (gDKTrackActiveLeftSwipe && gDKSwipeState.enabled) {
                DKProfileSwipeRecordFeedLeftSwipe(&gDKSwipeState, 0, CACurrentMediaTime());
            }
            gDKTrackTouch = nil;
            gDKTrackActiveLeftSwipe = NO;
        }
        return;
    }

    if (all.count != 1) return;
    UITouch *t = all.anyObject;
    if (t.phase != UITouchPhaseBegan || t.type != UITouchTypeDirect) return;

    // 显式拦截头像按钮/商品卡片点击，防止误用左滑令牌
    for (UIView *v = t.view; v && v != window; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        if ([cls isEqualToString:@"AWEPlayInteractionUserProfilePictureView"]
            || [cls isEqualToString:@"AWEPlayInteractionUserProfileContainerView"]) {
            DKProfileSwipeRecordNonSwipe(&gDKSwipeState, DKProfileEntrySourceAvatarTap, CACurrentMediaTime());
            return;
        }
        if ([cls rangeOfString:@"Goods" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Shop" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Product" options:NSCaseInsensitiveSearch].location != NSNotFound
            || [cls rangeOfString:@"Showcase" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            DKProfileSwipeRecordNonSwipe(&gDKSwipeState, DKProfileEntrySourceGoodsLink, CACurrentMediaTime());
            return;
        }
    }

    if (DKSwipeTouchIsOnRootFeed(t.view, window)) {
        gDKTrackTouch = t;
        gDKTrackOrigin = gDKTrackLast = [t locationInView:window];
        gDKTrackLastTime = t.timestamp;
        gDKTrackVelX = 0.0;
        gDKTrackActiveLeftSwipe = NO;
    }
}

void DKProfileSwipeMarkNonSwipeEntry(DKProfileEntrySource source) {
    DKProfileSwipeRecordNonSwipe(&gDKSwipeState, source, CACurrentMediaTime());
}

BOOL DKProfileSwipeIsActiveFeedLeftSwipe(void) {
    return gDKTrackActiveLeftSwipe;
}

#pragma mark - 路由来源解析与默认「作品」(profileTabType=0) 定位

/// 读取宿主个人主页对象上的 enterMethod / enterFrom 线索：
/// 返回 +1 = 确认左滑进入；-1 = 确认非左滑（点击头像/昵称/商品/橱窗）；0 = 未暴露明确字段。
static int DKSwipeInspectHostEnterHint(id hostObj) {
    if (!hostObj) return 0;
    NSArray<id> *candidates = @[
        hostObj,
        DKSwipeSafeKVC(hostObj, @"profileContext") ?: NSNull.null,
        DKSwipeSafeKVC(hostObj, @"context") ?: NSNull.null,
    ];
    for (id obj in candidates) {
        if (obj == NSNull.null) continue;
        for (NSString *key in @[ @"enterMethod", @"enterFrom", @"referString" ]) {
            id val = DKSwipeSafeKVC(obj, key);
            if (![val isKindOfClass:NSString.class]) continue;
            NSString *low = [(NSString *)val lowercaseString];
            if ([low containsString:@"slide_left"] || [low containsString:@"left_swipe"]
                || [low containsString:@"slide_to_profile"] || [low containsString:@"feed_slide"]) {
                return 1;
            }
            if ([low containsString:@"click_head"] || [low containsString:@"click_name"]
                || [low containsString:@"click_avatar"] || [low containsString:@"goods"]
                || [low containsString:@"shop"] || [low containsString:@"showcase"]
                || [low containsString:@"ecom"] || [low containsString:@"product"]) {
                return -1;
            }
        }
    }
    return 0;
}

static BOOL DKSwipeHelperHasWorksTab(AWEUserProfileTabHelper *helper, NSInteger *worksIndexOut) {
    if (worksIndexOut) *worksIndexOut = NSNotFound;
    if (!helper || ![helper respondsToSelector:@selector(tabArray)]) return NO;
    NSArray *tabs = [helper tabArray];
    if (![tabs isKindOfClass:NSArray.class]) return NO;
    for (NSUInteger i = 0; i < tabs.count; i++) {
        id tab = tabs[i];
        if ([tab respondsToSelector:@selector(profileTabType)]
            && [(AWEUserProfileTabModel *)tab profileTabType] == 0) {
            if (worksIndexOut) *worksIndexOut = (NSInteger)i;
            return YES;
        }
    }
    return NO;
}

static BOOL DKSwipeTrySteerTargetToWorks(id target, NSInteger worksIndex, NSString **viaOut) {
    if (!target) return NO;
    Class cls = object_getClass(target);

    // 1. 优先在默认 Tab 确定阶段写入 landingTabType / defaultLandingTabType（避免先展示橱窗再跳转）
    for (NSString *setterName in @[ @"setLandingTabType:", @"setDefaultLandingTabType:", @"setDefaultTabType:", @"setTargetTabType:" ]) {
        SEL sel = NSSelectorFromString(setterName);
        if (DKFilterMethod(cls, sel, "v", @[@"q"])) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, (NSInteger)0);
            if (viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(0)", NSStringFromClass(cls), setterName];
            return YES;
        } else if (DKFilterMethod(cls, sel, "v", @[@"i"])) {
            ((void (*)(id, SEL, int))objc_msgSend)(target, sel, 0);
            if (viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(0)", NSStringFromClass(cls), setterName];
            return YES;
        }
    }

    // 2. 次选：调用已存在且通过 ABI 校验的分页切换方法（按 tabType=0 或 worksIndex）
    for (NSString *switchName in @[ @"switchToTabWithType:", @"selectTabWithType:", @"locateToTabType:" ]) {
        SEL sel = NSSelectorFromString(switchName);
        if (DKFilterMethod(cls, sel, "v", @[@"q"])) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, (NSInteger)0);
            if (viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(0)", NSStringFromClass(cls), switchName];
            return YES;
        }
    }
    if (worksIndex != NSNotFound) {
        for (NSString *idxName in @[ @"selectTabAtIndex:", @"switchToTabAtIndex:" ]) {
            SEL sel = NSSelectorFromString(idxName);
            if (DKFilterMethod(cls, sel, "v", @[@"q"])) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, worksIndex);
                if (viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(%ld)", NSStringFromClass(cls), idxName, (long)worksIndex];
                return YES;
            }
        }
    }
    return NO;
}

static void DKSwipeApplyIfEligible(id owner, AWEUserProfileTabHelper *helper) {
    gDKSwipeState.enabled = DKLeftSwipeProfileDefaultWorksEnabled() ? 1 : 0;
    if (!gDKSwipeState.enabled || !owner) return;

    BOOL isMine = helper && [helper respondsToSelector:@selector(p_isCurrentUser)] && [helper p_isCurrentUser];
    if (!helper) {
        id ctx = DKSwipeSafeKVC(owner, @"profileContext") ?: DKSwipeSafeKVC(owner, @"context");
        if (ctx && [ctx respondsToSelector:@selector(isCurrentUser)]) {
            isMine = ((BOOL (*)(id, SEL))objc_msgSend)(ctx, @selector(isCurrentUser));
        }
    }
    NSInteger worksIdx = NSNotFound;
    BOOL hasWorks = helper ? DKSwipeHelperHasWorksTab(helper, &worksIdx) : YES;
    BOOL handled = [objc_getAssociatedObject(owner, &kDKSwipeVisitHandledKey) boolValue];
    int hostHint = DKSwipeInspectHostEnterHint(owner);

    if (!DKProfileSwipeShouldForceWorksTab(&gDKSwipeState, isMine ? 1 : 0, hasWorks ? 1 : 0,
                                           hostHint, handled ? 1 : 0, CACurrentMediaTime())) {
        return;
    }

    // 单次着陆即锁定为已处理，后续用户手动点击「商品橱窗」等 Tab 完全自由且不被拉回。
    objc_setAssociatedObject(owner, &kDKSwipeVisitHandledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSString *via = nil;
    BOOL steered = DKSwipeTrySteerTargetToWorks(owner, worksIdx, &via);
    if (!steered && helper) {
        steered = DKSwipeTrySteerTargetToWorks(helper, worksIdx, &via);
    }
    if (!steered) {
        id ctx = DKSwipeSafeKVC(owner, @"profileContext") ?: DKSwipeSafeKVC(owner, @"context");
        steered = DKSwipeTrySteerTargetToWorks(ctx, worksIdx, &via);
    }
    if (steered) {
        gDKSwipeRedirectHits++;
        gDKSwipeLastDetail = via ?: @"steered";
    } else {
        gDKSwipeLastDetail = [NSString stringWithFormat:@"eligible_no_verified_setter(%@)", NSStringFromClass(object_getClass(owner))];
    }
}

NSString *DKProfileSwipeWorksStatus(void) {
    return [NSString stringWithFormat:@"LeftSwipeWorks: enabled=%d redirects=%lu last=[%@]",
            DKLeftSwipeProfileDefaultWorksEnabled(),
            (unsigned long)gDKSwipeRedirectHits,
            gDKSwipeLastDetail];
}

#pragma mark - 轻量钩子（仅挂在已验证的个人主页编排类与昵称点击入口）

%group DKProfileSwipeNickHooks
%hook AWEPlayInteractionViewController

- (void)onAuthorLabelClicked:(id)sender {
    DKProfileSwipeMarkNonSwipeEntry(DKProfileEntrySourceNicknameTap);
    %orig;
}

%end
%end

%group DKProfileSwipeOrchestrationHooks
%hook AWEUIOrchestrationHomeComponent

- (void)p_updateTabView {
    AWEUserProfileTabHelper *helper = [self respondsToSelector:@selector(tabHelper)] ? [self tabHelper] : nil;
    DKSwipeApplyIfEligible(self, helper);
    %orig;
}

%end
%end

%group DKProfileSwipeContainerHooks
%hook AWEProfileBaseContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    DKSwipeApplyIfEligible(self, nil);
    %orig;
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    // 离开该主页实例后清除一次性着陆标记，下次再左滑进入时可重新判定。
    objc_setAssociatedObject(self, &kDKSwipeVisitHandledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%end
%end

%ctor {
    Class interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interactionCls && DKFilterMethod(interactionCls, NSSelectorFromString(@"onAuthorLabelClicked:"), "v", @[@"@"])) {
        %init(DKProfileSwipeNickHooks);
    }
    Class orchCls = NSClassFromString(@"AWEUIOrchestrationHomeComponent");
    if (orchCls && DKFilterMethod(orchCls, NSSelectorFromString(@"p_updateTabView"), "v", @[])) {
        %init(DKProfileSwipeOrchestrationHooks);
    }
    Class profCls = NSClassFromString(@"AWEProfileBaseContainerViewController");
    if (profCls && DKFilterMethod(profCls, @selector(viewWillAppear:), "v", @[@"B"])) {
        %init(DKProfileSwipeContainerHooks);
    }
}
