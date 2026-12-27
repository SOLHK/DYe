//
//  DKInfoAppearance.xm
//  DYKiller
//
//  视频左下昵称与文案区域的外观定制。
//
//  实现：
//   - 左侧栈与右侧栈同为交互层里的 AWEElementStackView；行（AWEBaseElementView）的 element 继承
//     AWEPlayInteractionLeftElement 即左侧栈的行。元素实现作者协议的是昵称行，其余左侧元素行归文案组；
//     不属于左侧元素的行（朋友页私信快捷回复栏）不改透明度与缩放，只随位置累计移动。
//   - 透明度：逐行挂半透明 mask，不改 alpha，命中不变；抖音打开文案面板时写的栈 alpha 与之相乘。
//     发布时间与发布地区行在本功能接管时不跟随文案透明度；仍由抖音原生显示时沿用文案组透明度。
//   - 缩放：贴左缘逐行缩放，最底行以行内可见内容（非空文本、有图的图片）的底边为锚，
//     文案行文字下方的滚动余量不会把文字推进进度条触控区。
//   - 上移：整栈叠 transform；视频时长显示在进度条上方时至少上移它要的让位高度。
//

#import "DKInfoAppearance.h"
#import "DouyinHeaders.h"
#import "DKAdjustRange.h"
#import "DKKeys.h"
#import "DKProgressTime.h"
#import "DKSmartClean.h"
#import "DKSmartCleanChrome.h"
#import "DKSmartCleanPolicy.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import "DKVideoFeedTable.h"
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, DKInfoRowKind) {
    DKInfoRowOther = 0,        // 非左侧元素行
    DKInfoRowNickname = 1,     // 作者昵称
    DKInfoRowDescription = 2,  // 文案及其余左侧信息
    DKInfoRowPublishInfo = 3,  // 发布时间与地区
};

static NSHashTable<AWEElementStackView *> *gDKInfoStacks;
static char kDKInfoSmartDimmingKey;
static char kDKInfoSmartCollapsedKey;

BOOL DKInfoAppearanceRowCollapsed(UIView *row) {
    return row && objc_getAssociatedObject(row, &kDKInfoSmartCollapsedKey) != nil;
}

// 发布信息行仅在插件写入当前作品内容后独立透明度；声明放在此处以保持改动局部化。
extern BOOL DKPublishInfoOwnsTimestampElement(id element);

#pragma mark - 识别

id DKInfoRowElement(UIView *row) {
    static Class rowClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ rowClass = NSClassFromString(@"AWEBaseElementView"); });
    if (!rowClass || ![row isKindOfClass:rowClass]) return nil;
    @try {
        return [row valueForKey:@"element"];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static DKInfoRowKind DKInfoKindOfRow(UIView *row) {
    static Class leftClass;
    static Class publishInfoClass;
    static Protocol *authorProtocol;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        leftClass = NSClassFromString(@"AWEPlayInteractionLeftElement");
        publishInfoClass = NSClassFromString(@"AWEPlayInteractionTimestampElement");
        authorProtocol = NSProtocolFromString(@"AWEPlayInteractionAuthorElementProtocol");
    });
    id element = DKInfoRowElement(row);
    if (!leftClass || ![element isKindOfClass:leftClass]) return DKInfoRowOther;
    if (publishInfoClass && [element isKindOfClass:publishInfoClass]) return DKInfoRowPublishInfo;
    if (authorProtocol && [element conformsToProtocol:authorProtocol]) return DKInfoRowNickname;
    return DKInfoRowDescription;
}

BOOL DKInfoRowIsNickname(UIView *row) {
    return DKInfoKindOfRow(row) == DKInfoRowNickname;
}

static BOOL DKInfoIsLeftStack(AWEElementStackView *stack) {
    if (!stack || !DKPlayInteractionControllerForView(stack)) return NO;
    for (UIView *row in stack.arrangedSubviews) {
        if (DKInfoKindOfRow(row) != DKInfoRowOther) return YES;
    }
    return NO;
}

static NSString *DKInfoSmartComponent(UIView *row, DKInfoRowKind kind) {
    if (kind == DKInfoRowNickname) return @"feed.author";
    if (kind == DKInfoRowPublishInfo) return @"feed.timestamp";
    if (kind != DKInfoRowDescription) return nil;
    static Protocol *descriptionProtocol;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        descriptionProtocol = NSProtocolFromString(@"AWEPlayInteractionDescriptionElementProtocol");
    });
    // 旧文案组还包含其他左栏行；Smart 只隐藏真实文案行。
    return descriptionProtocol && [DKInfoRowElement(row) conformsToProtocol:descriptionProtocol] ? @"feed.caption" : nil;
}

#pragma mark - 取值

static CGFloat DKInfoAlpha(UIView *row, DKInfoRowKind kind) {
    switch (kind) {
        case DKInfoRowNickname: return DKPrefFraction(DKKeyNicknameAlpha, 100);
        case DKInfoRowDescription: return DKPrefFraction(DKKeyDescriptionAlpha, 100);
        case DKInfoRowPublishInfo:
            return DKPublishInfoOwnsTimestampElement(DKInfoRowElement(row))
                ? 1.0 : DKPrefFraction(DKKeyDescriptionAlpha, 100);
        default: return 1.0;
    }
}

static CGFloat DKInfoScale(DKInfoRowKind kind) {
    switch (kind) {
        case DKInfoRowNickname: return DKAdjustValue(DKKeyNicknameScale) / 100.0;
        case DKInfoRowDescription:
        case DKInfoRowPublishInfo: return DKAdjustValue(DKKeyDescriptionScale) / 100.0;
        default: return 1.0;
    }
}

// 设置的上移量；视频时长显示在进度条上方时至少为它要的让位高度。
CGFloat DKInfoAppearanceOffset(UIView *stack) {
    return DKAdjustValue(DKKeyInfoOffset) + DKProgressTimeLift(stack);
}

#pragma mark - 内容底边

static BOOL DKInfoViewDrawsContent(UIView *view) {
    if ([view isKindOfClass:UIImageView.class]) return ((UIImageView *)view).image != nil;
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        return label.text.length > 0 || label.attributedText.length > 0;
    }
    if ([view respondsToSelector:@selector(attributedText)]) {
        id text = [(id)view attributedText];
        return [text isKindOfClass:NSAttributedString.class] && [(NSAttributedString *)text length] > 0;
    }
    return NO;
}

static void DKInfoCollectContentBottom(UIView *view, UIView *row, CGFloat *bottom, BOOL *found) {
    for (UIView *subview in view.subviews) {
        if (subview.hidden || DKAdjustLayoutAlpha(subview) < 0.01 || CGRectIsEmpty(subview.bounds)
            || DKAdjustFadeFactor(subview) <= 0.01) continue;
        if (DKInfoViewDrawsContent(subview)) {
            *bottom = MAX(*bottom, CGRectGetMaxY([subview convertRect:subview.bounds toView:row]));
            *found = YES;
        }
        DKInfoCollectContentBottom(subview, row, bottom, found);
    }
}

// 行内可见内容的最大底边（行坐标）：非空文本的标签与有图的图片视图；找不到时取行底。
static CGFloat DKInfoRowContentBottom(UIView *row) {
    CGFloat bottom = CGRectGetMinY(row.bounds);
    BOOL found = NO;
    DKInfoCollectContentBottom(row, row, &bottom, &found);
    return found ? MIN(bottom, CGRectGetMaxY(row.bounds)) : CGRectGetMaxY(row.bounds);
}

#pragma mark - 应用

static void DKInfoApplySmartOpacity(UIView *row, CGFloat opacity, BOOL inheritFade) {
    BOOL dimmed = opacity < 1.0;
    BOOL previous = objc_getAssociatedObject(row, &kDKInfoSmartDimmingKey) != nil;
    if (!dimmed && !previous) return;
    // 宿主可能为文案自带 mask。多 owner 系数乘在原生透明度上，与独立外观 mask 合成且互不抢占。
    DKAdjustPresentationAlphaForOwner(row, @"feed.info", inheritFade ? 1.0 : opacity);
    DKSmartCleanSetPassthroughForOwner(row, @"feed.info", opacity <= 0.005);
    if (dimmed != previous) {
        objc_setAssociatedObject(row, &kDKInfoSmartDimmingKey, dimmed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static BOOL DKInfoApplySmartRule(UIView *row, DKInfoRowKind kind, BOOL enabled) {
    NSString *component = enabled ? DKInfoSmartComponent(row, kind) : nil;
    DKSmartCleanRule rule = component ? DKSmartCleanRuleForView(row, component)
        : (DKSmartCleanRule){DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO};
    CGFloat opacity = rule.visibility == DKSmartCleanVisibilityHide ? 0.0
        : (kind == DKInfoRowPublishInfo ? rule.opacity : 1.0);

    BOOL prevCollapsed = DKInfoAppearanceRowCollapsed(row);
    BOOL inheritsFade = DKSmartCleanInheritsChromeFade(row, rule, component);
    BOOL shouldCollapse = (kind == DKInfoRowPublishInfo)
        && rule.visibility == DKSmartCleanVisibilityHide && rule.collapsesLayout && !inheritsFade;
    BOOL collapseChanged = (prevCollapsed != shouldCollapse);
    if (collapseChanged) {
        objc_setAssociatedObject(row, &kDKInfoSmartCollapsedKey,
                                 shouldCollapse ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKAdjustSetSmartCollapsed(row, shouldCollapse);
    }

    BOOL alreadyHidden = (!prevCollapsed && row.isHidden) || DKAdjustFadeFactor(row) <= 0.01;
    DKInfoApplySmartOpacity(row, opacity, inheritsFade);

    if (component && row.window) {
        id element = DKInfoRowElement(row);
        NSString *elClass = element ? NSStringFromClass([element class]) : NSStringFromClass(row.class);
        DKSmartCleanOutcomeKind outcome = DKSmartCleanOutcomeRestored;
        if (rule.visibility == DKSmartCleanVisibilityHide) {
            outcome = alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                    : DKSmartCleanOutcomeHiddenBySmart;
        } else if (opacity < 0.999) {
            outcome = alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                    : DKSmartCleanOutcomeDimmedBySmart;
        } else if (DKSmartCleanEnabled() && DKSmartCleanCurrentMode() == DKSmartCleanModeImmersive
                   && DKSmartCleanComponentIsImmersiveCore(DKSmartCleanCurrentScene(), component)
                   && !DKSmartCleanIsImmersiveCoreActiveForView(row)) {
            outcome = DKSmartCleanOutcomeDeferredByGuard;
        }
        DKSmartCleanReportOutcome(row, DKSmartCleanSceneUnknown, component, @"feed.info",
                                  outcome, elClass, component,
                                  shouldCollapse ? @"collapse" : @"");
    }
    return collapseChanged;
}

__attribute__((constructor)) static void DKInfoRegisterSmartRefresh(void) {
    DKSmartCleanRegisterRefresh(@"feed.info", ^{
        BOOL enabled = DKSmartCleanEnabled();
        for (AWEElementStackView *stack in gDKInfoStacks.allObjects) {
            if (!stack.window || !DKInfoIsLeftStack(stack)) continue;
            DKSmartCleanBeginAdapterPass(@"feed.info", stack.window);
            BOOL needsLayout = NO;
            for (UIView *row in stack.arrangedSubviews) {
                if (DKInfoApplySmartRule(row, DKInfoKindOfRow(row), enabled)) needsLayout = YES;
            }
            if (needsLayout) {
                [stack setNeedsLayout];
                [stack layoutIfNeeded];
            }
        }
    });
}

void DKInfoAppearanceRestoreSmartStack(AWEElementStackView *stack) {
    for (UIView *row in stack.arrangedSubviews) {
        if (DKInfoAppearanceRowCollapsed(row)) {
            objc_setAssociatedObject(row, &kDKInfoSmartCollapsedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            DKAdjustSetSmartCollapsed(row, NO);
        }
        DKInfoApplySmartOpacity(row, 1.0, NO);
    }
}

// 搜索详情的空横向推荐行仍被 stack 分配高度。只回收末尾空行，
// 以布局前的行边界为准，避免复用时叠加缩放和上一次位移。
static CGFloat DKInfoEmptySearchFooter(AWEElementStackView *stack) {
    static Class horizontal;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ horizontal = NSClassFromString(@"AWEPlayInteractionVideoHorizontalView"); });
    if (!horizontal) return 0;
    for (UIView *row in stack.arrangedSubviews.reverseObjectEnumerator) {
        if (row.hidden || CGRectIsEmpty(row.bounds)) continue;
        for (UIView *view in row.subviews) {
            if (![view isKindOfClass:horizontal]) continue;
            for (UIView *child in view.subviews) {
                if (![child isKindOfClass:UICollectionView.class]) continue;
                UICollectionView *list = (UICollectionView *)child;
                if (!DKVideoUsesNativeSearchGeometry(stack, nil)) return 0;
                for (NSInteger section = 0; section < list.numberOfSections; ++section) {
                    if ([list numberOfItemsInSection:section] > 0) return 0;
                }
                CGRect layout = DKAdjustLayoutFrame(row);
                if (fabs(CGRectGetMaxY(layout) - CGRectGetMaxY(stack.bounds)) > 1) return 0;
                return CGRectGetHeight(layout);
            }
        }
        break;
    }
    return 0;
}

void DKInfoAppearanceApplyStack(AWEElementStackView *stack) {
    if (!DKInfoIsLeftStack(stack)) {
        DKInfoAppearanceRestoreSmartStack(stack);
        return;
    }
    if (!gDKInfoStacks) gDKInfoStacks = [NSHashTable weakObjectsHashTable];
    [gDKInfoStacks addObject:stack];

    // mask 向四周外扩栈的尺寸，覆盖缩放与上移后越出行 bounds 的内容。
    CGSize outset = stack.bounds.size;
    BOOL enabled = DKSmartCleanEnabled();
    BOOL collapseChanged = NO;
    for (UIView *row in stack.arrangedSubviews) {
        DKInfoRowKind kind = DKInfoKindOfRow(row);
        DKAdjustFade(row, DKInfoAlpha(row, kind), outset);
        if (DKInfoApplySmartRule(row, kind, enabled)) collapseChanged = YES;
    }
    if (collapseChanged) [stack setNeedsLayout];
    BOOL nativeScale = DKInfoScale(DKInfoRowNickname) == 1.0 && DKInfoScale(DKInfoRowDescription) == 1.0;
    DKAdjustStackRows(stack, DKStackEdgeLeft,
                      ^CGFloat(UIView *row) { return nativeScale ? 1.0 : DKInfoScale(DKInfoKindOfRow(row)); },
                      ^CGFloat(UIView *row) { return DKInfoRowContentBottom(row); });
    CGFloat shift = DKInfoEmptySearchFooter(stack) - DKInfoAppearanceOffset(stack);
    DKAdjustTransform(stack, CGAffineTransformMakeTranslation(0, shift));
}

void DKInfoAppearanceRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInfoAppearanceRefresh(); });
        return;
    }
    for (AWEElementStackView *stack in gDKInfoStacks.allObjects) {
        [stack setNeedsLayout];
        [stack layoutIfNeeded];
    }
}

#pragma mark - 诊断

static NSString *DKInfoKindText(DKInfoRowKind kind) {
    switch (kind) {
        case DKInfoRowNickname: return @"昵称";
        case DKInfoRowDescription: return @"文案";
        case DKInfoRowPublishInfo: return @"发布信息";
        default: return @"其他";
    }
}

NSString *DKInfoAppearanceStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"昵称透明度=%.0f%% 缩放=%ld%% · 文案透明度=%.0f%% 缩放=%ld%% · 发布信息透明度=接管时独立、原生时沿用文案组 · 上移=%ldpt\n",
        DKInfoAlpha(nil, DKInfoRowNickname) * 100.0, (long)DKAdjustValue(DKKeyNicknameScale),
        DKInfoAlpha(nil, DKInfoRowDescription) * 100.0, (long)DKAdjustValue(DKKeyDescriptionScale),
        (long)DKAdjustValue(DKKeyInfoOffset)];
    [out appendFormat:@"可见左侧栈=%lu\n", (unsigned long)gDKInfoStacks.allObjects.count];
    for (AWEElementStackView *stack in gDKInfoStacks.allObjects) {
        [out appendFormat:@"  %@ frame=%@ transform.ty=%.1f\n", NSStringFromClass(stack.class),
            NSStringFromCGRect(stack.frame), stack.transform.ty];
        for (UIView *row in stack.arrangedSubviews) {
            DKInfoRowKind kind = DKInfoKindOfRow(row);
            id element = DKInfoRowElement(row);
            CGAffineTransform t = row.transform;
            [out appendFormat:@"    [%@] %@ bounds=%@ hidden=%d 内容底=%.1f 缩放=%.3f tx=%.1f ty=%.1f 淡出=%.2f 透明度路径=%@\n",
                DKInfoKindText(kind), element ? NSStringFromClass([element class]) : @"-",
                NSStringFromCGSize(row.bounds.size), row.isHidden, DKInfoRowContentBottom(row),
                t.a, t.tx, t.ty, DKAdjustFadeFactor(row),
                kind == DKInfoRowPublishInfo
                    ? (DKPublishInfoOwnsTimestampElement(element) ? @"独立" : @"文案组") : @"-" ];
        }
    }
    return out;
}
