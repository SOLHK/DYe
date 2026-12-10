// 评论区顶部业务行与评论分页的显示、隐藏和移除。
#import "DKCommentHeaderClean.h"
#import "DKInstagramStyle.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKViewAdjust.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

typedef void (^DKHeaderTopCallback)(BOOL, BOOL);
typedef void (^DKHeaderHeightCallback)(double);

@interface DKCommentHeaderSection : NSObject
@property (nonatomic, copy) void (^didUpdateHeight)(double);
@property (nonatomic, copy) void (^didTopBarUpdate)(BOOL, BOOL);
- (double)currentHeight;
- (void)updateLayout:(BOOL)animated completion:(id)completion;
@end

@interface DKCommentHeaderCell : UICollectionViewCell
@end

@interface DKCommentHeaderInner : UIViewController
- (double)heightForSegmentedControl;
@end

@interface DKHeaderSearchView : UIView
@end
@interface DKHeaderLunaView : UIView
@end
@interface DKHeaderPOIView : UIView
@end
@interface DKHeaderTemplateView : UIView
@end
@interface DKHeaderSeriesView : UIView
@end
@interface DKHeaderCountLabel : UIView
@end
@interface DKHeaderCloseBarView : UIView
@end
@interface DKHeaderActionButton : UIButton
@end
@interface DKHeaderComponentContainer : NSObject
- (UIView *)mountedView;
@end

@interface AWETabContainerSectionViewModel : NSObject
@end

@interface IESSegmentedControl : UIView
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic) NSInteger selectedIndex;
@end

#pragma mark - 判据表

static NSString *const kDKHeaderTemplateClass = @"AWECommentPanelHeaderSwiftImpl.CommentHeaderTemplateAnchorView";
static NSString *const kDKHeaderCountLabelClass = @"AWECommentSwiftBizUI.CommentInteractionBaseLabel";
static const NSUInteger kDKHeaderCommentsTab = 1;

static NSString *const kDKHeaderTabSuffix = @"隐藏保留分页位置与点击；移除后不再出现该分页。更改后重新打开评论区生效。";
static NSString *const kDKHeaderAnchorSuffix = @"隐藏保留原位置与点击；移除收拢占位并禁用入口。当前顶部业务标签被移除时，评论数量与放大、关闭按钮同行。更改后重新打开评论区生效。";

// 设置项：键、标题、说明，按设置页顺序排列。
static NSArray<NSArray<NSString *> *> *DKHeaderItems(void) {
    static NSArray *items;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        items = @[
            @[ DKKeyCommentSearchAnchorMode, @"大家都在搜", [@"评论区顶部的「大家都在搜」入口。" stringByAppendingString:kDKHeaderAnchorSuffix] ],
            @[ DKKeyCommentLunaAnchorMode, @"去汽水听", [@"评论区顶部的汽水音乐入口。" stringByAppendingString:kDKHeaderAnchorSuffix] ],
            @[ DKKeyCommentLocationMode, @"地点信息", [@"评论区顶部的地点信息。" stringByAppendingString:kDKHeaderAnchorSuffix] ],
            @[ DKKeyCommentGameAnchorMode, @"游戏标签", [@"评论区顶部的游戏标签。" stringByAppendingString:kDKHeaderAnchorSuffix] ],
            @[ DKKeyCommentSeriesAnchorMode, @"观看完整合集", [@"评论区顶部的「观看完整合集」入口。" stringByAppendingString:kDKHeaderAnchorSuffix] ],
            @[ DKKeyCommentDramaAnchorMode, @"电视剧", [@"评论区顶部的电视剧标签。" stringByAppendingString:kDKHeaderAnchorSuffix] ],
            @[ DKKeyCommentAIParseMode, @"评论区AI解析", [@"评论区顶部的 AI 解析分页。" stringByAppendingString:kDKHeaderTabSuffix] ],
            @[ DKKeyCommentPlayerDiscussionMode, @"玩家讨论", [@"评论区顶部的「玩家讨论」分页。" stringByAppendingString:kDKHeaderTabSuffix] ],
            @[ DKKeyCommentStoreReviewMode, @"门店评价", [@"评论区顶部的「门店评价」分页。" stringByAppendingString:kDKHeaderTabSuffix] ],
            @[ DKKeyCommentDramaReviewMode, @"剧集评价", [@"评论区顶部的「剧集评价」分页。" stringByAppendingString:kDKHeaderTabSuffix] ],
        ];
    });
    return items;
}

// 业务行专属视图类 → 设置键。
static NSArray<NSArray<NSString *> *> *DKHeaderAnchorClasses(void) {
    static NSArray *anchors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        anchors = @[
            @[ @"AWECommentSearchAnchorView", DKKeyCommentSearchAnchorMode ],
            @[ @"AWECommentGuideLunaAnchorView", DKKeyCommentLunaAnchorMode ],
            @[ @"AWEPOIEntryAnchorView", DKKeyCommentLocationMode ],
            @[ @"AWEShowPlayletCommentHeaderView", DKKeyCommentSeriesAnchorMode ],
        ];
    });
    return anchors;
}

// 通用模板视图按作品 commonAnchor.basicInfoModel.name 区分业务。
static NSString *DKHeaderTemplateKey(id name) {
    static NSDictionary<NSString *, NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @{ @"poi_poi": DKKeyCommentLocationMode, @"game_pad": DKKeyCommentGameAnchorMode,
                  @"entertainment_ysz": DKKeyCommentDramaAnchorMode };
    });
    return [name isKindOfClass:NSString.class] ? keys[name] : nil;
}

static NSString *DKHeaderSmartComponent(NSString *key) {
    if ([key isEqualToString:DKKeyCommentSearchAnchorMode]) return @"comments.search-tag";
    if ([key isEqualToString:DKKeyCommentLunaAnchorMode]) return @"comments.music-tag";
    if ([key isEqualToString:DKKeyCommentLocationMode]) return @"comments.location-tag";
    if ([key isEqualToString:DKKeyCommentGameAnchorMode]) return @"comments.game-tag";
    if ([key isEqualToString:DKKeyCommentDramaAnchorMode]) return @"comments.drama-tag";
    if ([key isEqualToString:DKKeyCommentSeriesAnchorMode]) return @"comments.series-tag";
    return nil;
}

// 评论分页 tab 值 → 设置键；评论 tab 不在表内，始终保留。
static NSString *DKHeaderTabKey(NSUInteger tab) {
    switch (tab) {
        case 16: return DKKeyCommentAIParseMode;
        case 14: return DKKeyCommentPlayerDiscussionMode;
        case 8: return DKKeyCommentStoreReviewMode;
        case 15: return DKKeyCommentDramaReviewMode;
        default: return nil;
    }
}

// 仅通过已公开给 ObjC 的无参对象 getter 取值，不解释 Swift 存储。
static id DKHeaderObject(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (!object || ![object respondsToSelector:selector]) return nil;
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static BOOL DKHeaderIsKind(id object, NSString *name) {
    Class cls = NSClassFromString(name);
    return cls && [object isKindOfClass:cls];
}

#pragma mark - 状态

@interface DKCommentHeaderState : NSObject
@property (nonatomic, weak) DKCommentHeaderSection *section;
@property (nonatomic, weak) UICollectionViewCell *cell;
@property (nonatomic, weak) id model;
@property (nonatomic, weak) UIView *leaf;
@property (nonatomic, weak) UIView *countLabel;
@property (nonatomic, copy) NSString *key;
@property (nonatomic) DKDisplayMode mode;
@property (nonatomic) double retainedHeight;
@property (nonatomic, weak) id tabSection;
@property (nonatomic, copy) void (^nativeHeight)(double);
@property (nonatomic, copy) void (^nativeTop)(BOOL, BOOL);
@property (nonatomic) double height;
@property (nonatomic) BOOL onlyCount;
@property (nonatomic) BOOL hasBiz;
@property (nonatomic) BOOL hasTopState;
@property (nonatomic) BOOL collapsed;
@property (nonatomic) BOOL scheduled;
@property (nonatomic) BOOL syncScheduled;
@property (nonatomic) BOOL smartHidden;
@property (nonatomic) NSUInteger cellGeneration;
@property (nonatomic, strong) NSHashTable<UIView *> *regions;
@end
@implementation DKCommentHeaderState
@end

static char kDKHeaderStateKey;
static char kDKHeaderHiddenTabsKey;
static char kDKHeaderHostHiddenKey;
static char kDKHeaderRemovedKey;
static char kDKHeaderCountPinKey;
static char kDKHeaderCloseBtnHiddenByUsKey;
static char kDKHeaderCloseBtnKindKey;
static char kDKHeaderCloseBtnHostHiddenKey;
static char kDKHeaderCloseBtnHostAlphaKey;
static char kDKHeaderCloseBtnTransformByUsKey;
static char kDKHeaderCloseBarShiftedKey;
static char kDKHeaderSearchShiftedKey;
static char kDKHeaderCollapsedSegBarKey;
static char kDKHeaderSegSepHiddenKey;
static char kDKHeaderCleanTopGrabberKey;
static char kDKHeaderCloseBarCountHiddenKey;

// 以下状态只在主线程读写。
static BOOL gDKHeaderInternalWrite;
static NSUInteger gDKHeaderPinnedLabels;
static NSUInteger gDKHeaderHiddenBlocked;
static NSUInteger gDKHeaderFramePinned;
static NSUInteger gDKHeaderTabFilters;
static NSString *gDKHeaderHooks;
static __weak DKCommentHeaderState *gDKHeaderLastState;
static NSHashTable<DKCommentHeaderState *> *gDKHeaderSmartStates;
static NSHashTable<UIView *> *gDKHeaderCloseBars;
static NSHashTable<UIView *> *gDKHeaderInnerViews;

static void DKHeaderScheduleLayout(DKCommentHeaderState *state);

static const double kDKHeaderInsGrabberTopPad = 16.0;
static const double kDKHeaderInsCleanTopSpacer = 22.0;

static BOOL DKHeaderSuppressesCountAndTabHeader(void) {
    return DKPrefBool(DKKeyCommentDisableAIParse) || DKPrefBool(DKKeyCommentDisableCountHeader);
}

static DKDisplayMode DKHeaderEffectiveAnchorMode(NSString *key) {
    if (DKPrefBool(DKKeyCommentRemoveAllTopTags)) return DKDisplayModeRemove;
    if ([key isEqualToString:DKKeyCommentLunaAnchorMode] && DKPrefBool(DKKeyCommentDisableLunaAnchor)) {
        return DKDisplayModeRemove;
    }
    return key ? DKPrefDisplayMode(key) : DKDisplayModeShow;
}

// Instagram风半屏评论区开启顶部居中下拉白条时，为「大家都在搜」与右上角按钮预留 16pt 顶部呼吸区；
// 当关闭了 AI 解析或顶部评论数标题且顶部无其它可见业务栏时，自动切换为图五 INS 22pt 顶部白条留白排版，
// 彻底解决首条评论头像与昵称紧贴面板上边缘的问题。
static double DKHeaderInsTopPad(void) {
    return (DKInstagramShowsCommentGrabber() && !DKCommentFullPanelOnScreen()) ? kDKHeaderInsGrabberTopPad : 0.0;
}

static BOOL DKHeaderApplyInsCellLayout(DKCommentHeaderState *state) {
    if (!state || !state.cell) return NO;
    BOOL changed = NO;
    double pad = DKHeaderInsTopPad();
    UIView *cv = state.cell.contentView;
    if (cv) {
        CGRect b = cv.bounds;
        CGFloat wantY = (pad > 0.5) ? (CGFloat)(-pad) : 0.0;
        if (fabs(b.origin.y - wantY) > 0.25) {
            b.origin.y = wantY;
            cv.bounds = b;
            changed = YES;
        }
    }
    UIView *leaf = state.leaf;
    if (leaf && DKHeaderIsKind(leaf, @"AWECommentSearchAnchorView")) {
        BOOL wantInset = (pad > 0.5 && state.mode == DKDisplayModeShow && !state.smartHidden && !leaf.isHidden);
        BOOL applied = [objc_getAssociatedObject(leaf, &kDKHeaderSearchShiftedKey) boolValue];
        if (wantInset) {
            CGAffineTransform t = CGAffineTransformMakeTranslation(4.0, 0.0);
            if (!CGAffineTransformEqualToTransform(leaf.transform, t)) {
                leaf.transform = t;
            }
            if (!applied) {
                objc_setAssociatedObject(leaf, &kDKHeaderSearchShiftedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else if (applied) {
            leaf.transform = CGAffineTransformIdentity;
            objc_setAssociatedObject(leaf, &kDKHeaderSearchShiftedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    return changed;
}

typedef NS_ENUM(NSInteger, DKHeaderActionBtnKind) {
    DKHeaderActionBtnKindNone = 0,
    DKHeaderActionBtnKindFullScreen = 1,
    DKHeaderActionBtnKindClose = 2,
};

static BOOL DKHeaderActionButtonShouldHideForKind(DKHeaderActionBtnKind kind) {
    if (kind == DKHeaderActionBtnKindFullScreen) return DKPrefBool(DKKeyCommentHideFullScreenButton);
    if (kind == DKHeaderActionBtnKindClose) return DKPrefBool(DKKeyCommentHideCloseButton);
    return NO;
}

static DKHeaderActionBtnKind DKHeaderClassifyActionButton(UIView *btn) {
    if (!btn) return DKHeaderActionBtnKindNone;
    NSString *label = [NSString stringWithFormat:@"%@ %@",
                       btn.accessibilityLabel ?: @"",
                       btn.accessibilityIdentifier ?: @""].lowercaseString;
    if ([label containsString:@"回复"]) return DKHeaderActionBtnKindNone;
    if ([label containsString:@"关闭"] || [label containsString:@"close"]) {
        return DKHeaderActionBtnKindClose;
    }
    if ([label containsString:@"全屏"] || [label containsString:@"放大"]
        || [label containsString:@"缩小"] || [label containsString:@"展开评论"]
        || [label containsString:@"full"] || [label containsString:@"expand"]
        || [label containsString:@"shrink"]) {
        return DKHeaderActionBtnKindFullScreen;
    }
    return DKHeaderActionBtnKindNone;
}

static void DKHeaderCollectCloseBarButtons(UIView *node, NSUInteger depth, NSMutableArray<UIView *> *out) {
    if (!node || depth > 3) return;
    for (UIView *sub in node.subviews) {
        BOOL isControl = [sub isKindOfClass:UIControl.class];
        BOOL hasTap = NO;
        if (!isControl) {
            for (UIGestureRecognizer *gr in sub.gestureRecognizers) {
                if ([gr isKindOfClass:UITapGestureRecognizer.class]) { hasTap = YES; break; }
            }
        }
        CGSize sz = sub.bounds.size;
        if ((isControl || (hasTap && sz.width >= 14.0 && sz.width <= 68.0 && sz.height >= 14.0 && sz.height <= 68.0))) {
            [out addObject:sub];
            continue;
        }
        DKHeaderCollectCloseBarButtons(sub, depth + 1, out);
    }
}

static void DKHeaderApplyCloseBarButtonHidden(UIView *btn, DKHeaderActionBtnKind kind, BOOL shouldHide) {
    if (!btn) return;
    if (kind != DKHeaderActionBtnKindNone) {
        objc_setAssociatedObject(btn, &kDKHeaderCloseBtnKindKey, @(kind), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL hiddenByUs = [objc_getAssociatedObject(btn, &kDKHeaderCloseBtnHiddenByUsKey) boolValue];
    if (shouldHide) {
        if (!hiddenByUs) {
            if (!objc_getAssociatedObject(btn, &kDKHeaderCloseBtnHostHiddenKey)) {
                objc_setAssociatedObject(btn, &kDKHeaderCloseBtnHostHiddenKey, @(btn.isHidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!objc_getAssociatedObject(btn, &kDKHeaderCloseBtnHostAlphaKey)) {
                objc_setAssociatedObject(btn, &kDKHeaderCloseBtnHostAlphaKey, @(btn.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(btn, &kDKHeaderCloseBtnHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        gDKHeaderInternalWrite = YES;
        if (!btn.isHidden) btn.hidden = YES;
        if (btn.alpha != 0.0) btn.alpha = 0.0;
        if (btn.userInteractionEnabled) btn.userInteractionEnabled = NO;
        gDKHeaderInternalWrite = NO;
        DKAdjustFade(btn, 0.0, CGSizeZero);
    } else if (hiddenByUs) {
        NSNumber *origHidden = objc_getAssociatedObject(btn, &kDKHeaderCloseBtnHostHiddenKey);
        NSNumber *origAlpha = objc_getAssociatedObject(btn, &kDKHeaderCloseBtnHostAlphaKey);
        objc_setAssociatedObject(btn, &kDKHeaderCloseBtnHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(btn, &kDKHeaderCloseBtnHostHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(btn, &kDKHeaderCloseBtnHostAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKAdjustFade(btn, 1.0, CGSizeZero);
        BOOL targetHidden = origHidden ? origHidden.boolValue : NO;
        CGFloat targetAlpha = origAlpha ? origAlpha.doubleValue : 1.0;
        if (targetAlpha < 0.05) targetAlpha = 1.0;
        gDKHeaderInternalWrite = YES;
        if (btn.isHidden != targetHidden) btn.hidden = targetHidden;
        if (fabs(btn.alpha - targetAlpha) > 0.01) btn.alpha = targetAlpha;
        if (!btn.userInteractionEnabled) btn.userInteractionEnabled = YES;
        gDKHeaderInternalWrite = NO;
    }
}

static void DKHeaderApplyButtonTransform(UIView *btn, CGFloat dx, CGFloat dy) {
    if (!btn) return;
    BOOL applied = [objc_getAssociatedObject(btn, &kDKHeaderCloseBtnTransformByUsKey) boolValue];
    if (fabs(dx) > 0.25 || fabs(dy) > 0.25) {
        CGAffineTransform want = CGAffineTransformMakeTranslation(dx, dy);
        if (!CGAffineTransformEqualToTransform(btn.transform, want)) {
            btn.transform = want;
        }
        if (!applied) {
            objc_setAssociatedObject(btn, &kDKHeaderCloseBtnTransformByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (applied) {
        btn.transform = CGAffineTransformIdentity;
        objc_setAssociatedObject(btn, &kDKHeaderCloseBtnTransformByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKHeaderSyncButtonSet(NSArray<UIView *> *candidates, UIView *coordSpace, CGFloat verticalPad) {
    if (candidates.count == 0 || !coordSpace) return;

    NSMutableArray<UIView *> *closeBtns = [NSMutableArray arrayWithCapacity:2];
    NSMutableArray<UIView *> *fullBtns = [NSMutableArray arrayWithCapacity:2];
    NSMutableArray<UIView *> *unlabeled = [NSMutableArray arrayWithCapacity:2];

    for (UIView *cand in candidates) {
        DKHeaderActionBtnKind k = DKHeaderClassifyActionButton(cand);
        if (k == DKHeaderActionBtnKindClose) [closeBtns addObject:cand];
        else if (k == DKHeaderActionBtnKindFullScreen) [fullBtns addObject:cand];
        else [unlabeled addObject:cand];
    }

    if (unlabeled.count > 0 && (closeBtns.count == 0 || fullBtns.count == 0)) {
        [unlabeled sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
            CGFloat ax = CGRectGetMidX([a.superview convertRect:DKAdjustLayoutFrame(a) toView:coordSpace]);
            CGFloat bx = CGRectGetMidX([b.superview convertRect:DKAdjustLayoutFrame(b) toView:coordSpace]);
            if (ax < bx) return NSOrderedAscending;
            if (ax > bx) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        if (closeBtns.count == 0 && unlabeled.count > 0) {
            UIView *rightmost = unlabeled.lastObject;
            [closeBtns addObject:rightmost];
            [unlabeled removeLastObject];
        }
        if (fullBtns.count == 0 && unlabeled.count > 0) {
            [fullBtns addObject:unlabeled.lastObject];
        }
    }

    BOOL hideFull = DKPrefBool(DKKeyCommentHideFullScreenButton);
    BOOL hideClose = DKPrefBool(DKKeyCommentHideCloseButton);

    for (UIView *cb in closeBtns) {
        DKHeaderApplyCloseBarButtonHidden(cb, DKHeaderActionBtnKindClose, hideClose);
        DKHeaderApplyButtonTransform(cb, 0.0, hideClose ? 0.0 : verticalPad);
    }

    UIView *refClose = closeBtns.firstObject;
    for (UIView *fb in fullBtns) {
        DKHeaderApplyCloseBarButtonHidden(fb, DKHeaderActionBtnKindFullScreen, hideFull);
        CGFloat dx = 0.0;
        if (hideClose && !hideFull && refClose && fb.superview && refClose.superview) {
            CGRect fRect = [fb.superview convertRect:DKAdjustLayoutFrame(fb) toView:coordSpace];
            CGRect cRect = [refClose.superview convertRect:DKAdjustLayoutFrame(refClose) toView:coordSpace];
            CGFloat delta = CGRectGetMidX(cRect) - CGRectGetMidX(fRect);
            if (delta > 1.0 && delta < 72.0) dx = delta;
        }
        DKHeaderApplyButtonTransform(fb, dx, hideFull ? 0.0 : verticalPad);
    }
}

/// 同步评论面板内层容器直属的右上角操作按钮（抖音 41.2+ 中放大/缩小/关闭按钮为 CommentContainerInnerViewController.view 的直接子视图，
/// 而非挂在隐藏的 CommentVCHeaderCloseBar 内部）。
static void DKHeaderSyncInnerChrome(UIView *innerView) {
    if (!innerView) return;
    if (!gDKHeaderInnerViews) gDKHeaderInnerViews = [NSHashTable weakObjectsHashTable];
    [gDKHeaderInnerViews addObject:innerView];

    CGFloat w = CGRectGetWidth(innerView.bounds);
    Class actionBtnCls = NSClassFromString(@"AWECommentSwiftBizUI.CommentInteractionBaseButton");
    NSMutableArray<UIView *> *topRightBtns = [NSMutableArray arrayWithCapacity:4];

    for (UIView *sub in innerView.subviews) {
        if (![sub isKindOfClass:UIControl.class]) continue;
        DKHeaderActionBtnKind labeled = DKHeaderClassifyActionButton(sub);
        CGRect f = DKAdjustLayoutFrame(sub);
        BOOL inTopRight = (f.origin.y >= -4.0 && f.origin.y <= 64.0
                           && f.size.width >= 14.0 && f.size.width <= 68.0
                           && f.size.height >= 14.0 && f.size.height <= 68.0
                           && (w <= 100.0 || CGRectGetMinX(f) >= w * 0.60));
        if (labeled != DKHeaderActionBtnKindNone || (inTopRight && (!actionBtnCls || [sub isKindOfClass:actionBtnCls]))) {
            [topRightBtns addObject:sub];
        }
    }
    // 关闭 AI 解析或关闭顶部评论数开关开启时，同步隐藏分页栏、39.5pt 分割细线及单行计数标题，
    // 并在无顶部业务标签时渲染图五 INS 风格顶部居中短白条与舒适呼吸留白。
    BOOL hideSegBar = DKHeaderSuppressesCountAndTabHeader();
    BOOL hasExistingInsGrabber = NO;
    for (UIView *sub in innerView.subviews) {
        if ([NSStringFromClass(sub.class) isEqualToString:@"DKInsCommentGrabberView"] && !sub.isHidden) {
            hasExistingInsGrabber = YES;
            break;
        }
    }
    UIView *cleanGrabber = objc_getAssociatedObject(innerView, &kDKHeaderCleanTopGrabberKey);
    BOOL wantCleanGrabber = hideSegBar && !DKCommentFullPanelOnScreen() && !hasExistingInsGrabber;
    if (wantCleanGrabber) {
        if (!cleanGrabber) {
            cleanGrabber = [[UIView alloc] initWithFrame:CGRectZero];
            cleanGrabber.userInteractionEnabled = NO;
            cleanGrabber.layer.cornerRadius = 2.0;
            cleanGrabber.layer.cornerCurve = kCACornerCurveContinuous;
            objc_setAssociatedObject(innerView, &kDKHeaderCleanTopGrabberKey, cleanGrabber, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL dark = innerView.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        cleanGrabber.backgroundColor = [UIColor colorWithWhite:(dark ? 1.0 : 0.16) alpha:(dark ? 0.38 : 0.24)];
        if (cleanGrabber.superview != innerView) [innerView addSubview:cleanGrabber];
        else [innerView bringSubviewToFront:cleanGrabber];
        if (w > 80.0) {
            CGRect gf = CGRectMake(floor((w - 36.0) * 0.5), 9.0, 36.0, 4.0);
            if (!CGRectEqualToRect(cleanGrabber.frame, gf)) cleanGrabber.frame = gf;
        }
        cleanGrabber.hidden = NO;
    } else if (cleanGrabber) {
        cleanGrabber.hidden = YES;
    }

    BOOL hideTopHairline = hideSegBar || DKPrefBool(DKKeyCommentGlass) || DKInstagramStyleEnabled();
    for (UIView *sub in innerView.subviews) {
        if (sub == cleanGrabber) continue;
        NSString *subCls = NSStringFromClass(sub.class);
        if ([subCls isEqualToString:@"DKInsCommentGrabberView"] || [subCls isEqualToString:@"IESSegmentedIndicator"]) {
            continue;
        }
        CGRect f = sub.frame;
        BOOL isTopDivider = (![sub isKindOfClass:UIControl.class]
                             && sub.subviews.count == 0
                             && f.size.height > 0.0 && f.size.height <= 2.2
                             && f.origin.y >= -2.0 && f.origin.y <= 76.0
                             && (w <= 80.0 || f.size.width >= w * 0.58));
        if (isTopDivider) {
            if (hideTopHairline) {
                objc_setAssociatedObject(sub, &kDKHeaderSegSepHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(sub, 0.0, CGSizeZero);
            } else if ([objc_getAssociatedObject(sub, &kDKHeaderSegSepHiddenKey) boolValue]) {
                objc_setAssociatedObject(sub, &kDKHeaderSegSepHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(sub, 1.0, CGSizeZero);
            }
        } else if (DKHeaderIsKind(sub, @"IESSegmentedControl")) {
            DKAdjustFade(sub, hideSegBar ? 0.0 : 1.0, CGSizeZero);
            sub.userInteractionEnabled = !hideSegBar;
        }
        // 同时检查内层集合视图上的悬浮分页头 UICollectionReusableView 及顶部细分隔线
        if ([sub isKindOfClass:UICollectionView.class]) {
            CGFloat cvW = CGRectGetWidth(sub.bounds);
            for (UIView *cvSub in sub.subviews) {
                CGRect cf = cvSub.frame;
                if (![cvSub isKindOfClass:UIControl.class] && cvSub.subviews.count == 0
                    && cf.size.height > 0.0 && cf.size.height <= 2.2
                    && cf.origin.y >= -10.0 && cf.origin.y <= 76.0
                    && (cvW <= 80.0 || cf.size.width >= cvW * 0.58)) {
                    if (hideTopHairline) {
                        objc_setAssociatedObject(cvSub, &kDKHeaderSegSepHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        DKAdjustFade(cvSub, 0.0, CGSizeZero);
                    } else if ([objc_getAssociatedObject(cvSub, &kDKHeaderSegSepHiddenKey) boolValue]) {
                        objc_setAssociatedObject(cvSub, &kDKHeaderSegSepHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        DKAdjustFade(cvSub, 1.0, CGSizeZero);
                    }
                    continue;
                }
                if (DKHeaderIsKind(cvSub, @"IESSegmentedControl")) {
                    DKAdjustFade(cvSub, hideSegBar ? 0.0 : 1.0, CGSizeZero);
                    cvSub.userInteractionEnabled = !hideSegBar;
                } else {
                    for (UIView *inner in cvSub.subviews) {
                        CGRect inf = inner.frame;
                        if (![inner isKindOfClass:UIControl.class] && inner.subviews.count == 0
                            && inf.size.height > 0.0 && inf.size.height <= 2.2
                            && (cvW <= 80.0 || inf.size.width >= cvW * 0.58)
                            && cf.origin.y <= 76.0) {
                            if (hideTopHairline) {
                                objc_setAssociatedObject(inner, &kDKHeaderSegSepHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                DKAdjustFade(inner, 0.0, CGSizeZero);
                            } else if ([objc_getAssociatedObject(inner, &kDKHeaderSegSepHiddenKey) boolValue]) {
                                objc_setAssociatedObject(inner, &kDKHeaderSegSepHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                DKAdjustFade(inner, 1.0, CGSizeZero);
                            }
                            continue;
                        }
                        if (DKHeaderIsKind(inner, @"IESSegmentedControl")) {
                            DKAdjustFade(inner, hideSegBar ? 0.0 : 1.0, CGSizeZero);
                            inner.userInteractionEnabled = !hideSegBar;
                            DKAdjustFade(cvSub, hideSegBar ? 0.0 : 1.0, CGSizeZero);
                            cvSub.userInteractionEnabled = !hideSegBar;
                        }
                    }
                }
            }
        }
    }

    if (topRightBtns.count == 0) return;

    double pad = DKHeaderInsTopPad();
    DKHeaderSyncButtonSet(topRightBtns, innerView, (pad > 0.5) ? (CGFloat)pad : 0.0);
}

static void DKHeaderSyncCloseBar(UIView *bar) {
    if (!bar) return;
    if (!gDKHeaderCloseBars) gDKHeaderCloseBars = [NSHashTable weakObjectsHashTable];
    [gDKHeaderCloseBars addObject:bar];

    // 1. INS 半屏模式同步下移 16pt，与「大家都在搜」保持水平对齐并避开右上 30pt 大倒角
    double pad = DKHeaderInsTopPad();
    BOOL shifted = [objc_getAssociatedObject(bar, &kDKHeaderCloseBarShiftedKey) boolValue];
    if (pad > 0.5) {
        CGAffineTransform wantT = CGAffineTransformMakeTranslation(0.0, (CGFloat)pad);
        if (!CGAffineTransformEqualToTransform(bar.transform, wantT)) {
            bar.transform = wantT;
        }
        if (!shifted) {
            objc_setAssociatedObject(bar, &kDKHeaderCloseBarShiftedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } else if (shifted) {
        bar.transform = CGAffineTransformIdentity;
        objc_setAssociatedObject(bar, &kDKHeaderCloseBarShiftedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 2. 关闭顶部评论数或 AI 解析时，同步隐藏 CommentVCHeaderCloseBar 内居中的「533条评论」文本标签及底部分隔细线
    BOOL hideTopCount = DKHeaderSuppressesCountAndTabHeader();
    BOOL hideCloseHairline = hideTopCount || DKPrefBool(DKKeyCommentGlass) || DKInstagramStyleEnabled();
    CGFloat barW = CGRectGetWidth(bar.bounds);
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:bar];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:UIControl.class]) continue;
        if (cur != bar && cur.subviews.count == 0
            && CGRectGetHeight(cur.frame) > 0.0 && CGRectGetHeight(cur.frame) <= 2.2
            && (barW <= 80.0 || CGRectGetWidth(cur.frame) >= barW * 0.58)) {
            if (hideCloseHairline) {
                objc_setAssociatedObject(cur, &kDKHeaderSegSepHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(cur, 0.0, CGSizeZero);
            } else if ([objc_getAssociatedObject(cur, &kDKHeaderSegSepHiddenKey) boolValue]) {
                objc_setAssociatedObject(cur, &kDKHeaderSegSepHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(cur, 1.0, CGSizeZero);
            }
            continue;
        }
        if ([cur isKindOfClass:UILabel.class]) {
            if (hideTopCount) {
                objc_setAssociatedObject(cur, &kDKHeaderCloseBarCountHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(cur, 0.0, CGSizeZero);
            } else if ([objc_getAssociatedObject(cur, &kDKHeaderCloseBarCountHiddenKey) boolValue]) {
                objc_setAssociatedObject(cur, &kDKHeaderCloseBarCountHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(cur, 1.0, CGSizeZero);
            }
            continue;
        }
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }

    // 3. 同步旧版位于 CloseBar 内部的按钮，同时同步 41.2+ 直挂在父容器（CommentContainerInnerViewController.view）上的兄弟按钮
    NSMutableArray<UIView *> *barCandidates = [NSMutableArray arrayWithCapacity:4];
    DKHeaderCollectCloseBarButtons(bar, 0, barCandidates);
    if (barCandidates.count > 0) {
        DKHeaderSyncButtonSet(barCandidates, bar, 0.0);
    }
    if (bar.superview) {
        DKHeaderSyncInnerChrome(bar.superview);
    }
}

void DKCommentHeaderRefreshChrome(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKCommentHeaderRefreshChrome(); });
        return;
    }
    for (UIView *inner in gDKHeaderInnerViews.allObjects) {
        DKHeaderSyncInnerChrome(inner);
        for (UIView *sub in inner.subviews) {
            if ([sub isKindOfClass:UICollectionView.class]) {
                [((UICollectionView *)sub).collectionViewLayout invalidateLayout];
                [sub setNeedsLayout];
            }
        }
    }
    for (UIView *bar in gDKHeaderCloseBars.allObjects) {
        DKHeaderSyncCloseBar(bar);
    }
    for (DKCommentHeaderState *state in gDKHeaderSmartStates.allObjects) {
        if (state.cell && DKHeaderApplyInsCellLayout(state)) {
            DKHeaderScheduleLayout(state);
        }
    }
}

static DKCommentHeaderState *DKHeaderState(DKCommentHeaderSection *section) {
    DKCommentHeaderState *state = objc_getAssociatedObject(section, &kDKHeaderStateKey);
    if (!state) {
        state = [DKCommentHeaderState new];
        state.section = section;
        objc_setAssociatedObject(section, &kDKHeaderStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    id owner = DKHeaderObject(section, @"viewController");
    if (DKHeaderIsKind(owner, @"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController")) {
        DKCommentHeaderState *previous = objc_getAssociatedObject(owner, &kDKHeaderStateKey);
        if (previous != state) {
            state.tabSection = previous.tabSection;
            objc_setAssociatedObject(owner, &kDKHeaderStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    return state;
}

#pragma mark - 业务视图显隐

static void DKHeaderSync(DKCommentHeaderState *state);

static BOOL DKHeaderOwnsCell(DKCommentHeaderState *state) {
    UICollectionViewCell *cell = state.cell;
    return cell && objc_getAssociatedObject(cell, &kDKHeaderStateKey) == state;
}

// 合并到下一轮主队列同步，覆盖组件晚到挂载、其后没有 configCell 或 cell 布局回调的情况。
static void DKHeaderScheduleSync(DKCommentHeaderState *state) {
    if (state.syncScheduled || !DKHeaderOwnsCell(state)) return;
    state.syncScheduled = YES;
    NSUInteger generation = state.cellGeneration;
    __weak DKCommentHeaderState *weakState = state;
    dispatch_async(dispatch_get_main_queue(), ^{
        DKCommentHeaderState *current = weakState;
        if (current.cellGeneration != generation || !DKHeaderOwnsCell(current)) return;
        current.syncScheduled = NO;
        DKHeaderSync(current);
    });
}

// 宿主写入的业务视图尚不是所属顶部的当前业务行时，安排一次同步。
static void DKHeaderNoteMount(UIView *view) {
    NSUInteger depth = 0;
    for (UIView *ancestor = view.superview; ancestor && depth < 6; ancestor = ancestor.superview, depth++) {
        DKCommentHeaderState *state = objc_getAssociatedObject(ancestor, &kDKHeaderStateKey);
        if (![state isKindOfClass:DKCommentHeaderState.class]) continue;
        if (state.cell == ancestor && (DKPrefBool(DKKeyCommentRemoveAllTopTags) || state.leaf != view)) DKHeaderScheduleSync(state);
        return;
    }
}

// 业务视图由组件 mount 反复写 hidden；守门记录宿主请求值，本模块移除期间保持隐藏。
static BOOL DKHeaderGuardHidden(UIView *view, BOOL hidden) {
    if (gDKHeaderInternalWrite) return hidden;
    objc_setAssociatedObject(view, &kDKHeaderHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!objc_getAssociatedObject(view, &kDKHeaderRemovedKey)) {
        DKHeaderNoteMount(view);
        return hidden;
    }
    if (!hidden) gDKHeaderHiddenBlocked++;
    return YES;
}

static BOOL DKHeaderHostHidden(UIView *view) {
    NSNumber *host = objc_getAssociatedObject(view, &kDKHeaderHostHiddenKey);
    return host ? host.boolValue : view.hidden;
}

static void DKHeaderWriteHidden(UIView *view, BOOL hidden) {
    if (view.hidden == hidden) return;
    gDKHeaderInternalWrite = YES;
    view.hidden = hidden;
    gDKHeaderInternalWrite = NO;
}

static NSString *DKHeaderKey(UIView *view, DKCommentHeaderSection *section) {
    for (NSArray<NSString *> *anchor in DKHeaderAnchorClasses()) {
        if (DKHeaderIsKind(view, anchor[0])) return anchor[1];
    }
    if (!DKHeaderIsKind(view, kDKHeaderTemplateClass)) return nil;

    // 通用模板由当前作品 commonAnchor.basicInfoModel 构造。
    id owner = DKHeaderObject(section, @"viewController");
    if (![owner isKindOfClass:UIViewController.class]) return nil;
    for (UIViewController *vc = owner; vc; vc = vc.parentViewController) {
        if (!DKHeaderIsKind(vc, @"AWECommentContainerViewController")) continue;
        id model = DKHeaderObject(vc, @"model");
        id basic = DKHeaderObject(DKHeaderObject(model, @"commonAnchor"), @"basicInfoModel");
        return DKHeaderTemplateKey(DKHeaderObject(basic, @"name"));
    }
    return nil;
}

// 接受独占业务分支，以及原生单计数标题与一个业务分支并列的结构。
static UIView *DKHeaderLeaf(DKCommentHeaderState *state, NSString **key, UIView **countLabel) {
    UIView *root = state.cell.contentView;
    for (NSUInteger depth = 0; root && depth < 6; depth++) {
        if (DKHeaderHostHidden(root)) return nil;
        NSString *candidate = DKHeaderKey(root, state.section);
        if (candidate) {
            if (key) *key = candidate;
            return root;
        }
        UIView *branch = nil;
        for (UIView *child in root.subviews) {
            if (DKHeaderIsKind(child, kDKHeaderCountLabelClass) && !child.hidden) {
                if (*countLabel) return nil;
                *countLabel = child;
            } else {
                if (branch) return nil;
                branch = child;
            }
        }
        root = branch;
    }
    return nil;
}

static void DKHeaderApplyLeaf(UIView *leaf, DKDisplayMode mode, BOOL smartHidden) {
    if (!leaf) return;
    BOOL remove = mode == DKDisplayModeRemove;
    BOOL smartPassthrough = smartHidden && !remove;
    if (!smartPassthrough) DKSmartCleanSetPassthroughForOwner(leaf, @"comments.header-tags", NO);
    DKAdjustFade(leaf, mode == DKDisplayModeHide ? 0.0 : 1.0, CGSizeZero);
    DKAdjustPresentationAlphaForOwner(leaf, @"comments.header-tags", smartPassthrough ? 0.0 : 1.0);
    NSArray<NSNumber *> *original = objc_getAssociatedObject(leaf, &kDKHeaderRemovedKey);
    BOOL host = DKHeaderHostHidden(leaf);
    if (remove && !original) {
        objc_setAssociatedObject(leaf, &kDKHeaderHostHiddenKey, @(host), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(leaf, &kDKHeaderRemovedKey,
            @[ @(leaf.userInteractionEnabled), @(leaf.accessibilityElementsHidden) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        leaf.userInteractionEnabled = NO;
        leaf.accessibilityElementsHidden = YES;
    } else if (!remove && original) {
        objc_setAssociatedObject(leaf, &kDKHeaderRemovedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        leaf.userInteractionEnabled = original[0].boolValue;
        leaf.accessibilityElementsHidden = original[1].boolValue;
    }
    if (remove || original) DKHeaderWriteHidden(leaf, host || remove);
    if (smartPassthrough) DKSmartCleanSetPassthroughForOwner(leaf, @"comments.header-tags", YES);
}

static UIView *DKHeaderRegionCount(UIView *root) {
    // 原生计数是业务容器的直接子视图，或在纯计数顶栏（如「533条评论」）中嵌套于 1~3 层轻量容器内。
    for (UIView *child in root.subviews) {
        if (DKHeaderIsKind(child, kDKHeaderCountLabelClass) && !DKHeaderHostHidden(child)) return child;
    }
    return nil;
}

static UIView *DKHeaderFindStandaloneCountLabel(UIView *root, NSUInteger depth) {
    if (!root || depth > 4 || DKHeaderHostHidden(root)) return nil;
    if (DKHeaderIsKind(root, kDKHeaderCountLabelClass)) return root;
    if ([root isKindOfClass:UILabel.class]) {
        NSString *txt = ((UILabel *)root).text ?: @"";
        if ([txt containsString:@"评论"]) return root;
    }
    for (UIView *sub in root.subviews) {
        UIView *hit = DKHeaderFindStandaloneCountLabel(sub, depth + 1);
        if (hit) return hit;
    }
    return nil;
}

// 在顶部业务容器中仅保留原生计数，其余完整分支均由总开关接管。
static void DKHeaderCollectRegions(UIView *root, UIView *count, NSHashTable<UIView *> *regions) {
    if (root == count) return;
    if (!count) { [regions addObject:root]; return; }
    for (UIView *child in root.subviews) if (child != count) [regions addObject:child];
}

static void DKHeaderRemoveRegions(DKCommentHeaderState *state, NSHashTable<UIView *> *regions) {
    for (UIView *view in state.regions) {
        if (![regions containsObject:view]) DKHeaderApplyLeaf(view, DKDisplayModeShow, NO);
    }
    for (UIView *view in regions) {
        DKHeaderApplyLeaf(view, DKDisplayModeRemove, NO);
        // 组件重写 hidden 时仍由分支 mask 保持不可见，包含尚未登记的业务类。
        DKAdjustFade(view, 0.0, CGSizeZero);
    }
    state.regions = regions;
}

#pragma mark - 计数单行

// 收拢中的计数 label：记录宿主最后请求的 frame，纵向居中到 row 顶部的保留单行。
@interface DKHeaderCountPin : NSObject
@property (nonatomic) CGRect hostFrame;
@property (nonatomic, weak) UIView *row;
@property (nonatomic) CGFloat rowHeight;
@end
@implementation DKHeaderCountPin
- (instancetype)init {
    if ((self = [super init])) gDKHeaderPinnedLabels++;
    return self;
}
- (void)dealloc {
    gDKHeaderPinnedLabels--;
}
@end

static CGRect DKHeaderPinnedFrame(UIView *label, DKHeaderCountPin *pin, CGRect frame) {
    UIView *row = pin.row;
    if (!row || !label.superview) return frame;
    CGFloat mid = [row convertPoint:CGPointMake(0.0, pin.rowHeight * 0.5) toView:label.superview].y;
    frame.origin.y = mid - frame.size.height * 0.5;
    return frame;
}

// 组件 mount 用 setFrame: 定位计数 label；收拢期间把宿主请求值改写到保留单行。
static CGRect DKHeaderGuardCountFrame(UIView *label, CGRect frame) {
    if (!gDKHeaderPinnedLabels || gDKHeaderInternalWrite) return frame;
    DKHeaderCountPin *pin = objc_getAssociatedObject(label, &kDKHeaderCountPinKey);
    if (!pin) return frame;
    pin.hostFrame = frame;
    CGRect pinned = DKHeaderPinnedFrame(label, pin, frame);
    if (!CGRectEqualToRect(pinned, frame)) gDKHeaderFramePinned++;
    return pinned;
}

static void DKHeaderWriteFrame(UIView *view, CGRect frame) {
    if (CGRectEqualToRect(view.frame, frame)) return;
    gDKHeaderInternalWrite = YES;
    view.frame = frame;
    gDKHeaderInternalWrite = NO;
}

// rowHeight > 0 时居中到 row 顶部的单行；0 时还原宿主最后请求的 frame。
static void DKHeaderPinCount(UIView *label, UIView *row, CGFloat rowHeight) {
    if (!label) return;
    DKHeaderCountPin *pin = objc_getAssociatedObject(label, &kDKHeaderCountPinKey);
    if (rowHeight <= 0.0) {
        if (!pin) return;
        CGRect host = pin.hostFrame;
        objc_setAssociatedObject(label, &kDKHeaderCountPinKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKHeaderWriteFrame(label, host);
        return;
    }
    if (!pin) {
        pin = [DKHeaderCountPin new];
        pin.hostFrame = label.frame;
        objc_setAssociatedObject(label, &kDKHeaderCountPinKey, pin, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    pin.row = row;
    pin.rowHeight = rowHeight;
    DKHeaderWriteFrame(label, DKHeaderPinnedFrame(label, pin, pin.hostFrame));
}

// 原生标题栏提供单行几何；只读取其尺寸，不启用该隐藏视图或改动按钮。
static double DKHeaderCountRowHeight(DKCommentHeaderState *state) {
    UIViewController *owner = DKHeaderObject(state.section, @"viewController");
    if (![owner isKindOfClass:UIViewController.class] || !owner.isViewLoaded) return 0.0;
    for (UIView *view in owner.view.subviews) {
        if (DKHeaderIsKind(view, @"AWECommentPanelContainerSwiftImpl.CommentVCHeaderCloseBar")) {
            CGFloat height = view.bounds.size.height;
            if (height > 0.0 && height >= state.countLabel.bounds.size.height) return height;
        }
    }
    return 0.0;
}

#pragma mark - 同步与原生布局更新

// 判断当前评论面板顶部是否存在可见的业务锚点（如未关闭的「大家都在搜」「地点」等）。
static BOOL DKHeaderStateHasVisibleAnchor(DKCommentHeaderState *state) {
    if (!state || !state.cell || !state.leaf) return NO;
    if (state.collapsed || state.mode != DKDisplayModeShow || state.smartHidden) return NO;
    return !DKHeaderHostHidden(state.leaf);
}

static double DKHeaderCleanTopSpacerForState(DKCommentHeaderState *state) {
    if (DKCommentFullPanelOnScreen() || !DKHeaderSuppressesCountAndTabHeader()) return 0.0;
    if (DKHeaderStateHasVisibleAnchor(state)) return 0.0;
    return kDKHeaderInsCleanTopSpacer;
}

static double DKHeaderEffectiveHeight(DKCommentHeaderState *state, double nativeHeight) {
    double base = state.collapsed ? state.retainedHeight : nativeHeight;
    double cleanSpacer = DKHeaderCleanTopSpacerForState(state);
    if (state.collapsed && base < 1.0 && cleanSpacer > 0.5) {
        return cleanSpacer;
    }
    double pad = DKHeaderInsTopPad();
    if (pad > 0.5) {
        return base + pad;
    }
    return base;
}

static void DKHeaderReleaseCell(DKCommentHeaderState *state) {
    state.cellGeneration++;
    state.scheduled = NO;
    state.syncScheduled = NO;
    if (DKHeaderOwnsCell(state)) {
        objc_setAssociatedObject(state.cell, &kDKHeaderStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKHeaderRemoveRegions(state, nil);
        DKHeaderApplyLeaf(state.leaf, DKDisplayModeShow, NO);
        DKHeaderPinCount(state.countLabel, nil, 0.0);
    }
    state.cell = nil;
    state.model = nil;
    state.leaf = nil;
    state.countLabel = nil;
    state.key = nil;
    state.mode = DKDisplayModeShow;
    state.regions = nil;
    state.smartHidden = NO;
    state.collapsed = NO;
    state.retainedHeight = 0.0;
}

// 在当前配置/布局结束后走宿主的更新回调，合并同一轮重复通知。
static void DKHeaderScheduleLayout(DKCommentHeaderState *state) {
    if (state.scheduled || !DKHeaderOwnsCell(state)) return;
    state.scheduled = YES;
    NSUInteger generation = state.cellGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (state.cellGeneration != generation || !DKHeaderOwnsCell(state)) return;
        state.scheduled = NO;
        if (!state.section) return;
        if (state.hasTopState && state.nativeTop) {
            state.nativeTop(state.collapsed ? state.countLabel != nil : state.onlyCount, state.collapsed ? NO : state.hasBiz);
        }
        id owner = DKHeaderObject(state.section, @"viewController");
        SEL selector = NSSelectorFromString(@"segmentedControlForSectionController:");
        if (state.tabSection && [owner respondsToSelector:selector]) {
            ((id (*)(id, SEL, id))objc_msgSend)(owner, selector, state.tabSection);
        }
        if (state.nativeHeight) state.nativeHeight(DKHeaderEffectiveHeight(state, state.height));
        [state.section updateLayout:NO completion:nil];
    });
}

static void DKHeaderSync(DKCommentHeaderState *state) {
    if (!DKHeaderOwnsCell(state)) return;
    if (!state.section) {
        DKHeaderReleaseCell(state);
        return;
    }
    BOOL removeAll = DKPrefBool(DKKeyCommentRemoveAllTopTags);
    if (!removeAll) DKHeaderRemoveRegions(state, nil);
    NSString *key = nil;
    UIView *countLabel = nil;
    UIView *leaf = DKHeaderLeaf(state, &key, &countLabel);
    if (removeAll) countLabel = DKHeaderRegionCount(state.cell.contentView);
    else if (!leaf) {
        countLabel = DKHeaderSuppressesCountAndTabHeader()
            ? DKHeaderFindStandaloneCountLabel(state.cell.contentView, 0) : nil;
    }
    if (state.leaf != leaf) DKHeaderApplyLeaf(state.leaf, DKDisplayModeShow, NO);
    if (state.countLabel != countLabel) {
        if (state.countLabel) DKAdjustFade(state.countLabel, 1.0, CGSizeZero);
        DKHeaderPinCount(state.countLabel, nil, 0.0);
    }
    state.leaf = leaf;
    state.countLabel = countLabel;
    state.key = key;
    DKDisplayMode mode = DKHeaderEffectiveAnchorMode(key);
    state.mode = mode;
    NSString *component = DKHeaderSmartComponent(key);
    DKSmartCleanRule rule = { DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO };
    if (leaf && component && !removeAll && mode != DKDisplayModeRemove) {
        rule = DKSmartCleanRuleForOwnedView(leaf, DKSmartCleanSceneComments, component);
    }
    state.smartHidden = rule.visibility == DKSmartCleanVisibilityHide;
    DKHeaderApplyLeaf(leaf, removeAll ? DKDisplayModeShow : mode, state.smartHidden);
    if (leaf && component && leaf.window) {
        BOOL alreadyHidden = removeAll || mode != DKDisplayModeShow || DKHeaderHostHidden(leaf);
        DKSmartCleanReportOutcome(leaf, DKSmartCleanSceneComments, component, @"comments.header-tags",
                                  state.smartHidden
                                      ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                       : DKSmartCleanOutcomeHiddenBySmart)
                                      : DKSmartCleanOutcomeRestored,
                                  NSStringFromClass(leaf.class), key, @"");
    }
    BOOL hideCountHeader = DKHeaderSuppressesCountAndTabHeader();
    if (countLabel) {
        DKAdjustFade(countLabel, hideCountHeader ? 0.0 : 1.0, CGSizeZero);
    }
    id models = DKHeaderObject(state.section, @"modelsArray");
    BOOL singleItem = [models isKindOfClass:NSArray.class] && [models count] == 1 && [models firstObject] == state.model;
    double retainedHeight = (countLabel && !hideCountHeader) ? DKHeaderCountRowHeight(state) : 0.0;
    BOOL onlyCountNoBiz = (!leaf && hideCountHeader && singleItem);
    BOOL collapsed = onlyCountNoBiz
        || ((removeAll || leaf) && mode == DKDisplayModeRemove && singleItem && (!countLabel || hideCountHeader || retainedHeight > 0.0));
    BOOL changed = state.collapsed != collapsed || (collapsed && state.retainedHeight != retainedHeight);
    state.collapsed = collapsed;
    state.retainedHeight = retainedHeight;
    DKHeaderPinCount(countLabel, state.cell.contentView, collapsed ? retainedHeight : 0.0);
    if (removeAll) {
        NSHashTable *regions = [NSHashTable weakObjectsHashTable];
        DKHeaderCollectRegions(state.cell.contentView, countLabel, regions);
        DKHeaderRemoveRegions(state, regions);
    }
    BOOL hideCellHairline = hideCountHeader || DKPrefBool(DKKeyCommentGlass) || DKInstagramStyleEnabled();
    CGFloat cellW = CGRectGetWidth(state.cell.bounds);
    for (UIView *container in @[ state.cell, state.cell.contentView ]) {
        for (UIView *sub in container.subviews) {
            if ([sub isKindOfClass:UIControl.class] || sub.subviews.count > 0) continue;
            NSString *sCls = NSStringFromClass(sub.class);
            if ([sCls isEqualToString:@"DKInsCommentGrabberView"]) continue;
            CGRect sf = sub.frame;
            if (sf.size.height > 0.0 && sf.size.height <= 2.2 && (cellW <= 80.0 || sf.size.width >= cellW * 0.58)) {
                if (hideCellHairline) {
                    objc_setAssociatedObject(sub, &kDKHeaderSegSepHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKAdjustFade(sub, 0.0, CGSizeZero);
                } else if ([objc_getAssociatedObject(sub, &kDKHeaderSegSepHiddenKey) boolValue]) {
                    objc_setAssociatedObject(sub, &kDKHeaderSegSepHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    DKAdjustFade(sub, 1.0, CGSizeZero);
                }
            }
        }
    }
    gDKHeaderLastState = state;
    DKHeaderApplyInsCellLayout(state);
    if (changed) DKHeaderScheduleLayout(state);
}

#pragma mark - 评论分页

static NSUInteger DKHeaderTab(id model) {
    if (!DKHeaderIsKind(model, @"AWECommentPanelContainerSwiftImpl.CommentTabModel")) return NSNotFound;
    SEL selector = NSSelectorFromString(@"tab");
    NSMethodSignature *signature = [model methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 2 || strcmp(signature.methodReturnType, @encode(NSUInteger)) != 0) return NSNotFound;
    return ((NSUInteger (*)(id, SEL))objc_msgSend)(model, selector);
}

static DKDisplayMode DKHeaderTabMode(NSUInteger tab) {
    if (tab == 16 && DKPrefBool(DKKeyCommentDisableAIParse)) return DKDisplayModeRemove;
    if (tab != NSNotFound && tab != kDKHeaderCommentsTab && DKPrefBool(DKKeyCommentRemoveAllTabs)) return DKDisplayModeRemove;
    NSString *key = DKHeaderTabKey(tab);
    return key ? DKPrefDisplayMode(key) : DKDisplayModeShow;
}

// 只处理含评论 tab 的评论分页；保留其余项的顺序和对象身份。
static NSArray *DKHeaderFilterTabs(NSArray *models) {
    if (![models isKindOfClass:NSArray.class]) return models;
    BOOL hasComments = NO, removes = NO;
    for (id model in models) {
        NSUInteger tab = DKHeaderTab(model);
        if (tab == kDKHeaderCommentsTab) hasComments = YES;
        else if (DKHeaderTabMode(tab) == DKDisplayModeRemove) removes = YES;
    }
    if (!hasComments || !removes) return models;
    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:models.count];
    for (id model in models) {
        NSUInteger tab = DKHeaderTab(model);
        if (tab == kDKHeaderCommentsTab || DKHeaderTabMode(tab) != DKDisplayModeRemove) [filtered addObject:model];
    }
    gDKHeaderTabFilters++;
    return [filtered copy];
}

static void DKHeaderFadeTabs(IESSegmentedControl *control) {
    NSIndexSet *indexes = objc_getAssociatedObject(control, &kDKHeaderHiddenTabsKey);
    if (!indexes) return;
    for (UICollectionViewCell *cell in control.collectionView.visibleCells) {
        NSIndexPath *path = [control.collectionView indexPathForCell:cell];
        DKAdjustFade(cell.contentView, path && [indexes containsIndex:path.item] ? 0.0 : 1.0, CGSizeZero);
    }
    UIView *indicator = DKHeaderObject(control, @"segmentedIndicator");
    if ([indicator isKindOfClass:UIView.class]) {
        BOOL hidden = control.selectedIndex >= 0 && [indexes containsIndex:(NSUInteger)control.selectedIndex];
        DKAdjustFade(indicator, hidden ? 0.0 : 1.0, CGSizeZero);
    }
}

// 记录本评论分页控件上「隐藏」档的索引；非评论数据时还原本模块的淡出。
static void DKHeaderMarkTabs(id owner, id section, UIView *view) {
    if (!DKHeaderIsKind(view, @"IESSegmentedControl")) return;
    DKCommentHeaderState *state = objc_getAssociatedObject(owner, &kDKHeaderStateKey);
    if (!state) {
        state = [DKCommentHeaderState new];
        objc_setAssociatedObject(owner, &kDKHeaderStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.tabSection = section;
    id models = DKHeaderObject(DKHeaderObject(section, @"viewModel"), @"itemModelsArray");
    NSMutableIndexSet *hidden = [NSMutableIndexSet indexSet];
    BOOL matched = NO;
    if ([models isKindOfClass:NSArray.class]) {
        NSUInteger index = 0;
        for (id item in models) {
            NSUInteger tab = DKHeaderTab(item);
            if (tab == kDKHeaderCommentsTab) matched = YES;
            else if (DKHeaderTabMode(tab) == DKDisplayModeHide) [hidden addIndex:index];
            index++;
        }
    }
    BOOL collapseEntireBar = matched && DKHeaderSuppressesCountAndTabHeader();
    objc_setAssociatedObject(view, &kDKHeaderCollapsedSegBarKey, collapseEntireBar ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (collapseEntireBar) {
        DKAdjustFade(view, 0.0, CGSizeZero);
        view.userInteractionEnabled = NO;
        if (view.superview && ![view.superview isKindOfClass:UICollectionView.class]) {
            DKAdjustFade(view.superview, 0.0, CGSizeZero);
            view.superview.userInteractionEnabled = NO;
        }
    } else if (matched) {
        DKAdjustFade(view, 1.0, CGSizeZero);
        view.userInteractionEnabled = YES;
        if (view.superview && ![view.superview isKindOfClass:UICollectionView.class]) {
            DKAdjustFade(view.superview, 1.0, CGSizeZero);
            view.superview.userInteractionEnabled = YES;
        }
    }
    objc_setAssociatedObject(view, &kDKHeaderHiddenTabsKey, matched ? [hidden copy] : [NSIndexSet indexSet], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKHeaderFadeTabs((IESSegmentedControl *)view);
    if (!matched) objc_setAssociatedObject(view, &kDKHeaderHiddenTabsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - 诊断

static NSString *DKHeaderModeText(DKDisplayMode mode) {
    return mode == DKDisplayModeRemove ? @"移除" : mode == DKDisplayModeHide ? @"隐藏" : @"显示";
}

static NSString *DKHeaderTitle(NSString *key) {
    for (NSArray<NSString *> *item in DKHeaderItems()) if ([item[0] isEqualToString:key]) return item[1];
    return key;
}

NSString *DKCommentHeaderStatus(void) {
    NSMutableString *out = [NSMutableString stringWithString:@"档位："];
    [out appendFormat:@" 全部顶部标签=%@ 全部业务分页=%@", DKPrefBool(DKKeyCommentRemoveAllTopTags) ? @"移除" : @"按单项",
        DKPrefBool(DKKeyCommentRemoveAllTabs) ? @"移除" : @"按单项"];
    for (NSArray<NSString *> *item in DKHeaderItems()) {
        [out appendFormat:@" %@=%@", item[1], DKHeaderModeText(DKPrefDisplayMode(item[0]))];
    }
    [out appendFormat:@"\nHook：%@\n", gDKHeaderHooks ?: @"未安装"];
    DKCommentHeaderState *state = gDKHeaderLastState;
    if (state.cell) {
        [out appendFormat:@"通用业务区域：接管分支=%lu\n", (unsigned long)state.regions.count];
        UIView *leaf = state.leaf, *count = state.countLabel;
        [out appendFormat:@"最近顶部：业务=%@ 档位=%@ 收拢=%@ 单行高=%.1f 宿主高=%.1f 计数在行内=%@\n",
            leaf ? [NSString stringWithFormat:@"%@(%@)", NSStringFromClass(leaf.class), DKHeaderTitle(state.key)] : @"(无)",
            DKHeaderModeText(state.mode), state.collapsed ? @"是" : @"否", state.retainedHeight, state.height,
            count ? @"是" : @"否"];
        if (leaf) {
            [out appendFormat:@"业务视图：hidden=%d 宿主请求=%d 可交互=%d 淡出=%.2f\n",
                leaf.hidden, DKHeaderHostHidden(leaf), leaf.userInteractionEnabled, DKAdjustFadeFactor(leaf)];
        }
        if (count) [out appendFormat:@"计数：frame=%@\n", NSStringFromCGRect(count.frame)];
    } else {
        [out appendString:@"最近顶部：(本进程未配置评论区顶部)\n"];
    }
    [out appendFormat:@"守门累计：业务视图 hidden 改写=%lu 计数 frame 校正=%lu 收拢中的计数=%lu 分页过滤=%lu\n",
        (unsigned long)gDKHeaderHiddenBlocked, (unsigned long)gDKHeaderFramePinned,
        (unsigned long)gDKHeaderPinnedLabels, (unsigned long)gDKHeaderTabFilters];
    return out;
}

#pragma mark - Hook

%group DKCommentHeaderHooks
%hook DKCommentHeaderSection

- (void)setDidTopBarUpdate:(DKHeaderTopCallback)callback {
    DKCommentHeaderState *state = DKHeaderState(self);
    state.nativeTop = callback;
    if (!callback) { %orig(nil); return; }
    __weak DKCommentHeaderState *weakState = state;
    DKHeaderTopCallback wrapped = ^(BOOL onlyCount, BOOL hasBiz) {
        DKCommentHeaderState *current = weakState;
        current.onlyCount = onlyCount;
        current.hasBiz = hasBiz;
        current.hasTopState = YES;
        callback(current.collapsed ? current.countLabel != nil : onlyCount, current.collapsed ? NO : hasBiz);
    };
    %orig(wrapped);
}

- (void)setDidUpdateHeight:(DKHeaderHeightCallback)callback {
    DKCommentHeaderState *state = DKHeaderState(self);
    state.nativeHeight = callback;
    if (!callback) { %orig(nil); return; }
    __weak DKCommentHeaderState *weakState = state;
    DKHeaderHeightCallback wrapped = ^(double height) {
        DKCommentHeaderState *current = weakState;
        current.height = height;
        callback(DKHeaderEffectiveHeight(current, height));
    };
    %orig(wrapped);
}

- (double)currentHeight {
    double height = %orig;
    DKCommentHeaderState *state = DKHeaderState(self);
    state.height = height;
    return DKHeaderEffectiveHeight(state, height);
}

- (CGSize)sizeForItemAtIndex:(NSInteger)index model:(id)model collectionViewSize:(CGSize)size {
    CGSize result = %orig;
    DKCommentHeaderState *state = DKHeaderState(self);
    if (state.model == model) {
        result.height = DKHeaderEffectiveHeight(state, result.height);
    }
    return result;
}

- (void)configCell:(UICollectionViewCell *)cell index:(NSInteger)index model:(id)model {
    DKCommentHeaderState *state = DKHeaderState(self);
    if (!gDKHeaderSmartStates) gDKHeaderSmartStates = [NSHashTable weakObjectsHashTable];
    [gDKHeaderSmartStates addObject:state];
    DKCommentHeaderState *previous = objc_getAssociatedObject(cell, &kDKHeaderStateKey);
    if (previous != state && previous.cell == cell) DKHeaderReleaseCell(previous);
    BOOL changed = state.model != model || state.cell != cell;
    BOOL wasCollapsed = changed && state.collapsed;
    if (changed) DKHeaderReleaseCell(state);
    state.cell = cell;
    state.model = model;
    objc_setAssociatedObject(cell, &kDKHeaderStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    [self currentHeight];
    DKHeaderSync(state);
    if (wasCollapsed) DKHeaderScheduleLayout(state);
}
%end

%hook DKCommentHeaderCell
- (void)layoutSubviews {
    %orig;
    DKCommentHeaderState *state = objc_getAssociatedObject(self, &kDKHeaderStateKey);
    if (state.cell == self) DKHeaderSync(state);
}

- (void)didMoveToWindow {
    %orig;
    DKCommentHeaderState *state = objc_getAssociatedObject(self, &kDKHeaderStateKey);
    if (state.cell == self) DKHeaderSync(state);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    DKCommentHeaderState *state = objc_getAssociatedObject(self, &kDKHeaderStateKey);
    UIView *leaf = state.leaf;
    if (hit && leaf && state.cell == self && state.smartHidden
        && ([hit isDescendantOfView:leaf] || [leaf isDescendantOfView:hit])
        && CGRectContainsPoint(leaf.bounds, [leaf convertPoint:point fromView:self])) return nil;
    return hit;
}
%end

%hook DKCommentHeaderInner
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKHeaderSyncInnerChrome([(UIViewController *)self viewIfLoaded]);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    DKHeaderSyncInnerChrome([(UIViewController *)self viewIfLoaded]);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKHeaderSyncInnerChrome([(UIViewController *)self viewIfLoaded]);
}
- (double)heightForSegmentedControl {
    if (DKHeaderSuppressesCountAndTabHeader()) {
        DKCommentHeaderState *state = objc_getAssociatedObject(self, &kDKHeaderStateKey);
        // 若顶部无 CommentPanelHeaderNewCell（即无业务锚点行也未在 section0 计入 22pt 留白），
        // 在此处保留 22pt 图五 INS 风格顶部呼吸高度（IESSegmentedControl 与分割线自身已完全透明隐藏），
        // 确保首条评论头像与昵称始终位于白条下方舒适位置，绝不贴顶！
        BOOL section0ProvidesSpacer = (state && state.cell != nil);
        if (!section0ProvidesSpacer && !DKCommentFullPanelOnScreen()) {
            return kDKHeaderInsCleanTopSpacer;
        }
        return 0.0;
    }
    return %orig;
}
- (UIView *)segmentedControlForSectionController:(id)section {
    UIView *view = %orig;
    DKHeaderMarkTabs(self, section, view);
    return view;
}
- (double)autoFullScreen_topContainerTotalHeight {
    double height = %orig;
    DKCommentHeaderState *state = objc_getAssociatedObject(self, &kDKHeaderStateKey);
    return state.collapsed ? state.retainedHeight + [self heightForSegmentedControl] : height;
}
- (double)pinchFullScreen_topContainerTotalHeight {
    double height = %orig;
    DKCommentHeaderState *state = objc_getAssociatedObject(self, &kDKHeaderStateKey);
    return state.collapsed ? state.retainedHeight + [self heightForSegmentedControl] : height;
}
%end
%end

// 组件挂载结束后同步所属顶部，覆盖未知业务分支晚到或替换的情况。
%group DKHeaderRegionMount
%hook DKHeaderComponentContainer
- (void)didRender {
    %orig;
    if (DKPrefBool(DKKeyCommentRemoveAllTopTags)) DKHeaderNoteMount([self mountedView]);
}
%end
%end

// 业务视图与计数 label 的写入点守门；每个宿主类单独成组，类存在才安装。
%group DKHeaderSearchGuard
%hook DKHeaderSearchView
- (void)setHidden:(BOOL)hidden { %orig(DKHeaderGuardHidden(self, hidden)); }
%end
%end

%group DKHeaderLunaGuard
%hook DKHeaderLunaView
- (void)setHidden:(BOOL)hidden { %orig(DKHeaderGuardHidden(self, hidden)); }
%end
%end

%group DKHeaderPOIGuard
%hook DKHeaderPOIView
- (void)setHidden:(BOOL)hidden { %orig(DKHeaderGuardHidden(self, hidden)); }
%end
%end

%group DKHeaderTemplateGuard
%hook DKHeaderTemplateView
- (void)setHidden:(BOOL)hidden { %orig(DKHeaderGuardHidden(self, hidden)); }
%end
%end

%group DKHeaderSeriesGuard
%hook DKHeaderSeriesView
- (void)setHidden:(BOOL)hidden { %orig(DKHeaderGuardHidden(self, hidden)); }
%end
%end

%group DKHeaderCountGuard
%hook DKHeaderCountLabel
- (void)setFrame:(CGRect)frame { %orig(DKHeaderGuardCountFrame(self, frame)); }
%end
%end

%group DKHeaderCloseBarHooks
%hook DKHeaderCloseBarView
- (void)layoutSubviews {
    %orig;
    DKHeaderSyncCloseBar(self);
}
- (void)didAddSubview:(UIView *)subview {
    %orig;
    DKHeaderSyncCloseBar(self);
}
%end
%end

%group DKHeaderActionButtonGuard
%hook DKHeaderActionButton
- (void)setHidden:(BOOL)hidden {
    if (!gDKHeaderInternalWrite) {
        NSNumber *kindNum = objc_getAssociatedObject(self, &kDKHeaderCloseBtnKindKey);
        DKHeaderActionBtnKind kind = kindNum ? (DKHeaderActionBtnKind)kindNum.integerValue : DKHeaderClassifyActionButton(self);
        if (kind != DKHeaderActionBtnKindNone) {
            objc_setAssociatedObject(self, &kDKHeaderCloseBtnKindKey, @(kind), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self, &kDKHeaderCloseBtnHostHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (DKHeaderActionButtonShouldHideForKind(kind)) {
                objc_setAssociatedObject(self, &kDKHeaderCloseBtnHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(self, 0.0, CGSizeZero);
                %orig(YES);
                return;
            }
        }
    }
    %orig(hidden);
}
- (void)setAlpha:(CGFloat)alpha {
    if (!gDKHeaderInternalWrite) {
        NSNumber *kindNum = objc_getAssociatedObject(self, &kDKHeaderCloseBtnKindKey);
        DKHeaderActionBtnKind kind = kindNum ? (DKHeaderActionBtnKind)kindNum.integerValue : DKHeaderClassifyActionButton(self);
        if (kind != DKHeaderActionBtnKindNone) {
            objc_setAssociatedObject(self, &kDKHeaderCloseBtnKindKey, @(kind), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self, &kDKHeaderCloseBtnHostAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (DKHeaderActionButtonShouldHideForKind(kind)) {
                objc_setAssociatedObject(self, &kDKHeaderCloseBtnHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKAdjustFade(self, 0.0, CGSizeZero);
                %orig(0.0);
                return;
            }
        }
    }
    %orig(alpha);
}
%end
%end

%hook AWETabContainerSectionViewModel
- (NSArray *)itemModelsArray {
    return DKHeaderFilterTabs(%orig);
}
%end

%hook IESSegmentedControl
- (void)layoutSubviews {
    %orig;
    if ([objc_getAssociatedObject(self, &kDKHeaderCollapsedSegBarKey) boolValue]) {
        DKAdjustFade(self, 0.0, CGSizeZero);
        self.userInteractionEnabled = NO;
        return;
    }
    DKHeaderFadeTabs(self);
}
- (void)updateSelectedItemWithIndex:(NSInteger)index animated:(BOOL)animated {
    %orig;
    DKHeaderFadeTabs(self);
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)collection cellForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewCell *cell = %orig;
    NSIndexSet *indexes = objc_getAssociatedObject(self, &kDKHeaderHiddenTabsKey);
    if (indexes) DKAdjustFade(cell.contentView, [indexes containsIndex:path.item] ? 0.0 : 1.0, CGSizeZero);
    return cell;
}
%end

%ctor {
    DKSmartCleanRegisterRefresh(@"comments.header-tags", ^{
        for (DKCommentHeaderState *state in gDKHeaderSmartStates.allObjects) {
            if (state.cell) DKHeaderSync(state);
        }
    });
    DKSettingsRegister(DKKeyCommentRemoveAllTopTags, ^{
        return DKMakeSwitch(DKKeyCommentRemoveAllTopTags, @"移除全部评论区顶部标签",
            @"移除评论区顶部的整个业务标签区域，包含新增的同类标签；保留评论数量和关闭、放大按钮。下方标签项锁定为「移除」，关闭后恢复各项原设置。更改后重新打开评论区生效。");
    });
    DKSettingsRegister(DKKeyCommentDisableLunaAnchor, ^{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentDisableLunaAnchor, @"关闭评论区去汽水听",
            @"一键关闭并移除评论区顶部的「去汽水听」音乐栏位，收拢顶部空白占位。");
        DKSettingsOnChange(item, ^{
            for (DKCommentHeaderState *state in gDKHeaderSmartStates.allObjects) {
                if (state.cell) {
                    DKHeaderSync(state);
                    DKHeaderScheduleLayout(state);
                }
            }
            DKCommentHeaderRefreshChrome();
        });
        return item;
    });
    DKSettingsRegister(DKKeyCommentDisableCountHeader, ^{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentDisableCountHeader, @"关闭评论区顶部评论数",
            @"关闭评论区顶部的「xxx条评论」标题栏并采用 Instagram 风格顶部白条与舒适留白排版，保留下方完整评论列表。");
        DKSettingsOnChange(item, ^{
            for (DKCommentHeaderState *state in gDKHeaderSmartStates.allObjects) {
                if (state.cell) {
                    DKHeaderSync(state);
                    DKHeaderScheduleLayout(state);
                }
            }
            DKCommentHeaderRefreshChrome();
        });
        return item;
    });
    DKSettingsRegister(DKKeyCommentDisableAIParse, ^{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentDisableAIParse, @"关闭评论区 AI 解析",
            @"关闭评论区顶部的「AI 解析」分页，同步隐藏旁边的「评论 xxx」分页栏并采用 Instagram 风格顶部间距排版，保留下方评论列表。");
        DKSettingsOnChange(item, ^{
            for (DKCommentHeaderState *state in gDKHeaderSmartStates.allObjects) {
                if (state.cell) {
                    DKHeaderSync(state);
                    DKHeaderScheduleLayout(state);
                }
            }
            DKCommentHeaderRefreshChrome();
        });
        return item;
    });
    DKSettingsRegister(DKKeyCommentRemoveAllTabs, ^{
        return DKMakeSwitch(DKKeyCommentRemoveAllTabs, @"移除全部评论区分页",
            @"保留基础「评论」页，移除其余业务分页，包含新增的同类分页。下方分页项锁定为「移除」，关闭后恢复各项原设置。更改后重新打开评论区生效。");
    });
    DKSettingsRegister(DKKeyCommentHideFullScreenButton, ^{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentHideFullScreenButton, @"隐藏评论区放大按钮",
            @"隐藏评论区右上角的全屏/放大切换按钮，开关即时生效。");
        DKSettingsOnChange(item, ^{ DKCommentHeaderRefreshChrome(); });
        return item;
    });
    DKSettingsRegister(DKKeyCommentHideCloseButton, ^{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyCommentHideCloseButton, @"隐藏评论区关闭按钮",
            @"隐藏评论区右上角的关闭（×）按钮，仍可通过下拉评论区或顶部白条关闭，开关即时生效。");
        DKSettingsOnChange(item, ^{ DKCommentHeaderRefreshChrome(); });
        return item;
    });
    NSMutableArray<NSString *> *installed = [NSMutableArray array];
    Class section = NSClassFromString(@"AWECommentPanelHeaderSwiftImpl.CommentPanelHeaderSectionController");
    Class cell = NSClassFromString(@"AWECommentPanelHeaderSwiftImpl.CommentPanelHeaderNewCell");
    Class inner = NSClassFromString(@"AWECommentPanelContainerSwiftImpl.CommentContainerInnerViewController");
    if (section && cell && inner) {
        %init(DKCommentHeaderHooks, DKCommentHeaderSection=section, DKCommentHeaderCell=cell, DKCommentHeaderInner=inner);
        [installed addObject:@"顶部"];
        Class componentContainer = NSClassFromString(@"AWERLComponentContainer");
        if (class_getInstanceMethod(componentContainer, @selector(didRender))
            && class_getInstanceMethod(componentContainer, @selector(mountedView))) {
            %init(DKHeaderRegionMount, DKHeaderComponentContainer=componentContainer);
            [installed addObject:@"业务容器挂载"];
        }
        Class search = NSClassFromString(@"AWECommentSearchAnchorView");
        if (search) { %init(DKHeaderSearchGuard, DKHeaderSearchView=search); [installed addObject:@"搜索守门"]; }
        Class luna = NSClassFromString(@"AWECommentGuideLunaAnchorView");
        if (luna) { %init(DKHeaderLunaGuard, DKHeaderLunaView=luna); [installed addObject:@"汽水守门"]; }
        Class poi = NSClassFromString(@"AWEPOIEntryAnchorView");
        if (poi) { %init(DKHeaderPOIGuard, DKHeaderPOIView=poi); [installed addObject:@"POI守门"]; }
        Class series = NSClassFromString(@"AWEShowPlayletCommentHeaderView");
        if (series) { %init(DKHeaderSeriesGuard, DKHeaderSeriesView=series); [installed addObject:@"合集守门"]; }
        Class tpl = NSClassFromString(kDKHeaderTemplateClass);
        if (tpl) { %init(DKHeaderTemplateGuard, DKHeaderTemplateView=tpl); [installed addObject:@"模板守门"]; }
        Class count = NSClassFromString(kDKHeaderCountLabelClass);
        if (count) { %init(DKHeaderCountGuard, DKHeaderCountLabel=count); [installed addObject:@"计数守门"]; }
    }
    Class closeBar = NSClassFromString(@"AWECommentPanelContainerSwiftImpl.CommentVCHeaderCloseBar");
    if (closeBar) {
        %init(DKHeaderCloseBarHooks, DKHeaderCloseBarView=closeBar);
        [installed addObject:@"右上角按钮"];
    }
    Class actionBtn = NSClassFromString(@"AWECommentSwiftBizUI.CommentInteractionBaseButton");
    if (actionBtn) {
        %init(DKHeaderActionButtonGuard, DKHeaderActionButton=actionBtn);
        [installed addObject:@"按钮守门"];
    }
    %init;
    [installed addObject:@"分页"];
    gDKHeaderHooks = [installed componentsJoinedByString:@" "];

    for (NSArray<NSString *> *item in DKHeaderItems()) {
        NSString *key = item[0], *title = item[1], *info = item[2];
        DKSettingsRegister(key, ^{
            return DKSettingsWithInfo(DKMakeChoice(key, title, @[ @"显示", @"隐藏", @"移除" ]), info);
        });
    }
}
