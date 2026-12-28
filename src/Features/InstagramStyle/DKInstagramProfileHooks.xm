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

#import "DKInstagramPalette.h"
#import "DKInstagramSystemThemeSync.h"
#import "DKInstagramProfileViews.h"
#import "DKProfileClean.h"
#import "DKProfilePublishInfo.h"
#import <arpa/inet.h>
#import "DKInstagramNoteComposer.h"
#import "DKInstagramRuntimeBridge.h"
#import "DKInstagramStyle.h"
#import "DKProfileMixGeometry.h"
#import "DKContextSearchRouter.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>

@interface AWERLTabListViewController : UIViewController
@end

@interface AWERLPageViewController : UIViewController
@end

@interface AWEUserHomeViewControllerV2 : UIViewController
@end

@interface AWEUserDetailViewControllerV2 : UIViewController
@end

@interface AWEProfileHeaderContainerViewController : UIViewController
@end

@interface AWEProfileNavigationPlatformV2DualContainerView : UIView
@end

@interface AWEProfileNormalBannerView : UIView
@end

@interface AWERLSegmentView : UIView
@end

@interface AWERLSegmentItemView : UIView
@end

@interface AWERLTabListTopView : UIView
@end

@interface AWEProfileHeaderMyProfileViewController : UIViewController
@end

@interface AWEProfileSocialStatisticViewV2 : UIView
@end

static NSHashTable<UICollectionViewCell *> *gCategoryHeaders;
static char kDKInsProfNavOverlayKey;
static char kDKInsProfHeaderOverlayKey;
static char kDKInsProfHeaderRenderSigKey;
static char kDKInsProfSavedAlphaKey;
static char kDKInsProfSavedSegFrameKey;
static char kDKInsProfSavedScrollStateKey;
static char kDKInsProfSavedSubCenterKey;
static BOOL gDKInsUpdatingProfileHeader = NO;
static char kDKInsProfSavedBgKey;
static char kDKInsProfBannerAlphaKey;
static char kDKInsProfTabIconKey;
static char kDKInsProfTabSelectedKey;
static char kDKInsProfTabRenderSigKey;
static NSInteger gDKInsProfLastTabOrderActive = -1;
static char kDKInsProfSegHairlineKey;
static char kDKInsProfSegUnderlineKey;

static NSHashTable<UIViewController *> *gDKInsProfileVCs = nil;
static NSHashTable<AWEProfileHeaderContainerViewController *> *gDKInsProfileHeaders = nil;
static NSHashTable<UIView *> *gDKInsProfileNavViews = nil;
static NSMapTable<UIView *, UIViewController *> *gDKInsProfileNavOwners;
static NSMapTable<UIViewController *, UIView *> *gDKInsProfileOwnerNavContainers;
static NSHashTable<AWEProfileNormalBannerView *> *gDKInsProfileBanners = nil;
static NSHashTable<UIView *> *gDKInsProfileSegmentViews = nil;
static NSHashTable<UIView *> *gDKInsProfileTabItems = nil;
static NSHashTable<UIView *> *gDKInsProfileTabTopViews = nil;

#pragma mark - 真实用户信息抽取与原生路由

static id DKInsProfSafeVal(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DKInsProfFirstURL(id urlModel) {
    if (!urlModel) return nil;
    NSString *fallback = nil;
    for (NSString *k in @[ @"originURLList", @"URLList", @"urlList" ]) {
        id arr = DKInsProfSafeVal(urlModel, k);
        if (![arr isKindOfClass:NSArray.class]) continue;
        for (id s in (NSArray *)arr) {
            if (![s isKindOfClass:NSString.class] || ![(NSString *)s hasPrefix:@"http"]) continue;
            NSString *urlStr = (NSString *)s;
            if (!fallback) fallback = urlStr;
            NSString *lower = urlStr.lowercaseString;
            if ([lower containsString:@".jpeg"] || [lower containsString:@".jpg"] || [lower containsString:@".png"]) {
                return urlStr;
            }
            if (![lower containsString:@".webp"] && ![lower containsString:@".heic"] && ![lower containsString:@".avif"]) {
                return urlStr;
            }
        }
    }
    return fallback;
}

static NSString *DKInsProfBestAvatarURLFromUser(id user) {
    if (!user) return nil;
    for (NSString *key in @[ @"avatarLarger", @"avatarMedium", @"avatarThumb", @"avatar168FromThumbnail", @"avatar300FromThumbnail" ]) {
        NSString *u = DKInsProfFirstURL(DKInsProfSafeVal(user, key));
        if (u.length) return u;
    }
    return nil;
}

static NSInteger DKInsProfScoreUserCandidate(id user) {
    if (!user) return -1;
    NSInteger score = 1;
    NSString *nick = DKInsProfSafeVal(user, @"nickname");
    if ([nick isKindOfClass:NSString.class] && nick.length > 0) score += 4;
    NSString *sig = DKInsProfSafeVal(user, @"signature");
    if ([sig isKindOfClass:NSString.class] && sig.length > 0) score += 2;
    if (DKInsProfBestAvatarURLFromUser(user).length > 0) score += 8;
    NSArray<NSString *> *countKeys = @[ @"awemeCount", @"followerCount", @"followingCount" ];
    for (NSString *key in countKeys) {
        id count = DKInsProfSafeVal(user, key);
        if ([count respondsToSelector:@selector(longLongValue)] && [count longLongValue] > 0) score += 8;
    }
    NSString *uid = DKInsProfSafeVal(user, @"uniqueID") ?: DKInsProfSafeVal(user, @"shortID");
    if ([uid isKindOfClass:NSString.class] && uid.length > 0 && ![uid isEqualToString:@"0"]) score += 4;
    return score;
}

static BOOL DKInsProfVCIsSelf(UIViewController *vc) {
    if (!vc) return NO;
    NSString *cls = NSStringFromClass([vc class]);
    return [cls containsString:@"AWEUserHome"];
}

static void DKInsProfConsiderUser(id candidate, id *bestUser, NSInteger *bestScore) {
    if (!candidate || candidate == *bestUser) return;
    NSInteger s = DKInsProfScoreUserCandidate(candidate);
    if (s > *bestScore) {
        *bestScore = s;
        *bestUser = candidate;
    }
}

static id DKInsProfInvokeObjectGetter(id target, NSString *selName) {
    if (!target || !selName.length) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2 || strcmp(sig.methodReturnType, "@") != 0) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static void DKInsProfConsiderHeaderTree(UIViewController *hdr, id *bestUser, NSInteger *bestScore) {
    if (![hdr isKindOfClass:UIViewController.class]) return;
    DKInsProfConsiderUser(DKInsProfSafeVal(hdr, @"user"), bestUser, bestScore);
    DKInsProfConsiderUser(DKInsProfSafeVal(hdr, @"userModel"), bestUser, bestScore);
    DKInsProfConsiderUser(DKInsProfSafeVal(DKInsProfSafeVal(hdr, @"context"), @"user"), bestUser, bestScore);
    for (UIViewController *child in hdr.childViewControllers) {
        DKInsProfConsiderUser(DKInsProfSafeVal(child, @"user"), bestUser, bestScore);
        DKInsProfConsiderUser(DKInsProfSafeVal(child, @"userModel"), bestUser, bestScore);
        DKInsProfConsiderUser(DKInsProfSafeVal(DKInsProfSafeVal(child, @"context"), @"user"), bestUser, bestScore);
    }
}

static id DKInsProfUserForVCWithHeader(UIViewController *vc, UIViewController *headerVC) {
    id best = nil;
    NSInteger bestScore = -1;
    if (headerVC) {
        DKInsProfConsiderHeaderTree(headerVC, &best, &bestScore);
    }
    if (vc) {
        NSArray<NSString *> *keys = DKInsProfVCIsSelf(vc) ? @[ @"user", @"userModel", @"currentUser" ]
                                                          : @[ @"user", @"userModel" ];
        for (NSString *k in keys) {
            DKInsProfConsiderUser(DKInsProfSafeVal(vc, k), &best, &bestScore);
        }
        for (NSString *ctxKey in @[ @"context", @"profileContext", @"detailContext" ]) {
            id ctx = DKInsProfSafeVal(vc, ctxKey);
            if (ctx) {
                DKInsProfConsiderUser(DKInsProfSafeVal(ctx, @"user"), &best, &bestScore);
                DKInsProfConsiderUser(DKInsProfSafeVal(ctx, @"userModel"), &best, &bestScore);
            }
        }
        DKInsProfConsiderUser(DKInsProfInvokeObjectGetter(vc, @"getUserModel"), &best, &bestScore);
        DKInsProfConsiderUser(DKInsProfInvokeObjectGetter(vc, @"userForTabVC"), &best, &bestScore);
        id tabHelper = DKInsProfSafeVal(vc, @"tabHelper");
        if (tabHelper) DKInsProfConsiderUser(DKInsProfSafeVal(tabHelper, @"user"), &best, &bestScore);
        id hdr = DKInsProfSafeVal(vc, @"profileHeaderVC") ?: DKInsProfSafeVal(vc, @"headerViewController");
        if ([hdr isKindOfClass:UIViewController.class] && hdr != headerVC) {
            DKInsProfConsiderHeaderTree((UIViewController *)hdr, &best, &bestScore);
        }
    }
    if (!best && vc && DKInsProfVCIsSelf(vc)) {
        @try {
            Class svcCls = NSClassFromString(@"AWEUserService");
            if (svcCls && [svcCls respondsToSelector:NSSelectorFromString(@"sharedService")]) {
                id svc = ((id (*)(id, SEL))objc_msgSend)(svcCls, NSSelectorFromString(@"sharedService"));
                id imp = DKInsProfSafeVal(svc, @"serviceImp") ?: svc;
                best = DKInsProfSafeVal(imp, @"currentLoginUser") ?: DKInsProfSafeVal(imp, @"currentUser");
            }
        } @catch (__unused NSException *e) {}
    }
    return best;
}

static id DKInsProfUserForVC(UIViewController *vc) {
    return DKInsProfUserForVCWithHeader(vc, nil);
}

static UIView *DKInsProfFindSubviewByClassNameMaxDepth(UIView *root, NSString *classNameSubstr, NSUInteger maxDepth) {
    if (!root || !classNameSubstr.length) return nil;
    if ([root isKindOfClass:DKInstagramProfileNavBarView.class]
        || [root isKindOfClass:DKInstagramProfileHeaderView.class]) {
        return nil;
    }
    if ([NSStringFromClass(root.class) containsString:classNameSubstr]) {
        return root;
    }
    if (maxDepth == 0) return nil;
    for (UIView *sub in root.subviews) {
        UIView *hit = DKInsProfFindSubviewByClassNameMaxDepth(sub, classNameSubstr, maxDepth - 1);
        if (hit) return hit;
    }
    return nil;
}

static UIImage *DKInsProfExtractNativeAvatarImage(UIView *headerRoot) {
    if (!headerRoot) return nil;
    UIView *avatarRoot = DKInsProfFindSubviewByClassNameMaxDepth(headerRoot, @"AWEProfileHeaderAvatar", 4)
        ?: DKInsProfFindSubviewByClassNameMaxDepth(headerRoot, @"AWEUserAvatarView", 4);
    if (!avatarRoot) return nil;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:avatarRoot];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:UIImageView.class]) {
            UIImage *im = ((UIImageView *)cur).image;
            if (im && im.size.width >= 36.0 && im.size.height >= 36.0
                && CGRectGetWidth(cur.bounds) >= 48.0) {
                return im;
            }
        }
        [q addObjectsFromArray:cur.subviews];
    }
    return nil;
}

static NSString *DKInsCleanDouyinIDString(id rawObj) {
    if (![rawObj isKindOfClass:NSString.class]) return nil;
    NSCharacterSet *trimSet = [NSCharacterSet characterSetWithCharactersInString:@":：，, \t\r\n\uFFFC"];
    NSString *s = [(NSString *)rawObj stringByTrimmingCharactersInSet:trimSet];
    if (s.length == 0 || [s isEqualToString:@"0"]) return nil;
    return s;
}

static NSString *DKInsExtractDouyinIDFromUser(id user) {
    if (!user) return nil;
    SEL dispSel = NSSelectorFromString(@"displayID");
    if ([user respondsToSelector:dispSel]) {
        @try {
            id disp = ((id (*)(id, SEL))objc_msgSend)(user, dispSel);
            NSString *clean = DKInsCleanDouyinIDString(disp);
            if (clean.length) return clean;
        } @catch (__unused NSException *e) {}
    }
    for (NSString *key in @[ @"uniqueID", @"shortID" ]) {
        NSString *clean = DKInsCleanDouyinIDString(DKInsProfSafeVal(user, key));
        if (clean.length) return clean;
    }
    return nil;
}

static DKInsProfileSnapshot *DKInsProfBuildSnapshotWithHeader(UIViewController *vc, UIViewController *headerVC, UIView *headerRoot) {
    DKInsProfileSnapshot *snap = [DKInsProfileSnapshot new];
    snap.isSelfProfile = DKInsProfVCIsSelf(vc);
    id user = DKInsProfUserForVCWithHeader(vc, headerVC);
    if (!user) {
        snap.displayName = snap.isSelfProfile ? @"我的主页" : @"用户";
        snap.handleText = snap.displayName;
        return snap;
    }
    NSString *nick = DKInsProfSafeVal(user, @"nickname");
    NSString *uid = DKInsExtractDouyinIDFromUser(user);
    snap.displayName = ([nick isKindOfClass:NSString.class] && nick.length) ? nick : @"抖音用户";
    snap.handleText = uid.length ? uid : snap.displayName;

    NSString *sig = DKInsProfSafeVal(user, @"signature");
    snap.bioText = ([sig isKindOfClass:NSString.class]) ? [sig stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
    snap.metaPillText = nil;

    snap.avatarURL = DKInsProfBestAvatarURLFromUser(user);
    snap.avatarImage = DKInsProfExtractNativeAvatarImage(headerRoot);

    snap.postCount = [DKInsProfSafeVal(user, @"awemeCount") longLongValue];
    snap.followerCount = [DKInsProfSafeVal(user, @"followerCount") longLongValue];
    snap.followingCount = [DKInsProfSafeVal(user, @"followingCount") longLongValue];
    snap.followStatus = [DKInsProfSafeVal(user, @"followStatus") integerValue];

    // 从评论区首次点进他人主页时，入口传入的占位 user 常只有昵称/头像而三项计数为 0，
    // 待原生 AWEProfileSocialStatisticViewV2 与作品分栏拿到真实计数文本时立即补齐，杜绝停留在 0/0/0。
    if ((snap.followerCount <= 0 || snap.followingCount <= 0) && headerRoot) {
        UIView *statView = DKInsProfFindSubviewByClassNameMaxDepth(headerRoot, @"AWEProfileSocialStatisticView", 7);
        if (statView) {
            for (UIView *sub in statView.subviews) {
                if (![sub isKindOfClass:UIControl.class]) continue;
                NSString *kindText = nil;
                NSString *numText = nil;
                for (UIView *child in sub.subviews) {
                    if (![child isKindOfClass:UILabel.class]) continue;
                    NSString *t = [((UILabel *)child).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if (!t.length) continue;
                    if ([t containsString:@"粉丝"] || [t containsString:@"关注"] || [t containsString:@"获赞"]) {
                        kindText = t;
                    } else {
                        numText = t;
                    }
                }
                if (kindText && numText.length) {
                    NSScanner *sc = [NSScanner scannerWithString:[numText stringByReplacingOccurrencesOfString:@"," withString:@""]];
                    double val = 0.0;
                    if ([sc scanDouble:&val] && isfinite(val) && val > 0.0) {
                        NSString *rest = [[numText substringFromIndex:sc.scanLocation] lowercaseString];
                        if ([rest containsString:@"亿"]) val *= 100000000.0;
                        else if ([rest containsString:@"万"] || [rest containsString:@"w"]) val *= 10000.0;
                        long long parsed = llround(val);
                        if (parsed > 0) {
                            if ([kindText containsString:@"粉丝"] && snap.followerCount <= 0) snap.followerCount = parsed;
                            else if ([kindText containsString:@"关注"] && snap.followingCount <= 0) snap.followingCount = parsed;
                        }
                    }
                }
            }
        }
    }
    if (snap.postCount <= 0 && vc.isViewLoaded) {
        UIView *seg = DKInsProfFindSubviewByClassNameMaxDepth(vc.view, @"AWERLSegmentView", 8);
        if (seg) {
            NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:seg];
            for (NSUInteger cursor = 0; cursor < q.count && snap.postCount <= 0; ++cursor) {
                UIView *cur = q[cursor];
                if ([cur isKindOfClass:UILabel.class]) {
                    NSString *t = [((UILabel *)cur).text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    if ([t hasPrefix:@"作品"]) {
                        NSString *tail = [[t substringFromIndex:2] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                        NSScanner *sc = [NSScanner scannerWithString:[tail stringByReplacingOccurrencesOfString:@"," withString:@""]];
                        double val = 0.0;
                        if (tail.length && [sc scanDouble:&val] && isfinite(val) && val > 0.0) {
                            NSString *rest = [[tail substringFromIndex:sc.scanLocation] lowercaseString];
                            if ([rest containsString:@"亿"]) val *= 100000000.0;
                            else if ([rest containsString:@"万"] || [rest containsString:@"w"]) val *= 10000.0;
                            snap.postCount = llround(val);
                        }
                    }
                }
                [q addObjectsFromArray:cur.subviews];
            }
        }
    }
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

static UIView *DKInsProfFindSubviewByClassName(UIView *root, NSString *classNameSubstr) {
    return DKInsProfFindSubviewByClassNameMaxDepth(root, classNameSubstr, 9);
}

static BOOL DKInsProfInvokeTapUpward(UIView *view) {
    if (!view) return NO;
    if (DKInsInvokeNativeTapOnView(view)) return YES;
    UIView *anc = view.superview;
    for (int depth = 0; depth < 3 && anc; depth++, anc = anc.superview) {
        if ([anc isKindOfClass:DKInstagramProfileNavBarView.class]
            || [anc isKindOfClass:DKInstagramProfileHeaderView.class]) break;
        if ([anc isKindOfClass:UIControl.class]) {
            UIControl *ctrl = (UIControl *)anc;
            if (ctrl.allTargets.count > 0) {
                [ctrl sendActionsForControlEvents:UIControlEventTouchUpInside];
                return YES;
            }
        }
        for (UIGestureRecognizer *gr in anc.gestureRecognizers) {
            if ([gr isKindOfClass:UITapGestureRecognizer.class]
                && ((UITapGestureRecognizer *)gr).numberOfTapsRequired <= 1) {
                if (DKInsInvokeNativeTapOnView(anc)) return YES;
            }
        }
    }
    return NO;
}

static BOOL DKInsProfTriggerNativeButtonInTree(UIView *root, NSArray<NSString *> *keywords) {
    if (!root || keywords.count == 0) return NO;
    NSMutableArray<UIView *> *controls = [NSMutableArray array];
    NSMutableArray<UIView *> *others = [NSMutableArray array];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ([cur isKindOfClass:DKInstagramProfileNavBarView.class]
            || [cur isKindOfClass:DKInstagramProfileHeaderView.class]) continue;

        NSString *cls = NSStringFromClass(cur.class);
        NSString *a11y = cur.accessibilityLabel ?: @"";
        NSString *title = [cur isKindOfClass:UIButton.class] ? ([(UIButton *)cur currentTitle] ?: @"") : @"";
        NSString *lblText = [cur isKindOfClass:UILabel.class] ? ([(UILabel *)cur text] ?: @"") : @"";
        BOOL hit = NO;
        for (NSString *kw in keywords) {
            if ([cls containsString:kw]
                || [a11y containsString:kw]
                || [title containsString:kw]
                || [lblText containsString:kw]) {
                hit = YES;
                break;
            }
        }
        if (hit) {
            if ([cur isKindOfClass:UIControl.class] && ((UIControl *)cur).allTargets.count > 0) {
                [controls addObject:cur];
            } else {
                [others addObject:cur];
            }
        }
        [q addObjectsFromArray:cur.subviews];
    }
    for (UIView *c in controls) {
        if (DKInsProfInvokeTapUpward(c)) return YES;
    }
    for (UIView *v in others) {
        if (DKInsProfInvokeTapUpward(v)) return YES;
    }
    return NO;
}

static BOOL DKInsProfTriggerSocialStatistic(UIViewController *headerVC,
                                            UIViewController *ownerVC,
                                            NSString *labelKeyword,
                                            long long itemTag) {
    UIView *searchRoot = headerVC.viewIfLoaded ?: ownerVC.viewIfLoaded;
    if (!searchRoot) return NO;

    // 1. 优先命中抖音 41.x 真实 AWEProfileSocialStatisticViewV2 内对应 UIControl（tag=1 粉丝 / tag=2 关注）
    UIView *statView = DKInsProfFindSubviewByClassName(searchRoot, @"AWEProfileSocialStatisticView");
    if (statView) {
        UIControl *matchedByText = nil;
        UIControl *matchedByTag = nil;
        for (UIView *sub in statView.subviews) {
            if (![sub isKindOfClass:UIControl.class]) continue;
            UIControl *ctrl = (UIControl *)sub;
            if (ctrl.tag == itemTag && !matchedByTag) {
                matchedByTag = ctrl;
            }
            if (labelKeyword.length) {
                for (UIView *child in ctrl.subviews) {
                    if ([child isKindOfClass:UILabel.class]) {
                        NSString *t = ((UILabel *)child).text ?: @"";
                        if ([t containsString:labelKeyword]) {
                            matchedByText = ctrl;
                            break;
                        }
                    }
                }
            }
        }
        UIControl *targetCtrl = matchedByText ?: matchedByTag;
        if (targetCtrl) {
            if (targetCtrl.allTargets.count > 0) {
                [targetCtrl sendActionsForControlEvents:UIControlEventTouchUpInside];
                return YES;
            }
            SEL tapSel = NSSelectorFromString(@"p_handleTap:");
            if ([statView respondsToSelector:tapSel]) {
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(statView, tapSel, targetCtrl);
                    return YES;
                } @catch (__unused NSException *e) {}
            }
        }
    }

    // 2. 次选：直接调用 AWEProfileHeaderSocialStatisticCollectionViewCellV2.handleClickWithItemId:
    UIView *statCell = DKInsProfFindSubviewByClassName(searchRoot, @"AWEProfileHeaderSocialStatisticCollectionViewCell");
    SEL cellClickSel = NSSelectorFromString(@"handleClickWithItemId:");
    if (statCell && [statCell respondsToSelector:cellClickSel]) {
        @try {
            ((void (*)(id, SEL, long long))objc_msgSend)(statCell, cellClickSel, itemTag);
            return YES;
        } @catch (__unused NSException *e) {}
    }

    // 3. 第三级：直接调用 headerVC 或子控制器 AWEProfileHeaderMyProfileViewController 的 relationBtnClickedWithTag:
    SEL relSel = NSSelectorFromString(@"relationBtnClickedWithTag:");
    NSMutableArray<UIViewController *> *vcs = [NSMutableArray array];
    if (headerVC) {
        [vcs addObject:headerVC];
        [vcs addObjectsFromArray:headerVC.childViewControllers];
    }
    if (ownerVC) {
        [vcs addObject:ownerVC];
        [vcs addObjectsFromArray:ownerVC.childViewControllers];
    }
    for (UIViewController *vc in vcs) {
        if ([vc respondsToSelector:relSel]) {
            @try {
                ((void (*)(id, SEL, long long))objc_msgSend)(vc, relSel, itemTag);
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }
    return NO;
}

static BOOL DKInsProfTriggerHomeShortcutEdit(UIViewController *headerVC, UIViewController *ownerVC) {
    UIView *root = headerVC.viewIfLoaded ?: ownerVC.viewIfLoaded;
    UIView *shortcut = DKInsProfFindSubviewByClassName(root, @"AWEProfileHeaderHomeShortcutView");
    if (shortcut) {
        id editBtn = DKInsProfSafeVal(shortcut, @"editButton");
        if ([editBtn isKindOfClass:UIControl.class] && ((UIControl *)editBtn).allTargets.count > 0) {
            [(UIControl *)editBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
        SEL editSel = NSSelectorFromString(@"editProfile:");
        if ([shortcut respondsToSelector:editSel]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(shortcut, editSel, editBtn);
                return YES;
            } @catch (__unused NSException *e) {}
        }
        id blockObj = DKInsProfSafeVal(shortcut, @"editButtonClicked");
        if (blockObj) {
            @try {
                ((void (^)(void))blockObj)();
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }
    return DKInsProfTriggerNativeButtonInTree(root, @[ @"编辑主页", @"编辑资料", @"EditProfile" ]);
}

static BOOL DKInsProfTriggerShareSelfProfile(UIViewController *headerVC, UIViewController *ownerVC) {
    UIView *root = headerVC.viewIfLoaded ?: ownerVC.viewIfLoaded;
    // 1. 抖音 41.x 个人主页「我的二维码 / 分享名片」原生直通入口（AWEProfileHeaderNameLabelContainerView.qrcodeIconTapped）
    UIView *nameContainer = DKInsProfFindSubviewByClassName(root, @"AWEProfileHeaderNameLabelContainerView");
    SEL qrSel = NSSelectorFromString(@"qrcodeIconTapped");
    if (nameContainer && [nameContainer respondsToSelector:qrSel]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(nameContainer, qrSel);
            return YES;
        } @catch (__unused NSException *e) {}
    }
    // 2. 次选：命中姓名区的「我的二维码」或「分享主页」控件
    if (DKInsProfTriggerNativeButtonInTree(root, @[ @"我的二维码", @"分享主页", @"QRCode", @"Share" ])) {
        return YES;
    }
    if (ownerVC.viewIfLoaded && DKInsProfTriggerNativeButtonInTree(ownerVC.viewIfLoaded, @[ @"我的二维码", @"分享主页", @"分享", @"Share" ])) {
        return YES;
    }
    // 3. 兜底：使用 AWEShareService 分享当前用户或打开二维码名片路由
    id user = DKInsProfUserForVC(ownerVC);
    Class shareSvc = NSClassFromString(@"AWEShareService");
    if (shareSvc && user && [shareSvc respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
        @try {
            id svc = ((id (*)(id, SEL))objc_msgSend)(shareSvc, NSSelectorFromString(@"sharedInstance"));
            for (NSString *selName in @[ @"showPanelWithUser:onViewController:", @"showPanelWithUser:extraLogInfo:onViewController:" ]) {
                SEL s = NSSelectorFromString(selName);
                if (svc && [svc respondsToSelector:s]) {
                    if ([selName containsString:@"extraLogInfo"]) {
                        ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, s, user, nil, ownerVC);
                    } else {
                        ((void (*)(id, SEL, id, id))objc_msgSend)(svc, s, user, ownerVC);
                    }
                    return YES;
                }
            }
        } @catch (__unused NSException *e) {}
    }
    DKInsProfOpenURL(@"snssdk1128://qrcode");
    return YES;
}

static BOOL DKInsProfTriggerAddFriends(UIViewController *headerVC, UIViewController *ownerVC) {
    // 1. 抖音 41.x 顶栏 AWEProfileNavigationButton (a11y='添加好友')
    if (ownerVC.viewIfLoaded && DKInsProfTriggerNativeButtonInTree(ownerVC.viewIfLoaded, @[ @"添加好友", @"添加朋友", @"AddFriend" ])) {
        return YES;
    }
    // 2. 次选：AWEProfileHeaderHomeShortcutView.addFriend: / addFriendButtonClicked
    UIView *shortcut = DKInsProfFindSubviewByClassName(headerVC.viewIfLoaded ?: ownerVC.viewIfLoaded, @"AWEProfileHeaderHomeShortcutView");
    if (shortcut) {
        SEL addSel = NSSelectorFromString(@"addFriend:");
        if ([shortcut respondsToSelector:addSel]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(shortcut, addSel, nil);
                return YES;
            } @catch (__unused NSException *e) {}
        }
        id blockObj = DKInsProfSafeVal(shortcut, @"addFriendButtonClicked");
        if (blockObj) {
            @try {
                ((void (^)(void))blockObj)();
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }
    DKInsProfOpenURL(@"snssdk1128://user/add_friends");
    return YES;
}

static BOOL DKInsProfTriggerSwitchAccount(UIViewController *ownerVC) {
    UIView *root = ownerVC.viewIfLoaded;
    UIView *nameContainer = DKInsProfFindSubviewByClassName(root, @"AWEProfileHeaderNameLabelContainerView");
    if (nameContainer) {
        id switchBtn = DKInsProfSafeVal(nameContainer, @"switchAccountButton");
        if ([switchBtn isKindOfClass:UIControl.class] && ((UIControl *)switchBtn).allTargets.count > 0) {
            [(UIControl *)switchBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
        for (NSString *selName in @[ @"switchAccountButtonTapped", @"showQuickSwitchAccountPanel" ]) {
            SEL sel = NSSelectorFromString(selName);
            if ([nameContainer respondsToSelector:sel]) {
                @try {
                    ((void (*)(id, SEL))objc_msgSend)(nameContainer, sel);
                    return YES;
                } @catch (__unused NSException *e) {}
            }
        }
    }
    return DKInsProfTriggerNativeButtonInTree(root, @[ @"切换账号", @"SwitchAccount" ]);
}

static BOOL DKInsProfTriggerSideBarMenu(UIView *nav, UIViewController *ownerVC) {
    UIView *sideBar = DKInsProfFindSubviewByClassName(nav ?: ownerVC.viewIfLoaded, @"AWELeftSideBarEntranceView");
    SEL tapSel = NSSelectorFromString(@"leftSideBarEntranceViewTapped:");
    if (sideBar && [sideBar respondsToSelector:tapSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(sideBar, tapSel, nil);
            return YES;
        } @catch (__unused NSException *e) {}
    }
    if (nav && DKInsProfTriggerNativeButtonInTree(nav, @[ @"菜单", @"侧边栏", @"SideBar", @"Menu", @"更多" ])) {
        return YES;
    }
    return DKInsProfTriggerNativeButtonInTree(ownerVC.viewIfLoaded, @[ @"菜单", @"侧边栏", @"SideBar" ]);
}

static void DKInsProfScrollToPostsSection(UIViewController *ownerVC) {
    if (!ownerVC) return;
    // 1. 切换分栏控制器到第 0 栏（作品）
    id tabList = DKInsProfSafeVal(ownerVC, @"tabListViewController");
    SEL scrollIdxSel = NSSelectorFromString(@"scrollToItemAtIndex:animated:");
    if (tabList && [tabList respondsToSelector:scrollIdxSel]) {
        @try {
            ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(tabList, scrollIdxSel, 0, YES);
        } @catch (__unused NSException *e) {}
    }
    UIView *seg = DKInsProfFindSubviewByClassName(ownerVC.viewIfLoaded, @"AWERLSegmentView");
    SEL segIdxSel = NSSelectorFromString(@"setSelectedIndex:animated:");
    if (seg && [seg respondsToSelector:segIdxSel]) {
        @try {
            ((void (*)(id, SEL, long long, BOOL))objc_msgSend)(seg, segIdxSel, 0, YES);
        } @catch (__unused NSException *e) {}
    }
    // 2. 平滑滚到作品列表区域（若已滚到下方则回到顶部，否则轻滑定位到作品栏）
    id curScroll = nil;
    SEL curScrollSel = NSSelectorFromString(@"currentScrollView");
    if ([ownerVC respondsToSelector:curScrollSel]) {
        @try { curScroll = ((id (*)(id, SEL))objc_msgSend)(ownerVC, curScrollSel); } @catch (__unused NSException *e) {}
    }
    if ([curScroll isKindOfClass:UIScrollView.class]) {
        UIScrollView *sv = (UIScrollView *)curScroll;
        CGFloat topY = -sv.adjustedContentInset.top;
        CGFloat targetY = (sv.contentOffset.y > topY + 28.0) ? topY : MIN(sv.contentSize.height - CGRectGetHeight(sv.bounds), topY + 180.0);
        if (targetY < topY) targetY = topY;
        [sv setContentOffset:CGPointMake(sv.contentOffset.x, targetY) animated:YES];
    }
}

static BOOL DKInsProfIsOwnerProfileVC(id candidate) {
    if (![candidate isKindOfClass:UIViewController.class]) return NO;
    NSString *cls = NSStringFromClass([candidate class]);
    return [cls containsString:@"AWEUserHomeViewController"] || [cls containsString:@"AWEUserDetailViewController"];
}

static UIViewController *DKInsProfOwningVCForView(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if (DKInsProfIsOwnerProfileVC(r)) {
            return (UIViewController *)r;
        }
        if ([r isKindOfClass:UIViewController.class]) {
            for (UIViewController *p = ((UIViewController *)r).parentViewController; p; p = p.parentViewController) {
                if (DKInsProfIsOwnerProfileVC(p)) return p;
            }
        }
    }
    return nil;
}

static UIViewController *DKInsProfResolveHeaderOwnerVC(UIViewController *headerVC) {
    if (!headerVC) return nil;
    if (headerVC.isViewLoaded) {
        UIViewController *byView = DKInsProfOwningVCForView(headerVC.view);
        if (byView) return byView;
    }
    for (UIViewController *p = headerVC.parentViewController; p; p = p.parentViewController) {
        if (DKInsProfIsOwnerProfileVC(p)) return p;
    }
    id delegate = DKInsProfSafeVal(headerVC, @"delegate");
    if (DKInsProfIsOwnerProfileVC(delegate)) return (UIViewController *)delegate;
    if ([delegate isKindOfClass:UIViewController.class]) {
        for (UIViewController *p = ((UIViewController *)delegate).parentViewController; p; p = p.parentViewController) {
            if (DKInsProfIsOwnerProfileVC(p)) return p;
        }
    }
    for (NSString *vcKey in @[ @"viewController", @"containerViewController", @"targetViewController", @"hostViewController" ]) {
        id cand = DKInsProfSafeVal(delegate, vcKey) ?: DKInsProfSafeVal(headerVC, vcKey);
        if (DKInsProfIsOwnerProfileVC(cand)) return (UIViewController *)cand;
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
        if (sub.alpha > 0.001 || !objc_getAssociatedObject(sub, &kDKInsProfSavedAlphaKey)) {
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
    if (![v.backgroundColor isEqual:bg]) v.backgroundColor = bg;
}

static void DKInsProfRestoreBg(UIView *v) {
    if (!v) return;
    id saved = objc_getAssociatedObject(v, &kDKInsProfSavedBgKey);
    if (saved) {
        v.backgroundColor = [saved isKindOfClass:UIColor.class] ? (UIColor *)saved : nil;
        objc_setAssociatedObject(v, &kDKInsProfSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static char kDKInsProfScrollOwnedKey;
static char kDKInsProfCellRowStyledKey;
static char kDKInsProfCellSavedBgKey;
static char kDKInsProfCellAppliedBgKey;
static char kDKInsProfCellSavedTextKey;
static char kDKInsProfCellAppliedTextKey;
static char kDKInsProfSavedGradColorsKey;
static char kDKInsProfAppliedGradColorsKey;
static char kDKInsProfSavedGradAlphaKey;
static char kDKInsProfNativeIconOrigImgKey;
static char kDKInsProfNativeIconAppliedImgKey;
static char kDKInsProfNativeIconAnalyzedKey;
static char kDKInsProfNativeIconDarkCacheKey;
static NSHashTable<UIScrollView *> *gDKInsProfileScrollViews = nil;

static BOOL DKProfileSurfaceThemeActive(void) {
    return DKInstagramProfileUIActive() || !DKAppearanceFollowsDouyin();
}

static UIColor *DKProfileEffectivePageBackground(BOOL dark) {
    if (!dark) return UIColor.whiteColor;
    return DKInstagramProfileUIActive() ? DKInsPageBackground(YES) : DKInsRGBColor(0x161616);
}

static UIColor *DKProfileEffectiveElevatedDarkFill(void) {
    return DKInstagramProfileUIActive() ? DKInsDarkControlColor() : DKInsRGBColor(0x26262A);
}

static BOOL DKProfImageIsDarkMonochromeIcon(UIImage *image) {
    if (!image || !image.CGImage) return NO;
    NSNumber *cached = objc_getAssociatedObject(image, &kDKInsProfNativeIconAnalyzedKey);
    if (cached) return cached.boolValue;

    const size_t side = 16;
    uint8_t rgba[16 * 16 * 4];
    memset(rgba, 0, sizeof(rgba));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rgba, side, side, 8, side * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, side, side), image.CGImage);
    CGContextRelease(ctx);

    NSUInteger opaqueCount = 0;
    NSUInteger darkNeutralCount = 0;
    for (size_t i = 0; i < side * side; i++) {
        uint8_t a = rgba[i * 4 + 3];
        if (a < 28) continue;
        opaqueCount++;
        CGFloat af = (CGFloat)a / 255.0;
        CGFloat r = MIN(1.0, ((CGFloat)rgba[i * 4 + 0] / 255.0) / af);
        CGFloat g = MIN(1.0, ((CGFloat)rgba[i * 4 + 1] / 255.0) / af);
        CGFloat b = MIN(1.0, ((CGFloat)rgba[i * 4 + 2] / 255.0) / af);
        CGFloat mx = MAX(r, MAX(g, b));
        CGFloat mn = MIN(r, MIN(g, b));
        if (mx <= 0.40 && (mx - mn) <= 0.14) darkNeutralCount++;
    }
    BOOL isDarkMono = (opaqueCount >= 3 && ((double)darkNeutralCount / (double)opaqueCount) >= 0.80);
    objc_setAssociatedObject(image, &kDKInsProfNativeIconAnalyzedKey, @(isDarkMono), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isDarkMono;
}

static UIImage *DKProfWhiteMonochromeIcon(UIImage *orig) {
    if (!orig) return nil;
    UIImage *cached = objc_getAssociatedObject(orig, &kDKInsProfNativeIconDarkCacheKey);
    if (cached) return cached;
    CGSize sz = orig.size;
    if (sz.width <= 0.5 || sz.height <= 0.5) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = orig.scale > 0 ? orig.scale : UIScreen.mainScreen.scale;
    fmt.opaque = NO;
    UIImage *tmpl = [orig imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIImage *whiteImg = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
        imageWithActions:^(__unused UIGraphicsImageRendererContext *rendererContext) {
            [[UIColor colorWithWhite:1.0 alpha:0.92] set];
            [tmpl drawInRect:CGRectMake(0.0, 0.0, sz.width, sz.height)];
        }];
    whiteImg = [whiteImg imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    if (whiteImg) {
        objc_setAssociatedObject(whiteImg, &kDKInsProfNativeIconAnalyzedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(orig, &kDKInsProfNativeIconDarkCacheKey, whiteImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return whiteImg;
}

static void DKInsProfSyncGradientView(UIView *gradView, BOOL active, BOOL dark, BOOL hideInInsMode) {
    if (!gradView) return;
    CALayer *rawLayer = gradView.layer;
    CAGradientLayer *gradLayer = [rawLayer isKindOfClass:CAGradientLayer.class] ? (CAGradientLayer *)rawLayer : nil;
    SEL gradLayerSel = NSSelectorFromString(@"gradientLayer");
    if (!gradLayer && [gradView respondsToSelector:gradLayerSel]) {
        id gl = ((id (*)(id, SEL))objc_msgSend)(gradView, gradLayerSel);
        if ([gl isKindOfClass:CAGradientLayer.class]) gradLayer = (CAGradientLayer *)gl;
    }

    NSNumber *savedAlpha = objc_getAssociatedObject(gradView, &kDKInsProfSavedGradAlphaKey);
    if (active && hideInInsMode && DKInstagramProfileUIActive()) {
        if (!savedAlpha) {
            objc_setAssociatedObject(gradView, &kDKInsProfSavedGradAlphaKey, @(gradView.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (gradView.alpha > 0.001) gradView.alpha = 0.0;
    } else if (savedAlpha) {
        gradView.alpha = savedAlpha.doubleValue;
        objc_setAssociatedObject(gradView, &kDKInsProfSavedGradAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (!gradLayer) return;
    NSArray *currentColors = gradLayer.colors;
    NSArray *appliedColors = objc_getAssociatedObject(gradView, &kDKInsProfAppliedGradColorsKey);
    BOOL stillOurs = (appliedColors && currentColors && [currentColors isEqualToArray:appliedColors]);
    NSArray *origColors = stillOurs ? objc_getAssociatedObject(gradView, &kDKInsProfSavedGradColorsKey) : currentColors;

    NSArray *targetColors = nil;
    if (active && dark && [origColors isKindOfClass:NSArray.class] && origColors.count > 0) {
        BOOL hasBrightNeutralStop = NO;
        NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:origColors.count];
        UIColor *darkBg = DKProfileEffectivePageBackground(YES);
        CGFloat dr = 0, dg = 0, db = 0, da = 1;
        [darkBg getRed:&dr green:&dg blue:&db alpha:&da];
        for (id item in origColors) {
            if (!item || CFGetTypeID((__bridge CFTypeRef)item) != CGColorGetTypeID()) {
                [mapped addObject:item];
                continue;
            }
            UIColor *col = [UIColor colorWithCGColor:(__bridge CGColorRef)item];
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([col getRed:&r green:&g blue:&b alpha:&a]) {
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                if (mn >= 0.70 && (mx - mn) <= 0.12) {
                    if (a >= 0.20) hasBrightNeutralStop = YES;
                    UIColor *rep = [UIColor colorWithRed:dr green:dg blue:db alpha:a];
                    [mapped addObject:(__bridge id)rep.CGColor];
                    continue;
                }
            }
            [mapped addObject:item];
        }
        if (hasBrightNeutralStop) targetColors = [mapped copy];
    }

    if (targetColors) {
        if (!currentColors || ![currentColors isEqualToArray:targetColors]) {
            objc_setAssociatedObject(gradView, &kDKInsProfSavedGradColorsKey, origColors, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(gradView, &kDKInsProfAppliedGradColorsKey, targetColors, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            gradLayer.colors = targetColors;
        }
    } else if (appliedColors) {
        if (stillOurs && origColors) gradLayer.colors = origColors;
        objc_setAssociatedObject(gradView, &kDKInsProfSavedGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(gradView, &kDKInsProfAppliedGradColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKInsProfSyncRowSurfaceView(UIView *view, BOOL active, BOOL dark, BOOL selectedSurface) {
    if (!view) return;
    UIColor *current = view.backgroundColor;
    UIColor *previous = objc_getAssociatedObject(view, &kDKInsProfCellAppliedBgKey);
    BOOL stillApplied = (previous && current && [current isEqual:previous]);
    UIColor *native = stillApplied ? objc_getAssociatedObject(view, &kDKInsProfCellSavedBgKey) : current;
    if ([native isKindOfClass:NSNull.class]) native = nil;

    BOOL insActive = DKInstagramProfileUIActive();
    UIColor *pageBg = DKProfileEffectivePageBackground(dark);
    UIColor *elevatedDark = DKProfileEffectiveElevatedDarkFill();
    UIColor *target = nil;
    if (active && [view isKindOfClass:UIScrollView.class]
        && (!native || [native isEqual:UIColor.clearColor])) {
        target = pageBg;
    } else if (active && native) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        UIColor *resolved = [native resolvedColorWithTraitCollection:view.traitCollection];
        if ([resolved getRed:&r green:&g blue:&b alpha:&a] && a >= 0.45) {
            CGFloat lightest = MAX(r, MAX(g, b));
            CGFloat darkest = MIN(r, MIN(g, b));
            if (lightest - darkest <= 0.11) {
                BOOL nativeDark = dark && (!insActive || DKInsUsesNativeDarkPalette());
                if (dark && darkest >= 0.70) {
                    BOOL isPillOrCard = (!insActive && view.layer.cornerRadius >= 3.5 && CGRectGetHeight(view.bounds) <= 84.0);
                    UIColor *fill = (selectedSurface || isPillOrCard) ? elevatedDark : pageBg;
                    target = (a >= 0.96) ? fill : [fill colorWithAlphaComponent:a];
                } else if (dark && !nativeDark && lightest <= 0.22) {
                    UIColor *fill = selectedSurface ? elevatedDark : pageBg;
                    target = (a >= 0.96) ? fill : [fill colorWithAlphaComponent:a];
                } else if (!dark && lightest <= 0.22) {
                    UIColor *fill = selectedSurface ? [UIColor colorWithWhite:0.93 alpha:1.0] : pageBg;
                    target = (a >= 0.96) ? fill : [fill colorWithAlphaComponent:a];
                }
            }
        }
    }

    if (target) {
        if (!current || ![current isEqual:target]) {
            objc_setAssociatedObject(view, &kDKInsProfCellSavedBgKey, native ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKInsProfCellAppliedBgKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.backgroundColor = target;
        }
    } else if (previous) {
        if (stillApplied) view.backgroundColor = native;
        objc_setAssociatedObject(view, &kDKInsProfCellSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKInsProfCellAppliedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKInsProfSyncRowLabelsRecursive(UIView *root, BOOL active, BOOL dark, int depth) {
    if (!root || depth > 4) return;
    if ([root isKindOfClass:UIImageView.class] || [root isKindOfClass:UIButton.class]) return;
    if (depth > 0 && root.layer.cornerRadius >= 4.0 && root.backgroundColor) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([[root.backgroundColor resolvedColorWithTraitCollection:root.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
            && a >= 0.35 && CGRectGetWidth(root.bounds) < 180.0) {
            return;
        }
    }

    SEL getColorSel = @selector(textColor);
    SEL setColorSel = @selector(setTextColor:);
    if ([root isKindOfClass:UILabel.class]
        || ([NSStringFromClass(root.class) containsString:@"YYLabel"]
            && [root respondsToSelector:getColorSel]
            && [root respondsToSelector:setColorSel])) {
        UIColor *current = ((UIColor *(*)(id, SEL))objc_msgSend)(root, getColorSel);
        UIColor *previous = objc_getAssociatedObject(root, &kDKInsProfCellAppliedTextKey);
        BOOL stillApplied = (previous && current && [current isEqual:previous]);
        UIColor *native = stillApplied ? objc_getAssociatedObject(root, &kDKInsProfCellSavedTextKey) : current;
        UIColor *target = nil;
        if (active && dark && [native isKindOfClass:UIColor.class]) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            UIColor *resolved = [native resolvedColorWithTraitCollection:root.traitCollection];
            if ([resolved getRed:&r green:&g blue:&b alpha:&a] && a >= 0.28) {
                CGFloat mx = MAX(r, MAX(g, b));
                CGFloat mn = MIN(r, MIN(g, b));
                if (mx <= 0.30 && (mx - mn) <= 0.11) {
                    target = (a >= 0.72)
                        ? [UIColor colorWithWhite:1.0 alpha:MAX(0.92, a)]
                        : [DKInsDarkSecondaryInk() colorWithAlphaComponent:MAX(0.70, a)];
                }
            }
        }
        if (target) {
            if (!current || ![current isEqual:target]) {
                objc_setAssociatedObject(root, &kDKInsProfCellSavedTextKey, native, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(root, &kDKInsProfCellAppliedTextKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                ((void (*)(id, SEL, UIColor *))objc_msgSend)(root, setColorSel, target);
            }
        } else if (previous) {
            if (stillApplied && [native isKindOfClass:UIColor.class]) {
                ((void (*)(id, SEL, UIColor *))objc_msgSend)(root, setColorSel, native);
            }
            objc_setAssociatedObject(root, &kDKInsProfCellSavedTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(root, &kDKInsProfCellAppliedTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    for (UIView *sub in root.subviews) {
        DKInsProfSyncRowLabelsRecursive(sub, active, dark, depth + 1);
    }
}

static void DKInsProfSyncListCellSurface(UIView *cell, UIView *contentView, UIView *bgView, UIView *selBgView, BOOL active, BOOL dark) {
    if (!NSThread.isMainThread || !cell || DKInsIsNativeSystemThemeSyncing()) return;
    DKInsSyncNativeSystemThemeWithOptions(cell, active, NO);
    if (!active && !objc_getAssociatedObject(cell, &kDKInsProfCellRowStyledKey)) return;

    DKInsProfSyncRowSurfaceView(cell, active, dark, NO);
    if (contentView) DKInsProfSyncRowSurfaceView(contentView, active, dark, NO);
    if (bgView) DKInsProfSyncRowSurfaceView(bgView, active, dark, NO);
    if (selBgView) DKInsProfSyncRowSurfaceView(selBgView, active, dark, YES);

    if (contentView) {
        CGFloat cw = CGRectGetWidth(contentView.bounds);
        CGFloat ch = CGRectGetHeight(contentView.bounds);
        for (UIView *sub in contentView.subviews) {
            if ([sub isKindOfClass:UIImageView.class] || [sub isKindOfClass:UIControl.class]) continue;
            if (cw > 40.0 && ch > 28.0
                && CGRectGetWidth(sub.frame) >= cw * 0.85
                && CGRectGetHeight(sub.frame) >= ch * 0.85
                && sub.layer.cornerRadius < 6.0) {
                DKInsProfSyncRowSurfaceView(sub, active, dark, NO);
            }
        }
        DKInsProfSyncRowLabelsRecursive(contentView, active, dark, 0);
    }
    objc_setAssociatedObject(cell, &kDKInsProfCellRowStyledKey, active ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL DKInsProfScrollIsOwned(UIScrollView *scroll) {
    if (!scroll) return NO;
    NSNumber *cached = objc_getAssociatedObject(scroll, &kDKInsProfScrollOwnedKey);
    if (cached) return cached.boolValue;
    if (!scroll.window) return NO;
    BOOL owned = (DKInsProfOwningVCForView(scroll) != nil);
    objc_setAssociatedObject(scroll, &kDKInsProfScrollOwnedKey, @(owned), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (owned) {
        if (!gDKInsProfileScrollViews) gDKInsProfileScrollViews = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileScrollViews addObject:scroll];
    }
    return owned;
}

// 顶部横幅与头像在网络图片加载前（例如从评论 @ 提及点进他人主页的前 ~0.2s）会露出浅灰/纯白占位底色，
// 在暗色模式下仅替换中性亮色占位底板，不触碰已加载图片与文案。
static void DKInsProfSyncPlaceholderSurface(UIView *root, BOOL active, BOOL dark, int depth) {
    if (!root || depth > 4) return;
    UIColor *cur = root.backgroundColor;
    UIColor *prev = objc_getAssociatedObject(root, &kDKInsProfCellAppliedBgKey);
    BOOL still = (prev && cur && [cur isEqual:prev]);
    UIColor *orig = still ? objc_getAssociatedObject(root, &kDKInsProfCellSavedBgKey) : cur;
    if ([orig isKindOfClass:NSNull.class]) orig = nil;

    UIColor *want = nil;
    if (active && dark) {
        if (orig) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([[orig resolvedColorWithTraitCollection:root.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a >= 0.45) {
                CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                if (lum >= 0.68 && (mx - mn) <= 0.14) {
                    want = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:a];
                }
            }
        } else if (depth == 0) {
            NSString *cls = NSStringFromClass(root.class);
            if ([cls containsString:@"AWEProfileNormalBannerView"] || [cls containsString:@"AWEProfileBannerBGCover"]) {
                want = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0];
            }
        }
    }
    if (want) {
        if (!cur || ![cur isEqual:want]) {
            objc_setAssociatedObject(root, &kDKInsProfCellSavedBgKey, orig ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(root, &kDKInsProfCellAppliedBgKey, want, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            root.backgroundColor = want;
        }
    } else if (prev) {
        if (still) root.backgroundColor = orig;
        objc_setAssociatedObject(root, &kDKInsProfCellSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(root, &kDKInsProfCellAppliedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:UILabel.class] || [sub isKindOfClass:UIButton.class]) continue;
        DKInsProfSyncPlaceholderSurface(sub, active, dark, depth + 1);
    }
}

static void DKInsProfSyncNativeHeaderDarkSubtree(UIView *root, BOOL active, BOOL dark, int depth) {
    if (!root || depth > 9) return;
    NSString *cls = NSStringFromClass(root.class);
    // 顶部横幅封面（Avatar / BannerBGCover）自带暗色图片遮罩与亮色文案，保持原生视觉不动，
    // 但暗色下压暗加载前的中性浅色占位底色，消除从 @ 提及点进他人主页时的短暂白闪。
    if ([cls containsString:@"AWEProfileNormalBannerView"]
        || [cls containsString:@"AWEProfileBannerBGCover"]
        || [cls containsString:@"AWEProfileAvatarCollectionViewCell"]) {
        DKInsProfSyncPlaceholderSurface(root, active, dark, 0);
        return;
    }
    if ([cls containsString:@"AWEProfileVideoPreview"]
        || [cls containsString:@"AWEProfileHeaderNameAreaSectionCell"]
        || [cls containsString:@"AWEProfileNavigationPlatform"]) {
        return;
    }

    // 头部透明承载容器（y=0..501 跨越顶部 0..237 横幅封面区，底部 237..542 由 AWEProfileHeaderTopCornerBGView 承载 #161616 圆角底板）：
    // 绝不能被 UIScrollView 规则刷成不透明 #161616，否则会在封面下半部盖出深灰色块！
    BOOL isTransparentHeaderHost = ([cls containsString:@"AWEProfileHeaderContainerView"]
        || [cls containsString:@"AWEProfileHeaderMyProfileView"]
        || [cls containsString:@"AWEProfileHeaderOtherProfileView"]
        || [cls containsString:@"AWEProfileHeaderDetailView"]
        || [cls containsString:@"AWEProfileHeaderCollectionView"]
        || [cls containsString:@"AWEProfileHeaderProvidedServiceCollectionView"]
        || [cls containsString:@"AWEProfileHeaderSeparator"]
        || [cls containsString:@"AWEProfileHeaderTopCornerSeparator"]
        || [cls containsString:@"AWEProfileHeaderRemindBannerCell"]);
    if (isTransparentHeaderHost) {
        if (objc_getAssociatedObject(root, &kDKInsProfCellAppliedBgKey)) {
            DKInsProfSyncRowSurfaceView(root, NO, NO, NO);
        }
        DKInsProfRestoreBg(root);
        for (UIView *sub in root.subviews) {
            DKInsProfSyncNativeHeaderDarkSubtree(sub, active, dark, depth + 1);
        }
        return;
    }

    if ([cls containsString:@"AWEGradientView"]) {
        DKInsProfSyncGradientView(root, active, dark, NO);
    } else if ([cls containsString:@"AWEProfileHeaderTopCornerBGView"]) {
        DKInsProfSyncRowSurfaceView(root, active, dark, NO);
        UIView *colorful = [DKInsProfSafeVal(root, @"colorfulView") isKindOfClass:UIView.class]
            ? (UIView *)DKInsProfSafeVal(root, @"colorfulView") : nil;
        if (colorful) DKInsProfSyncRowSurfaceView(colorful, active, dark, NO);
    } else if ([cls containsString:@"AWEProfileHeaderRemindBannerBGView"]) {
        DKInsProfSyncRowSurfaceView(root, active, dark, NO);
        UIView *cv = [DKInsProfSafeVal(root, @"colorView") isKindOfClass:UIView.class]
            ? (UIView *)DKInsProfSafeVal(root, @"colorView") : nil;
        if (cv) DKInsProfSyncRowSurfaceView(cv, active, dark, NO);
    } else if ([cls containsString:@"ComposeView"]) {
        DKInsSyncNativeSystemThemeWithOptions(root, active, NO);
    }

    // 分段指示横条（如原生「作品 ▼」下方 88x2 黑色指示条）在暗色下反色为亮白
    if (root.subviews.count == 0 && CGRectGetHeight(root.bounds) >= 1.2 && CGRectGetHeight(root.bounds) <= 3.5
        && CGRectGetWidth(root.bounds) >= 16.0 && CGRectGetWidth(root.bounds) <= 140.0) {
        UIColor *cur = root.backgroundColor;
        UIColor *prev = objc_getAssociatedObject(root, &kDKInsProfCellAppliedBgKey);
        BOOL still = (prev && cur && [cur isEqual:prev]);
        UIColor *orig = still ? objc_getAssociatedObject(root, &kDKInsProfCellSavedBgKey) : cur;
        if ([orig isKindOfClass:NSNull.class]) orig = nil;
        UIColor *want = nil;
        if (active && dark && orig) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([[orig resolvedColorWithTraitCollection:root.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a >= 0.5) {
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                if (mx <= 0.30 && (mx - mn) <= 0.11) want = [UIColor colorWithWhite:1.0 alpha:a];
            }
        }
        if (want) {
            if (!cur || ![cur isEqual:want]) {
                objc_setAssociatedObject(root, &kDKInsProfCellSavedBgKey, orig ?: [NSNull null], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(root, &kDKInsProfCellAppliedBgKey, want, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                root.backgroundColor = want;
            }
        } else if (prev) {
            if (still) root.backgroundColor = orig;
            objc_setAssociatedObject(root, &kDKInsProfCellSavedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(root, &kDKInsProfCellAppliedBgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (![root isKindOfClass:UIImageView.class] && ![root isKindOfClass:UILabel.class]) {
        // 保留粉色「去发布」等彩色胶囊底色，仅将中性白色/浅灰底板与标签胶囊（编辑主页、广东·深圳、暖心兄弟卡片）转为暗色
        DKInsProfSyncRowSurfaceView(root, active, dark, NO);
    }

    if ([root isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)root;
        UIColor *curTitle = [btn titleColorForState:UIControlStateNormal];
        UIColor *prevTitle = objc_getAssociatedObject(btn, &kDKInsProfCellAppliedTextKey);
        BOOL stillTitle = (prevTitle && curTitle && [curTitle isEqual:prevTitle]);
        UIColor *origTitle = stillTitle ? objc_getAssociatedObject(btn, &kDKInsProfCellSavedTextKey) : curTitle;
        UIColor *wantTitle = nil;
        if (active && dark && [origTitle isKindOfClass:UIColor.class]) {
            CGFloat r = 0, g = 0, b = 0, a = 0;
            if ([[origTitle resolvedColorWithTraitCollection:btn.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a >= 0.25) {
                CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                if (mx <= 0.36 && (mx - mn) <= 0.12) {
                    wantTitle = (a >= 0.72) ? [UIColor colorWithWhite:1.0 alpha:0.94]
                                            : [UIColor colorWithWhite:1.0 alpha:0.65];
                }
            }
        }
        if (wantTitle) {
            if (!curTitle || ![curTitle isEqual:wantTitle]) {
                objc_setAssociatedObject(btn, &kDKInsProfCellSavedTextKey, origTitle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(btn, &kDKInsProfCellAppliedTextKey, wantTitle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [btn setTitleColor:wantTitle forState:UIControlStateNormal];
            }
        } else if (prevTitle) {
            if (stillTitle && [origTitle isKindOfClass:UIColor.class]) {
                [btn setTitleColor:origTitle forState:UIControlStateNormal];
            }
            objc_setAssociatedObject(btn, &kDKInsProfCellSavedTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(btn, &kDKInsProfCellAppliedTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if ([root isKindOfClass:UILabel.class]
               || ([cls containsString:@"YYLabel"]
                   && [root respondsToSelector:@selector(textColor)]
                   && [root respondsToSelector:@selector(setTextColor:)])) {
        // 跳过彩色底胶囊内的标签（如粉色「去发布」按钮内文字）
        BOOL insideColoredChip = NO;
        for (UIView *anc = root.superview; anc && anc != root.window; anc = anc.superview) {
            if (anc.layer.cornerRadius >= 3.0 && anc.backgroundColor) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if ([[anc.backgroundColor resolvedColorWithTraitCollection:anc.traitCollection] getRed:&r green:&g blue:&b alpha:&a]
                    && a >= 0.10 && (MAX(r, MAX(g, b)) - MIN(r, MIN(g, b))) > 0.18) {
                    insideColoredChip = YES;
                    break;
                }
            }
            if (CGRectGetWidth(anc.bounds) > 220.0) break;
        }
        if (!insideColoredChip) {
            UIColor *current = ((UIColor *(*)(id, SEL))objc_msgSend)(root, @selector(textColor));
            UIColor *previous = objc_getAssociatedObject(root, &kDKInsProfCellAppliedTextKey);
            BOOL stillApplied = (previous && current && [current isEqual:previous]);
            UIColor *native = stillApplied ? objc_getAssociatedObject(root, &kDKInsProfCellSavedTextKey) : current;
            UIColor *target = nil;
            if (active && dark && [native isKindOfClass:UIColor.class]) {
                CGFloat r = 0, g = 0, b = 0, a = 0;
                if ([[native resolvedColorWithTraitCollection:root.traitCollection] getRed:&r green:&g blue:&b alpha:&a] && a >= 0.22) {
                    CGFloat mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b));
                    if (mx <= 0.42 && (mx - mn) <= 0.12) {
                        target = (a >= 0.72 && mx <= 0.24)
                            ? [UIColor colorWithWhite:1.0 alpha:0.94]
                            : [UIColor colorWithWhite:1.0 alpha:0.62];
                    }
                }
            }
            if (target) {
                if (!current || ![current isEqual:target]) {
                    objc_setAssociatedObject(root, &kDKInsProfCellSavedTextKey, native, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(root, &kDKInsProfCellAppliedTextKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    ((void (*)(id, SEL, UIColor *))objc_msgSend)(root, @selector(setTextColor:), target);
                }
            } else if (previous) {
                if (stillApplied && [native isKindOfClass:UIColor.class]) {
                    ((void (*)(id, SEL, UIColor *))objc_msgSend)(root, @selector(setTextColor:), native);
                }
                objc_setAssociatedObject(root, &kDKInsProfCellSavedTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(root, &kDKInsProfCellAppliedTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    } else if ([root isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)root;
        CGSize sz = iv.bounds.size;
        BOOL isSmallIcon = (sz.width > 1.0 && sz.width <= 30.0 && sz.height > 1.0 && sz.height <= 30.0 && iv.layer.cornerRadius < 5.0);
        UIImage *curImg = iv.image;
        UIImage *prevImg = objc_getAssociatedObject(iv, &kDKInsProfNativeIconAppliedImgKey);
        BOOL stillImg = (prevImg && curImg == prevImg);
        UIImage *origImg = stillImg ? objc_getAssociatedObject(iv, &kDKInsProfNativeIconOrigImgKey) : curImg;
        UIImage *wantImg = nil;
        if (active && dark && isSmallIcon && origImg && DKProfImageIsDarkMonochromeIcon(origImg)) {
            wantImg = DKProfWhiteMonochromeIcon(origImg);
        }
        if (wantImg) {
            if (curImg != wantImg) {
                objc_setAssociatedObject(iv, &kDKInsProfNativeIconOrigImgKey, origImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(iv, &kDKInsProfNativeIconAppliedImgKey, wantImg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                iv.image = wantImg;
            }
        } else if (prevImg) {
            if (stillImg && origImg) iv.image = origImg;
            objc_setAssociatedObject(iv, &kDKInsProfNativeIconOrigImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(iv, &kDKInsProfNativeIconAppliedImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    for (UIView *sub in root.subviews) {
        DKInsProfSyncNativeHeaderDarkSubtree(sub, active, dark, depth + 1);
    }
}

static void DKInsProfSuppressNoMoreFooter(UIView *footer) {
    if (!footer) return;
    UIScrollView *parentScroll = [footer.superview isKindOfClass:UIScrollView.class] ? (UIScrollView *)footer.superview : nil;
    BOOL isProfileFooter = (parentScroll && DKInsProfScrollIsOwned(parentScroll))
        || (DKInsProfOwningVCForView(footer) != nil);
    if (!isProfileFooter) return;

    SEL hideSel = NSSelectorFromString(@"setHideNoMoreText:");
    if ([footer respondsToSelector:hideSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(footer, hideSel, YES);
    }
    UIView *lbl = [DKInsProfSafeVal(footer, @"label") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(footer, @"label") : nil;
    if (lbl) {
        lbl.hidden = YES;
        lbl.alpha = 0.0;
    }
    UIView *btn = [DKInsProfSafeVal(footer, @"button") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(footer, @"button") : nil;
    if (btn) {
        btn.hidden = YES;
        btn.alpha = 0.0;
    }
    for (UIView *sub in footer.subviews) {
        NSString *sCls = NSStringFromClass(sub.class);
        if ([sCls containsString:@"Loading"]) continue;
        if ([sub isKindOfClass:UIButton.class] || [sub isKindOfClass:UILabel.class] || [sCls containsString:@"YYLabel"]) {
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }
}

static void DKInsProfSyncOwnedScrollView(UIScrollView *scroll) {
    if (!NSThread.isMainThread || !scroll || DKInsIsNativeSystemThemeSyncing()) return;
    BOOL owned = DKInsProfScrollIsOwned(scroll);
    if (!owned && !objc_getAssociatedObject(scroll, &kDKInsProfCellAppliedBgKey)) return;
    BOOL active = owned && DKProfileSurfaceThemeActive();
    BOOL dark = active && (DKInsPageInterfaceStyle(scroll) == UIUserInterfaceStyleDark);
    DKInsSyncNativeSystemThemeWithOptions(scroll, active, NO);

    if ([scroll isKindOfClass:UITableView.class]) {
        UITableView *tv = (UITableView *)scroll;
        DKInsProfSyncRowSurfaceView(tv, active, dark, NO);
        if (tv.backgroundView) DKInsProfSyncRowSurfaceView(tv.backgroundView, active, dark, NO);
        for (UITableViewCell *cell in tv.visibleCells) {
            DKInsProfSyncListCellSurface(cell, cell.contentView, cell.backgroundView, cell.selectedBackgroundView, active, dark);
        }
    } else if ([scroll isKindOfClass:UICollectionView.class]) {
        for (UIView *anc = scroll; anc; anc = anc.superview) {
            if ([NSStringFromClass(anc.class) containsString:@"AWEProfileNormalBannerView"]) {
                if (objc_getAssociatedObject(scroll, &kDKInsProfCellAppliedBgKey)) {
                    DKInsProfSyncRowSurfaceView(scroll, NO, NO, NO);
                }
                return;
            }
        }
        UICollectionView *cv = (UICollectionView *)scroll;
        NSString *cvCls = NSStringFromClass(cv.class);
        if ([cvCls containsString:@"AWEProfileHeaderCollectionView"]
            || [cvCls containsString:@"AWEProfileHeaderProvidedServiceCollectionView"]) {
            if (!DKInstagramProfileUIActive()) {
                DKInsProfSyncNativeHeaderDarkSubtree(cv, active, dark, 0);
            }
            return;
        }
        DKInsProfSyncRowSurfaceView(cv, active, dark, NO);
        if (cv.backgroundView) DKInsProfSyncRowSurfaceView(cv.backgroundView, active, dark, NO);
        CGFloat cvW = CGRectGetWidth(cv.bounds);
        for (UIView *sub in cv.subviews) {
            NSString *subCls = NSStringFromClass(sub.class);
            if ([subCls containsString:@"AWEGradientView"]) {
                // 根治图三暗色下作品网格顶部 440x160 白色渐变层（AWEDCFeedListViewController._topGradientView）露白块问题！
                DKInsProfSyncGradientView(sub, active, dark, YES);
            } else if ([subCls containsString:@"AWEFeedRefreshFooter"]) {
                // 移除图四个人主页作品列表底部「暂时没有更多了」提示小字（保留上拉加载 loadingView）
                DKInsProfSuppressNoMoreFooter(sub);
            }
        }
        for (UICollectionViewCell *cell in cv.visibleCells) {
            BOOL isWorkCard = [NSStringFromClass(cell.class) containsString:@"AWEUserWorkCollectionViewComponentCell"];
            if (isWorkCard) {
                if (!DKInstagramProfileUIActive()) {
                    DKInsProfSyncNativeHeaderDarkSubtree(cell.contentView ?: cell, active, dark, 1);
                }
                continue;
            }
            BOOL isFullRowListCell = (cvW > 80.0
                && CGRectGetWidth(cell.bounds) >= cvW * 0.75
                && CGRectGetHeight(cell.bounds) >= 44.0);
            if (isFullRowListCell || objc_getAssociatedObject(cell, &kDKInsProfCellRowStyledKey)) {
                DKInsProfSyncListCellSurface(cell, cell.contentView, cell.backgroundView, cell.selectedBackgroundView,
                                             active && isFullRowListCell, dark);
            }
        }
    }
}

static void DKInsProfSyncChildVCSubtree(UIViewController *vc, BOOL active, BOOL dark, int depth,
                                        NSMapTable<UIViewController *, NSNumber *> *visited) {
    if (!vc || depth > 5) return;
    // 同一作品页可同时出现在 child、added、selected 中。只在本轮同步内去重。
    // 从更短路径再次抵达时仍下钻，以免漏掉第一次超出深度上限的子页。
    NSNumber *priorDepth = [visited objectForKey:vc];
    if (priorDepth && priorDepth.intValue <= depth) return;
    [visited setObject:@(depth) forKey:vc];
    NSString *vcCls = NSStringFromClass(vc.class);
    if ([vcCls containsString:@"AWEProfileVideoPreview"] || [vcCls containsString:@"AWEDPlayer"] || [vcCls containsString:@"AWEPlayVideo"]) {
        return;
    }
    if (!priorDepth && vc.isViewLoaded) {
        UIView *v = vc.view;
        NSString *vCls = NSStringFromClass(v.class);
        BOOL isHeaderOverlayVC = ([vcCls containsString:@"AWEProfileHeader"] || [vCls containsString:@"AWEProfileHeader"]);
        DKInsSyncNativeSystemThemeWithOptions(v, active, NO);
        if (isHeaderOverlayVC && !DKInstagramProfileUIActive()) {
            if (objc_getAssociatedObject(v, &kDKInsProfCellAppliedBgKey)) {
                DKInsProfSyncRowSurfaceView(v, NO, NO, NO);
            }
            DKInsProfRestoreBg(v);
        } else {
            DKInsProfSyncRowSurfaceView(v, active, dark, NO);
        }
        id topGrad = DKInsProfInvokeObjectGetter(vc, @"topGradientView");
        if ([topGrad isKindOfClass:UIView.class]) DKInsProfSyncGradientView(topGrad, active, dark, YES);
        id wfGrad = DKInsProfInvokeObjectGetter(vc, @"waterFallGradientView");
        if ([wfGrad isKindOfClass:UIView.class]) DKInsProfSyncGradientView(wfGrad, active, dark, YES);
        if ([v isKindOfClass:UIScrollView.class]) {
            objc_setAssociatedObject(v, &kDKInsProfScrollOwnedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (!gDKInsProfileScrollViews) gDKInsProfileScrollViews = [NSHashTable weakObjectsHashTable];
            [gDKInsProfileScrollViews addObject:(UIScrollView *)v];
            DKInsProfSyncOwnedScrollView((UIScrollView *)v);
        }
        for (UIView *sub in v.subviews) {
            if ([NSStringFromClass(sub.class) containsString:@"AWEGradientView"]) {
                DKInsProfSyncGradientView(sub, active, dark, YES);
            }
            if ([sub isKindOfClass:UIScrollView.class]) {
                objc_setAssociatedObject(sub, &kDKInsProfScrollOwnedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (!gDKInsProfileScrollViews) gDKInsProfileScrollViews = [NSHashTable weakObjectsHashTable];
                [gDKInsProfileScrollViews addObject:(UIScrollView *)sub];
                DKInsProfSyncOwnedScrollView((UIScrollView *)sub);
            }
        }
    }
    if (depth == 5) return;
    for (UIViewController *child in vc.childViewControllers) {
        DKInsProfSyncChildVCSubtree(child, active, dark, depth + 1, visited);
    }
    id addedVCs = DKInsProfInvokeObjectGetter(vc, @"addedViewControllers");
    if ([addedVCs isKindOfClass:NSDictionary.class]) addedVCs = [(NSDictionary *)addedVCs allValues];
    if ([addedVCs isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)addedVCs) {
            if ([item isKindOfClass:UIViewController.class]) {
                DKInsProfSyncChildVCSubtree((UIViewController *)item, active, dark, depth + 1, visited);
            }
        }
    }
    id selectedVC = DKInsProfInvokeObjectGetter(vc, @"selectedItemViewController");
    if ([selectedVC isKindOfClass:UIViewController.class]) {
        DKInsProfSyncChildVCSubtree((UIViewController *)selectedVC, active, dark, depth + 1, visited);
    }
}

static void DKInsProfSyncPageBackground(UIViewController *controller, BOOL syncChildren) {
    UIView *root = controller.viewIfLoaded;
    if (!root) return;
    BOOL insActive = DKInstagramProfileUIActive();
    BOOL themeActive = DKProfileSurfaceThemeActive();
    DKInsSyncNativeSystemTheme(root, themeActive);
    BOOL dark = DKInsPageInterfaceStyle(root) == UIUserInterfaceStyleDark;
    if (themeActive) {
        DKInsProfSaveAndSetBg(root, DKProfileEffectivePageBackground(dark));
    } else {
        DKInsProfRestoreBg(root);
    }
    if (!insActive) {
        id hdrObj = DKInsProfSafeVal(controller, @"profileHeaderVC") ?: DKInsProfSafeVal(controller, @"headerViewController");
        if ([hdrObj isKindOfClass:UIViewController.class] && ((UIViewController *)hdrObj).isViewLoaded) {
            DKInsProfSyncNativeHeaderDarkSubtree(((UIViewController *)hdrObj).view, themeActive, dark, 0);
        }
    }
    if (!syncChildren) return;
    NSMapTable *visited = [NSMapTable strongToStrongObjectsMapTable];
    for (UIViewController *child in controller.childViewControllers) {
        DKInsProfSyncChildVCSubtree(child, themeActive, dark, 1, visited);
    }
    id tabListVC = DKInsProfSafeVal(controller, @"tabListViewController");
    if ([tabListVC isKindOfClass:UIViewController.class]) {
        DKInsProfSyncChildVCSubtree((UIViewController *)tabListVC, themeActive, dark, 1, visited);
    }
}

static BOOL DKInsProfSuppressBanner(AWEProfileNormalBannerView *banner) {
    return DKInstagramProfileUIActive() && banner.window
        && (DKInsProfOwningVCForView(banner) != nil);
}

static void DKInsProfRestoreBanner(AWEProfileNormalBannerView *banner) {
    if (!banner) return;
    NSNumber *alpha = objc_getAssociatedObject(banner, &kDKInsProfBannerAlphaKey);
    NSNumber *sibAlpha = objc_getAssociatedObject(banner, &kDKInsProfSavedAlphaKey);
    if (alpha || sibAlpha) {
        double restored = alpha ? alpha.doubleValue : sibAlpha.doubleValue;
        if (restored <= 0.001) restored = 1.0;
        objc_setAssociatedObject(banner, &kDKInsProfBannerAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(banner, &kDKInsProfSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        banner.alpha = restored;
    } else if (!DKInstagramProfileUIActive() && !banner.hidden && banner.alpha <= 0.001) {
        banner.alpha = 1.0;
    }
    DKInsProfRestoreBg(banner.superview);
}

static void DKInsProfSyncBanner(AWEProfileNormalBannerView *banner) {
    if (!DKInsProfSuppressBanner(banner)) {
        DKInsProfRestoreBanner(banner);
        BOOL themeActive = DKProfileSurfaceThemeActive();
        BOOL dark = themeActive && (DKInsPageInterfaceStyle(banner) == UIUserInterfaceStyleDark);
        DKInsProfSyncPlaceholderSurface(banner, themeActive, dark, 0);
        return;
    }

    // 原生动态封面与自绘资料头部各自布局，下拉时会露出封面及其宿主底色。
    if (!objc_getAssociatedObject(banner, &kDKInsProfBannerAlphaKey)) {
        if (!gDKInsProfileBanners) gDKInsProfileBanners = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileBanners addObject:banner];
        NSNumber *sibAlpha = objc_getAssociatedObject(banner, &kDKInsProfSavedAlphaKey);
        double origAlpha = sibAlpha ? sibAlpha.doubleValue : banner.alpha;
        if (origAlpha <= 0.001) origAlpha = 1.0;
        objc_setAssociatedObject(banner, &kDKInsProfBannerAlphaKey, @(origAlpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (banner.alpha != 0.0) banner.alpha = 0.0;
    BOOL dark = DKInsPageInterfaceStyle(banner) == UIUserInterfaceStyleDark;
    UIColor *bg = DKInsPageBackground(dark);
    if (![banner.superview.backgroundColor isEqual:bg]) DKInsProfSaveAndSetBg(banner.superview, bg);
}

static void DKInsProfRequestStatusBarUpdate(UIViewController *vc) {
    for (UIViewController *cur = vc; cur; cur = cur.parentViewController) {
        [cur setNeedsStatusBarAppearanceUpdate];
    }
}

static NSString *DKInsPublicProfileValue(NSString *text, NSString *prefix) {
    NSString *value = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![value hasPrefix:prefix]) return nil;
    return [[value substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@":：，, \t\r\n"]];
}

static NSString *DKInsPublicIPLocation(NSString *text) {
    for (NSString *prefix in @[ @"IP属地", @"IP 属地", @"IP：", @"IP:" ]) {
        NSString *value = DKInsPublicProfileValue(text, prefix);
        if (value) return value;
    }
    return nil;
}

static NSString *DKInsPublicGenderText(NSString *text) {
    NSString *value = DKInsPublicProfileValue(text, @"性别") ?: text;
    value = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!value.length) return nil;
    NSString *first = [value substringToIndex:1];
    if (![first isEqualToString:@"男"] && ![first isEqualToString:@"女"]) return nil;
    NSString *suffix = [value substringFromIndex:1];
    if (!suffix.length || [suffix isEqualToString:@"性"] || [suffix isEqualToString:@"生"]
        || [@" ·・，、0123456789" rangeOfString:[suffix substringToIndex:1]].location != NSNotFound) {
        return first;
    }
    return nil;
}

static id DKInsProfileTagField(id model, NSString *key) {
    return [model respondsToSelector:NSSelectorFromString(key)] ? DKInsProfSafeVal(model, key) : nil;
}

static NSString *DKInsGenderFromPublicTagIcon(id model) {
    for (NSString *key in @[ @"iconName", @"imageName" ]) {
        id icon = DKInsProfileTagField(model, key);
        if (![icon isKindOfClass:NSString.class]) continue;
        NSString *name = [(NSString *)icon lastPathComponent].stringByDeletingPathExtension.lowercaseString;
        NSArray<NSString *> *parts = [name componentsSeparatedByCharactersInSet:
            [NSCharacterSet characterSetWithCharactersInString:@"_.-"]];
        if ([parts containsObject:@"female"]) return @"女";
        if ([parts containsObject:@"male"]) return @"男";
    }
    return nil;
}

static void DKInsShowPublicProfile(UIViewController *owner, UIView *anchor) {
    if (!DKInstagramProfileUIActive() || !owner || !anchor.window || DKInsProfVCIsSelf(owner)) return;
    UIViewController *profileHeader = DKInsProfSafeVal(owner, @"profileHeaderVC");
    UIView *headerRoot = [profileHeader isKindOfClass:UIViewController.class] ? profileHeader.viewIfLoaded : nil;
    if (!headerRoot.window) {
        for (UIViewController *header in gDKInsProfileHeaders.allObjects) {
            if (header.viewIfLoaded.window == anchor.window && DKInsProfOwningVCForView(header.viewIfLoaded) == owner) {
                profileHeader = header;
                headerRoot = header.viewIfLoaded;
                break;
            }
        }
    }

    UIView *tagCell = DKInsProfFindSubviewByClassName(headerRoot, @"AWEProfileHeaderTagAreaCell");
    NSString *gender = nil, *location = nil;
    id publicTags = DKInsProfileTagField(tagCell, @"tagListArray");
    if ([publicTags isKindOfClass:NSArray.class]) {
        for (id tag in (NSArray *)publicTags) {
            for (NSString *key in @[ @"text", @"labelText", @"title", @"accessibilityLabel" ]) {
                id value = DKInsProfileTagField(tag, key);
                if (![value isKindOfClass:NSString.class]) continue;
                if (!location.length) location = DKInsPublicIPLocation(value);
                if (!gender.length) gender = DKInsPublicGenderText(value);
            }
            if (!gender.length) gender = DKInsGenderFromPublicTagIcon(tag);
        }
    }

    // AWEMe renders its public location as a native UIButton title, e.g. “IP：…”.
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    if (tagCell) [views addObject:tagCell];
    while (views.count && (!gender.length || !location.length)) {
        UIView *view = views.lastObject;
        [views removeLastObject];
        UIButton *button = [view isKindOfClass:UIButton.class] ? (UIButton *)view : nil;
        UILabel *label = [view isKindOfClass:UILabel.class] ? (UILabel *)view : nil;
        NSString *title = button.currentAttributedTitle.string ?: button.currentTitle ?: label.text;
        for (NSString *value in @[ title ?: @"", view.accessibilityLabel ?: @"" ]) {
            if (!location.length) {
                location = DKInsPublicIPLocation(value);
                if (location && !location.length) location = view.accessibilityValue;
            }
            if (!gender.length) gender = DKInsPublicGenderText(value);
        }
        if (!gender.length && [NSStringFromClass(view.class) containsString:@"AWEProfileBaseTagView"]) {
            gender = DKInsGenderFromPublicTagIcon(DKInsProfileTagField(view, @"model"));
        }
        [views addObjectsFromArray:view.subviews];
    }

    // Read the model delivered to this native profile, keeping any hidden gender private.
    id user = DKInsProfileTagField(profileHeader, @"user") ?: DKInsProfUserForVC(owner);
    NSString *douyinID = DKInsExtractDouyinIDFromUser(user);
    if (!douyinID.length && headerRoot) {
        UIView *nameArea = DKInsProfFindSubviewByClassNameMaxDepth(headerRoot, @"AWEProfileHeaderNameArea", 5)
            ?: DKInsProfFindSubviewByClassNameMaxDepth(headerRoot, @"AWEProfileHeaderIdContentView", 6)
            ?: headerRoot;
        NSMutableArray<UIView *> *idViews = [NSMutableArray arrayWithObject:nameArea];
        while (idViews.count && !douyinID.length) {
            UIView *v = idViews.lastObject;
            [idViews removeLastObject];
            if ([v isKindOfClass:DKInstagramProfileHeaderView.class]) continue;
            NSString *txt = nil;
            if ([v isKindOfClass:UILabel.class]) {
                txt = ((UILabel *)v).text ?: ((UILabel *)v).attributedText.string;
            } else if ([v isKindOfClass:UIButton.class]) {
                txt = ((UIButton *)v).currentTitle ?: ((UIButton *)v).currentAttributedTitle.string;
            }
            for (NSString *cand in @[ txt ?: @"", v.accessibilityLabel ?: @"" ]) {
                NSString *parsed = DKInsPublicProfileValue(cand, @"抖音号");
                NSString *clean = DKInsCleanDouyinIDString(parsed);
                if (clean.length) {
                    douyinID = clean;
                    break;
                }
            }
            if (v.subviews.count) [idViews addObjectsFromArray:v.subviews];
        }
    }
    if (!location.length) {
        id publicRegion = DKInsProfileTagField(user, @"ipAttribution");
        if ([publicRegion isKindOfClass:NSString.class]) location = DKInsPublicIPLocation(publicRegion) ?: publicRegion;
    }
    if (!gender.length) {
        id visible = DKInsProfileTagField(user, @"showGender") ?: DKInsProfileTagField(user, @"genderVisible");
        if ([visible isKindOfClass:NSNumber.class] && [visible boolValue]) {
            id value = DKInsProfileTagField(user, @"gender");
            if ([value isKindOfClass:NSNumber.class]) {
                NSInteger kind = [value integerValue];
                if (kind == 1) gender = @"男";
                else if (kind == 2) gender = @"女";
            } else if ([value isKindOfClass:NSString.class]) {
                gender = DKInsPublicGenderText(value);
            }
        }
    }
    location = [location stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (location.length) {
        struct in6_addr address;
        if (inet_pton(AF_INET, location.UTF8String, &address) == 1
            || inet_pton(AF_INET6, location.UTF8String, &address) == 1) location = nil;
    }
    NSString *workLocation = DKProfileLatestVisibleWorkLocation(owner.viewIfLoaded);
    DKInstagramPresentProfileInfo(anchor, owner, douyinID, gender, location, workLocation);
}

static UIViewController *DKInsProfileNavOwner(UIView *nav) {
    return nav ? ([gDKInsProfileNavOwners objectForKey:nav] ?: DKInsProfOwningVCForView(nav)) : nil;
}

static void DKInsSyncProfileNavContainer(UIView *nav) {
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

    UIViewController *ownerVC = DKInsProfileNavOwner(nav);
    if (!ownerVC || !nav.window || nav.window != ownerVC.viewIfLoaded.window || CGRectIsEmpty(nav.bounds)) return;
    BOOL isSelf = DKInsProfVCIsSelf(ownerVC);
    id user = DKInsProfUserForVC(ownerVC);
    id handle = DKInsProfSafeVal(user, @"uniqueID");
    id nick = DKInsProfSafeVal(user, @"nickname");
    NSString *title = [handle isKindOfClass:NSString.class] && [handle length] ? handle :
                      ([nick isKindOfClass:NSString.class] && [nick length] ? nick : (isSelf ? @"我的主页" : @"用户"));
    DKInsProfHideNativeSiblings(nav, overlay);

    UIUserInterfaceStyle style = DKInsPageInterfaceStyle(nav);
    BOOL dark = style == UIUserInterfaceStyleDark;
    DKInsProfSaveAndSetBg(nav, DKInsPageBackground(dark));
    nav.clipsToBounds = NO;

    BOOL firstLayout = !overlay;
    if (firstLayout) {
        overlay = [[DKInstagramProfileNavBarView alloc] initWithFrame:nav.bounds];
        objc_setAssociatedObject(nav, &kDKInsProfNavOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL styleChanged = overlay.overrideUserInterfaceStyle != style;
    if (styleChanged) overlay.overrideUserInterfaceStyle = style;
    if (overlay.superview != nav) [nav addSubview:overlay];
    else if (nav.subviews.lastObject != overlay) [nav bringSubviewToFront:overlay];
    if (!CGRectEqualToRect(overlay.frame, nav.bounds)) overlay.frame = nav.bounds;

    overlay.isSelfProfile = isSelf;
    overlay.titleText = title;
    if (firstLayout || styleChanged) {
        [overlay refreshTheme];
        DKInsProfRequestStatusBarUpdate(ownerVC);
    }
    if (!firstLayout) return;

    __weak UIView *weakNav = nav;
    __weak DKInstagramProfileNavBarView *weakOverlay = overlay;
    overlay.onTapLeading = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (weakOverlay.isSelfProfile) {
            DKInsRouteTriggerPublish();
        } else {
            UIViewController *vc = DKInsProfileNavOwner(weakNav);
            if (vc.navigationController.viewControllers.count > 1) {
                [vc.navigationController popViewControllerAnimated:YES];
            } else {
                [vc dismissViewControllerAnimated:YES completion:nil];
            }
        }
    };
    overlay.onTapTitle = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (weakOverlay.isSelfProfile) DKInsProfTriggerSwitchAccount(DKInsProfileNavOwner(weakNav));
        else DKInsShowPublicProfile(DKInsProfileNavOwner(weakNav), weakOverlay.titleAnchor);
    };
    overlay.onTapSecondaryTrailing = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        UIViewController *vc = DKInsProfileNavOwner(weakNav);
        if (vc) DKSettingsOpenMain(vc);
    };
    overlay.onTapTrailing = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        if (weakOverlay.isSelfProfile) {
            DKInsProfTriggerSideBarMenu(weakNav, DKInsProfileNavOwner(weakNav));
        } else {
            DKInsProfTriggerNativeButtonInTree(weakNav, @[ @"More", @"Share", @"更多", @"分享" ]);
        }
    };
}

// 首次进入他人主页时，横幅、资料和分栏会分批测高。只在第一次拖动前对齐。
static char kDKProfileEntryKey;
static char kDKProfilePanKey;
static void DKInsAlignProfileEntry(UIViewController *owner, UIView *top) {
    if (!owner || ![objc_getAssociatedObject(owner, &kDKProfileEntryKey) boolValue]
        || !top.window || ![top.superview isKindOfClass:UICollectionView.class]) return;
    UIScrollView *list = (UIScrollView *)top.superview;
    if (list.tracking || list.dragging || list.decelerating) {
        objc_setAssociatedObject(owner, &kDKProfileEntryKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    BOOL home = DKInsProfVCIsSelf(owner);
    if (home && fabs(list.contentOffset.y + list.adjustedContentInset.top) > 0.5) return;
    UIPanGestureRecognizer *pan = list.panGestureRecognizer;
    if (!home && pan && !objc_getAssociatedObject(pan, &kDKProfilePanKey)) {
        [pan addTarget:owner action:@selector(dk_endProfileEntry:)];
        objc_setAssociatedObject(pan, &kDKProfilePanKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 资料加载后，分栏已下移，top 的高度和列表 inset 可能还停留在占位尺寸。
    UIView *segment = nil;
    for (UIView *child in top.subviews) {
        if ([child isKindOfClass:%c(AWERLSegmentView)]) {
            segment = child;
            break;
        }
    }
    if (!segment || CGRectIsEmpty(segment.frame) || CGRectGetMinY(segment.frame) <= 0
        || CGRectGetMinY(top.frame) >= 0) return;
    CGFloat height = CGRectGetMaxY(segment.frame);
    if (fabs(CGRectGetMinY(top.frame) + height) > 0.5
        || fabs(CGRectGetHeight(top.frame) - height) > 0.5) {
        CGRect frame = top.frame;
        frame.origin.y = -height;
        frame.size.height = height;
        top.frame = frame;
    }
    UIEdgeInsets inset = list.contentInset;
    CGFloat adjustment = list.adjustedContentInset.top - inset.top;
    if (fabs(list.adjustedContentInset.top - height) > 0.5) {
        inset.top = height - adjustment;
        list.contentInset = inset;
    }
    if (fabs(list.contentOffset.y + height) > 0.5) {
        [list setContentOffset:CGPointMake(list.contentOffset.x, -height) animated:NO];
    }
}

static CGFloat DKInsEstimateProfileHeaderHeightForUser(id user, BOOL isSelf, CGFloat width) {
    CGFloat w = MAX(300.0, width);
    CGFloat topPad = isSelf ? 38.0 : 12.0;
    CGFloat y = topPad + 82.0 + 18.0;
    NSString *sig = [DKInsProfSafeVal(user, @"signature") isKindOfClass:NSString.class]
        ? [(NSString *)DKInsProfSafeVal(user, @"signature") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
        : @"";
    if (sig.length > 0) {
        UIFont *bioFont = [UIFont systemFontOfSize:13.5 weight:UIFontWeightRegular];
        CGRect rect = [sig boundingRectWithSize:CGSizeMake(w - 32.0, 82.0)
                                        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                     attributes:@{ NSFontAttributeName: bioFont }
                                        context:nil];
        y += ceil(MIN(82.0, CGRectGetHeight(rect))) + 10.0;
    }
    y += 33.0 + 12.0;
    return ceil(y);
}

static CGFloat DKInsEstimateProfileHeaderHeight(UIViewController *ownerVC, CGFloat width) {
    return DKInsEstimateProfileHeaderHeightForUser(DKInsProfUserForVC(ownerVC), DKInsProfVCIsSelf(ownerVC), width);
}

static void DKInsSyncProfileOwnerNavigation(UIViewController *owner);

// 页头随列表滚动，其局部安全区会在下拉时缩小。导航栏和宿主测高共用窗口坐标。
static CGFloat DKInsProfileHeaderNavOffset(UIView *header, UIViewController *owner) {
    UIWindow *window = header.window ?: owner.viewIfLoaded.window;
    CGFloat top = window ? window.safeAreaInsets.top : header.safeAreaInsets.top;
    return 44.0 + (!window && top < 20.0 ? 54.0 : top);
}

static void DKInsSyncProfileHeaderVC(AWEProfileHeaderContainerViewController *headerVC) {
    if (!headerVC || !headerVC.isViewLoaded) return;
    UIViewController *ownerVC = DKInsProfResolveHeaderOwnerVC(headerVC);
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
        objc_setAssociatedObject(headerVC, &kDKInsProfHeaderRenderSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsProfRestoreHiddenSiblings(root, nil);
        BOOL nativeThemeActive = !DKAppearanceFollowsDouyin();
        BOOL dark = DKInsPageInterfaceStyle(root) == UIUserInterfaceStyleDark;
        DKInsSyncNativeSystemTheme(root, nativeThemeActive);
        // 原生模式下 headerVC.view（y=0..501）覆盖顶部横幅封面区（y=0..237），必须保持透明，由 TopCornerBGView 提供下方 #161616 底板
        DKInsProfRestoreBg(root);
        if (objc_getAssociatedObject(root, &kDKInsProfCellAppliedBgKey)) {
            DKInsProfSyncRowSurfaceView(root, NO, NO, NO);
        }
        DKInsProfSyncNativeHeaderDarkSubtree(root, nativeThemeActive, dark, 0);
        DKInsProfRequestStatusBarUpdate(ownerVC);
        return;
    }

    DKInsProfileSnapshot *snap = DKInsProfBuildSnapshotWithHeader(ownerVC, headerVC, root);
    DKInsProfHideNativeSiblings(root, insHeader);

    BOOL firstCreate = (insHeader == nil);
    if (firstCreate) {
        insHeader = [[DKInstagramProfileHeaderView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(headerVC, &kDKInsProfHeaderOverlayKey, insHeader, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (insHeader.superview != root) [root addSubview:insHeader];
    else if (root.subviews.lastObject != insHeader) [root bringSubviewToFront:insHeader];

    CGFloat navOffset = DKInsProfileHeaderNavOffset(root, ownerVC);
    CGFloat w = CGRectGetWidth(root.bounds);
    UIUserInterfaceStyle style = DKInsPageInterfaceStyle(root);
    BOOL styleChanged = (insHeader.overrideUserInterfaceStyle != style);
    if (styleChanged) insHeader.overrideUserInterfaceStyle = style;

    NSString *noteSig = snap.isSelfProfile ? (DKInstagramReadSelfNote() ?: @"") : @"";
    NSString *renderSig = [NSString stringWithFormat:@"%d|%@|%@|%@|%@|%d|%lld|%lld|%lld|%ld|%ld|%d|%d|%d|%d|%ld|%@",
        snap.isSelfProfile ? 1 : 0,
        snap.displayName ?: @"",
        snap.handleText ?: @"",
        snap.bioText ?: @"",
        snap.avatarURL ?: @"",
        snap.avatarImage != nil ? 1 : 0,
        snap.postCount,
        snap.followerCount,
        snap.followingCount,
        (long)snap.followStatus,
        (long)style,
        DKPrefBool(DKKeyInsProfileHideAvatarPlus) ? 1 : 0,
        DKPrefBool(DKKeyInsProfileHideNoteBubble) ? 1 : 0,
        DKPrefBool(DKKeyInsProfileHideHeaderName) ? 1 : 0,
        DKPrefBool(DKKeyInsProfileHideAddFriendBtn) ? 1 : 0,
        (long)DKPrefInteger(DKKeyInsProfileFollowBtnColor),
        noteSig];
    NSString *prevRenderSig = objc_getAssociatedObject(headerVC, &kDKInsProfHeaderRenderSigKey);
    BOOL refresh = firstCreate || styleChanged || ![renderSig isEqualToString:prevRenderSig];
    CGFloat previousHeaderHeight = refresh && !firstCreate ? [insHeader preferredHeightForWidth:w] : 0.0;
    if (refresh) {
        objc_setAssociatedObject(headerVC, &kDKInsProfHeaderRenderSigKey, renderSig, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [insHeader applySnapshot:snap];
        DKInsProfRequestStatusBarUpdate(ownerVC);
    }

    CGFloat headerH = [insHeader preferredHeightForWidth:w];
    CGRect desired = CGRectMake(0.0, navOffset, w, MAX(headerH, CGRectGetHeight(root.bounds) - navOffset));
    if (!CGRectEqualToRect(insHeader.frame, desired)) {
        insHeader.frame = desired;
    }
    UIView *top = [root.superview isKindOfClass:NSClassFromString(@"AWERLTabListTopView")] ? root.superview : nil;
    BOOL dark = style == UIUserInterfaceStyleDark;
    DKInsProfSaveAndSetBg(root, DKInsPageBackground(dark));
    CGFloat expectedContainerH = navOffset + headerH;
    // 原生回弹期间的临时拉伸不能触发 updateHeader，否则列表会被重置回顶部。
    UIScrollView *list = [top.superview isKindOfClass:UIScrollView.class] ? (UIScrollView *)top.superview : nil;
    BOOL overscrolling = list && list.contentOffset.y < -list.adjustedContentInset.top - 0.5;
    BOOL containerMismatch = (!overscrolling && CGRectGetHeight(root.bounds) > 20.0
                              && fabs(CGRectGetHeight(root.bounds) - expectedContainerH) > 0.5);
    if (!gDKInsUpdatingProfileHeader
        && ((refresh && !firstCreate && fabs(previousHeaderHeight - headerH) > 0.5) || containerMismatch)) {
        gDKInsUpdatingProfileHeader = YES;
        @try {
            for (UIViewController *p = headerVC.parentViewController; p; p = p.parentViewController) {
                SEL updSel = NSSelectorFromString(@"updateHeader");
                if ([p respondsToSelector:updSel]) {
                    @try { ((void (*)(id, SEL))objc_msgSend)(p, updSel); } @catch (__unused NSException *e) {}
                    break;
                }
            }
        } @finally {
            gDKInsUpdatingProfileHeader = NO;
        }
        CGRect refreshedDesired = CGRectMake(0.0, navOffset, CGRectGetWidth(root.bounds),
                                             MAX(headerH, CGRectGetHeight(root.bounds) - navOffset));
        if (!CGRectEqualToRect(insHeader.frame, refreshedDesired)) {
            insHeader.frame = refreshedDesired;
        }
    }

    if (top) DKInsAlignProfileEntry(ownerVC, top);
    if (!firstCreate) return;

    __weak UIViewController *weakOwner = ownerVC;
    __weak AWEProfileHeaderContainerViewController *weakHeaderVC = headerVC;
    __weak DKInstagramProfileHeaderView *weakInsHeader = insHeader;

    insHeader.onTapAvatar = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        UIViewController *curOwner = weakOwner;
        BOOL isSelfNow = DKInsProfVCIsSelf(curOwner);
        UIView *searchRoot = weakHeaderVC.viewIfLoaded ?: curOwner.viewIfLoaded;
        BOOL triggered = NO;
        if (searchRoot) {
            NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:searchRoot];
            for (NSUInteger idx = 0; idx < queue.count && idx < 400; ++idx) {
                UIView *cur = queue[idx];
                if ([cur isKindOfClass:DKInstagramProfileNavBarView.class]
                    || [cur isKindOfClass:DKInstagramProfileHeaderView.class]) continue;
                NSString *cls = NSStringFromClass(cur.class);
                if ([cls containsString:@"AWEProfileAvatarCollectionViewCell"]) {
                    UIView *avatarBox = DKInsProfSafeVal(cur, @"avatarContainerView");
                    if ([avatarBox isKindOfClass:UIView.class] && DKInsInvokeNativeTapOnView(avatarBox)) {
                        triggered = YES;
                        break;
                    }
                    id tapGR = DKInsProfSafeVal(cur, @"tapGesture");
                    UIView *tapView = [tapGR isKindOfClass:UIGestureRecognizer.class] ? ((UIGestureRecognizer *)tapGR).view : nil;
                    if (tapView && DKInsInvokeNativeTapOnView(tapView)) {
                        triggered = YES;
                        break;
                    }
                    if (DKInsInvokeNativeTapOnView(cur)) {
                        triggered = YES;
                        break;
                    }
                }
                if (cur.subviews.count > 0) [queue addObjectsFromArray:cur.subviews];
            }
        }
        if (!triggered && !DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"头像", @"Avatar", @"发日常" ])) {
            if (isSelfNow) DKInsRouteTriggerPublish();
        }
    };
    insHeader.onTapNote = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        UIWindow *win = weakInsHeader.window;
        if (!win) return;
        DKInstagramPresentNoteComposer(win, nil, ^(__unused NSString *text) {
            objc_setAssociatedObject(weakHeaderVC, &kDKInsProfHeaderRenderSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [weakInsHeader refreshThemeAndNote];
        });
    };
    insHeader.onTapPosts = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        DKInsProfScrollToPostsSection(weakOwner);
    };
    insHeader.onTapFollowers = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        id curUser = DKInsProfUserForVC(weakOwner);
        NSString *uid = [DKInsProfSafeVal(curUser, @"userID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(curUser, @"userID") : nil;
        if (!DKInsProfTriggerSocialStatistic(weakHeaderVC, weakOwner, @"粉丝", 1)
            && !DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"粉丝", @"Follower" ])
            && uid.length) {
            DKInsProfOpenURL([NSString stringWithFormat:@"snssdk1128://user/follower/list?user_id=%@", uid]);
        }
    };
    insHeader.onTapFollowing = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        id curUser = DKInsProfUserForVC(weakOwner);
        NSString *uid = [DKInsProfSafeVal(curUser, @"userID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(curUser, @"userID") : nil;
        if (!DKInsProfTriggerSocialStatistic(weakHeaderVC, weakOwner, @"关注", 2)
            && !DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"关注", @"Following" ])
            && uid.length) {
            DKInsProfOpenURL([NSString stringWithFormat:@"snssdk1128://user/following/list?user_id=%@", uid]);
        }
    };
    insHeader.onTapPrimaryButton = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        UIViewController *curOwner = weakOwner;
        if (DKInsProfVCIsSelf(curOwner)) {
            if (!DKInsProfTriggerHomeShortcutEdit(weakHeaderVC, curOwner)) {
                DKInsProfOpenURL(@"snssdk1128://user/profile/edit");
            }
        } else {
            id curUser = DKInsProfUserForVC(curOwner);
            NSString *uid = [DKInsProfSafeVal(curUser, @"userID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(curUser, @"userID") : nil;
            NSString *sec = [DKInsProfSafeVal(curUser, @"secUserID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(curUser, @"secUserID") : nil;
            DKInsProfileSnapshot *curSnap = DKInsProfBuildSnapshotWithHeader(curOwner, weakHeaderVC, weakHeaderVC.viewIfLoaded);
            if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"关注", @"Follow" ]) && uid.length) {
                Class relCls = NSClassFromString(@"AWEConcernRelation");
                Class ctxCls = NSClassFromString(@"AWEUserRelationContext");
                if (relCls && ctxCls) {
                    @try {
                        id ctx = [[ctxCls alloc] init];
                        [ctx setValue:uid forKey:@"userID"];
                        if (sec.length) [ctx setValue:sec forKey:@"secUserID"];
                        SEL sel = (curSnap.followStatus > 0)
                            ? NSSelectorFromString(@"unfollowWithContext:completion:")
                            : NSSelectorFromString(@"followWithContext:completion:");
                        if ([relCls respondsToSelector:sel]) {
                            ((void (*)(id, SEL, id, id))objc_msgSend)(relCls, sel, ctx, ^(NSInteger st, NSError *e) {
                                (void)st; (void)e;
                                dispatch_async(dispatch_get_main_queue(), ^{
                                    objc_setAssociatedObject(weakHeaderVC, &kDKInsProfHeaderRenderSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                    DKInsSyncProfileHeaderVC(weakHeaderVC);
                                });
                            });
                        }
                    } @catch (__unused NSException *e) {}
                }
            }
            curSnap.followStatus = (curSnap.followStatus > 0) ? 0 : 1;
            objc_setAssociatedObject(weakHeaderVC, &kDKInsProfHeaderRenderSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [weakInsHeader applySnapshot:curSnap];
        }
    };
    insHeader.onTapSecondaryButton = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        UIViewController *curOwner = weakOwner;
        if (DKInsProfVCIsSelf(curOwner)) {
            DKInsProfTriggerShareSelfProfile(weakHeaderVC, curOwner);
        } else {
            id curUser = DKInsProfUserForVC(curOwner);
            NSString *uid = [DKInsProfSafeVal(curUser, @"userID") isKindOfClass:NSString.class] ? DKInsProfSafeVal(curUser, @"userID") : nil;
            if (!DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded, @[ @"发私信", @"私信", @"Message", @"Chat" ]) && uid.length) {
                DKInsProfOpenURL([NSString stringWithFormat:@"snssdk1128://chat?uid=%@", uid]);
            }
        }
    };
    insHeader.onTapAccessoryButton = ^{
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        UIViewController *curOwner = weakOwner;
        if (DKInsProfVCIsSelf(curOwner)) {
            DKInsProfTriggerAddFriends(weakHeaderVC, curOwner);
        } else {
            DKInsProfTriggerNativeButtonInTree(weakHeaderVC.viewIfLoaded ?: curOwner.viewIfLoaded,
                                               @[ @"推荐", @"添加好友", @"添加朋友", @"Recommend", @"AddFriend" ]);
        }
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
        for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
            UIView *cur = q[cursor];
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
            [q addObjectsFromArray:cur.subviews];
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

static NSArray<UIView *> *DKInsProfileOrderedItemsInSegment(UIView *segView);
static void DKInsCenterHiddenSegmentItemAnchors(UIView *itemView, UIView *skipOverlay);
static void DKInsRestoreHiddenSegmentItemAnchors(UIView *itemView);

static CGFloat DKInsSegmentUnderlineWidthForColumn(CGFloat columnWidth) {
    if (columnWidth <= 0.0) return 44.0;
    return MIN(72.0, MAX(42.0, round(columnWidth * 0.44)));
}

static void DKInsCenterHiddenSegmentItemAnchors(UIView *itemView, UIView *skipOverlay) {
    if (!itemView) return;
    CGFloat itemW = CGRectGetWidth(itemView.bounds);
    if (itemW <= 12.0) return;
    CGFloat midX = itemW * 0.5;
    for (UIView *sub in itemView.subviews) {
        if (sub == skipOverlay) continue;
        if (!objc_getAssociatedObject(sub, &kDKInsProfSavedSubCenterKey)) {
            objc_setAssociatedObject(sub, &kDKInsProfSavedSubCenterKey,
                                     [NSValue valueWithCGPoint:sub.center],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (fabs(sub.center.x - midX) > 0.25) {
            sub.center = CGPointMake(midX, sub.center.y);
        }
        if (![sub isKindOfClass:UILabel.class] && ![sub isKindOfClass:UIImageView.class] && sub.subviews.count > 0) {
            CGFloat innerMidX = CGRectGetWidth(sub.bounds) * 0.5;
            if (innerMidX > 4.0) {
                for (UIView *grand in sub.subviews) {
                    if (!objc_getAssociatedObject(grand, &kDKInsProfSavedSubCenterKey)) {
                        objc_setAssociatedObject(grand, &kDKInsProfSavedSubCenterKey,
                                                 [NSValue valueWithCGPoint:grand.center],
                                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    if (fabs(grand.center.x - innerMidX) > 0.25) {
                        grand.center = CGPointMake(innerMidX, grand.center.y);
                    }
                }
            }
        }
    }
}

static void DKInsRestoreHiddenSegmentItemAnchors(UIView *itemView) {
    if (!itemView) return;
    for (UIView *sub in itemView.subviews) {
        NSValue *savedC = objc_getAssociatedObject(sub, &kDKInsProfSavedSubCenterKey);
        if (savedC) {
            sub.center = savedC.CGPointValue;
            objc_setAssociatedObject(sub, &kDKInsProfSavedSubCenterKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *grand in sub.subviews) {
            NSValue *savedGC = objc_getAssociatedObject(grand, &kDKInsProfSavedSubCenterKey);
            if (savedGC) {
                grand.center = savedGC.CGPointValue;
                objc_setAssociatedObject(grand, &kDKInsProfSavedSubCenterKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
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
        for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
            UIView *cur = q[cursor];
            NSValue *savedFrame = objc_getAssociatedObject(cur, &kDKInsProfSavedSegFrameKey);
            if (savedFrame) {
                cur.frame = savedFrame.CGRectValue;
                objc_setAssociatedObject(cur, &kDKInsProfSavedSegFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if ([cur isKindOfClass:UIScrollView.class]) {
                NSDictionary *scrollSnap = objc_getAssociatedObject(cur, &kDKInsProfSavedScrollStateKey);
                if (scrollSnap) {
                    UIScrollView *sv = (UIScrollView *)cur;
                    sv.contentInset = [scrollSnap[@"inset"] UIEdgeInsetsValue];
                    sv.contentSize = [scrollSnap[@"size"] CGSizeValue];
                    sv.scrollEnabled = [scrollSnap[@"scrollEnabled"] boolValue];
                    objc_setAssociatedObject(cur, &kDKInsProfSavedScrollStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
            if ([NSStringFromClass(cur.class) containsString:@"SegmentItem"]) continue;
            DKInsProfRestoreBg(cur);
            NSNumber *savedA = objc_getAssociatedObject(cur, &kDKInsProfSavedAlphaKey);
            if (savedA) {
                cur.alpha = savedA.doubleValue;
                objc_setAssociatedObject(cur, &kDKInsProfSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [q addObjectsFromArray:cur.subviews];
        }
        BOOL nativeThemeActive = !DKAppearanceFollowsDouyin();
        BOOL dark = DKInsPageInterfaceStyle(segView) == UIUserInterfaceStyleDark;
        DKInsProfSyncNativeHeaderDarkSubtree(segView, nativeThemeActive, dark, 0);
        return;
    }

    BOOL dark = DKInsPageInterfaceStyle(segView) == UIUserInterfaceStyleDark;
    UIColor *bg = DKInsPageBackground(dark);
    UIColor *ink = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.06 alpha:1.0];
    DKInsProfSaveAndSetBg(segView, bg);

    CGFloat w = CGRectGetWidth(segView.bounds);
    CGFloat h = CGRectGetHeight(segView.bounds);

    // 1. 将 1~6 个可见分段项沿全宽均分排布（单栏如他人主页「作品 [▶]」水平居中，多栏等宽对称），
    //    并同步居中隐藏子标签锚点，确保点击弹出「最新 / 最热」DUXPopover 时三角箭头精确对准 [▶] 图标正中心（修复图六错位）。
    NSArray<UIView *> *orderedItems = DKInsProfileOrderedItemsInSegment(segView);
    if (w > 80.0 && h > 16.0 && orderedItems.count >= 1 && orderedItems.count <= 6) {
        UIView *commonParent = orderedItems.firstObject.superview;
        if ([commonParent isKindOfClass:UIScrollView.class] && [commonParent isDescendantOfView:segView]) {
            UIScrollView *sv = (UIScrollView *)commonParent;
            if (!objc_getAssociatedObject(sv, &kDKInsProfSavedSegFrameKey)) {
                objc_setAssociatedObject(sv, &kDKInsProfSavedSegFrameKey,
                                         [NSValue valueWithCGRect:sv.frame],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!objc_getAssociatedObject(sv, &kDKInsProfSavedScrollStateKey)) {
                objc_setAssociatedObject(sv, &kDKInsProfSavedScrollStateKey, @{
                    @"inset": [NSValue valueWithUIEdgeInsets:sv.contentInset],
                    @"size": [NSValue valueWithCGSize:sv.contentSize],
                    @"scrollEnabled": @(sv.scrollEnabled),
                }, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            CGRect targetSVFrame = [segView convertRect:segView.bounds toView:sv.superview];
            if (!CGRectEqualToRect(sv.frame, targetSVFrame)) sv.frame = targetSVFrame;
            if (!UIEdgeInsetsEqualToEdgeInsets(sv.contentInset, UIEdgeInsetsZero)) sv.contentInset = UIEdgeInsetsZero;
            if (!CGPointEqualToPoint(sv.contentOffset, CGPointZero)) sv.contentOffset = CGPointZero;
            CGSize targetContentSize = CGSizeMake(w, h);
            if (!CGSizeEqualToSize(sv.contentSize, targetContentSize)) sv.contentSize = targetContentSize;
            if (sv.scrollEnabled) sv.scrollEnabled = NO;
        }

        CGFloat colW = w / (CGFloat)orderedItems.count;
        CGFloat scale = MAX(1.0, segView.traitCollection.displayScale);
        for (NSUInteger i = 0; i < orderedItems.count; i++) {
            UIView *item = orderedItems[i];
            if (!item.superview) continue;
            if (!objc_getAssociatedObject(item, &kDKInsProfSavedSegFrameKey)) {
                objc_setAssociatedObject(item, &kDKInsProfSavedSegFrameKey,
                                         [NSValue valueWithCGRect:item.frame],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            CGFloat x0 = round((colW * (CGFloat)i) * scale) / scale;
            CGFloat x1 = (i + 1 == orderedItems.count) ? w : (round((colW * (CGFloat)(i + 1)) * scale) / scale);
            CGRect inSeg = CGRectMake(x0, 0.0, MAX(24.0, x1 - x0), h);
            CGRect inParent = [segView convertRect:inSeg toView:item.superview];
            if (!CGRectEqualToRect(item.frame, inParent)) {
                item.frame = inParent;
            }
            UIImageView *iconOverlay = objc_getAssociatedObject(item, &kDKInsProfTabIconKey);
            if (iconOverlay && !CGRectEqualToRect(iconOverlay.frame, item.bounds)) {
                iconOverlay.frame = item.bounds;
            }
            DKInsCenterHiddenSegmentItemAnchors(item, iconOverlay);
        }
    }

    // 2. 清除抖音原生深色底条与细线，仅保留透明容器与 SegmentItem
    Class itemCls = NSClassFromString(@"AWERLSegmentItemView");
    UIView *selectedItem = nil;
    UIView *firstItem = orderedItems.firstObject;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:segView.subviews];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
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
        [q addObjectsFromArray:cur.subviews];
    }

    if (!hairline) {
        hairline = [[UIView alloc] initWithFrame:CGRectZero];
        hairline.userInteractionEnabled = NO;
        objc_setAssociatedObject(segView, &kDKInsProfSegHairlineKey, hairline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (hairline.superview != segView) [segView addSubview:hairline];
    hairline.backgroundColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.12] : [UIColor colorWithWhite:0.0 alpha:0.08];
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

    NSValue *liveUnderlineVal = objc_getAssociatedObject(segView, @selector(dk_insLiveUnderlineRect));
    if (liveUnderlineVal) {
        CGRect liveRect = liveUnderlineVal.CGRectValue;
        liveRect.origin.y = MAX(0.0, h - 2.0);
        underline.frame = liveRect;
        underline.hidden = NO;
    } else {
        UIView *target = selectedItem ?: firstItem;
        if (target && CGRectGetWidth(target.bounds) > 8.0) {
            CGRect r = [target convertRect:target.bounds toView:segView];
            CGFloat lineW = DKInsSegmentUnderlineWidthForColumn(CGRectGetWidth(r));
            underline.frame = CGRectMake(round(CGRectGetMidX(r) - lineW * 0.5), MAX(0.0, h - 2.0), lineW, 2.0);
            underline.hidden = NO;
        } else {
            underline.hidden = YES;
        }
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
        objc_setAssociatedObject(itemView, &kDKInsProfTabRenderSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsRestoreHiddenSegmentItemAnchors(itemView);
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

    BOOL dark = DKInsPageInterfaceStyle(itemView) == UIUserInterfaceStyleDark;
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
    if (!CGRectEqualToRect(iconOverlay.frame, itemView.bounds)) {
        iconOverlay.frame = itemView.bounds;
    }
    DKInsCenterHiddenSegmentItemAnchors(itemView, iconOverlay);
    NSString *sig = [NSString stringWithFormat:@"%@|%d|%d", title, selected ? 1 : 0, dark ? 1 : 0];
    NSString *prevSig = objc_getAssociatedObject(itemView, &kDKInsProfTabRenderSigKey);
    if (![sig isEqualToString:prevSig] || !iconOverlay.image) {
        objc_setAssociatedObject(itemView, &kDKInsProfTabRenderSigKey, sig, OBJC_ASSOCIATION_COPY_NONATOMIC);
        iconOverlay.image = DKInstagramProfileTabIconForTitle(title, selected, dark);
        UIView *seg = DKInsFindAncestorSegmentView(itemView);
        if (seg && !objc_getAssociatedObject(seg, @selector(dk_insLiveUnderlineRect))) {
            DKInsSyncProfileSegmentView(seg);
        }
    }
}

static NSArray<UIView *> *DKInsProfileOrderedItemsInSegment(UIView *segView) {
    if (!segView) return @[];
    id rawItems = DKInsProfSafeVal(segView, @"itemViews");
    if ([rawItems isKindOfClass:NSArray.class] && [(NSArray *)rawItems count] > 0) {
        NSMutableArray<UIView *> *valid = [NSMutableArray arrayWithCapacity:[(NSArray *)rawItems count]];
        for (id obj in (NSArray *)rawItems) {
            if ([obj isKindOfClass:UIView.class] && !((UIView *)obj).hidden) [valid addObject:(UIView *)obj];
        }
        if (valid.count > 0) return valid;
    }
    Class itemCls = NSClassFromString(@"AWERLSegmentItemView");
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithArray:segView.subviews];
    for (NSUInteger cursor = 0; cursor < q.count; ++cursor) {
        UIView *cur = q[cursor];
        if ((itemCls && [cur isKindOfClass:itemCls]) || [NSStringFromClass(cur.class) containsString:@"SegmentItem"]) {
            if (!cur.hidden && CGRectGetWidth(cur.bounds) > 4.0) [found addObject:cur];
            continue;
        }
        [q addObjectsFromArray:cur.subviews];
    }
    [found sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMinX([a convertRect:a.bounds toView:segView]);
        CGFloat bx = CGRectGetMinX([b convertRect:b.bounds toView:segView]);
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];
    return found;
}

static void DKInsApplySegmentItemForcedSelection(UIView *itemView, BOOL selected, BOOL dark) {
    if (!itemView) return;
    NSNumber *curSel = objc_getAssociatedObject(itemView, &kDKInsProfTabSelectedKey);
    UIImageView *iconOverlay = objc_getAssociatedObject(itemView, &kDKInsProfTabIconKey);
    if (!iconOverlay) {
        DKInsSyncProfileSegmentItem(itemView);
        iconOverlay = objc_getAssociatedObject(itemView, &kDKInsProfTabIconKey);
        if (!iconOverlay) return;
    }
    if (curSel && curSel.boolValue == selected && iconOverlay.image) return;
    NSString *title = @"";
    for (UIView *sub in itemView.subviews) {
        if (sub == iconOverlay) continue;
        if ([sub isKindOfClass:UILabel.class]) {
            NSString *t = ((UILabel *)sub).text;
            if (t.length > title.length) title = t;
        }
    }
    if (!title.length) return;
    objc_setAssociatedObject(itemView, &kDKInsProfTabSelectedKey, @(selected), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *sig = [NSString stringWithFormat:@"%@|%d|%d", title, selected ? 1 : 0, dark ? 1 : 0];
    objc_setAssociatedObject(itemView, &kDKInsProfTabRenderSigKey, sig, OBJC_ASSOCIATION_COPY_NONATOMIC);
    iconOverlay.image = DKInstagramProfileTabIconForTitle(title, selected, dark);
}

static void DKInsUpdateProfileSegmentLiveProgress(UIView *segView, NSInteger leftIdx, NSInteger rightIdx, CGFloat percent, BOOL settled) {
    if (!segView || !DKInstagramProfileUIActive() || !DKInsProfOwningVCForView(segView)) return;
    NSArray<UIView *> *items = DKInsProfileOrderedItemsInSegment(segView);
    NSInteger count = (NSInteger)items.count;
    if (count <= 0) return;
    UIView *underline = objc_getAssociatedObject(segView, &kDKInsProfSegUnderlineKey);
    if (!underline) {
        DKInsSyncProfileSegmentView(segView);
        underline = objc_getAssociatedObject(segView, &kDKInsProfSegUnderlineKey);
        if (!underline) return;
    }
    leftIdx = MAX(0, MIN(count - 1, leftIdx));
    rightIdx = MAX(0, MIN(count - 1, rightIdx));
    CGFloat t = fmax(0.0, fmin(1.0, percent));
    UIView *leftView = items[(NSUInteger)leftIdx];
    UIView *rightView = items[(NSUInteger)rightIdx];
    if (CGRectGetWidth(leftView.bounds) <= 4.0 || CGRectGetWidth(rightView.bounds) <= 4.0) return;

    CGRect lr = [leftView convertRect:leftView.bounds toView:segView];
    CGRect rr = [rightView convertRect:rightView.bounds toView:segView];
    CGFloat lw = DKInsSegmentUnderlineWidthForColumn(CGRectGetWidth(lr));
    CGFloat rw = DKInsSegmentUnderlineWidthForColumn(CGRectGetWidth(rr));
    CGFloat lineW = lw + (rw - lw) * t;
    CGFloat midX = CGRectGetMidX(lr) + (CGRectGetMidX(rr) - CGRectGetMidX(lr)) * t;
    CGFloat h = CGRectGetHeight(segView.bounds);
    CGFloat scale = MAX(1.0, segView.traitCollection.displayScale);
    CGFloat alignedX = round((midX - lineW * 0.5) * scale) / scale;
    CGRect targetRect = CGRectMake(alignedX, MAX(0.0, h - 2.0), lineW, 2.0);

    if (settled || (leftIdx == rightIdx) || t <= 0.001 || t >= 0.999) {
        objc_setAssociatedObject(segView, @selector(dk_insLiveUnderlineRect), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        objc_setAssociatedObject(segView, @selector(dk_insLiveUnderlineRect),
                                 [NSValue valueWithCGRect:targetRect], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    BOOL dark = DKInsPageInterfaceStyle(segView) == UIUserInterfaceStyleDark;
    NSInteger activeIdx = (t >= 0.5) ? rightIdx : leftIdx;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    underline.hidden = NO;
    if (!CGRectEqualToRect(underline.frame, targetRect)) {
        underline.frame = targetRect;
    }
    for (NSInteger i = 0; i < count; i++) {
        DKInsApplySegmentItemForcedSelection(items[(NSUInteger)i], i == activeIdx, dark);
    }
    [CATransaction commit];
}

static void DKInsUpdateProfileSegmentContinuousProgress(UIView *segView, CGFloat continuousProgress, BOOL settled) {
    if (!segView || !isfinite(continuousProgress)) return;
    CGFloat clamped = fmax(0.0, continuousProgress);
    NSInteger leftIdx = (NSInteger)floor(clamped);
    NSInteger rightIdx = (NSInteger)ceil(clamped);
    CGFloat frac = clamped - (CGFloat)leftIdx;
    DKInsUpdateProfileSegmentLiveProgress(segView, leftIdx, rightIdx, frac, settled);
}

void DKInstagramProfileSyncNavigation(UIView *container) {
    if (container && (DKInstagramProfileUIActive() || objc_getAssociatedObject(container, &kDKInsProfNavOverlayKey))) {
        DKInsSyncProfileNavContainer(container);
    }
}

static void DKInsSyncProfileOwnerNavigation(UIViewController *owner) {
    if (!DKInstagramProfileUIActive() || !owner.viewIfLoaded.window) return;
    UIView *root = owner.viewIfLoaded;
    UIView *container = [gDKInsProfileOwnerNavContainers objectForKey:owner];
    if (container && (![container isDescendantOfView:root] || container.window != root.window)) {
        container = nil;
    }
    if (!container) {
        Class dualClass = NSClassFromString(@"AWEProfileNavigationPlatformV2DualContainerView");
        for (UIView *subview in root.subviews) {
            if ([subview isKindOfClass:dualClass]) {
                container = subview;
                break;
            }
        }
    }
    if (!container) {
        id component = DKInsProfSafeVal(owner, @"navigationComponent");
        id legacy = DKInsProfSafeVal(component, @"navigationContainerView");
        container = [legacy isKindOfClass:UIView.class] ? legacy :
            DKInsProfFindSubviewByClassNameMaxDepth(root, @"AWEProfileNavigationContainerView", 2);
    }
    if (!container) return;
    if (!gDKInsProfileOwnerNavContainers) gDKInsProfileOwnerNavContainers = [NSMapTable weakToWeakObjectsMapTable];
    [gDKInsProfileOwnerNavContainers setObject:container forKey:owner];
    if (!gDKInsProfileNavOwners) gDKInsProfileNavOwners = [NSMapTable weakToWeakObjectsMapTable];
    [gDKInsProfileNavOwners setObject:owner forKey:container];
    DKInsSyncProfileNavContainer(container);
}

static AWEProfileHeaderContainerViewController *DKInsProfSyncOwnerVC(UIViewController *owner) {
    if (!owner.isViewLoaded) return nil;
    if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileVCs addObject:owner];
    DKInsProfSyncPageBackground(owner, YES);
    DKInsSyncProfileOwnerNavigation(owner);
    DKInsProfRequestStatusBarUpdate(owner);
    id hdr = DKInsProfSafeVal(owner, @"profileHeaderVC") ?: DKInsProfSafeVal(owner, @"headerViewController");
    if ([hdr isKindOfClass:NSClassFromString(@"AWEProfileHeaderContainerViewController")]) {
        DKInsSyncProfileHeaderVC((AWEProfileHeaderContainerViewController *)hdr);
        return hdr;
    }
    return nil;
}

static void DKInsSyncAuthorDetailBottomImmersion(UIViewController *detailVC);

void DKInstagramProfileRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramProfileRefresh(); });
        return;
    }
    NSInteger curActive = DKInstagramProfileUIActive() ? 1 : 0;
    if (gDKInsProfLastTabOrderActive != curActive) {
        BOOL shouldRebuildTabs = (gDKInsProfLastTabOrderActive != -1);
        gDKInsProfLastTabOrderActive = curActive;
        if (shouldRebuildTabs) {
            DKProfileCleanTabsRefresh();
        }
    }
    for (UICollectionViewCell *cell in gCategoryHeaders.allObjects) [cell setNeedsLayout];
    for (UIView *nav in gDKInsProfileNavViews.allObjects) {
        DKInsSyncProfileNavContainer(nav);
    }
    for (AWEProfileNormalBannerView *banner in gDKInsProfileBanners.allObjects) {
        DKInsProfSyncBanner(banner);
    }
    for (UIView *item in gDKInsProfileTabItems.allObjects) {
        DKInsSyncProfileSegmentItem(item);
    }
    for (UIView *seg in gDKInsProfileSegmentViews.allObjects) {
        DKInsSyncProfileSegmentView(seg);
    }
    for (UIView *topView in gDKInsProfileTabTopViews.allObjects) {
        [topView setNeedsLayout];
    }
    for (UIViewController *vc in gDKInsProfileVCs.allObjects) {
        DKInsProfSyncPageBackground(vc, YES);
        DKInsSyncProfileOwnerNavigation(vc);
        DKInsSyncAuthorDetailBottomImmersion(vc);
        DKInsProfRequestStatusBarUpdate(vc);
    }
    for (AWEProfileHeaderContainerViewController *header in gDKInsProfileHeaders.allObjects) {
        objc_setAssociatedObject(header, &kDKInsProfHeaderRenderSigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncProfileHeaderVC(header);
    }
    for (UIScrollView *scroll in gDKInsProfileScrollViews.allObjects) {
        DKInsProfSyncOwnedScrollView(scroll);
    }
}

static void DKInsScheduleProfileThemeRefresh(void) {
    if (DKInsIsNativeSystemThemeSyncing()) return;
    static BOOL sDKInsProfThemePending = NO;
    if (sDKInsProfThemePending) return;
    sDKInsProfThemePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sDKInsProfThemePending = NO;
        if (!DKProfileSurfaceThemeActive()) return;
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            DKInstagramProfileRefresh();
            if (DKInstagramStyleEnabled()) DKInstagramDockRefresh();
            [CATransaction commit];
        }];
    });
}

#pragma mark - Hooks（严格按 DKInstagramProfileUIActive() 隔离，关闭即时还原）

%hook AWEProfileNavigationContainerView

- (void)layoutSubviews {
    %orig;
    DKInstagramProfileSyncNavigation(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) DKInstagramProfileSyncNavigation(self);
}

%end

%group DKInsProfilePlatformNavigationHooks
%hook AWEProfileNavigationPlatformV2DualContainerView

- (void)layoutSubviews {
    %orig;
    DKInstagramProfileSyncNavigation(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) DKInstagramProfileSyncNavigation(self);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    DKInstagramProfileNavBarView *overlay = objc_getAssociatedObject(self, &kDKInsProfNavOverlayKey);
    if (DKInstagramProfileUIActive() && overlay.superview == self && self.userInteractionEnabled
        && !self.hidden && self.alpha > 0.01 && CGRectContainsPoint(self.bounds, point)) {
        UIView *hit = [overlay hitTest:[overlay convertPoint:point fromView:self] withEvent:event];
        if (hit) return hit;
    }
    return %orig;
}

%end
%end

static void DKInsProfHandleHeaderUserUpdated(AWEProfileHeaderContainerViewController *headerVC) {
    if (!DKInstagramProfileUIActive()) return;
    // 配置入口可能互相调用。在原生配置完成后统一提交头部更新。
    static char pendingUpdateKey;
    if (objc_getAssociatedObject(headerVC, &pendingUpdateKey)) return;
    objc_setAssociatedObject(headerVC, &pendingUpdateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak AWEProfileHeaderContainerViewController *weakHeader = headerVC;
    dispatch_async(dispatch_get_main_queue(), ^{
        AWEProfileHeaderContainerViewController *header = weakHeader;
        if (!header) return;
        objc_setAssociatedObject(header, &pendingUpdateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!header.viewIfLoaded.window || !DKInstagramProfileUIActive()) return;
        DKInsSyncProfileHeaderVC(header);
        UIViewController *owner = DKInsProfResolveHeaderOwnerVC(header);
        if (owner) DKInsSyncProfileOwnerNavigation(owner);
    });
}

%group DKInsProfileHeaderHooks
%hook AWEProfileHeaderContainerViewController

- (void)configWithUser:(id)user {
    %orig;
    DKInsProfHandleHeaderUserUpdated(self);
}

- (void)configWithUser:(id)user isLogSent:(BOOL)sent {
    %orig;
    DKInsProfHandleHeaderUserUpdated(self);
}

- (void)configWithUser:(id)user isLogSent:(BOOL)sent useCache:(BOOL)cache {
    %orig;
    DKInsProfHandleHeaderUserUpdated(self);
}

- (void)configWithUser:(id)user useCache:(BOOL)cache {
    %orig;
    DKInsProfHandleHeaderUserUpdated(self);
}

- (void)setUser:(id)user {
    %orig;
    DKInsProfHandleHeaderUserUpdated(self);
}

- (void)viewDidLoad {
    %orig;
    if (!gDKInsProfileHeaders) gDKInsProfileHeaders = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileHeaders addObject:self];
    if (DKProfileSurfaceThemeActive()) {
        DKInsSyncProfileHeaderVC(self);
    }
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (!gDKInsProfileHeaders) gDKInsProfileHeaders = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileHeaders addObject:self];
    if (DKProfileSurfaceThemeActive() || objc_getAssociatedObject(self, &kDKInsProfHeaderOverlayKey)) {
        DKInsSyncProfileHeaderVC(self);
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    // Douyin nests the header inside its works list, below the profile controller.
    if (!gDKInsProfileHeaders) gDKInsProfileHeaders = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileHeaders addObject:self];
    if (DKProfileSurfaceThemeActive() || objc_getAssociatedObject(self, &kDKInsProfHeaderOverlayKey)) {
        DKInsSyncProfileHeaderVC(self);
    }
}

- (double)headerViewHeight {
    double orig = %orig;
    if (!DKInstagramProfileUIActive()) return orig;
    UIViewController *owner = DKInsProfResolveHeaderOwnerVC(self);
    BOOL isSelf = NO;
    id user = nil;
    if (owner) {
        isSelf = DKInsProfVCIsSelf(owner);
        user = DKInsProfUserForVCWithHeader(owner, self);
    } else {
        id ctx = DKInsProfSafeVal(self, @"context") ?: DKInsProfSafeVal(self, @"profileContext");
        if (ctx && [ctx respondsToSelector:@selector(isCurrentUser)]) {
            isSelf = ((BOOL (*)(id, SEL))objc_msgSend)(ctx, @selector(isCurrentUser));
        }
        user = DKInsProfSafeVal(self, @"user")
            ?: DKInsProfSafeVal(self, @"userModel")
            ?: DKInsProfSafeVal(ctx, @"user");
        if (!user && !ctx) return orig;
    }
    DKInstagramProfileHeaderView *insHeader = objc_getAssociatedObject(self, &kDKInsProfHeaderOverlayKey);
    CGFloat w = self.isViewLoaded ? CGRectGetWidth(self.view.bounds) : CGRectGetWidth(UIScreen.mainScreen.bounds);
    if (w < 200.0) w = CGRectGetWidth(UIScreen.mainScreen.bounds);
    CGFloat h = insHeader ? [insHeader preferredHeightForWidth:w] : DKInsEstimateProfileHeaderHeightForUser(user, isSelf, w);
    return DKInsProfileHeaderNavOffset(self.viewIfLoaded, owner) + h;
}

%end
%end

%group DKInsProfileBannerHooks
%hook AWEProfileNormalBannerView

- (void)willMoveToSuperview:(UIView *)newSuperview {
    if (newSuperview != self.superview) DKInsProfRestoreBanner(self);
    %orig;
}

- (void)didMoveToWindow {
    %orig;
    if (self.window && DKInsProfOwningVCForView(self) != nil) {
        if (!gDKInsProfileBanners) gDKInsProfileBanners = [NSHashTable weakObjectsHashTable];
        [gDKInsProfileBanners addObject:self];
    }
    DKInsProfSyncBanner(self);
}

- (void)layoutSubviews {
    %orig;
    DKInsProfSyncBanner(self);
}

- (BOOL)canBecomeFullScreen {
    if (DKInsProfSuppressBanner(self)) return NO;
    return %orig;
}

- (void)dynamicCoverEnterFullScreenWithEnterMethod:(id)method {
    if (!DKInsProfSuppressBanner(self)) %orig;
}

- (void)scrollViewBeginDraging {
    if (!DKInsProfSuppressBanner(self)) %orig;
}

%end
%end

%group DKInsProfileBannerScrollHooks
%hook AWEProfileNormalBannerView

- (void)scrollViewDidScrollWithOffset:(CGPoint)offset {
    if (!DKInsProfSuppressBanner(self)) %orig;
}

- (void)scrollViewDidEndDragingWithOffset:(CGPoint)offset {
    if (!DKInsProfSuppressBanner(self)) %orig;
}

%end
%end

%group DKInsProfileHomeHooks
%hook AWEUserHomeViewControllerV2

- (void)awe_themeReload {
    %orig;
    if (!DKInsIsNativeSystemThemeSyncing() && self.viewIfLoaded.window && DKProfileSurfaceThemeActive()) {
        DKInsScheduleProfileThemeRefresh();
    }
}

- (void)viewWillAppear:(BOOL)animated {
    if (!objc_getAssociatedObject(self, &kDKProfileEntryKey)) {
        objc_setAssociatedObject(self, &kDKProfileEntryKey, @(DKInstagramProfileUIActive()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
    if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileVCs addObject:self];
    if ([objc_getAssociatedObject(self, &kDKProfileEntryKey) boolValue]) {
        DKInsProfSyncOwnerVC(self);
    } else if (DKProfileSurfaceThemeActive()) {
        DKInsProfSyncPageBackground(self, YES);
        DKInsProfRequestStatusBarUpdate(self);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    objc_setAssociatedObject(self, &kDKProfileEntryKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (DKInstagramProfileUIActive()) {
        DKInsProfSyncOwnerVC(self);
    } else if (DKProfileSurfaceThemeActive()) {
        DKInsProfSyncPageBackground(self, YES);
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    // 首屏在宿主确定 safe area、绑定 header 后提交，不等转场结束。
    if ([objc_getAssociatedObject(self, &kDKProfileEntryKey) boolValue] && !gDKInsUpdatingProfileHeader) {
        id header = DKInsProfInvokeObjectGetter(self, @"profileHeaderVC");
        if ([header isKindOfClass:NSClassFromString(@"AWEProfileHeaderContainerViewController")])
            DKInsSyncProfileHeaderVC(header);
    }
    DKInsProfSyncPageBackground(self, NO);
    DKInsSyncProfileOwnerNavigation(self);
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramProfileUIActive()) {
        if (!DKAppearanceFollowsDouyin() && DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark) {
            return UIStatusBarStyleLightContent;
        }
        return %orig;
    }
    BOOL dark = DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark;
    return dark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}

- (UIViewController *)childViewControllerForStatusBarStyle {
    if (DKInstagramProfileUIActive()) return nil;
    return %orig;
}

%end
%end

static void DKInsSyncProfileTabListContainers(UIViewController *tabListVC);
static void DKInsSyncAuthorDetailBottomImmersion(UIViewController *detailVC);

static char kDKInsProfSavedBottomConstKey;
static char kDKInsProfAppliedSafeBottomKey;
static char kDKInsProfAddedBottomInsetKey;
static NSHashTable<NSLayoutConstraint *> *gDKInsModifiedBottomConstraints = nil;
static NSHashTable<UIView *> *gDKInsClearedBottomFillerViews = nil;
static BOOL gDKInsImmersionSyncing = NO;

static BOOL DKInsViewHasInteractiveDescendants(UIView *root, int depth) {
    if (!root || depth > 4 || root.isHidden || root.alpha <= 0.02) return NO;
    if ([root isKindOfClass:UIControl.class]) return YES;
    if ([root isKindOfClass:UILabel.class] && [((UILabel *)root).text length] > 0) return YES;
    for (UIView *sub in root.subviews) {
        if (DKInsViewHasInteractiveDescendants(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DKInsDetailHasInteractiveBottomBar(UIViewController *detailVC) {
    UIView *root = detailVC.viewIfLoaded;
    if (!root) return NO;
    CGFloat rootH = CGRectGetHeight(root.bounds);
    CGFloat rootW = CGRectGetWidth(root.bounds);
    if (rootH < 320.0 || rootW < 180.0) return NO;
    id tlObj = DKInsProfSafeVal(detailVC, @"tabListViewController");
    UIView *tlView = [tlObj isKindOfClass:UIViewController.class] ? ((UIViewController *)tlObj).viewIfLoaded : nil;
    for (UIView *sub in root.subviews) {
        if (!sub || sub.isHidden || sub.alpha <= 0.02) continue;
        if (sub == tlView || (tlView && ([sub isDescendantOfView:tlView] || [tlView isDescendantOfView:sub]))) continue;
        if ([sub isKindOfClass:UIScrollView.class]
            || [sub isKindOfClass:DKInstagramProfileNavBarView.class]
            || [NSStringFromClass(sub.class) containsString:@"Navigation"]
            || [NSStringFromClass(sub.class) containsString:@"Banner"]) {
            continue;
        }
        CGRect f = sub.frame;
        if (CGRectGetWidth(f) >= rootW * 0.65
            && CGRectGetHeight(f) >= 36.0 && CGRectGetHeight(f) <= 120.0
            && CGRectGetMinY(f) >= rootH - 130.0
            && sub.userInteractionEnabled
            && DKInsViewHasInteractiveDescendants(sub, 0)) {
            return YES;
        }
    }
    return NO;
}

static BOOL DKInsViewHasVerticalScrollAncestorBeforeRoot(UIView *view, UIView *stopRoot) {
    for (UIView *anc = view.superview; anc && anc != stopRoot; anc = anc.superview) {
        if ([anc isKindOfClass:UIScrollView.class]) {
            UIScrollView *sv = (UIScrollView *)anc;
            if (!sv.isPagingEnabled) return YES;
        }
    }
    return NO;
}

static void DKInsClearEmptyBottomSafeAreaFillers(UIView *host, BOOL active) {
    if (!host) return;
    CGFloat hostW = CGRectGetWidth(host.bounds);
    CGFloat hostH = CGRectGetHeight(host.bounds);
    if (hostW < 180.0 || hostH < 240.0) return;
    for (UIView *sub in host.subviews) {
        if (!sub || [sub isKindOfClass:UIScrollView.class]
            || [sub isKindOfClass:UIControl.class]
            || [sub isKindOfClass:UIImageView.class]
            || [sub isKindOfClass:UILabel.class]
            || sub.subviews.count > 0) {
            continue;
        }
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls containsString:@"Segment"] || [cls containsString:@"Navigation"]) continue;
        CGRect f = sub.frame;
        if (CGRectGetWidth(f) >= hostW * 0.85
            && CGRectGetHeight(f) >= 1.0 && CGRectGetHeight(f) <= 96.0
            && fabs(CGRectGetMaxY(f) - hostH) <= 2.0) {
            if (active) {
                if (!gDKInsClearedBottomFillerViews) gDKInsClearedBottomFillerViews = [NSHashTable weakObjectsHashTable];
                [gDKInsClearedBottomFillerViews addObject:sub];
                DKInsProfSaveAndSetBg(sub, UIColor.clearColor);
            } else {
                DKInsProfRestoreBg(sub);
            }
        }
    }
}

static void DKInsExtendContainerViewToDetailBottom(UIView *view, UIView *detailRoot, CGFloat winSafeBottom, BOOL active) {
    if (!view || !view.superview || !detailRoot || view == detailRoot) return;
    if (DKInsViewHasVerticalScrollAncestorBeforeRoot(view, detailRoot)) return;
    CGFloat detailH = CGRectGetHeight(detailRoot.bounds);
    if (detailH < 320.0) return;

    // 1. 若父视图通过 Auto Layout 底部常量（如 -34 / -49 / -83）内缩该容器，先无损归零常量
    for (NSLayoutConstraint *c in view.superview.constraints) {
        BOOL viewFirst = (c.firstItem == view && (c.secondItem == view.superview || [NSStringFromClass([c.secondItem class]) containsString:@"LayoutGuide"]));
        BOOL superFirst = (c.secondItem == view && (c.firstItem == view.superview || [NSStringFromClass([c.firstItem class]) containsString:@"LayoutGuide"]));
        if (!viewFirst && !superFirst) continue;
        if (c.firstAttribute != NSLayoutAttributeBottom || c.secondAttribute != NSLayoutAttributeBottom) continue;

        NSNumber *saved = objc_getAssociatedObject(c, &kDKInsProfSavedBottomConstKey);
        if (active) {
            BOOL shrinksBottom = (viewFirst && c.constant < -0.5 && c.constant >= -100.0)
                || (superFirst && c.constant > 0.5 && c.constant <= 100.0);
            if (shrinksBottom && !saved) {
                saved = @(c.constant);
                objc_setAssociatedObject(c, &kDKInsProfSavedBottomConstKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (!gDKInsModifiedBottomConstraints) gDKInsModifiedBottomConstraints = [NSHashTable weakObjectsHashTable];
                [gDKInsModifiedBottomConstraints addObject:c];
            }
            if (saved && fabs(c.constant) > 0.01) {
                c.constant = 0.0;
            }
        } else if (saved) {
            if (fabs(c.constant - saved.doubleValue) > 0.01) {
                c.constant = saved.doubleValue;
            }
            objc_setAssociatedObject(c, &kDKInsProfSavedBottomConstKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }

    // 2. 兼容宿主手写 CGRectMake(..., screenH - safeBottom) 的容器与作品网格 UICollectionView，直通铺满至屏幕底边
    if (active) {
        CGRect inDetail = [view.superview convertRect:view.frame toView:detailRoot];
        CGFloat gap = detailH - CGRectGetMaxY(inDetail);
        if (gap > 0.5 && gap <= 100.0 && CGRectGetHeight(inDetail) > 180.0) {
            CGRect f = view.frame;
            f.size.height += gap;
            view.frame = f;
            if ([view isKindOfClass:UIScrollView.class]) {
                UIScrollView *sv = (UIScrollView *)view;
                if (sv.isPagingEnabled && sv.contentSize.height > 180.0 && sv.contentSize.height < CGRectGetHeight(f) - 0.5) {
                    sv.contentSize = CGSizeMake(sv.contentSize.width, CGRectGetHeight(f));
                }
            }
            if ([view isKindOfClass:UICollectionView.class]) {
                [[(UICollectionView *)view collectionViewLayout] invalidateLayout];
            }
        }
    }

    // 3. 纵向作品列表延伸至屏幕底边后补齐底部滚动留白，确保滑到最底部时末行仍可越过 Home Indicator，同时上方视频无缝铺满底边
    if ([view isKindOfClass:UIScrollView.class] && !((UIScrollView *)view).isPagingEnabled) {
        UIScrollView *sv = (UIScrollView *)view;
        NSNumber *addedNum = objc_getAssociatedObject(sv, &kDKInsProfAddedBottomInsetKey);
        CGFloat prevAdded = addedNum ? addedNum.doubleValue : 0.0;
        if (active && winSafeBottom > 1.0) {
            CGRect inDetailNow = [sv.superview convertRect:sv.frame toView:detailRoot];
            BOOL reachesBottom = (fabs(detailH - CGRectGetMaxY(inDetailNow)) <= 2.0);
            if (reachesBottom) {
                CGFloat baseAdjustedBottom = sv.adjustedContentInset.bottom - prevAdded;
                CGFloat wantAdd = (baseAdjustedBottom < winSafeBottom - 1.0) ? (winSafeBottom - MAX(0.0, baseAdjustedBottom)) : 0.0;
                if (fabs(wantAdd - prevAdded) > 0.5) {
                    UIEdgeInsets ins = sv.contentInset;
                    ins.bottom = MAX(0.0, ins.bottom - prevAdded + wantAdd);
                    sv.contentInset = ins;
                    objc_setAssociatedObject(sv, &kDKInsProfAddedBottomInsetKey,
                                             (wantAdd > 0.1) ? @(wantAdd) : nil,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        } else if (!active && prevAdded > 0.1) {
            UIEdgeInsets ins = sv.contentInset;
            ins.bottom = MAX(0.0, ins.bottom - prevAdded);
            sv.contentInset = ins;
            objc_setAssociatedObject(sv, &kDKInsProfAddedBottomInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void DKInsExtendAncestorChainToDetailBottom(UIView *leaf, UIView *detailRoot, CGFloat winSafeBottom, BOOL active) {
    if (!leaf || !detailRoot || leaf == detailRoot || ![leaf isDescendantOfView:detailRoot]) return;
    NSMutableArray<UIView *> *chain = [NSMutableArray array];
    for (UIView *cur = leaf; cur && cur != detailRoot; cur = cur.superview) {
        [chain insertObject:cur atIndex:0];
    }
    for (UIView *node in chain) {
        DKInsClearEmptyBottomSafeAreaFillers(node, active);
        DKInsExtendContainerViewToDetailBottom(node, detailRoot, winSafeBottom, active);
    }
}

static void DKInsExtendScrollSubtreeToDetailBottom(UIView *node,
                                                   UIView *detailRoot,
                                                   CGFloat winSafeBottom,
                                                   BOOL active,
                                                   int depth) {
    if (!node || !detailRoot || depth > 4 || node.isHidden) return;
    if (node != detailRoot) {
        DKInsClearEmptyBottomSafeAreaFillers(node, active);
        DKInsExtendContainerViewToDetailBottom(node, detailRoot, winSafeBottom, active);
    }
    if ([node isKindOfClass:UIScrollView.class] && !((UIScrollView *)node).isPagingEnabled) {
        // 抵达纵向作品网格列表后即止步，不深入 cell 内部视图
        return;
    }
    if (depth == 4) return;
    for (UIView *sub in node.subviews) {
        if (!sub || sub.isHidden || CGRectGetHeight(sub.bounds) <= 180.0) continue;
        DKInsExtendScrollSubtreeToDetailBottom(sub, detailRoot, winSafeBottom, active, depth + 1);
    }
}

static void DKInsSyncVCZeroBottomSafeArea(UIViewController *vc, BOOL active) {
    if (!vc || !vc.isViewLoaded) return;
    BOOL hadApplied = [objc_getAssociatedObject(vc, &kDKInsProfAppliedSafeBottomKey) boolValue];
    if (!active && !hadApplied) return;
    UIEdgeInsets add = vc.additionalSafeAreaInsets;
    CGFloat sysBottom = vc.view.safeAreaInsets.bottom - add.bottom;
    CGFloat targetBottom = active ? (-MAX(0.0, sysBottom)) : 0.0;
    if (fabs(add.bottom - targetBottom) > 0.5) {
        add.bottom = targetBottom;
        vc.additionalSafeAreaInsets = add;
    }
    objc_setAssociatedObject(vc, &kDKInsProfAppliedSafeBottomKey, active ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// 消除左滑进出他人主页时底部 34pt/49pt/83pt 安全区或转场底栏让位导致的视频下方白色色块。
static void DKInsSyncAuthorDetailBottomImmersion(UIViewController *detailVC) {
    if (!NSThread.isMainThread || gDKInsImmersionSyncing || !detailVC || !detailVC.isViewLoaded) return;
    if (DKInsProfVCIsSelf(detailVC) || !DKInsProfIsOwnerProfileVC(detailVC)) return;

    BOOL active = DKInstagramProfileUIActive() && !DKInsDetailHasInteractiveBottomBar(detailVC);
    UIView *root = detailVC.view;
    CGFloat winBottom = root.window ? root.window.safeAreaInsets.bottom : 0.0;
    if (winBottom <= 0.0 && CGRectGetHeight(UIScreen.mainScreen.bounds) >= 800.0) winBottom = 34.0;

    gDKInsImmersionSyncing = YES;
    @try {
        // 1. 抑制交互式 push/pop 转场期间宿主解隐 UITabBar 引发的 detailVC safeAreaInsets.bottom 突增（34pt -> 83pt）
        BOOL hadDetailApplied = [objc_getAssociatedObject(detailVC, &kDKInsProfAppliedSafeBottomKey) boolValue];
        if (active || hadDetailApplied) {
            UIEdgeInsets dAdd = detailVC.additionalSafeAreaInsets;
            CGFloat dSysBottom = root.safeAreaInsets.bottom - dAdd.bottom;
            CGFloat wantDetailBottom = (active && dSysBottom > winBottom + 0.5) ? (winBottom - dSysBottom) : 0.0;
            if (fabs(dAdd.bottom - wantDetailBottom) > 0.5) {
                dAdd.bottom = wantDetailBottom;
                detailVC.additionalSafeAreaInsets = dAdd;
            }
            objc_setAssociatedObject(detailVC, &kDKInsProfAppliedSafeBottomKey,
                                     (active && fabs(wantDetailBottom) > 0.1) ? @YES : nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        DKInsClearEmptyBottomSafeAreaFillers(root, active);

        id tlObj = DKInsProfSafeVal(detailVC, @"tabListViewController");
        UIViewController *tabListVC = [tlObj isKindOfClass:UIViewController.class] ? (UIViewController *)tlObj : nil;
        if (!tabListVC) {
            for (UIViewController *child in detailVC.childViewControllers) {
                if ([NSStringFromClass(child.class) containsString:@"AWERLTabListViewController"]) {
                    tabListVC = child;
                    break;
                }
            }
        }
        if (tabListVC && tabListVC.isViewLoaded) {
            // 2. 归零分页容器与子作品页的底部安全区内缩，并贯通中间包装容器至屏幕最底边
            DKInsSyncVCZeroBottomSafeArea(tabListVC, active);
            DKInsExtendAncestorChainToDetailBottom(tabListVC.view, root, winBottom, active);

            NSMutableArray<UIViewController *> *pageCandidates = [NSMutableArray arrayWithArray:tabListVC.childViewControllers];
            id explicitPageVC = DKInsProfSafeVal(tabListVC, @"pageViewController");
            if ([explicitPageVC isKindOfClass:UIViewController.class] && ![pageCandidates containsObject:explicitPageVC]) {
                [pageCandidates addObject:(UIViewController *)explicitPageVC];
            }

            for (UIViewController *pvc in pageCandidates) {
                if (!pvc.isViewLoaded) continue;
                DKInsSyncVCZeroBottomSafeArea(pvc, active);
                DKInsExtendAncestorChainToDetailBottom(pvc.view, root, winBottom, active);
                DKInsExtendScrollSubtreeToDetailBottom(pvc.view, root, winBottom, active, 0);

                NSMutableArray<UIViewController *> *tabChildren = [NSMutableArray arrayWithArray:pvc.childViewControllers];
                id selChild = DKInsProfSafeVal(pvc, @"selectedItemViewController");
                if ([selChild isKindOfClass:UIViewController.class] && ![tabChildren containsObject:selChild]) {
                    [tabChildren addObject:(UIViewController *)selChild];
                }
                id added = DKInsProfSafeVal(pvc, @"addedViewControllers");
                if ([added isKindOfClass:NSArray.class]) {
                    for (id item in (NSArray *)added) {
                        if ([item isKindOfClass:UIViewController.class] && ![tabChildren containsObject:item]) {
                            [tabChildren addObject:(UIViewController *)item];
                        }
                    }
                } else if ([added isKindOfClass:NSDictionary.class]) {
                    for (id item in [(NSDictionary *)added allValues]) {
                        if ([item isKindOfClass:UIViewController.class] && ![tabChildren containsObject:item]) {
                            [tabChildren addObject:(UIViewController *)item];
                        }
                    }
                }

                for (UIViewController *workVC in tabChildren) {
                    if (!workVC.isViewLoaded) continue;
                    DKInsSyncVCZeroBottomSafeArea(workVC, active);
                    DKInsExtendAncestorChainToDetailBottom(workVC.view, root, winBottom, active);
                    DKInsExtendScrollSubtreeToDetailBottom(workVC.view, root, winBottom, active, 0);
                }
            }
        }
    } @finally {
        gDKInsImmersionSyncing = NO;
    }
}

static void DKInsProfSyncFirstEntry(UIViewController *detailVC, AWEProfileHeaderContainerViewController *syncedHeader) {
    if (!detailVC.viewIfLoaded.window || !DKInstagramProfileUIActive()) return;
    for (AWEProfileHeaderContainerViewController *candidate in gDKInsProfileHeaders.allObjects) {
        if (candidate != syncedHeader && DKInsProfResolveHeaderOwnerVC(candidate) == detailVC) {
            DKInsSyncProfileHeaderVC(candidate);
        }
    }
    id tabs = DKInsProfSafeVal(detailVC, @"tabListViewController");
    if ([tabs isKindOfClass:UIViewController.class]) DKInsSyncProfileTabListContainers(tabs);
    DKInsSyncAuthorDetailBottomImmersion(detailVC);
    DKProfileEnsureVisibleWorkCoversInView(detailVC.viewIfLoaded);
}

%group DKInsProfileDetailHooks
%hook AWEUserDetailViewControllerV2

%new
- (void)dk_endProfileEntry:(UIPanGestureRecognizer *)pan {
    if (pan.state != UIGestureRecognizerStateBegan) return;
    objc_setAssociatedObject(self, &kDKProfileEntryKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [pan removeTarget:self action:@selector(dk_endProfileEntry:)];
    objc_setAssociatedObject(pan, &kDKProfilePanKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)awe_themeReload {
    %orig;
    if (!DKInsIsNativeSystemThemeSyncing() && self.viewIfLoaded.window && DKProfileSurfaceThemeActive()) {
        DKInsScheduleProfileThemeRefresh();
    }
}

- (void)viewSafeAreaInsetsDidChange {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfAppliedSafeBottomKey)) {
        DKInsSyncAuthorDetailBottomImmersion(self);
    }
}

- (void)viewDidLoad {
    %orig;
    if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileVCs addObject:self];
    if (DKProfileSurfaceThemeActive()) {
        DKInsProfSyncPageBackground(self, YES);
        DKInsProfRequestStatusBarUpdate(self);
    }
}

- (void)viewWillAppear:(BOOL)animated {
    if (!objc_getAssociatedObject(self, &kDKProfileEntryKey)) {
        BOOL align = DKInstagramProfileUIActive() && !DKInsProfVCIsSelf(self);
        objc_setAssociatedObject(self, &kDKProfileEntryKey, @(align), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig;
    if (!gDKInsProfileVCs) gDKInsProfileVCs = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileVCs addObject:self];
    if (DKInstagramProfileUIActive()) {
        DKInsProfSyncPageBackground(self, YES);
        DKInsSyncAuthorDetailBottomImmersion(self);
        DKProfileEnsureVisibleWorkCoversInView(self.viewIfLoaded);
        DKInsProfRequestStatusBarUpdate(self);
    } else if (DKProfileSurfaceThemeActive()) {
        DKInsProfSyncPageBackground(self, YES);
        DKInsProfRequestStatusBarUpdate(self);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        AWEProfileHeaderContainerViewController *header = DKInsProfSyncOwnerVC(self);
        if (self.viewIfLoaded.window && [objc_getAssociatedObject(self, &kDKProfileEntryKey) boolValue]) {
            DKInsProfSyncFirstEntry(self, header);
        } else {
            DKInsSyncAuthorDetailBottomImmersion(self);
            DKProfileEnsureVisibleWorkCoversInView(self.viewIfLoaded);
        }
    } else if (DKProfileSurfaceThemeActive()) {
        DKInsProfSyncPageBackground(self, YES);
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    objc_setAssociatedObject(self, &kDKProfileEntryKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsSyncAuthorDetailBottomImmersion(self);
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsProfSyncPageBackground(self, NO);
    DKInsSyncProfileOwnerNavigation(self);
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfAppliedSafeBottomKey)) {
        DKInsSyncAuthorDetailBottomImmersion(self);
    }
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (!DKInstagramProfileUIActive()) {
        if (!DKAppearanceFollowsDouyin() && DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark) {
            return UIStatusBarStyleLightContent;
        }
        return %orig;
    }
    BOOL dark = DKInsPageInterfaceStyle(self.viewIfLoaded) == UIUserInterfaceStyleDark;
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
    if (DKProfileSurfaceThemeActive() || objc_getAssociatedObject(self, &kDKInsProfSegHairlineKey)) {
        DKInsSyncProfileSegmentView(self);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window && (DKProfileSurfaceThemeActive() || objc_getAssociatedObject(self, &kDKInsProfSegHairlineKey))) {
        DKInsSyncProfileSegmentView(self);
    }
}

%end
%end

%group DKInsProfileSegmentRealtimeHooks
%hook AWERLSegmentView

- (void)__updateIndicator:(long long)left right:(long long)right percent:(double)percent {
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsUpdateProfileSegmentLiveProgress(self, (NSInteger)left, (NSInteger)right, (CGFloat)percent, NO);
    }
}

- (void)__updateIndicatorToIndex:(long long)index animated:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsUpdateProfileSegmentLiveProgress(self, (NSInteger)index, (NSInteger)index, 0.0, YES);
    }
}

- (void)updateScrollProgress:(double)progress {
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsUpdateProfileSegmentContinuousProgress(self, (CGFloat)progress, NO);
    }
}

- (void)setSelectedIndex:(long long)selectedIndex {
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsUpdateProfileSegmentLiveProgress(self, (NSInteger)selectedIndex, (NSInteger)selectedIndex, 0.0, YES);
    }
}

- (void)setSelectedIndex:(long long)selectedIndex animated:(BOOL)animated {
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsUpdateProfileSegmentLiveProgress(self, (NSInteger)selectedIndex, (NSInteger)selectedIndex, 0.0, YES);
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    %orig;
    if (!DKInstagramProfileUIActive() || !scrollView || scrollView == DKInsProfSafeVal(self, @"scrollView")) return;
    CGFloat pageW = CGRectGetWidth(scrollView.bounds);
    if (pageW > 40.0) {
        DKInsUpdateProfileSegmentContinuousProgress(self, scrollView.contentOffset.x / pageW, NO);
    }
}

%end
%end

static UIView *DKInsResolveSegmentViewForPageVC(UIViewController *pageVC) {
    if (!pageVC || !pageVC.isViewLoaded) return nil;
    NSHashTable<UIView *> *cache = objc_getAssociatedObject(pageVC, @selector(dk_insCachedSegmentView));
    UIView *cached = cache.anyObject;
    if (cached.window && cached.window == pageVC.view.window) return cached;
    for (UIViewController *p = pageVC.parentViewController; p; p = p.parentViewController) {
        if (!p.isViewLoaded) continue;
        UIView *found = DKInsProfFindSubviewByClassNameMaxDepth(p.view, @"AWERLSegmentView", 6);
        if (found) {
            cache = [NSHashTable weakObjectsHashTable];
            [cache addObject:found];
            objc_setAssociatedObject(pageVC, @selector(dk_insCachedSegmentView), cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return found;
        }
    }
    return nil;
}

%group DKInsProfilePageScrollHooks
%hook AWERLPageViewController

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    %orig;
    if (!DKInstagramProfileUIActive() || !scrollView) return;
    CGFloat pageW = CGRectGetWidth(scrollView.bounds);
    if (pageW <= 40.0) return;
    UIView *seg = DKInsResolveSegmentViewForPageVC(self);
    if (seg) {
        BOOL settled = !scrollView.dragging && !scrollView.decelerating;
        DKInsUpdateProfileSegmentContinuousProgress(seg, scrollView.contentOffset.x / pageW, settled);
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    %orig;
    if (!DKInstagramProfileUIActive() || !scrollView) return;
    CGFloat pageW = CGRectGetWidth(scrollView.bounds);
    UIView *seg = (pageW > 40.0) ? DKInsResolveSegmentViewForPageVC(self) : nil;
    if (seg) DKInsUpdateProfileSegmentContinuousProgress(seg, round(scrollView.contentOffset.x / pageW), YES);
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    %orig;
    if (!DKInstagramProfileUIActive() || !scrollView) return;
    CGFloat pageW = CGRectGetWidth(scrollView.bounds);
    UIView *seg = (pageW > 40.0) ? DKInsResolveSegmentViewForPageVC(self) : nil;
    if (seg) DKInsUpdateProfileSegmentContinuousProgress(seg, round(scrollView.contentOffset.x / pageW), YES);
}

%end
%end

static void DKInsSyncProfileTabListTopView(UIView *topView) {
    if (!topView) return;
    UIViewController *owner = DKInsProfOwningVCForView(topView);
    if (!owner && !objc_getAssociatedObject(topView, &kDKInsProfSavedBgKey)) return;
    if (!gDKInsProfileTabTopViews) gDKInsProfileTabTopViews = [NSHashTable weakObjectsHashTable];
    [gDKInsProfileTabTopViews addObject:topView];

    BOOL active = DKInstagramProfileUIActive() && (owner != nil);
    if (active) DKInsAlignProfileEntry(owner, topView);
    BOOL dark = DKInsPageInterfaceStyle(topView) == UIUserInterfaceStyleDark;
    UIColor *bg = DKInsPageBackground(dark);
    UIView *contentView = [DKInsProfSafeVal(topView, @"contentView") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(topView, @"contentView") : nil;
    UIView *bannerContainer = [DKInsProfSafeVal(topView, @"bannerContainerView") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(topView, @"bannerContainerView") : nil;

    if (!active) {
        if (bannerContainer) {
            NSNumber *savedAlpha = objc_getAssociatedObject(bannerContainer, &kDKInsProfSavedAlphaKey);
            if (savedAlpha) {
                bannerContainer.alpha = savedAlpha.doubleValue > 0.001 ? savedAlpha.doubleValue : 1.0;
                objc_setAssociatedObject(bannerContainer, &kDKInsProfSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } else if (!bannerContainer.hidden && bannerContainer.alpha <= 0.001) {
                bannerContainer.alpha = 1.0;
            }
            DKInsProfRestoreHiddenSiblings(bannerContainer, nil);
            for (UIView *sub in bannerContainer.subviews) {
                if ([NSStringFromClass(sub.class) containsString:@"AWEProfileNormalBannerView"]) {
                    DKInsProfRestoreBanner((AWEProfileNormalBannerView *)sub);
                }
            }
            DKInsProfRestoreBg(bannerContainer);
        }
        // 原生模式下 topView 与 contentView（y=0..541）必须恢复透明，避免遮挡 bannerContainer 内的顶部封面图/视频或露灰底
        if (contentView) DKInsProfRestoreBg(contentView);
        for (UIView *sub in topView.subviews) {
            if ([NSStringFromClass(sub.class) containsString:@"AWERLSegmentView"]) continue;
            DKInsProfRestoreBg(sub);
        }
        DKInsProfRestoreBg(topView);
        return;
    }

    // 根除从评论区首次进入他人主页时关注按钮下方出现的 40pt #E2E2E2 浅灰横条（AWERLTabListTopView.bannerContainerView 占位底色）。
    DKInsProfSaveAndSetBg(topView, bg);
    if (contentView) DKInsProfSaveAndSetBg(contentView, bg);
    if (bannerContainer) {
        DKInsProfSaveAndSetBg(bannerContainer, bg);
        if (bannerContainer.alpha > 0.001 || !objc_getAssociatedObject(bannerContainer, &kDKInsProfSavedAlphaKey)) {
            double origContainerAlpha = bannerContainer.alpha > 0.001 ? bannerContainer.alpha : 1.0;
            objc_setAssociatedObject(bannerContainer, &kDKInsProfSavedAlphaKey, @(origContainerAlpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (bannerContainer.alpha > 0.001) bannerContainer.alpha = 0.0;
    }
    for (UIView *sub in topView.subviews) {
        if (sub == bannerContainer || sub == contentView) continue;
        if ([NSStringFromClass(sub.class) containsString:@"AWERLSegmentView"]) continue;
        DKInsProfSaveAndSetBg(sub, bg);
    }
}

static void DKInsSyncProfileTabListContainers(UIViewController *tabListVC) {
    if (!tabListVC || !tabListVC.isViewLoaded) return;
    UIViewController *owner = DKInsProfOwningVCForView(tabListVC.view);
    if (!owner) return;
    BOOL insActive = DKInstagramProfileUIActive();
    BOOL themeActive = DKProfileSurfaceThemeActive();
    BOOL dark = DKInsPageInterfaceStyle(tabListVC.view) == UIUserInterfaceStyleDark;
    UIColor *bg = DKProfileEffectivePageBackground(dark);
    UIView *syncedTop = nil;
    for (NSString *key in @[ @"topView", @"tabListTopView", @"topContainerView", @"topBackgroundView", @"segmentPlaceholderView" ]) {
        UIView *v = DKInsProfSafeVal(tabListVC, key);
        if (![v isKindOfClass:UIView.class]) continue;
        if ([NSStringFromClass(v.class) containsString:@"AWERLTabListTopView"]) {
            if (v != syncedTop) DKInsSyncProfileTabListTopView(v);
            syncedTop = v;
            continue;
        }
        BOOL isSegPlaceholder = [key isEqualToString:@"segmentPlaceholderView"];
        if (insActive || (themeActive && isSegPlaceholder)) {
            DKInsProfSaveAndSetBg(v, bg);
            if (insActive && isSegPlaceholder) {
                DKInsProfHideNativeSiblings(v, nil);
            } else if (isSegPlaceholder) {
                DKInsProfRestoreHiddenSiblings(v, nil);
            }
        } else {
            if (isSegPlaceholder) {
                DKInsProfRestoreHiddenSiblings(v, nil);
            }
            DKInsProfRestoreBg(v);
        }
    }
    if (!syncedTop || ![syncedTop isDescendantOfView:tabListVC.view]) {
        UIView *foundTop = DKInsProfFindSubviewByClassNameMaxDepth(tabListVC.view, @"AWERLTabListTopView", 4);
        if (foundTop) DKInsSyncProfileTabListTopView(foundTop);
    }
    DKInsProfSyncChildVCSubtree(tabListVC, themeActive, dark, 1, [NSMapTable strongToStrongObjectsMapTable]);
    DKInsSyncAuthorDetailBottomImmersion(owner);
    if (insActive) DKProfileEnsureVisibleWorkCoversInView(tabListVC.view);
}

%group DKInsProfileTabListHooks
%hook AWERLTabListViewController

- (void)viewDidLayoutSubviews {
    %orig;
    DKInsSyncProfileTabListContainers(self);
}

- (void)reloadData {
    %orig;
    DKInsSyncProfileTabListContainers(self);
}

- (void)reloadDataWithDefaultIndex:(long long)idx segmentHidden:(BOOL)hidden {
    %orig;
    DKInsSyncProfileTabListContainers(self);
}

%end
%end

%group DKInsProfileTabListChildPageHooks
%hook AWERLTabListViewController

- (void)pageViewController:(id)pageVC didAddViewController:(UIViewController *)childVC atIndex:(long long)idx {
    %orig;
    if (!DKProfileSurfaceThemeActive() || !self.isViewLoaded) return;
    UIViewController *owner = DKInsProfOwningVCForView(self.view);
    if (!owner) return;
    BOOL dark = DKInsPageInterfaceStyle(self.view) == UIUserInterfaceStyleDark;
    DKInsProfSyncChildVCSubtree(childVC, YES, dark, 1, [NSMapTable strongToStrongObjectsMapTable]);
    DKInsSyncAuthorDetailBottomImmersion(owner);
    if (DKInstagramProfileUIActive() && childVC.isViewLoaded) DKProfileEnsureVisibleWorkCoversInView(childVC.view);
}

- (void)pageViewController:(id)pageVC didSelectIndex:(long long)idx hasRedDotWhenSwitched:(BOOL)redDot actionType:(unsigned long long)actionType {
    %orig;
    if (!DKProfileSurfaceThemeActive() || !self.isViewLoaded || !DKInsProfOwningVCForView(self.view)) return;
    DKInsSyncProfileTabListContainers(self);
}

- (void)replaceViewController:(UIViewController *)childVC atIndex:(long long)idx {
    %orig;
    if (!DKProfileSurfaceThemeActive() || !self.isViewLoaded) return;
    UIViewController *owner = DKInsProfOwningVCForView(self.view);
    if (!owner) return;
    BOOL dark = DKInsPageInterfaceStyle(self.view) == UIUserInterfaceStyleDark;
    DKInsProfSyncChildVCSubtree(childVC, YES, dark, 1, [NSMapTable strongToStrongObjectsMapTable]);
    DKInsSyncAuthorDetailBottomImmersion(owner);
    if (DKInstagramProfileUIActive() && childVC.isViewLoaded) DKProfileEnsureVisibleWorkCoversInView(childVC.view);
}

%end
%end

@interface DKProfDCFeedHookTarget : UIViewController
@property (nonatomic, readonly) UICollectionView *collectionView;
@property (nonatomic, strong) UIView *topGradientView;
- (id)collectionViewBackgroundColor;
- (id)currentTopGradientViewColor;
- (id)currentContainerViewBackgroundColor;
@end

%group DKInsProfileDCFeedColorHooks
%hook DKProfDCFeedHookTarget
- (id)collectionViewBackgroundColor {
    UIViewController *vc = (UIViewController *)self;
    if (DKProfileSurfaceThemeActive() && DKInsProfOwningVCForView(vc.viewIfLoaded)) {
        return DKProfileEffectivePageBackground(DKInsPageInterfaceStyle(vc.viewIfLoaded) == UIUserInterfaceStyleDark);
    }
    return %orig;
}
- (id)currentTopGradientViewColor {
    UIViewController *vc = (UIViewController *)self;
    if (DKProfileSurfaceThemeActive() && DKInsProfOwningVCForView(vc.viewIfLoaded)) {
        if (DKInstagramProfileUIActive()) return UIColor.clearColor;
        return DKProfileEffectivePageBackground(DKInsPageInterfaceStyle(vc.viewIfLoaded) == UIUserInterfaceStyleDark);
    }
    return %orig;
}
- (id)currentContainerViewBackgroundColor {
    UIViewController *vc = (UIViewController *)self;
    if (DKProfileSurfaceThemeActive() && DKInsProfOwningVCForView(vc.viewIfLoaded)) {
        return DKProfileEffectivePageBackground(DKInsPageInterfaceStyle(vc.viewIfLoaded) == UIUserInterfaceStyleDark);
    }
    return %orig;
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (!vc.isViewLoaded || !DKInsProfOwningVCForView(vc.view)) return;
    BOOL active = DKProfileSurfaceThemeActive();
    BOOL dark = active && (DKInsPageInterfaceStyle(vc.view) == UIUserInterfaceStyleDark);
    UIView *grad = [DKInsProfSafeVal(vc, @"topGradientView") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(vc, @"topGradientView") : nil;
    if (grad) DKInsProfSyncGradientView(grad, active, dark, YES);
}
%end
%end

@interface DKProfPostWorkHookTarget : UIViewController
@property (nonatomic, strong) UIView *waterFallGradientView;
- (void)updateBackgroundColor;
@end

%group DKInsProfilePostWorkBgHooks
%hook DKProfPostWorkHookTarget
- (void)updateBackgroundColor {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (!vc.isViewLoaded || !DKInsProfOwningVCForView(vc.view)) return;
    BOOL active = DKProfileSurfaceThemeActive();
    BOOL dark = active && (DKInsPageInterfaceStyle(vc.view) == UIUserInterfaceStyleDark);
    DKInsProfSyncRowSurfaceView(vc.view, active, dark, NO);
    UIView *wfGrad = [DKInsProfSafeVal(vc, @"waterFallGradientView") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(vc, @"waterFallGradientView") : nil;
    if (wfGrad) DKInsProfSyncGradientView(wfGrad, active, dark, YES);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if (!vc.isViewLoaded || !DKInsProfOwningVCForView(vc.view)) return;
    BOOL active = DKProfileSurfaceThemeActive();
    BOOL dark = active && (DKInsPageInterfaceStyle(vc.view) == UIUserInterfaceStyleDark);
    UIView *wfGrad = [DKInsProfSafeVal(vc, @"waterFallGradientView") isKindOfClass:UIView.class]
        ? (UIView *)DKInsProfSafeVal(vc, @"waterFallGradientView") : nil;
    if (wfGrad) DKInsProfSyncGradientView(wfGrad, active, dark, YES);
}
%end
%end

// 收藏和喜欢共用此分类栏，固定区由宿主随内容和字号重新测量。
static char kCategoryFrame, kCategoryPlaced, kCategoryClips, kCategoryGradient, kCategoryInset;

static void DKInsProfileCategoryLayout(UICollectionViewCell *cell, BOOL enabled) {
    UICollectionView *list = DKInsProfInvokeObjectGetter(cell, @"collectionView");
    UIView *fixed = DKInsProfInvokeObjectGetter(cell, @"rightFixedAreaView");
    if (![list isKindOfClass:UICollectionView.class]) return;
    NSValue *saved = objc_getAssociatedObject(list, &kCategoryFrame);
    NSValue *placed = objc_getAssociatedObject(list, &kCategoryPlaced);
    CGRect native = placed && CGRectEqualToRect(placed.CGRectValue, list.frame) ? saved.CGRectValue : list.frame;
    BOOL active = enabled && [fixed isKindOfClass:UIView.class] && fixed.superview == list.superview
        && !fixed.hidden && fixed.alpha > 0.01 && !CGRectIsEmpty(fixed.bounds);
    CGRect target = native;
    CGFloat width = active ? DKProfileCategoryWidth(CGRectGetMinX(native), CGRectGetWidth(native), CGRectGetMinX(fixed.frame))
                           : CGRectGetWidth(native);
    if (list.translatesAutoresizingMaskIntoConstraints) target.size.width = width;
    // 使用约束的版本保留宿主宽度，补足末项滚出固定区所需的右边距。
    NSArray *prior = objc_getAssociatedObject(list, &kCategoryInset);
    UIEdgeInsets inset = list.contentInset;
    CGFloat base = prior && fabs(inset.right - [prior.lastObject doubleValue]) < 0.01 ? [prior.firstObject doubleValue] : inset.right;
    CGFloat reserve = list.translatesAutoresizingMaskIntoConstraints ? 0 : CGRectGetWidth(native) - width;
    CGFloat right = reserve > 0 ? MAX(base, reserve) : base;
    if (reserve > 0 || prior) {
        objc_setAssociatedObject(list, &kCategoryInset, reserve > 0 ? @[@(base), @(right)] : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (fabs(inset.right - right) > 0.01) { inset.right = right; list.contentInset = inset; }
    }
    BOOL narrow = target.size.width < native.size.width;
    if (narrow && !saved) {
        objc_setAssociatedObject(list, &kCategoryClips, @(list.clipsToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (narrow || saved) {
        list.clipsToBounds = narrow || [objc_getAssociatedObject(list, &kCategoryClips) boolValue];
        objc_setAssociatedObject(list, &kCategoryFrame, narrow ? [NSValue valueWithCGRect:native] : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(list, &kCategoryPlaced, narrow ? [NSValue valueWithCGRect:target] : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!CGRectEqualToRect(list.frame, target)) list.frame = target;
    }
    BOOL dark = DKInsPageInterfaceStyle(cell) == UIUserInterfaceStyleDark;
    if (![fixed isKindOfClass:UIView.class]) return;
    UIView *bg = DKInsProfInvokeObjectGetter(fixed, @"bgView");
    UIView *fade = DKInsProfInvokeObjectGetter(fixed, @"leftGradientView");
    UIColor *surface = DKProfileEffectivePageBackground(dark);
    for (UIView *part in @[bg ?: NSNull.null, fade ?: NSNull.null]) {
        if (![part isKindOfClass:UIView.class]) continue;
        if (active) DKInsProfSaveAndSetBg(part, surface);
        else DKInsProfRestoreBg(part);
    }
    CAGradientLayer *gradient = DKInsProfInvokeObjectGetter(fixed, @"gradientLayer");
    if ([gradient isKindOfClass:CAGradientLayer.class]) {
        NSNumber *old = objc_getAssociatedObject(gradient, &kCategoryGradient);
        if (narrow && !old) objc_setAssociatedObject(gradient, &kCategoryGradient, @(gradient.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (narrow) gradient.hidden = YES;
        else if (old) {
            gradient.hidden = old.boolValue;
            objc_setAssociatedObject(gradient, &kCategoryGradient, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

@interface DKInsCategoryHeader : UICollectionViewCell @end
%group DKInsCategoryHooks
%hook DKInsCategoryHeader
- (void)layoutSubviews {
    %orig;
    BOOL active = ((UIView *)self).window && DKProfileSurfaceThemeActive() && DKInsProfOwningVCForView(self);
    if (active) [gCategoryHeaders addObject:self];
    DKInsProfileCategoryLayout(self, active);
}
- (void)prepareForReuse {
    DKInsProfileCategoryLayout(self, NO);
    [gCategoryHeaders removeObject:self];
    %orig;
}
%end
%end

%group DKInsProfileListDarkSurfaceHooks

%hook UITableView
- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kDKInsProfScrollOwnedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (self.window && DKInsProfScrollIsOwned(self)) {
        DKInsProfSyncOwnedScrollView(self);
    }
}
- (void)layoutSubviews {
    %orig;
    NSNumber *owned = objc_getAssociatedObject(self, &kDKInsProfScrollOwnedKey);
    if (!owned && self.window && DKProfileSurfaceThemeActive() && DKInsProfScrollIsOwned(self)) {
        DKInsProfSyncOwnedScrollView(self);
    }
}
%end

%hook UICollectionView
- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kDKInsProfScrollOwnedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (self.window && DKInsProfScrollIsOwned(self)) {
        DKInsProfSyncOwnedScrollView(self);
        UIViewController *owner = DKInsProfOwningVCForView(self);
        if (owner && !DKInsProfVCIsSelf(owner)) {
            DKInsSyncAuthorDetailBottomImmersion(owner);
        }
    }
}
- (void)layoutSubviews {
    %orig;
    NSNumber *owned = objc_getAssociatedObject(self, &kDKInsProfScrollOwnedKey);
    BOOL isOwned = owned ? owned.boolValue : (self.window && DKProfileSurfaceThemeActive() && DKInsProfScrollIsOwned(self));
    if (isOwned && DKProfileSurfaceThemeActive()) {
        DKInsProfSyncOwnedScrollView(self);
    }
    if (isOwned && !gDKInsImmersionSyncing && !self.isPagingEnabled && self.window
        && DKInstagramProfileUIActive() && CGRectGetHeight(self.bounds) > 180.0 && self.superview) {
        UIViewController *owner = DKInsProfOwningVCForView(self);
        if (owner && !DKInsProfVCIsSelf(owner) && owner.isViewLoaded) {
            UIView *detailRoot = owner.view;
            if (!DKInsViewHasVerticalScrollAncestorBeforeRoot(self, detailRoot)) {
                CGRect inDetail = [self.superview convertRect:self.frame toView:detailRoot];
                CGFloat gap = CGRectGetHeight(detailRoot.bounds) - CGRectGetMaxY(inDetail);
                if (gap > 0.5 && gap <= 100.0) {
                    DKInsSyncAuthorDetailBottomImmersion(owner);
                }
            }
        }
    }
}
%end

%hook UITableViewCell
- (void)prepareForReuse {
    if (objc_getAssociatedObject(self, &kDKInsProfCellRowStyledKey)) {
        DKInsProfSyncListCellSurface(self, self.contentView, self.backgroundView, self.selectedBackgroundView, NO, NO);
    }
    %orig;
}
- (void)layoutSubviews {
    %orig;
    UIView *parent = self.superview;
    while (parent && ![parent isKindOfClass:UITableView.class]) parent = parent.superview;
    if (!parent) return;
    NSNumber *owned = objc_getAssociatedObject(parent, &kDKInsProfScrollOwnedKey);
    BOOL isOwned = owned ? owned.boolValue : (parent.window && DKInstagramProfileUIActive() && DKInsProfScrollIsOwned((UIScrollView *)parent));
    if (isOwned || objc_getAssociatedObject(self, &kDKInsProfCellRowStyledKey)) {
        BOOL active = isOwned && DKInstagramProfileUIActive();
        BOOL dark = active && (DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
        DKInsProfSyncListCellSurface(self, self.contentView, self.backgroundView, self.selectedBackgroundView, active, dark);
    }
}
%end

%hook UICollectionViewCell
- (void)prepareForReuse {
    if (objc_getAssociatedObject(self, &kDKInsProfCellRowStyledKey)) {
        DKInsProfSyncListCellSurface(self, self.contentView, self.backgroundView, self.selectedBackgroundView, NO, NO);
    }
    %orig;
}
- (void)layoutSubviews {
    %orig;
    UIView *parent = self.superview;
    if (![parent isKindOfClass:UICollectionView.class]) return;
    NSNumber *owned = objc_getAssociatedObject(parent, &kDKInsProfScrollOwnedKey);
    BOOL isOwned = owned ? owned.boolValue : (parent.window && DKInstagramProfileUIActive() && DKInsProfScrollIsOwned((UIScrollView *)parent));
    if (!isOwned && !objc_getAssociatedObject(self, &kDKInsProfCellRowStyledKey)) return;
    CGFloat cvW = CGRectGetWidth(parent.bounds);
    BOOL isFullRowListCell = (cvW > 80.0
        && CGRectGetWidth(self.bounds) >= cvW * 0.75
        && CGRectGetHeight(self.bounds) >= 44.0);
    if (isFullRowListCell || objc_getAssociatedObject(self, &kDKInsProfCellRowStyledKey)) {
        BOOL active = isOwned && isFullRowListCell && DKInstagramProfileUIActive();
        BOOL dark = active && (DKInsPageInterfaceStyle(self) == UIUserInterfaceStyleDark);
        DKInsProfSyncListCellSurface(self, self.contentView, self.backgroundView, self.selectedBackgroundView, active, dark);
    }
}
%end

%end

%group DKInsProfileTabTopViewHooks
%hook AWERLTabListTopView

- (void)layoutSubviews {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfSavedBgKey)) {
        DKInsSyncProfileTabListTopView(self);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window && (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfSavedBgKey))) {
        DKInsSyncProfileTabListTopView(self);
    }
}

- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (DKInstagramProfileUIActive()) {
        DKInsSyncProfileTabListTopView(self);
    }
}

%end
%end

static AWEProfileHeaderContainerViewController *DKInsProfEnclosingHeaderContainerVC(UIResponder *start) {
    Class hdrCls = NSClassFromString(@"AWEProfileHeaderContainerViewController");
    if (!hdrCls) return nil;
    for (UIResponder *r = start; r; r = r.nextResponder) {
        if ([r isKindOfClass:hdrCls]) return (AWEProfileHeaderContainerViewController *)r;
        if ([r isKindOfClass:UIViewController.class]) {
            for (UIViewController *p = ((UIViewController *)r).parentViewController; p; p = p.parentViewController) {
                if ([p isKindOfClass:hdrCls]) return (AWEProfileHeaderContainerViewController *)p;
            }
        }
    }
    return nil;
}

%group DKInsProfileInnerHeaderChildHooks
%hook AWEProfileHeaderMyProfileViewController

- (void)configWithContext:(id)ctx user:(id)user useCache:(BOOL)cache {
    %orig;
    AWEProfileHeaderContainerViewController *hdr = DKInsProfEnclosingHeaderContainerVC(self);
    if (hdr) DKInsProfHandleHeaderUserUpdated(hdr);
}

%end
%end

%group DKInsProfileSocialStatHooks
%hook AWEProfileSocialStatisticViewV2

- (void)applyCountTexts:(id)texts {
    %orig;
    if (!DKInstagramProfileUIActive()) return;
    AWEProfileHeaderContainerViewController *hdr = DKInsProfEnclosingHeaderContainerVC(self);
    if (hdr) DKInsProfHandleHeaderUserUpdated(hdr);
}

- (void)setupWithItems:(id)items style:(long long)style initialCountTexts:(id)texts skipCountTextRefreshOnReuse:(BOOL)skip {
    %orig;
    if (!DKInstagramProfileUIActive()) return;
    AWEProfileHeaderContainerViewController *hdr = DKInsProfEnclosingHeaderContainerVC(self);
    if (hdr) DKInsProfHandleHeaderUserUpdated(hdr);
}

%end
%end

%group DKInsProfileDetailRefreshUserHooks
%hook AWEUserDetailViewControllerV2

- (void)p_refreshWithUser:(id)user shouldRefreshTab:(BOOL)refreshTab {
    %orig;
    if (!DKInstagramProfileUIActive()) return;
    AWEProfileHeaderContainerViewController *header = DKInsProfSyncOwnerVC(self);
    DKInsProfSyncFirstEntry(self, header);
}

%end
%end

%group DKInsProfileSegmentHooks
%hook AWERLSegmentItemView

- (void)setSelected:(BOOL)selected {
    %orig;
    if (DKInstagramProfileUIActive()) {
        UIView *seg = DKInsFindAncestorSegmentView(self);
        if (!seg || !objc_getAssociatedObject(seg, @selector(dk_insLiveUnderlineRect))) {
            DKInsSyncProfileSegmentItem(self);
        }
    }
}

- (void)layoutSubviews {
    %orig;
    if (DKInstagramProfileUIActive() || objc_getAssociatedObject(self, &kDKInsProfTabIconKey)) {
        UIView *seg = DKInsFindAncestorSegmentView(self);
        if (seg && objc_getAssociatedObject(seg, @selector(dk_insLiveUnderlineRect))) {
            UIImageView *iconOverlay = objc_getAssociatedObject(self, &kDKInsProfTabIconKey);
            if (iconOverlay && !CGRectEqualToRect(iconOverlay.frame, self.bounds)) {
                iconOverlay.frame = self.bounds;
            }
            DKInsCenterHiddenSegmentItemAnchors(self, iconOverlay);
            return;
        }
        DKInsSyncProfileSegmentItem(self);
    }
}

%end
%end

@interface DKInsDUXPopover : UIView
@property (nonatomic, strong) UIView *target;
@end

%group DKInsProfilePopoverTargetHooks
%hook DKInsDUXPopover
- (void)setTarget:(UIView *)target {
    if (target && DKInstagramProfileUIActive()) {
        Class itemCls = NSClassFromString(@"AWERLSegmentItemView");
        for (UIView *cur = target; cur; cur = cur.superview) {
            if ((itemCls && [cur isKindOfClass:itemCls]) || [NSStringFromClass(cur.class) containsString:@"AWERLSegmentItemView"]) {
                UIImageView *iconOverlay = objc_getAssociatedObject(cur, &kDKInsProfTabIconKey);
                if (iconOverlay && iconOverlay.superview == cur) {
                    DKInsCenterHiddenSegmentItemAnchors(cur, iconOverlay);
                    %orig(cur);
                    return;
                }
                break;
            }
        }
    }
    %orig(target);
}
%end
%end

@interface DKProfRefreshFooterTarget : UIView
- (void)placeSubviews;
- (void)p_updateLabel;
- (void)setState:(long long)state;
- (void)forceUpdateUI;
@end

%group DKInsProfileRefreshFooterHooks
%hook DKProfRefreshFooterTarget
- (void)placeSubviews {
    %orig;
    DKInsProfSuppressNoMoreFooter((UIView *)self);
}
- (void)p_updateLabel {
    %orig;
    DKInsProfSuppressNoMoreFooter((UIView *)self);
}
- (void)setState:(long long)state {
    %orig;
    DKInsProfSuppressNoMoreFooter((UIView *)self);
}
- (void)forceUpdateUI {
    %orig;
    DKInsProfSuppressNoMoreFooter((UIView *)self);
}
- (void)didMoveToSuperview {
    %orig;
    UIView *v = (UIView *)self;
    if (v.superview) DKInsProfSuppressNoMoreFooter(v);
}
%end
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEProfileNavigationPlatformV2DualContainerView")) {
        %init(DKInsProfilePlatformNavigationHooks);
    }
    if (NSClassFromString(@"AWEProfileHeaderContainerViewController")) {
        %init(DKInsProfileHeaderHooks);
    }
    Class bannerClass = NSClassFromString(@"AWEProfileNormalBannerView");
    if (bannerClass) {
        %init(DKInsProfileBannerHooks);
        NSMethodSignature *scroll = [bannerClass instanceMethodSignatureForSelector:@selector(scrollViewDidScrollWithOffset:)];
        NSMethodSignature *end = [bannerClass instanceMethodSignatureForSelector:@selector(scrollViewDidEndDragingWithOffset:)];
        if (scroll.numberOfArguments == 3 && end.numberOfArguments == 3
            && strcmp([scroll getArgumentTypeAtIndex:2], @encode(CGPoint)) == 0
            && strcmp([end getArgumentTypeAtIndex:2], @encode(CGPoint)) == 0) {
            %init(DKInsProfileBannerScrollHooks);
        }
    }
    if (NSClassFromString(@"AWEUserHomeViewControllerV2")) {
        %init(DKInsProfileHomeHooks);
    }
    if (NSClassFromString(@"AWEUserDetailViewControllerV2")) {
        %init(DKInsProfileDetailHooks);
    }
    Class tabListCls = NSClassFromString(@"AWERLTabListViewController");
    if (tabListCls) {
        %init(DKInsProfileTabListHooks);
        if ([tabListCls instancesRespondToSelector:NSSelectorFromString(@"pageViewController:didAddViewController:atIndex:")]
            && [tabListCls instancesRespondToSelector:NSSelectorFromString(@"pageViewController:didSelectIndex:hasRedDotWhenSwitched:actionType:")]
            && [tabListCls instancesRespondToSelector:NSSelectorFromString(@"replaceViewController:atIndex:")]) {
            %init(DKInsProfileTabListChildPageHooks);
        }
    }
    %init(DKInsProfileListDarkSurfaceHooks);
    Class category = NSClassFromString(@"AWEProfileBaseHeaderCell");
    if ([category isSubclassOfClass:UICollectionViewCell.class] && [category instancesRespondToSelector:@selector(rightFixedAreaView)]) {
        gCategoryHeaders = [NSHashTable weakObjectsHashTable];
        %init(DKInsCategoryHooks, DKInsCategoryHeader = category);
    }
    Class segViewCls = NSClassFromString(@"AWERLSegmentView");
    if (segViewCls) {
        %init(DKInsProfileSegmentViewHooks);
        if ([segViewCls instancesRespondToSelector:NSSelectorFromString(@"__updateIndicator:right:percent:")]
            && [segViewCls instancesRespondToSelector:NSSelectorFromString(@"__updateIndicatorToIndex:animated:")]
            && [segViewCls instancesRespondToSelector:NSSelectorFromString(@"updateScrollProgress:")]
            && [segViewCls instancesRespondToSelector:@selector(setSelectedIndex:)]
            && [segViewCls instancesRespondToSelector:@selector(setSelectedIndex:animated:)]
            && [segViewCls instancesRespondToSelector:@selector(scrollViewDidScroll:)]) {
            %init(DKInsProfileSegmentRealtimeHooks);
        }
    }
    Class pageVCCls = NSClassFromString(@"AWERLPageViewController");
    if (pageVCCls && [pageVCCls instancesRespondToSelector:@selector(scrollViewDidScroll:)]
        && [pageVCCls instancesRespondToSelector:@selector(scrollViewDidEndDecelerating:)]
        && [pageVCCls instancesRespondToSelector:@selector(scrollViewDidEndScrollingAnimation:)]) {
        %init(DKInsProfilePageScrollHooks);
    }
    if (NSClassFromString(@"AWERLSegmentItemView")) {
        %init(DKInsProfileSegmentHooks);
    }
    Class duxPopoverCls = NSClassFromString(@"DUXPopover");
    if (duxPopoverCls && [duxPopoverCls instancesRespondToSelector:NSSelectorFromString(@"setTarget:")]) {
        %init(DKInsProfilePopoverTargetHooks, DKInsDUXPopover = duxPopoverCls);
    }
    if (NSClassFromString(@"AWERLTabListTopView")) {
        %init(DKInsProfileTabTopViewHooks);
    }
    Class innerMyHdrCls = NSClassFromString(@"AWEProfileHeaderMyProfileViewController");
    if (innerMyHdrCls && [innerMyHdrCls instancesRespondToSelector:NSSelectorFromString(@"configWithContext:user:useCache:")]) {
        %init(DKInsProfileInnerHeaderChildHooks);
    }
    Class statV2Cls = NSClassFromString(@"AWEProfileSocialStatisticViewV2");
    if (statV2Cls
        && [statV2Cls instancesRespondToSelector:NSSelectorFromString(@"applyCountTexts:")]
        && [statV2Cls instancesRespondToSelector:NSSelectorFromString(@"setupWithItems:style:initialCountTexts:skipCountTextRefreshOnReuse:")]) {
        %init(DKInsProfileSocialStatHooks);
    }
    Class detailV2Cls = NSClassFromString(@"AWEUserDetailViewControllerV2");
    if (detailV2Cls && [detailV2Cls instancesRespondToSelector:NSSelectorFromString(@"p_refreshWithUser:shouldRefreshTab:")]) {
        %init(DKInsProfileDetailRefreshUserHooks);
    }
    Class dcFeedCls = NSClassFromString(@"AWEDCFeedListViewController");
    if (dcFeedCls
        && [dcFeedCls instancesRespondToSelector:NSSelectorFromString(@"collectionViewBackgroundColor")]
        && [dcFeedCls instancesRespondToSelector:NSSelectorFromString(@"currentTopGradientViewColor")]
        && [dcFeedCls instancesRespondToSelector:NSSelectorFromString(@"currentContainerViewBackgroundColor")]) {
        %init(DKInsProfileDCFeedColorHooks, DKProfDCFeedHookTarget = dcFeedCls);
    }
    Class postWorkCls = NSClassFromString(@"AWEPostWorkViewControllerV2");
    if (postWorkCls && [postWorkCls instancesRespondToSelector:NSSelectorFromString(@"updateBackgroundColor")]) {
        %init(DKInsProfilePostWorkBgHooks, DKProfPostWorkHookTarget = postWorkCls);
    }
    Class refreshFooterCls = NSClassFromString(@"AWEFeedRefreshFooter");
    if (refreshFooterCls && [refreshFooterCls instancesRespondToSelector:NSSelectorFromString(@"placeSubviews")]) {
        %init(DKInsProfileRefreshFooterHooks, DKProfRefreshFooterTarget = refreshFooterCls);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:DKInstagramSelfNoteDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *n) {
        if (DKInstagramProfileUIActive()) DKInstagramProfileRefresh();
    }];
}
