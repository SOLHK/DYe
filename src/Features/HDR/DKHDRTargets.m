#import "DKHDRTargets.h"
#import "DKInfoAppearance.h"
#import "DKInstagramStyle.h"
#import "DKInteractionIconRules.h"
#import "DKTopBarMotionController.h"
#import <objc/runtime.h>
#import <objc/message.h>

static BOOL DKVisible(UIView *v) {
    return v.window && !v.hidden && v.alpha > 0.01 && !CGRectIsEmpty(v.bounds);
}

static void DKVectorGlyphs(UIView *v, CALayer *layer, DKHDRVisitor visit, unsigned depth) {
    if (depth > 4 || layer.hidden || layer.opacity <= 0.01) return;
    if ([layer isKindOfClass:CAShapeLayer.class]) visit(v, layer, DKHDRActions);
    for (CALayer *child in layer.sublayers) DKVectorGlyphs(v, child, visit, depth+1);
}

static id DKReadObjectIvar(id owner, const char *ivarName) {
    if (!owner || !ivarName) return nil;
    Ivar ivar = class_getInstanceVariable([owner class], ivarName);
    if (!ivar) return nil;
    const char *enc = ivar_getTypeEncoding(ivar);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(owner, ivar);
}

// 原生按钮和自定义图标共用宿主的语义行。不要按屏幕位置或文字猜测控件。
static void DKVisitHUD(UIView *v, DKHDRRole role, DKHDRVisitor visit, unsigned depth) {
    if (depth > 18 || !DKVisible(v)) return;
    if ([v isKindOfClass:UIVisualEffectView.class]) {
        DKVisitHUD(((UIVisualEffectView *)v).contentView, role, visit, depth+1);
        return;
    }
    if ([v respondsToSelector:@selector(dk_visitHDRControls:)]) {
        [(id<DKHDRElements>)v dk_visitHDRControls:visit];
        return;
    }
    NSString *name = NSStringFromClass(v.class);
    if ([name containsString:@"Badge"] || [name containsString:@"Avatar"] || [name containsString:@"Music"]
        || [name containsString:@"TagView"] || [name containsString:@"Sticker"]) return;
    if ([name isEqualToString:@"AWEHPTopTabItemTextContentView"] || [name isEqualToString:@"AWEHPTopTabItemImageContentView"]
        || [name isEqualToString:@"AWEHPTopBarCTAItemView"] || [name isEqualToString:@"AWELeftSideBarEntranceView"]
        || [name isEqualToString:@"AWEMultiTabNavigationArrowView"] || [name isEqualToString:@"AWEHPDiscoverFeedEntranceView"]
        || [name isEqualToString:@"AWEHPSearchBubbleEntranceView"] || [name isEqualToString:@"AWEFeedMultiTabSelectedContainerView"])
        role = DKHDRTop;
    if ([name isEqualToString:@"AWEFeedProgressSlider"] || [name containsString:@"ProgressSlider"]) {
        static const char *const kLayerIvars[] = { "_sliderLeftLayer", "_leftLayer", "_playedLayer", "_minimumTrackLayer" };
        for (size_t i = 0; i < sizeof(kLayerIvars) / sizeof(kLayerIvars[0]); i++) {
            CALayer *layer = DKReadObjectIvar(v, kLayerIvars[i]);
            if ([layer isKindOfClass:CALayer.class] && layer.superlayer) {
                visit(v, layer, DKHDRProgress);
                return;
            }
        }
        static const char *const kViewIvars[] = { "_sliderLeftView", "_leftView", "_playedView", "_minimumTrackView" };
        for (size_t i = 0; i < sizeof(kViewIvars) / sizeof(kViewIvars[0]); i++) {
            UIView *trackView = DKReadObjectIvar(v, kViewIvars[i]);
            if ([trackView isKindOfClass:UIView.class] && trackView.superview && !trackView.hidden) {
                visit(trackView, trackView.layer, DKHDRProgress);
                return;
            }
        }
        return;
    }
    if ([name isEqualToString:@"AWEBaseElementView"]) {
        id element = DKInfoRowElement(v);
        NSString *type = NSStringFromClass([element class]);
        if ([type containsString:@"LikeElement"] || [type containsString:@"CommentElement"] ||
            [type containsString:@"FavoriteElement"] || [type containsString:@"ShareElement"] ||
            [type containsString:@"DiggElement"]) role = DKHDRActions;
        else if ([type containsString:@"FollowElement"]) role = DKHDRFollow;
        else {
            Protocol *author = NSProtocolFromString(@"AWEPlayInteractionAuthorElementProtocol");
            Protocol *caption = NSProtocolFromString(@"AWEPlayInteractionDescriptionElementProtocol");
            if ((author && [element conformsToProtocol:author]) || (caption && [element conformsToProtocol:caption])
                || [type containsString:@"AuthorElement"] || [type containsString:@"DescriptionElement"])
                role = DKHDRInfo;
        }
    }
    if ([name isEqualToString:@"AWEPlayInteractionDescriptionLabel"]) role = DKHDRInfo;
    if ([name isEqualToString:@"AWEPlayInteractionFollowPromptView"] || [name containsString:@"FollowButton"])
        role = DKHDRFollow;
    if ([v isKindOfClass:NSClassFromString(@"AWEFeedVideoButton")]) {
        if (role != DKHDRActions) {
            SEL sel = @selector(imageNameString);
            NSString *image = [v respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(v, sel) : nil;
            if (DKInteractionIconSlotForName(image) == DKInteractionIconUnknown) return;
        }
        role = DKHDRActions;
    }
    if (role == DKHDRActions && [name isEqualToString:@"DKNaloiaIconView"]) {
        DKVectorGlyphs(v, v.layer, visit, 0);
        return;
    }
    if (role == DKHDRTop && ([name containsString:@"Background"] || [name containsString:@"Indicator"]
                              || [name containsString:@"Lottie"] || [name containsString:@"Gradient"])) return;
    if ([v isKindOfClass:UIImageView.class]) {
        if (role == DKHDRActions || role == DKHDRTop) visit(v, nil, role);
        return;
    }
    if (role == DKHDRInfo && [v isKindOfClass:UIButton.class] && [[(UIButton *)v currentTitle] isEqual:@"关注"])
        role = DKHDRFollow;
    if (role != DKHDRCount && [v isKindOfClass:UIButton.class] && [(UIButton *)v currentTitle].length
        && role != DKHDRActions) {
        visit(v, nil, role);
        return;
    }
    if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:NSClassFromString(@"YYLabel")]) {
        if (role != DKHDRCount) visit(v, nil, role == DKHDRActions ? DKHDRCounts : role);
        return;
    }
    for (UIView *child in v.subviews) DKVisitHUD(child, role, visit, depth+1);
}

void DKHDRCollectTargets(UIViewController *page, DKHDRVisitor visit) {
    UIView *pageView = page.viewIfLoaded;
    UIWindow *window = pageView.window;
    DKVisitHUD(pageView, DKHDRCount, visit, 0);

    NSHashTable<UIView *> *visitedTops = [NSHashTable weakObjectsHashTable];
    // 直接采纳当前同窗口挂载的顶栏容器（涵盖原生顶栏、液态玻璃顶栏和 Instagram 顶栏）。
    UIView *knownTops[2] = { DKTopBarMotionContainerCurrent(), DKInstagramTopBarContainerCurrent() };
    for (size_t i = 0; i < 2; i++) {
        UIView *top = knownTops[i];
        if (top && window && top.window == window && DKVisible(top) && ![visitedTops containsObject:top]) {
            [visitedTops addObject:top];
            DKVisitHUD(top, DKHDRTop, visit, 0);
        }
    }

    // 只查当前页面祖先的直接顶栏，避免选到预加载的另一个 feed、状态栏或 Dock。
    for (UIViewController *p = page.parentViewController; p; p = p.parentViewController) {
        if ([p isKindOfClass:UINavigationController.class] || [p isKindOfClass:UITabBarController.class]) break;
        for (UIView *v in p.viewIfLoaded.subviews) {
            if (!DKVisible(v) || [visitedTops containsObject:v]) continue;
            if ([v isKindOfClass:NSClassFromString(@"AWEFeedTopBarContainer")] ||
                [v respondsToSelector:@selector(dk_visitHDRControls:)]) {
                [visitedTops addObject:v];
                DKVisitHUD(v, DKHDRCount, visit, 0);
            }
        }
    }
}
