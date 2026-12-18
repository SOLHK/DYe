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

@interface AWEUserDetailViewControllerV2 : UIViewController
@end

@interface AWERLTabListViewController : UIViewController
@end

@interface AWERLPageViewController : UIViewController
@end

@interface DKSwipeDetailTabComponent : NSObject
- (AWEUserProfileTabHelper *)tabHelper;
- (void)p_updateTabView;
@end

static DKProfileSwipeWorksState gDKSwipeState = { 0, -10.0, -10.0, DKProfileEntrySourceUnknown, 0, 1 };
static __weak UITouch *gDKTrackTouch = nil;
static CGPoint gDKTrackOrigin = { 0.0, 0.0 };
static CGPoint gDKTrackLast = { 0.0, 0.0 };
static NSTimeInterval gDKTrackLastTime = 0.0;
static CGFloat gDKTrackVelX = 0.0;
static BOOL gDKTrackActiveLeftSwipe = NO;
static BOOL gDKTrackOnVideoFeed = NO;
static BOOL gDKTrackInsideProfilePager = NO;
static __weak UIViewController *gDKTrackProfileOwnerVC = nil;
static DKProfileEntrySource gDKTrackPendingTapSource = DKProfileEntrySourceUnknown;

static char kDKSwipeVisitHandledKey;
static char kDKSwipeVisitDecisionKey;
static char kDKSwipeManualTabSwitchKey;
static NSUInteger gDKSwipeRedirectHits = 0;
static NSString *gDKSwipeLastDetail = @"none";

static id DKSwipeSafeKVC(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static BOOL DKSwipeIsAuthorDetailVC(id candidate) {
    if (![candidate isKindOfClass:UIViewController.class]) return NO;
    return [NSStringFromClass([candidate class]) containsString:@"AWEUserDetailViewController"];
}

static BOOL DKSwipeIsAnyProfileVC(id candidate) {
    if (![candidate isKindOfClass:UIViewController.class]) return NO;
    NSString *cls = NSStringFromClass([candidate class]);
    return [cls containsString:@"AWEUserDetailViewController"]
        || [cls containsString:@"AWEUserHomeViewController"];
}

static UIViewController *DKSwipeOwningAuthorDetailVCForResponder(UIResponder *start) {
    for (UIResponder *r = start; r; r = r.nextResponder) {
        if (DKSwipeIsAuthorDetailVC(r)) return (UIViewController *)r;
        if ([r isKindOfClass:UIViewController.class]) {
            for (UIViewController *p = ((UIViewController *)r).parentViewController; p; p = p.parentViewController) {
                if (DKSwipeIsAuthorDetailVC(p)) return p;
            }
        }
    }
    return nil;
}

static void DKSwipeMarkManualTabSwitchOnDetailVC(UIViewController *detailVC) {
    if (detailVC) {
        objc_setAssociatedObject(detailVC, &kDKSwipeManualTabSwitchKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKProfileSwipeRecordNonSwipe(&gDKSwipeState, DKProfileEntrySourceManualTab, CACurrentMediaTime());
}

static BOOL DKSwipeTouchIsOnVideoFeed(UIView *touchView, UIWindow *window) {
    if (!touchView || !window || window.windowLevel != UIWindowLevelNormal) return NO;
    // 排除个人主页内部（避免在他人主页内横滑分页被误判为视频流左滑）以及底栏 / 顶栏 / 进度条 / 弹层
    for (UIResponder *r = touchView; r && r != window; r = r.nextResponder) {
        if (DKSwipeIsAnyProfileVC(r)) return NO;
        if ([r isKindOfClass:UIViewController.class]) {
            NSString *vcCls = NSStringFromClass([r class]);
            if ([vcCls containsString:@"AWERLTabList"] || [vcCls containsString:@"AWERLPage"]
                || [vcCls containsString:@"Comment"] || [vcCls containsString:@"SharePanel"]) {
                return NO;
            }
        }
    }

    Class baseFeedTableCls = DKVideoFeedTableClass();
    for (UIView *v = touchView; v && v != window; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        if ([cls isEqualToString:@"AWENormalModeTabBar"]
            || [cls isEqualToString:@"DKInstagramDockView"]
            || [cls isEqualToString:@"AWEFeedTopBarContainer"]
            || [cls isEqualToString:@"AWEFeedProgressSlider"]
            || [cls isEqualToString:@"AWEDPlayerProgressContainerView"]
            || [cls isEqualToString:@"AWEStoryProgressContainerView"]
            || [cls containsString:@"AWERLSegment"]
            || [cls containsString:@"CommentInput"]) {
            return NO;
        }
        // 仅排除小型独立按钮控件，保留全屏播放交互层上的左滑起始点
        if ([v isKindOfClass:UIControl.class]
            && (CGRectGetWidth(v.bounds) < 240.0 || CGRectGetHeight(v.bounds) < 240.0)) {
            return NO;
        }
        if ([v isKindOfClass:UITableView.class]) {
            if ((baseFeedTableCls && [v isKindOfClass:baseFeedTableCls])
                || [cls containsString:@"AWEFeedTableView"]
                || [cls containsString:@"AWEAwemeDetailTableView"]
                || [cls containsString:@"AWEFeedDataSafeTableView"]) {
                return YES;
            }
        }
        for (UIResponder *nr = v.nextResponder; nr && ![nr isKindOfClass:UIWindow.class]; nr = nr.nextResponder) {
            if ([nr isKindOfClass:UIViewController.class]) {
                NSString *vcCls = NSStringFromClass([nr class]);
                if ([vcCls containsString:@"AWEPlayInteractionViewController"]
                    || [vcCls containsString:@"AWEFeedCellViewController"]) {
                    return YES;
                }
                break;
            }
        }
    }
    return NO;
}

void DKProfileSwipeObserveWindowEvent(UIWindow *window, NSSet<UITouch *> *all) {
    if (gDKTrackTouch) {
        if (gDKTrackTouch.window != window && ![all containsObject:gDKTrackTouch]) return;
        UITouch *t = gDKTrackTouch;
        if (all.count > 1) {
            gDKTrackTouch = nil;
            gDKTrackActiveLeftSwipe = NO;
            gDKTrackOnVideoFeed = NO;
            gDKTrackInsideProfilePager = NO;
            gDKTrackProfileOwnerVC = nil;
            gDKTrackPendingTapSource = DKProfileEntrySourceUnknown;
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

        if (gDKTrackInsideProfilePager && fabs(dx) > 16.0 && fabs(dx) > 1.15 * fabs(dy)) {
            DKSwipeMarkManualTabSwitchOnDetailVC(gDKTrackProfileOwnerVC);
        }

        if (gDKTrackOnVideoFeed) {
            if (DKProfileSwipeIsFeedLeftSwipeGesture(dx, dy, gDKTrackVelX)) {
                gDKTrackActiveLeftSwipe = YES;
                gDKTrackPendingTapSource = DKProfileEntrySourceUnknown;
                if (gDKSwipeState.enabled) {
                    DKProfileSwipeRecordFeedLeftSwipe(&gDKSwipeState, 0, CACurrentMediaTime());
                }
            } else if (gDKTrackActiveLeftSwipe) {
                if (dx > -8.0) {
                    gDKTrackActiveLeftSwipe = NO;
                } else if (gDKSwipeState.enabled) {
                    // 按住左滑慢拖预览期间持续保活时间戳，松手或异步刷新分页时仍准确生效
                    DKProfileSwipeRecordFeedLeftSwipe(&gDKSwipeState, 0, CACurrentMediaTime());
                }
            }
        }

        if (ph == UITouchPhaseEnded || ph == UITouchPhaseCancelled) {
            if (gDKTrackActiveLeftSwipe && gDKSwipeState.enabled) {
                DKProfileSwipeRecordFeedLeftSwipe(&gDKSwipeState, 0, CACurrentMediaTime());
            } else if (ph == UITouchPhaseEnded
                       && gDKTrackPendingTapSource != DKProfileEntrySourceUnknown
                       && hypot(dx, dy) < 16.0) {
                // 仅在真正轻点松手（而非从头像/商品区起手左滑）时记录非左滑点击抑制
                DKProfileSwipeRecordNonSwipe(&gDKSwipeState, gDKTrackPendingTapSource, CACurrentMediaTime());
            }
            gDKTrackTouch = nil;
            gDKTrackActiveLeftSwipe = NO;
            gDKTrackOnVideoFeed = NO;
            gDKTrackInsideProfilePager = NO;
            gDKTrackProfileOwnerVC = nil;
            gDKTrackPendingTapSource = DKProfileEntrySourceUnknown;
        }
        return;
    }

    if (all.count != 1) return;
    UITouch *t = all.anyObject;
    if (t.phase != UITouchPhaseBegan || t.type != UITouchTypeDirect) return;
    gDKSwipeState.enabled = DKLeftSwipeProfileDefaultWorksEnabled() ? 1 : 0;
    // 即使未开启默认作品页，底栏仍需识别原生作者转场。

    DKProfileEntrySource pendingTap = DKProfileEntrySourceUnknown;
    BOOL insideProfilePager = NO;
    UIViewController *profileOwner = DKSwipeOwningAuthorDetailVCForResponder(t.view);

    for (UIView *v = t.view; v && v != window; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        // 用户在他人主页内点击顶部作品/橱窗分段栏：立即放行手动切换橱窗，绝不拉回
        if ([cls containsString:@"AWERLSegment"] || [cls isEqualToString:@"IESSegmentedControl"]) {
            DKSwipeMarkManualTabSwitchOnDetailVC(profileOwner);
            return;
        }
        if (profileOwner && ([cls containsString:@"AWERLPage"] || ([v isKindOfClass:UIScrollView.class] && ((UIScrollView *)v).pagingEnabled))) {
            insideProfilePager = YES;
        }
        if (pendingTap == DKProfileEntrySourceUnknown) {
            if ([cls isEqualToString:@"AWEPlayInteractionUserProfilePictureView"]
                || [cls isEqualToString:@"AWEPlayInteractionUserProfileContainerView"]) {
                pendingTap = DKProfileEntrySourceAvatarTap;
            } else if ([cls rangeOfString:@"Goods" options:NSCaseInsensitiveSearch].location != NSNotFound
                       || [cls rangeOfString:@"Shop" options:NSCaseInsensitiveSearch].location != NSNotFound
                       || [cls rangeOfString:@"Product" options:NSCaseInsensitiveSearch].location != NSNotFound
                       || [cls rangeOfString:@"Showcase" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                pendingTap = DKProfileEntrySourceGoodsLink;
            }
        }
    }

    BOOL onFeed = !profileOwner && DKSwipeTouchIsOnVideoFeed(t.view, window);
    if (onFeed || pendingTap != DKProfileEntrySourceUnknown || insideProfilePager) {
        gDKTrackTouch = t;
        gDKTrackOrigin = gDKTrackLast = [t locationInView:window];
        gDKTrackLastTime = t.timestamp;
        gDKTrackVelX = 0.0;
        gDKTrackActiveLeftSwipe = NO;
        gDKTrackOnVideoFeed = onFeed || (pendingTap != DKProfileEntrySourceUnknown && !profileOwner);
        gDKTrackInsideProfilePager = insideProfilePager;
        gDKTrackProfileOwnerVC = profileOwner;
        gDKTrackPendingTapSource = pendingTap;
    }
}

void DKProfileSwipeMarkNonSwipeEntry(DKProfileEntrySource source) {
    DKProfileSwipeRecordNonSwipe(&gDKSwipeState, source, CACurrentMediaTime());
}

BOOL DKProfileSwipeIsActiveFeedLeftSwipe(void) {
    return gDKTrackActiveLeftSwipe;
}

#pragma mark - 路由来源解析与默认「作品」(profileTabType=0) 定位

static int DKSwipeClassifyEnterString(NSString *raw) {
    if (![raw isKindOfClass:NSString.class] || !raw.length) return 0;
    NSString *low = [raw lowercaseString];
    if ([low containsString:@"slide_left"] || [low containsString:@"left_swipe"]
        || [low containsString:@"slide_to_profile"] || [low containsString:@"feed_slide"]
        || [low containsString:@"slide_profile"]) {
        return 1;
    }
    if ([low containsString:@"click_head"] || [low containsString:@"click_name"]
        || [low containsString:@"click_nickname"] || [low containsString:@"click_avatar"]
        || [low containsString:@"goods"] || [low containsString:@"shop"]
        || [low containsString:@"showcase"] || [low containsString:@"ecom"]
        || [low containsString:@"product"] || [low containsString:@"window"]
        || [low containsString:@"cart"] || [low containsString:@"anchor"]) {
        return -1;
    }
    return 0;
}

/// 读取宿主个人主页对象及路由字典上的 enterMethod / enterFrom 线索：
/// 返回 +1 = 确认左滑进入；-1 = 确认非左滑（点击头像/昵称/商品/橱窗）；0 = 未暴露明确字段。
static int DKSwipeInspectHostEnterHint(id hostObj) {
    if (!hostObj) return 0;
    NSMutableArray<id> *candidates = [NSMutableArray arrayWithObject:hostObj];
    for (NSString *ctxKey in @[ @"profileContext", @"context", @"detailContext" ]) {
        id ctx = DKSwipeSafeKVC(hostObj, ctxKey);
        if (ctx) [candidates addObject:ctx];
    }
    NSArray<NSString *> *strKeys = @[ @"enterMethod", @"enter_method", @"enterFrom", @"enter_from", @"referString" ];
    NSArray<NSString *> *dictKeys = @[ @"paramDict", @"routerParamDict", @"extraInfo", @"logExtraDict", @"trackParams" ];
    int positiveHit = 0;
    for (id obj in candidates) {
        for (NSString *key in strKeys) {
            int c = DKSwipeClassifyEnterString(DKSwipeSafeKVC(obj, key));
            if (c < 0) return -1;
            if (c > 0) positiveHit = 1;
        }
        for (NSString *dKey in dictKeys) {
            id dict = DKSwipeSafeKVC(obj, dKey);
            if (![dict isKindOfClass:NSDictionary.class]) continue;
            for (NSString *key in strKeys) {
                int c = DKSwipeClassifyEnterString([(NSDictionary *)dict objectForKey:key]);
                if (c < 0) return -1;
                if (c > 0) positiveHit = 1;
            }
        }
    }
    return positiveHit;
}

static BOOL DKSwipeVCIsDescendantOfVC(UIViewController *child, UIViewController *ancestor) {
    if (!child || !ancestor) return NO;
    for (UIViewController *p = child; p; p = p.parentViewController) {
        if (p == ancestor) return YES;
    }
    return NO;
}

static BOOL DKSwipeIsInteractivePushInFlight(UIViewController *vc) {
    if (![vc isKindOfClass:UIViewController.class]) return NO;
    // 1. 当前手指正在视频流上执行左滑拖拽（兼容 UIPanGestureRecognizer 在 dx=-8..-12pt 提前触发 push）
    if (gDKTrackActiveLeftSwipe) return YES;
    if (gDKTrackTouch && gDKTrackOnVideoFeed && gDKTrackTouch.window) {
        CGPoint cur = [gDKTrackTouch locationInView:gDKTrackTouch.window];
        double dx = cur.x - gDKTrackOrigin.x;
        double dy = cur.y - gDKTrackOrigin.y;
        if (dx <= -6.0 && fabs(dx) > fabs(dy)) {
            return YES;
        }
    }
    // 2. UIKit 交互式 push 转场协调器（点击头像/昵称/商品链接均为非交互式 push，唯有手势左滑 push 为交互式）
    id<UIViewControllerTransitionCoordinator> tc =
        vc.transitionCoordinator ?: vc.navigationController.transitionCoordinator;
    if (tc && (tc.initiallyInteractive || tc.isInteractive)) {
        UIViewController *toVC = [tc viewControllerForKey:UITransitionContextToViewControllerKey];
        if (!toVC || toVC == vc || DKSwipeVCIsDescendantOfVC(vc, toVC)) {
            return YES;
        }
    }
    return NO;
}

static NSString *DKSwipeTabModelTitle(id tab) {
    if (!tab) return @"";
    for (NSString *key in @[ @"tabShowName", @"title", @"tabName", @"name" ]) {
        id val = DKSwipeSafeKVC(tab, key);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) {
            return (NSString *)val;
        }
    }
    return @"";
}

static BOOL DKSwipeHelperHasWorksTab(AWEUserProfileTabHelper *helper, NSInteger *worksIndexOut) {
    if (worksIndexOut) *worksIndexOut = NSNotFound;
    if (!helper || ![helper respondsToSelector:@selector(tabArray)]) return NO;
    NSArray *tabs = [helper tabArray];
    if (![tabs isKindOfClass:NSArray.class]) return NO;
    for (NSUInteger i = 0; i < tabs.count; i++) {
        id tab = tabs[i];
        if (([tab respondsToSelector:@selector(profileTabType)]
             && [(AWEUserProfileTabModel *)tab profileTabType] == 0)
            || [DKSwipeTabModelTitle(tab) hasPrefix:@"作品"]) {
            if (worksIndexOut) *worksIndexOut = (NSInteger)i;
            return YES;
        }
    }
    return NO;
}

static UIView *DKSwipeFindSubviewByClassSubstr(UIView *root, NSString *substr, int maxDepth) {
    if (!root || !substr.length || maxDepth < 0) return nil;
    if ([NSStringFromClass(root.class) containsString:substr]) return root;
    if (maxDepth == 0) return nil;
    for (UIView *sub in root.subviews) {
        UIView *hit = DKSwipeFindSubviewByClassSubstr(sub, substr, maxDepth - 1);
        if (hit) return hit;
    }
    return nil;
}

static AWEUserProfileTabHelper *DKSwipeResolveTabHelper(UIViewController *detailVC, UIViewController *tabListVC) {
    NSArray<id> *probes = @[
        detailVC ?: NSNull.null,
        tabListVC ?: NSNull.null,
        DKSwipeSafeKVC(tabListVC, @"delegate") ?: NSNull.null,
        DKSwipeSafeKVC(detailVC, @"profileContext") ?: NSNull.null,
        DKSwipeSafeKVC(detailVC, @"context") ?: NSNull.null,
    ];
    for (id obj in probes) {
        if (obj == NSNull.null) continue;
        id h = DKSwipeSafeKVC(obj, @"tabHelper");
        if (h && [h respondsToSelector:@selector(tabArray)]) {
            return (AWEUserProfileTabHelper *)h;
        }
    }
    return nil;
}

static NSArray<UIView *> *DKSwipeOrderedSegmentItems(UIView *segView) {
    if (!segView) return @[];
    id rawItems = DKSwipeSafeKVC(segView, @"itemViews");
    if ([rawItems isKindOfClass:NSArray.class] && [(NSArray *)rawItems count] > 0) {
        NSMutableArray<UIView *> *valid = [NSMutableArray array];
        for (id obj in (NSArray *)rawItems) {
            if ([obj isKindOfClass:UIView.class] && !((UIView *)obj).isHidden) {
                [valid addObject:(UIView *)obj];
            }
        }
        if (valid.count > 0) return valid;
    }
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:segView.subviews];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([NSStringFromClass(cur.class) containsString:@"SegmentItem"]) {
            if (!cur.isHidden && CGRectGetWidth(cur.bounds) > 4.0) [found addObject:cur];
            continue;
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
    [found sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMinX([a convertRect:a.bounds toView:segView]);
        CGFloat bx = CGRectGetMinX([b convertRect:b.bounds toView:segView]);
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    return found;
}

static NSString *DKSwipeSegmentItemTitle(UIView *itemView) {
    NSString *best = @"";
    for (UIView *sub in itemView.subviews) {
        if ([sub isKindOfClass:UILabel.class]) {
            NSString *t = ((UILabel *)sub).text;
            if (t.length > best.length) best = t;
        }
    }
    return best;
}

static NSInteger DKSwipeResolveWorksIndex(UIViewController *detailVC,
                                          UIViewController *tabListVC,
                                          AWEUserProfileTabHelper *helper) {
    NSInteger idx = NSNotFound;
    if (!helper) helper = DKSwipeResolveTabHelper(detailVC, tabListVC);
    if (helper && DKSwipeHelperHasWorksTab(helper, &idx) && idx != NSNotFound) {
        return idx;
    }

    UIView *searchRoot = tabListVC.viewIfLoaded ?: detailVC.viewIfLoaded;
    UIView *seg = DKSwipeFindSubviewByClassSubstr(searchRoot, @"AWERLSegmentView", 7);
    if (seg) {
        NSArray<UIView *> *items = DKSwipeOrderedSegmentItems(seg);
        for (NSUInteger i = 0; i < items.count; i++) {
            NSString *title = DKSwipeSegmentItemTitle(items[i]);
            if ([title hasPrefix:@"作品"] || [title hasPrefix:@"视频"]) {
                return (NSInteger)i;
            }
        }
    }

    // 兜底读取 user.profileTabList（服务端下发的原始 tab 类型数组，0 为作品）
    id user = DKSwipeSafeKVC(detailVC, @"user")
        ?: DKSwipeSafeKVC(detailVC, @"userModel")
        ?: DKSwipeSafeKVC(DKSwipeSafeKVC(detailVC, @"context"), @"user");
    for (NSString *listKey in @[ @"profileTabList", @"tabList" ]) {
        id arr = DKSwipeSafeKVC(user, listKey);
        if (![arr isKindOfClass:NSArray.class]) continue;
        for (NSUInteger i = 0; i < [(NSArray *)arr count]; i++) {
            id entry = [(NSArray *)arr objectAtIndex:i];
            if ([entry isKindOfClass:NSNumber.class] && [(NSNumber *)entry integerValue] == 0) {
                return (NSInteger)i;
            }
            if ([entry respondsToSelector:@selector(profileTabType)]
                && [(AWEUserProfileTabModel *)entry profileTabType] == 0) {
                return (NSInteger)i;
            }
        }
    }
    return NSNotFound;
}

static BOOL DKSwipeTrySteerTargetToWorks(id target, NSInteger worksIndex, NSString **viaOut) {
    if (!target) return NO;
    Class cls = object_getClass(target);
    BOOL hit = NO;

    // 1. 优先在默认 Tab 确定阶段写入 landingTabType / defaultLandingTabType（避免先展示橱窗再跳转）
    for (NSString *setterName in @[ @"setLandingTabType:", @"setDefaultLandingTabType:", @"setDefaultTabType:", @"setTargetTabType:", @"setLandingTab:" ]) {
        SEL sel = NSSelectorFromString(setterName);
        if (DKFilterMethod(cls, sel, "v", @[@"@"]) == NO && DKFilterMethod(cls, sel, "v", @[@"q"])) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, (NSInteger)0);
            if (viaOut && !*viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(0)", NSStringFromClass(cls), setterName];
            hit = YES;
        } else if (DKFilterMethod(cls, sel, "v", @[@"i"])) {
            ((void (*)(id, SEL, int))objc_msgSend)(target, sel, 0);
            if (viaOut && !*viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(0)", NSStringFromClass(cls), setterName];
            hit = YES;
        }
    }

    // 2. 次选：调用已存在且通过 ABI 校验的分页切换方法（按 tabType=0 或 worksIndex）
    for (NSString *switchName in @[ @"switchToTabWithType:", @"selectTabWithType:", @"locateToTabType:" ]) {
        SEL sel = NSSelectorFromString(switchName);
        if (DKFilterMethod(cls, sel, "v", @[@"q"])) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, (NSInteger)0);
            if (viaOut && !*viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(0)", NSStringFromClass(cls), switchName];
            hit = YES;
        }
    }
    if (worksIndex != NSNotFound) {
        for (NSString *idxName in @[ @"selectTabAtIndex:", @"switchToTabAtIndex:", @"selectItemAtIndex:" ]) {
            SEL sel = NSSelectorFromString(idxName);
            if (DKFilterMethod(cls, sel, "v", @[@"q"])) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(target, sel, worksIndex);
                if (viaOut && !*viaOut) *viaOut = [NSString stringWithFormat:@"%@.%@(%ld)", NSStringFromClass(cls), idxName, (long)worksIndex];
                hit = YES;
            }
        }
        SEL scrollIdxSel = NSSelectorFromString(@"scrollToItemAtIndex:animated:");
        if ([target respondsToSelector:scrollIdxSel]) {
            NSMethodSignature *sig = [target methodSignatureForSelector:scrollIdxSel];
            if (sig && sig.numberOfArguments == 4
                && strcmp([sig getArgumentTypeAtIndex:2], @encode(long long)) == 0
                && strcmp([sig getArgumentTypeAtIndex:3], @encode(BOOL)) == 0) {
                [UIView performWithoutAnimation:^{
                    ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(target, scrollIdxSel, (long long)worksIndex, NO);
                }];
                if (viaOut && !*viaOut) *viaOut = [NSString stringWithFormat:@"%@.scrollToItemAtIndex:%ld", NSStringFromClass(cls), (long)worksIndex];
                hit = YES;
            }
        }
    }
    return hit;
}

/// 判定某次他人主页 AWEUserDetailViewControllerV2 访问是否由视频左滑触发且尚未被用户手动切走。
static BOOL DKSwipeShouldSteerAuthorDetailVisit(UIViewController *detailVC) {
    gDKSwipeState.enabled = DKLeftSwipeProfileDefaultWorksEnabled() ? 1 : 0;
    if (!gDKSwipeState.enabled || !DKSwipeIsAuthorDetailVC(detailVC)) return NO;
    if ([objc_getAssociatedObject(detailVC, &kDKSwipeManualTabSwitchKey) boolValue]) return NO;

    NSNumber *latched = objc_getAssociatedObject(detailVC, &kDKSwipeVisitDecisionKey);
    if (latched != nil) {
        return latched.boolValue;
    }

    double now = CACurrentMediaTime();
    int hostHint = DKSwipeInspectHostEnterHint(detailVC);
    if (hostHint >= 0 && now >= gDKSwipeState.nonSwipeSuppressUntil && DKSwipeIsInteractivePushInFlight(detailVC)) {
        DKProfileSwipeRecordFeedLeftSwipe(&gDKSwipeState, 0, now);
        if (hostHint == 0) hostHint = 1;
    }

    int force = DKProfileSwipeShouldForceWorksTab(&gDKSwipeState, 0, 1, hostHint, 0, now);
    if (force) {
        objc_setAssociatedObject(detailVC, &kDKSwipeVisitDecisionKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return YES;
    }
    // 仅在宿主明确上报非左滑（click_head/click_name/goods）或处于点击抑制期时永久锁死 @NO；
    // 若左滑手势刚起步（dx 尚未越过阈值）暂不写死 @NO，待异步网络回调或松手落位时继续精确判定。
    if (hostHint < 0 || now < gDKSwipeState.nonSwipeSuppressUntil) {
        objc_setAssociatedObject(detailVC, &kDKSwipeVisitDecisionKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return NO;
}

static void DKSwipeEnforceAuthorDetailWorksTab(UIViewController *detailVC, UIViewController *tabListVC) {
    if (!DKSwipeShouldSteerAuthorDetailVisit(detailVC)) return;
    if (!tabListVC) {
        id tl = DKSwipeSafeKVC(detailVC, @"tabListViewController");
        if ([tl isKindOfClass:UIViewController.class]) tabListVC = (UIViewController *)tl;
    }
    AWEUserProfileTabHelper *helper = DKSwipeResolveTabHelper(detailVC, tabListVC);
    NSInteger worksIdx = DKSwipeResolveWorksIndex(detailVC, tabListVC, helper);

    NSString *via = nil;
    BOOL steered = NO;
    for (id target in @[
        detailVC ?: NSNull.null,
        DKSwipeSafeKVC(detailVC, @"profileContext") ?: NSNull.null,
        DKSwipeSafeKVC(detailVC, @"context") ?: NSNull.null,
        DKSwipeSafeKVC(detailVC, @"detailContext") ?: NSNull.null,
        helper ?: NSNull.null,
    ]) {
        if (target == NSNull.null) continue;
        if (DKSwipeTrySteerTargetToWorks(target, worksIdx, &via)) steered = YES;
    }

    if (worksIdx == NSNotFound) worksIdx = 0;

    if (tabListVC) {
        // 检查当前是否落在非作品栏（如商品橱窗 index=1），仅在偏离时无动画切回 worksIdx
        BOOL needSwitch = YES;
        id curIdxVal = DKSwipeSafeKVC(tabListVC, @"selectedIndex") ?: DKSwipeSafeKVC(tabListVC, @"currentIndex");
        if ([curIdxVal respondsToSelector:@selector(integerValue)]) {
            needSwitch = ([curIdxVal integerValue] != worksIdx);
        }
        UIView *seg = DKSwipeFindSubviewByClassSubstr(tabListVC.viewIfLoaded ?: detailVC.viewIfLoaded, @"AWERLSegmentView", 7);
        if (seg) {
            id segIdxVal = DKSwipeSafeKVC(seg, @"selectedIndex");
            if ([segIdxVal respondsToSelector:@selector(integerValue)] && [segIdxVal integerValue] != worksIdx) {
                needSwitch = YES;
            }
        }
        if (needSwitch) {
            if (DKSwipeTrySteerTargetToWorks(tabListVC, worksIdx, &via)) steered = YES;
            SEL segSel = NSSelectorFromString(@"setSelectedIndex:animated:");
            if (seg && [seg respondsToSelector:segSel]) {
                [UIView performWithoutAnimation:^{
                    ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(seg, segSel, (long long)worksIdx, NO);
                }];
                steered = YES;
            }
            if (DKInstagramProfileUIActive()) {
                DKInstagramProfileRefresh();
            }
        }
    }

    if (steered) {
        gDKSwipeRedirectHits++;
        gDKSwipeLastDetail = via ?: [NSString stringWithFormat:@"detail_works(%ld)", (long)worksIdx];
    }
}

static void DKSwipeApplyIfEligible(id owner, AWEUserProfileTabHelper *helper) {
    gDKSwipeState.enabled = DKLeftSwipeProfileDefaultWorksEnabled() ? 1 : 0;
    if (!gDKSwipeState.enabled || !owner) return;

    if (DKSwipeIsAuthorDetailVC(owner)) {
        DKSwipeEnforceAuthorDetailWorksTab((UIViewController *)owner, nil);
        return;
    }

    // 若编排组件挂在他人主页 AWEUserDetailViewControllerV2 下，走该主页的生命周期锁存策略
    for (NSString *vcKey in @[ @"viewController", @"containerViewController", @"targetViewController", @"hostViewController" ]) {
        id hostVC = DKSwipeSafeKVC(owner, vcKey);
        if (DKSwipeIsAuthorDetailVC(hostVC)) {
            if (DKSwipeShouldSteerAuthorDetailVisit((UIViewController *)hostVC)) {
                NSInteger wIdx = NSNotFound;
                if (helper) DKSwipeHelperHasWorksTab(helper, &wIdx);
                NSString *via = nil;
                DKSwipeTrySteerTargetToWorks(owner, wIdx, &via);
                if (helper) DKSwipeTrySteerTargetToWorks(helper, wIdx, &via);
                DKSwipeEnforceAuthorDetailWorksTab((UIViewController *)hostVC, nil);
            }
            return;
        }
    }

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

#pragma mark - 钩子（覆盖他人主页 AWEUserDetailViewControllerV2、分页容器 AWERLTabListViewController 与编排组件）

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

%group DKProfileSwipeDetailOrchHooks
%hook DKSwipeDetailTabComponent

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
    objc_setAssociatedObject(self, &kDKSwipeVisitHandledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%end
%end

%group DKProfileSwipeAuthorDetailHooks
%hook AWEUserDetailViewControllerV2

- (void)viewDidLoad {
    %orig;
    DKSwipeEnforceAuthorDetailWorksTab(self, nil);
}

- (void)viewWillAppear:(BOOL)animated {
    DKSwipeEnforceAuthorDetailWorksTab(self, nil);
    %orig;
    DKSwipeEnforceAuthorDetailWorksTab(self, nil);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKSwipeEnforceAuthorDetailWorksTab(self, nil);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    // 仅在真正退出该他人主页实例（而非从主页点进某条视频详情）时清理本次访问状态
    if (self.isMovingFromParentViewController || self.isBeingDismissed || !self.navigationController) {
        objc_setAssociatedObject(self, &kDKSwipeVisitDecisionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, &kDKSwipeManualTabSwitchKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, &kDKSwipeVisitHandledKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

%end
%end

%group DKProfileSwipeAuthorDetailRefreshHooks
%hook AWEUserDetailViewControllerV2

- (void)p_refreshWithUser:(id)user shouldRefreshTab:(BOOL)refreshTab {
    if (DKSwipeShouldSteerAuthorDetailVisit(self)) {
        NSString *via = nil;
        DKSwipeTrySteerTargetToWorks(self, NSNotFound, &via);
        id ctx = DKSwipeSafeKVC(self, @"profileContext") ?: DKSwipeSafeKVC(self, @"context");
        if (ctx) DKSwipeTrySteerTargetToWorks(ctx, NSNotFound, &via);
    }
    %orig;
    DKSwipeEnforceAuthorDetailWorksTab(self, nil);
}

%end
%end

%group DKProfileSwipeTabListDefaultIndexHooks
%hook AWERLTabListViewController

- (void)reloadDataWithDefaultIndex:(long long)idx segmentHidden:(BOOL)hidden {
    UIViewController *detailVC = DKSwipeOwningAuthorDetailVCForResponder(self);
    if (!detailVC && self.isViewLoaded) {
        detailVC = DKSwipeOwningAuthorDetailVCForResponder(self.view);
    }
    if (!detailVC) {
        id del = DKSwipeSafeKVC(self, @"delegate");
        if (DKSwipeIsAuthorDetailVC(del)) detailVC = (UIViewController *)del;
    }
    if (detailVC && DKSwipeShouldSteerAuthorDetailVisit(detailVC)) {
        AWEUserProfileTabHelper *helper = DKSwipeResolveTabHelper(detailVC, self);
        NSInteger worksIdx = DKSwipeResolveWorksIndex(detailVC, self, helper);
        if (worksIdx == NSNotFound) worksIdx = 0;
        if (idx != (long long)worksIdx) {
            gDKSwipeRedirectHits++;
            gDKSwipeLastDetail = [NSString stringWithFormat:@"AWERLTabListViewController.reloadDataWithDefaultIndex:%lld->%ld",
                                  idx, (long)worksIdx];
            idx = (long long)worksIdx;
        }
    }
    %orig(idx, hidden);
    if (detailVC && DKSwipeShouldSteerAuthorDetailVisit(detailVC)) {
        UIView *seg = DKSwipeFindSubviewByClassSubstr(self.viewIfLoaded ?: detailVC.viewIfLoaded, @"AWERLSegmentView", 7);
        SEL segSel = NSSelectorFromString(@"setSelectedIndex:animated:");
        if (seg && [seg respondsToSelector:segSel]) {
            [UIView performWithoutAnimation:^{
                ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(seg, segSel, idx, NO);
            }];
        }
        if (DKInstagramProfileUIActive()) {
            DKInstagramProfileRefresh();
        }
    }
}

%end
%end

%group DKProfileSwipeTabListReloadHooks
%hook AWERLTabListViewController

- (void)reloadData {
    %orig;
    UIViewController *detailVC = DKSwipeOwningAuthorDetailVCForResponder(self);
    if (!detailVC && self.isViewLoaded) detailVC = DKSwipeOwningAuthorDetailVCForResponder(self.view);
    if (!detailVC) {
        id del = DKSwipeSafeKVC(self, @"delegate");
        if (DKSwipeIsAuthorDetailVC(del)) detailVC = (UIViewController *)del;
    }
    if (detailVC) {
        DKSwipeEnforceAuthorDetailWorksTab(detailVC, self);
    }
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
    for (NSString *detailOrchName in @[ @"AWEUIOrchestrationDetailComponent", @"AWEUserDetailTabComponent", @"AWEProfileTabListComponent" ]) {
        Class detailOrchCls = NSClassFromString(detailOrchName);
        if (detailOrchCls && detailOrchCls != orchCls
            && DKFilterMethod(detailOrchCls, NSSelectorFromString(@"p_updateTabView"), "v", @[])) {
            %init(DKProfileSwipeDetailOrchHooks, DKSwipeDetailTabComponent = detailOrchCls);
            break;
        }
    }
    Class profCls = NSClassFromString(@"AWEProfileBaseContainerViewController");
    if (profCls && DKFilterMethod(profCls, @selector(viewWillAppear:), "v", @[@"B"])) {
        %init(DKProfileSwipeContainerHooks);
    }
    Class detailV2Cls = NSClassFromString(@"AWEUserDetailViewControllerV2");
    if (detailV2Cls) {
        %init(DKProfileSwipeAuthorDetailHooks);
        if ([detailV2Cls instancesRespondToSelector:NSSelectorFromString(@"p_refreshWithUser:shouldRefreshTab:")]) {
            %init(DKProfileSwipeAuthorDetailRefreshHooks);
        }
    }
    Class tabListCls = NSClassFromString(@"AWERLTabListViewController");
    if (tabListCls) {
        if ([tabListCls instancesRespondToSelector:NSSelectorFromString(@"reloadDataWithDefaultIndex:segmentHidden:")]) {
            %init(DKProfileSwipeTabListDefaultIndexHooks);
        }
        if ([tabListCls instancesRespondToSelector:NSSelectorFromString(@"reloadData")]) {
            %init(DKProfileSwipeTabListReloadHooks);
        }
    }
}
