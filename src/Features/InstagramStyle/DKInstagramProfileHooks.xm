//
//  DKInstagramProfileHooks.xm
//  DYKiller / Dye
//
//  Instagram 风格个人主页（我的 AWEUserHomeViewControllerV2 & 作者主页 AWEUserDetailViewControllerV2）：
//   - 顶部导航替换为 Instagram 风格（本人：+ / 用户名▾ / Dye 设置 + ≡；作者：< / 用户名 / 搜索 + •••）；
//   - 主页头部卡替换为 Instagram 风格（84pt 圆形头像 + 共享便签气泡 + 姓名 + 三列数据 + 简介 + 圆角双按钮），
//     并同步调整 headerHeight / headerViewHeight，消除抖音原生背景横幅、功能区和服务卡片杂乱占位；
//   - 所有按钮全部真实桥接至抖音原生主页操作（发布/编辑资料/分享主页/侧边栏/关注/私信/粉丝关注列表）以及 Dye 设置；
//   - 作品标签栏（AWERLSegmentItemView）切换为 Instagram 纯图标风格；
//   - 严格限定仅在开启 Instagram风 + 个人主页子开关时生效，关闭后即时无损还原。
//

#import "DKInstagramProfileViews.h"
#import "DKInstagramNoteComposer.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKContextSearchRouter.h"
#import "DKSettings.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>

@interface AWEUserHomeViewControllerV2 : UIViewController
@end

@interface AWEUserDetailViewControllerV2 : UIViewController
@end

@interface AWEProfileHeaderContainerViewController : UIViewController
@end

@interface AWERLSegmentView : UIView
@end

@interface AWERLSegmentItemView : UIView
@end

static char kDKInsProfNavOverlayKey;
static char kDKInsProfHeaderOverlayKey;
static char kDKInsProfSavedAlphaKey;
static char kDKInsProfSavedBgKey;
static char kDKInsProfTabIconKey;
static char kDKInsProfTabSelectedKey;
static char kDKInsProfSegHairlineKey;
static char kDKInsProfSegUnderlineKey;

static NSHashTable<UIViewController *> *gDKInsProfileVCs = nil;
static NSHashTable<AWEProfileNavigationContainerView *> *gDKInsProfileNavViews = nil;
static NSHashTable<UIView *> *gDKInsProfileSegmentViews = nil;
static NSHashTable<UIView *> *gDKInsProfileTabItems = nil;

#pragma mark - 真实用户信息抽取与原生路由

static id DKInsProfSafeVal(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DKInsProfFirstURL(id urlModel) {
    if (!urlModel) return nil;
    for (NSString *k in @[ @"originURLList", @"URLList", @"urlList" ]) {
        id arr = DKInsProfSafeVal(urlModel, k);
        if ([arr isKindOfClass:NSArray.class]) {
            for (id s in (NSArray *)arr) {
                if ([s isKindOfClass:NSString.class] && [(NSString *)s hasPrefix:@"http"]) return (NSString *)s;
            }
        }
    }
    return nil;
}

static BOOL DKInsProfVCIsSelf(UIViewController *vc) {
    if (!vc) return NO;
    NSString *cls = NSStringFromClass([vc class]);
    return [cls containsString:@"AWEUserHome"];
}

static id DKInsProfUserForVC(UIViewController *vc) {
    if (!vc) return nil;
    for (NSString *k in @[ @"user", @"userModel", @"currentUser" ]) {
        id u = DKInsProfSafeVal(vc, k);
        if (u) return u;
    }
    id hdr = DKInsProfSafeVal(vc, @"profileHeaderVC") ?: DKInsProfSafeVal(vc, @"headerViewController");
    if (hdr) {
        id u = DKInsProfSafeVal(hdr, @"user") ?: DKInsProfSafeVal(DKInsProfSafeVal(hdr, @"context"), @"user");
        if (u) return u;
    }
    if (DKInsProfVCIsSelf(vc)) {
        @try {
            Class svcCls = NSClassFromString(@"AWEUserService");
            if (svcCls && [svcCls respondsToSelector:NSSelectorFromString(@"sharedService")]) {
                id svc = ((id (*)(id, SEL))objc_msgSend)(svcCls, NSSelectorFromString(@"sharedService"));
                id imp = DKInsProfSafeVal(svc, @"serviceImp") ?: svc;
                return DKInsProfSafeVal(imp, @"currentLoginUser") ?: DKInsProfSafeVal(imp, @"currentUser");
            }
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

static DKInsProfileSnapshot *DKInsProfBuildSnapshot(UIViewController *vc) {
    DKInsProfileSnapshot *snap = [DKInsProfileSnapshot new];
    snap.isSelfProfile = DKInsProfVCIsSelf(vc);
    id user = DKInsProfUserForVC(vc);
    if (!user) {
        snap.displayName = snap.isSelfProfile ? @"我的主页" : @"用户";
        snap.handleText = snap.displayName;
        return snap;
    }
    NSString *nick = DKInsProfSafeVal(user, @"nickname");
    NSString *uid = DKInsProfSafeVal(user, @"uniqueID") ?: DKInsProfSafeVal(user, @"shortID");
    snap.displayName = ([nick isKindOfClass:NSString.class] && nick.length) ? nick : @"抖音用户";
    snap.handleText = ([uid isKindOfClass:NSString.class] && uid.length) ? uid : snap.displayName;

    NSString *sig = DKInsProfSafeVal(user, @"signature");
    snap.bioText = ([sig isKindOfClass:NSString.class]) ? [sig stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
    snap.metaPillText = nil;

    id av = DKInsProfSafeVal(user, @"avatarLarger") ?: DKInsProfSafeVal(user, @"avatarMedium") ?: DKInsProfSafeVal(user, @"avatarThumb");
    snap.avatarURL = DKInsProfFirstURL(av);

    snap.postCount = [DKInsProfSafeVal(user, @"awemeCount") longLongValue];
    snap.followerCount = [DKInsProfSafeVal(user, @"followerCount") longLongValue];
    snap.followingCount = [DKInsProfSafeVal(user, @"followingCount") longLongValue];
    snap.followStatus = [DKInsProfSafeVal(user, @"followStatus") integerValue];
    return snap;
}

static void DKInsProfOpenURL(NSString *urlStr) {
    if (!urlStr.length) return;
    Class routerCls = NSClassFromString(@"AWERouter");
    SEL sel = NSSelectorFromString(@"transferToURLString:");
    if (routerCls && [routerCls respondsToSelector:sel]) {
        @try { ((void (*)(id, SEL, NSString *))objc_msgSend)(routerCls, sel, urlStr); } @catch (__unused NSException *e) {}
    }
}

static BOOL DKInsProfTriggerNativeButtonInTree(UIView *root, NSArray<NSString *> *keywords) {
    if (!root || keywords.count == 0) return NO;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:DKInstagramProfileNavBarView.class]
            || [cur isKindOfClass:DKInstagramProfileHeaderView.class]) continue;

        NSString *cls = NSStringFromClass(cur.class);
        NSString *a11y = cur.accessibilityLabel ?: @"";
        NSString *title = [cur isKindOfClass:UIButton.class] ? ([(UIButton *)cur currentTitle] ?: @"") : @"";
        BOOL hit = NO;
        for (NSString *kw in keywords) {
            if ([cls containsString:kw] || [a11y containsString:kw] || [title containsString:kw]) {
                hit = YES;
                break;
            }
        }
        if (hit) {
            if (DKInsInvokeNativeTapOnView(cur)) {
                return YES;
            }
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
    return NO;
}

static UIViewController *DKInsProfOwningVCForView(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        NSString *cls = NSStringFromClass([r class]);
        if ([cls containsString:@"AWEUserHomeViewController"] || [cls containsString:@"AWEUserDetailViewController"]) {
            return (UIViewController *)r;
        }
    }
    return nil;
}

#pragma mark - 顶栏与头部视图同步及无损恢复

static void DKInsProfRestoreHiddenSiblings(UIView *container, UIView *skipOverlay) {
    for (UIView *sub in container.subviews) {
        if (sub == skipOverlay) continue;
        NSNumber *saved = objc_getAssociatedObject(sub, &kDKInsProfSavedAlphaKey);
        if (saved) {
            sub.alpha = saved.doubleValue;
            objc_setAssociatedObject(sub, &kDKInsProfSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void DKInsProfHideNativeSiblings(UIView *container, UIView *skipOverlay) {
    for (UIView *sub in container.subviews) {
        if (sub == skipOverlay) continue;
        if (!objc_getAssociatedObject(sub, &kDKInsProfSavedAlphaKey)) {
            objc_setAssociatedObject(sub, &kDKInsProfSavedAlphaKey, @(sub.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (sub.alpha > 0.001) sub.alpha = 0.0;
    }
}

static void DKInsProfSaveAndSetBg(UIView *v, UIColor *bg) {
    if (!v) return;
    if (!objc_getAssociatedObject(v, &kDKInsProfSavedBgKey)) {
        objc_setAssociatedObject(v, &kDKInsProfSavedBgKey,
                                 v.backgroundColor ?: [NSNull null],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    v.backgroundColor = bg;
}

static void DKInsProfRestoreBg(UIView *v) {
    if (!v) return;
    id saved = objc_getAssociatedObject(v, &kDKInsProfSavedBgKey);
    if (saved) {
        v.backgroundColor = [saved isKindOfClass:UIColor.class] ? (UIColor *)saved : nil;
        objc_setAssociatedObject(v, &kDKInsProfSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKInsProfRequestStatusBarUpdate(UIViewController *vc) {
    for (UIViewController *cur = vc; cur; cur = cur.parentViewController) {
        [cur setNeedsStatusBarAppearanceUpdate];
    }
}

static void DKInsSyncProfileNavContainer(AWEProfileNavigationContainerView *nav) {
    if (!nav) return;
    if (!gDKInsProfileNavViews) gDKInsProfileNavViews = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileNavViews addObject:nav];

    BOOL active = DKInstagramProfileUIActive();
    DKInstagramProfileNavBarView *overlay = objc_getAssociatedObject(nav, &kDKInsProfNavOverlayKey);
    if (!active) {
        if (overlay) {
            [overlay removeFromSuperview];
            objc_setAssociatedObject(nav, &kDKInsProfNavOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKInsProfRestoreHiddenSiblings(nav, nil);
        DKInsProfRestoreBg(nav);
        return;
    }

    UIViewController *ownerVC = DKInsProfOwningVCForView(nav);
    DKInsProfileSnapshot *snap = DKInsProfBuildSnapshot(ownerVC);
    DKInsProfHideNativeSiblings(nav, overlay);

    BOOL dark = (nav.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    DKInsProfSaveAndSetBg(nav, dark ? UIColor.blackColor : UIColor.whiteColor);
    nav.clipsToBounds = NO;

    if (!overlay) {
        overlay = [[DKInstagramProfileNavBarView alloc] initWithFrame:nav.bounds];
        objc_setAssociatedObject(nav, &kDKInsProfNavOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != nav) [nav addSubview:overlay];
    else if (nav.subviews.lastObject != overlay) [nav bringSubviewToFront:overlay];
    if (!CGRectEqualToRect(overlay.frame, nav.bounds)) overlay.frame = nav.bounds;

    overlay.isSelfProfile = snap.isSelfProfile;
    overlay.titleText = snap.isSelfProfile ? snap.handleText : snap.displayName;
    [overlay refreshTheme];
    DKInsProfRequestStatusBarUpdate(ownerVC);

    __weak UIViewController *weakOwner = ownerVC;
    __weak AWEProfileNavigationContainerView *weakNav = nav;
    overlay.onTapLeading = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (snap.isSelfProfile) {
            DKInsRouteTriggerPublish();
        } else {
            UIViewController *vc = weakOwner;
            if (vc.navigationController.viewControllers.count > 1) {
                [vc.navigationController popViewControllerAnimated:YES];
            } else {
                [vc dismissViewControllerAnimated:YES completion:nil];
            }
        }
    };
    overlay.onTapTitle = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (snap.isSelfProfile) {
            DKInsProfTriggerNativeButtonInTree(weakOwner.viewIfLoaded, @[ @"SwitchAccount", @"切换账号" ]);
        }
    };
    overlay.onTapSecondaryTrailing = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (snap.isSelfProfile) {
            UIViewController *vc = weakOwner;
            if (vc) DKSettingsOpenMain(vc);
        } else {
            if (!DKInsProfTriggerNativeButtonInTree(weakNav, @[ @"Search", @"搜索" ])) {
                DKContextSearchTrigger();
            }
        }
    };
    overlay.onTapTrailing = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (snap.isSelfProfile) {
            if (!DKInsProfTriggerNativeButtonInTree(weakNav, @[ @"SideBar", @"Menu", @"更多", @"侧边栏" ])) {
                DKInsProfTriggerNativeButtonInTree(weakOwner.viewIfLoaded, @[ @"SideBar", @"更多" ]);
            }
        } else {
            DKInsProfTriggerNativeButtonInTree(weakNav, @[ @"More", @"Share", @"更多", @"分享" ]);
        }
    };
}

static void DKInsSyncProfileHeaderVC(AWEProfileHeaderContainerViewController *headerVC) {
    if (!headerVC || !headerVC.isViewLoaded) return;
    UIViewController *ownerVC = DKInsProfOwningVCForView(headerVC.view) ?: headerVC.parentViewController;
    if (!ownerVC) return;

    if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileVCs addObject:ownerVC];

    BOOL active = DKInstagramProfileUIActive();
    UIView *root = headerVC.view;
    DKInstagramProfileHeaderView *insHeader = objc_getAssociatedObject(headerVC, &kDKInsProfHeaderOverlayKey);

    if (!active) {
        if (insHeader) {
            [insHeader removeFromSuperview];
            objc_setAssociatedObject(headerVC, &kDKInsProfHeaderOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKInsProfRestoreHiddenSiblings(root, nil);
        DKInsProfRestoreBg(root);
        DKInsProfRequestStatusBarUpdate(ownerVC);
        return;
    }

    DKInsProfileSnapshot *snap = DKInsProfBuildSnapshot(ownerVC);
    DKInsProfHideNativeSiblings(root, insHeader);

    if (!insHeader) {
        insHeader = [[DKInstagramProfileHeaderView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(headerVC, &kDKInsProfHeaderOverlayKey, insHeader, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (insHeader.superview != root) [root addSubview:insHeader];
    else if (root.subviews.lastObject != insHeader) [root bringSubviewToFront:insHeader];

    CGFloat topSafe = root.safeAreaInsets.top;
    if (topSafe < 20.0 && root.window) topSafe = root.window.safeAreaInsets.top;
    CGFloat navOffset = topSafe + 44.0;
    CGFloat w = CGRectGetWidth(root.bounds);
    [insHeader applySnapshot:snap];
    CGFloat headerH = [insHeader preferredHeightForWidth:w];
    CGRect desired = CGRectMake(0.0, navOffset, w, MAX(headerH, CGRectGetHeight(root.bounds) - navOffset));
    if (!CGRectEqualToRect(insHeader.frame, desired)) {
        insHeader.frame = desired;
    }
    BOOL dark = (root.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    DKInsProfSaveAndSetBg(root, dark ? UIColor.blackColor : UIColor.whiteColor);
    DKInsProfRequestStatusBarUpdate(ownerVC);

    __weak UIViewController *weakOwner = ownerVC;
    __weak AWEProfileHeaderContainerViewController *weakHeaderVC = headerVC;
    __weak DKInstagramProfileHeaderView *weakInsHeader = insHeader;
    id user = DKInsProfUserForVC(ownerVC);
    NSString *userUID = [DKInsProfSafeVal(user, @"userID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(user, @"userID") : nil;
    NSString *secUID = [DKInsProfSafeVal(user, @"secUserID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(user, @"secUserID") : nil;

    insHeader.onTapAvatar = ^{
        DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"Avatar", @"头像" ]);
    };
    insHeader.onTapNote = ^{
        UIWindow *win = weakInsHeader.window;
        if (!win) return;
        DKInstagramPresentNoteComposer(win, nil, ^(__unused NSString *text) {
            [weakInsHeader refreshThemeAndNote];
        });
    };
    insHeader.onTapFollowers = ^{
        if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"粉丝", @"Follower" ]) && userUID.length) {
            DKInsProfOpenURL([NSString stringWithFormat:@"snssdk1128://user/follower/list?user_id=%@", userUID]);
        }
    };
    insHeader.onTapFollowing = ^{
        if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"关注", @"Following" ]) && userUID.length) {
            DKInsProfOpenURL([NSString stringWithFormat:@"snssdk1128://user/following/list?user_id=%@", userUID]);
        }
    };
    insHeader.onTapPrimaryButton = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (snap.isSelfProfile) {
            if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"编辑资料", @"编辑主页", @"EditProfile" ])) {
                DKInsProfOpenURL(@"snssdk1128://user/profile/edit");
            }
        } else {
            if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"关注", @"Follow" ]) && userUID.length) {
                Class relCls = NSClassFromString(@"AWEConcernRelation");
                Class ctxCls = NSClassFromString(@"AWEUserRelationContext");
                if (relCls && ctxCls) {
                    @try {
                        id ctx = [[ctxCls alloc] init];
                        [ctx setValue:userUID forKey:@"userID"];
                        if (secUID.length) [ctx setValue:secUID forKey:@"secUserID"];
                        SEL sel = (snap.followStatus > 0)
                            ? NSSelectorFromString(@"unfollowWithContext:completion:")
                            : NSSelectorFromString(@"followWithContext:completion:");
                        if ([relCls respondsToSelector:sel]) {
                            ((void (*)(id, SEL, id, id))objc_msgSend)(relCls, sel, ctx, ^(NSInteger st, NSError *e) {
                                (void)st; (void)e;
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    DKInsSyncProfileHeaderVC(weakHeaderVC);
                                });
                            });
                        }
                    } @catch (__unused NSException *e) {}
                }
            }
            snap.followStatus = (snap.followStatus > 0) ? 0 : 1;
            [weakInsHeader applySnapshot:snap];
        }
    };
    insHeader.onTapSecondaryButton = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (snap.isSelfProfile) {
            if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"分享主页", @"添加朋友", @"Share" ])) {
                DKInsProfTriggerNativeButtonInTree(weakOwner.viewIfLoaded, @[ @"Share", @"分享" ]);
            }
        } else {
            if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"发私信", @"私信", @"Message", @"Chat" ]) && userUID.length) {
                DKInsProfOpenURL([NSString stringWithFormat:@"snssdk1128://chat?uid=%@", userUID]);
            }
        }
    };
    insHeader.onTapAccessoryButton = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"推荐", @"添加朋友", @"Recommend", @"AddFriend" ]);
    };
}

static void DKInsSyncProfileSegmentView(UIView *segView);

static UIView *DKInsFindAncestorSegmentView(UIView *v) {
    Class segCls = NSClassFromString(@"AWERLSegmentView");
    for (UIView *cur = v.superview; cur; cur = cur.superview) {
        if (segCls && [cur isKindOfClass:segCls]) return cur;
        if ([NSStringFromClass(cur.class) containsString:@"AWERLSegmentView"]) return cur;
    }
    return nil;
}

static BOOL DKInsSegmentItemIsSelected(UIView *itemView, UILabel *titleLabel, BOOL dark) {
    if (!itemView) return NO;
    // 1. 直接查视图或控制器的选中属性
    if ([itemView respondsToSelector:@selector(isSelected)]) {
        @try {
            if ([(id)itemView isSelected]) return YES;
        } @catch (__unused NSException *e) {}
    }
    id selVal = DKInsProfSafeVal(itemView, @"selected") ?: DKInsProfSafeVal(itemView, @"isSelected");
    if ([selVal respondsToSelector:@selector(boolValue)] && [selVal boolValue]) return YES;

    // 2. 借助父级 AWERLSegmentView 原生指示条中心横坐标精确判定当前激活项
    UIView *seg = DKInsFindAncestorSegmentView(itemView);
    if (seg) {
        UIView *hairline = objc_getAssociatedObject(seg, &kDKInsProfSegHairlineKey);
        UIView *underline = objc_getAssociatedObject(seg, &kDKInsProfSegUnderlineKey);
        CGRect itemInSeg = [itemView convertRect:itemView.bounds toView:seg];
        NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:seg];
        while (q.count > 0) {
            UIView *cur = q.firstObject;
            [q removeObjectAtIndex:0];
            if (cur == hairline || cur == underline || cur == itemView) continue;
            if ([NSStringFromClass(cur.class) containsString:@"SegmentItem"]) continue;
            CGFloat cw = CGRectGetWidth(cur.bounds);
            CGFloat ch = CGRectGetHeight(cur.bounds);
            if (cw >= 8.0 && cw <= 96.0 && ch >= 1.0 && ch <= 5.5 && cur.subviews.count == 0) {
                CGRect indInSeg = [cur convertRect:cur.bounds toView:seg];
                if (CGRectGetMidY(indInSeg) > CGRectGetHeight(seg.bounds) * 0.60) {
                    CGFloat indMidX = CGRectGetMidX(indInSeg);
                    if (indMidX >= CGRectGetMinX(itemInSeg) - 2.0 && indMidX <= CGRectGetMaxX(itemInSeg) + 2.0) {
                        return YES;
                    }
                    return NO;
                }
            }
            if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
        }
    }

    // 3. 兜底按标题字体加粗与颜色对比度判定
    if (titleLabel) {
        UIFontDescriptorSymbolicTraits traits = titleLabel.font.fontDescriptor.symbolicTraits;
        if ((traits & UIFontDescriptorTraitBold) != 0) return YES;
        NSString *fn = titleLabel.font.fontName ?: @"";
        if ([fn containsString:@"Medium"] || [fn containsString:@"Semibold"] || [fn containsString:@"Bold"]) {
            return YES;
        }
        CGFloat r = 0, g = 0, b = 0, a = 1.0;
        if ([titleLabel.textColor getRed:&r green:&g blue:&b alpha:&a]) {
            CGFloat lum = 0.299 * r + 0.587 * g + 0.114 * b;
            return dark ? (lum > 0.72 && a > 0.72) : (lum < 0.30 && a > 0.72);
        }
        CGFloat w = 0;
        if ([titleLabel.textColor getWhite:&w alpha:&a]) {
            return dark ? (w > 0.72 && a > 0.72) : (w < 0.30 && a > 0.72);
        }
    }
    return NO;
}

static void DKInsSyncProfileSegmentView(UIView *segView) {
    if (!segView) return;
    if (!DKInsProfOwningVCForView(segView)) return;
    if (!gDKInsProfileSegmentViews) gDKInsProfileSegmentViews = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileSegmentViews addObject:segView];

    BOOL active = DKInstagramProfileUIActive();
    UIView *hairline = objc_getAssociatedObject(segView, &kDKInsProfSegHairlineKey);
    UIView *underline = objc_getAssociatedObject(segView, &kDKInsProfSegUnderlineKey);

    if (!active) {
        if (hairline) {
            [hairline removeFromSuperview];
            objc_setAssociatedObject(segView, &kDKInsProfSegHairlineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (underline) {
            [underline removeFromSuperview];
            objc_setAssociatedObject(segView, &kDKInsProfSegUnderlineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKInsProfRestoreBg(segView);
        NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:segView];
        while (q.count > 0) {
            UIView *cur = q.firstObject;
            [q removeObjectAtIndex:0];
            if ([NSStringFromClass(cur.class) containsString:@"SegmentItem"]) continue;
            DKInsProfRestoreBg(cur);
            NSNumber *savedA = objc_getAssociatedObject(cur, &kDKInsProfSavedAlphaKey);
            if (savedA) {
                cur.alpha = savedA.doubleValue;
                objc_setAssociatedObject(cur, &kDKInsProfSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
        }
        return;
    }

    BOOL dark = (segView.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIColor *bg = dark ? UIColor.blackColor : UIColor.whiteColor;
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    DKInsProfSaveAndSetBg(segView, bg);

    // 清除抖音原生深色底条与细线，仅保留透明容器与 SegmentItem
    Class itemCls = NSClassFromString(@"AWERLSegmentItemView");
    UIView *selectedItem = nil;
    UIView *firstItem = nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:segView.subviews];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if (cur == hairline || cur == underline) continue;
        if ((itemCls && [cur isKindOfClass:itemCls]) || [NSStringFromClass(cur.class) containsString:@"SegmentItem"]) {
            if (!firstItem) firstItem = cur;
            if ([objc_getAssociatedObject(cur, &kDKInsProfTabSelectedKey) boolValue]) {
                selectedItem = cur;
            }
            continue;
        }
        CGFloat cw = CGRectGetWidth(cur.bounds);
        CGFloat ch = CGRectGetHeight(cur.bounds);
        BOOL isThinLine = (cw >= 8.0 && ch >= 0.5 && ch <= 5.5 && cur.subviews.count == 0);
        if (isThinLine) {
            if (!objc_getAssociatedObject(cur, &kDKInsProfSavedAlphaKey)) {
                objc_setAssociatedObject(cur, &kDKInsProfSavedAlphaKey, @(cur.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (cur.alpha > 0.001) cur.alpha = 0.0;
        } else {
            DKInsProfSaveAndSetBg(cur, UIColor.clearColor);
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }

    if (!hairline) {
        hairline = [[UIView alloc] initWithFrame:CGRectZero];
        hairline.userInteractionEnabled = NO;
        objc_setAssociatedObject(segView, &kDKInsProfSegHairlineKey, hairline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (hairline.superview != segView) [segView addSubview:hairline];
    hairline.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.12] : [UIColor colorWithWhite:0.0 alpha:0.08];
    CGFloat w = CGRectGetWidth(segView.bounds);
    CGFloat h = CGRectGetHeight(segView.bounds);
    hairline.frame = CGRectMake(0.0, MAX(0.0, h - 0.5), w, 0.5);

    if (!underline) {
        underline = [[UIView alloc] initWithFrame:CGRectZero];
        underline.userInteractionEnabled = NO;
        underline.layer.cornerRadius = 1.0;
        objc_setAssociatedObject(segView, &kDKInsProfSegUnderlineKey, underline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (underline.superview != segView) [segView addSubview:underline];
    else [segView bringSubviewToFront:underline];
    underline.backgroundColor = ink;

    UIView *target = selectedItem ?: firstItem;
    if (target && CGRectGetWidth(target.bounds) > 8.0) {
        CGRect r = [target convertRect:target.bounds toView:segView];
        CGFloat lineW = MIN(64.0, MAX(38.0, CGRectGetWidth(r) * 0.62));
        underline.frame = CGRectMake(round(CGRectGetMidX(r) - lineW * 0.5), MAX(0.0, h - 2.0), lineW, 2.0);
        underline.hidden = NO;
    } else {
        underline.hidden = YES;
    }
}

static void DKInsSyncProfileSegmentItem(UIView *itemView) {
    if (!itemView) return;
    if (!DKInsProfOwningVCForView(itemView)) return;
    if (!gDKInsProfileTabItems) gDKInsProfileTabItems = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileTabItems addObject:itemView];

    BOOL active = DKInstagramProfileUIActive();
    UIImageView *iconOverlay = objc_getAssociatedObject(itemView, &kDKInsProfTabIconKey);
    if (!active) {
        if (iconOverlay) {
            [iconOverlay removeFromSuperview];
            objc_setAssociatedObject(itemView, &kDKInsProfTabIconKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(itemView, &kDKInsProfTabSelectedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsProfRestoreHiddenSiblings(itemView, nil);
        DKInsProfRestoreBg(itemView);
        return;
    }

    // 采集原标签文字（作品 / 喜欢 / 收藏 / 私密 / 推荐）用于映射对应 Instagram 矢量图标
    NSString *title = @"";
    UILabel *bestLabel = nil;
    for (UIView *sub in itemView.subviews) {
        if (sub == iconOverlay) continue;
        if ([sub isKindOfClass:UILabel.class]) {
            UILabel *l = (UILabel *)sub;
            if (l.text.length > title.length) {
                title = l.text;
                bestLabel = l;
            }
        }
    }
    if (!title.length) return;

    BOOL dark = (itemView.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    BOOL selected = DKInsSegmentItemIsSelected(itemView, bestLabel, dark);
    objc_setAssociatedObject(itemView, &kDKInsProfTabSelectedKey, @(selected), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    DKInsProfSaveAndSetBg(itemView, UIColor.clearColor);
    DKInsProfHideNativeSiblings(itemView, iconOverlay);
    if (!iconOverlay) {
        iconOverlay = [[UIImageView alloc] initWithFrame:CGRectZero];
        iconOverlay.contentMode = UIViewContentModeCenter;
        iconOverlay.userInteractionEnabled = NO;
        objc_setAssociatedObject(itemView, &kDKInsProfTabIconKey, iconOverlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (iconOverlay.superview != itemView) [itemView addSubview:iconOverlay];
    iconOverlay.frame = itemView.bounds;
    iconOverlay.image = DKInstagramProfileTabIconForTitle(title, selected, dark);

    UIView *seg = DKInsFindAncestorSegmentView(itemView);
    if (seg) DKInsSyncProfileSegmentView(seg);
}

void DKInstagramProfileRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramProfileRefresh(); });
        return;
    }
    for (AWEProfileNavigationContainerView *nav in gDKInsProfileNavViews.allObjects) {
        DKInsSyncProfileNavContainer(nav);
    }
    for (UIView *item in gDKInsProfileTabItems.allObjects) {
        DKInsSyncProfileSegmentItem(item);
    }
    for (UIView *seg in gDKInsProfileSegmentViews.allObjects) {
        DKInsSyncProfileSegmentView(seg);
    }
    for (UIViewController *vc in gDKInsProfileVCs.allObjects) {
        DKInsProfRequestStatusBarUpdate(vc);
        for (UIViewController *child in vc.childViewControllers) {
            if ([NSStringFromClass([child class]) containsString:@"AWEProfileHeaderContainer"]) {
                DKInsSyncProfileHeaderVC((AWEProfileHeaderContainerViewController *)child);
            }
        }
    }
}

#pragma mark - Hooks（严格按 DKInstagramProfileUIActive() 隔离，关闭即时还原）

%hook AWEProfileNavigationContainerView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfNavOverlayKey)) {
        DKInsSyncProfileNavContainer(self);
    }
}

%end

%group DKInsProfileHeaderHooks
%hook AWEProfileHeaderContainerViewController

- (void)viewDidLayoutSubviews {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfHeaderOverlayKey)) {
        DKInsSyncProfileHeaderVC(self);
    }
}

- (double)headerViewHeight {
    double orig = %orig;
    if (!DKInstagramProfileUIActive()) return orig;
    UIViewController *owner = DKInsProfOwningVCForView(self.viewIfLoaded) ?: self.parentViewController;
    if (!owner) return orig;
    DKInstagramProfileHeaderView *insHeader = objc_getAssociatedObject(self, &kDKInsProfHeaderOverlayKey);
    CGFloat w = self.isViewLoaded ? CGRectGetWidth(self.view.bounds) : CGRectGetWidth(UIScreen.mainScreen.bounds);
    CGFloat topSafe = self.isViewLoaded ? self.view.safeAreaInsets.top : 54.0;
    if (topSafe < 20.0) topSafe = 54.0;
    CGFloat h = insHeader ? [insHeader preferredHeightForWidth:w] : (DKInsProfVCIsSelf(owner) ? 236.0 : 216.0);
    return topSafe + 44.0 + h;
}

%end
%end

%group DKInsProfileHomeHooks
%hook AWEUserHomeViewControllerV2

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileVCs addObject:self];
        DKInsProfRequestStatusBarUpdate(self);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileVCs addObject:self];
        DKInstagramProfileRefresh();
    }
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramProfileUIActive()) return %orig;
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

- (UIViewController *)childViewControllerForStatusBarStyle {
    if (DKInstagramProfileUIActive()) return nil;
    return %orig;
}

%end
%end

%group DKInsProfileDetailHooks
%hook AWEUserDetailViewControllerV2

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileVCs addObject:self];
        DKInsProfRequestStatusBarUpdate(self);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileVCs addObject:self];
        DKInstagramProfileRefresh();
    }
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramProfileUIActive()) return %orig;
    BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

- (UIViewController *)childViewControllerForStatusBarStyle {
    if (DKInstagramProfileUIActive()) return nil;
    return %orig;
}

%end
%end

%group DKInsProfileSegmentViewHooks
%hook AWERLSegmentView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfSegHairlineKey)) {
        DKInsSyncProfileSegmentView(self);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window && (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfSegHairlineKey))) {
        DKInsSyncProfileSegmentView(self);
    }
}

%end
%end

%group DKInsProfileSegmentHooks
%hook AWERLSegmentItemView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfTabIconKey)) {
        DKInsSyncProfileSegmentItem(self);
    }
}

%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEProfileHeaderContainerViewController")) {
        %init(DKInsProfileHeaderHooks);
    }
    if (NSClassFromString(@"AWEUserHomeViewControllerV2")) {
        %init(DKInsProfileHomeHooks);
    }
    if (NSClassFromString(@"AWEUserDetailViewControllerV2")) {
        %init(DKInsProfileDetailHooks);
    }
    if (NSClassFromString(@"AWERLSegmentView")) {
        %init(DKInsProfileSegmentViewHooks);
    }
    if (NSClassFromString(@"AWERLSegmentItemView")) {
        %init(DKInsProfileSegmentHooks);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:DKInstagramSelfNoteDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (DKInstagramProfileUIActive()) DKInstagramProfileRefresh();
    }];
}
