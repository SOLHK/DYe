#import "DKHDRTargets.h"
#import "DKGlassTabBar.h"
#import "DKInfoAppearance.h"
#import "DKInstagramStyle.h"
#import "DKInteractionIconRules.h"
#import "DKTopBarMotionController.h"
#import "DKTabBarPagePan.h"
#import "DKUtils.h"
#import <objc/runtime.h>
#import <objc/message.h>

static BOOL DKVisible(UIView *v) {
    return v && v.window && !v.hidden && v.alpha > 0.01 && !CGRectIsEmpty(v.bounds);
}

static void DKVectorGlyphs(UIView *v, CALayer *layer, DKHDRRole role, DKHDRVisitor visit, unsigned depth) {
    if (depth > 4 || !layer || layer.hidden || layer.opacity <= 0.01f) return;
    if ([layer isKindOfClass:CAShapeLayer.class]) visit(v, layer, role);
    for (CALayer *child in layer.sublayers) DKVectorGlyphs(v, child, role, visit, depth + 1);
}

static id DKReadObjectIvar(id owner, const char *ivarName) {
    if (!owner || !ivarName) return nil;
    Ivar ivar = class_getInstanceVariable([owner class], ivarName);
    if (!ivar) return nil;
    const char *enc = ivar_getTypeEncoding(ivar);
    if (!enc || enc[0] != '@') return nil;
    return object_getIvar(owner, ivar);
}

static BOOL DKViewIsListenDouyinControl(UIView *v, NSString *name) {
    if ([name isEqualToString:@"AWEPlayInteractionListenFeedView"]
        || [name containsString:@"ListenFeed"]) {
        return YES;
    }
    if ([v.accessibilityLabel isEqualToString:@"听抖音"]) return YES;
    for (UIView *sub in v.subviews) {
        if ([sub.accessibilityLabel isEqualToString:@"听抖音"]) return YES;
        if ([sub isKindOfClass:UILabel.class] && [((UILabel *)sub).text isEqualToString:@"听抖音"]) return YES;
    }
    return NO;
}

static void DKVisitListenDouyin(UIView *v, DKHDRVisitor visit, unsigned depth) {
    if (depth > 6 || !DKVisible(v)) return;
    if ([v isKindOfClass:UIVisualEffectView.class]) {
        DKVisitListenDouyin(((UIVisualEffectView *)v).contentView, visit, depth + 1);
        return;
    }
    if ([v isKindOfClass:UIImageView.class]) {
        visit(v, nil, DKHDRActions);
        return;
    }
    if ([v isKindOfClass:UILabel.class]) {
        visit(v, nil, DKHDRCounts);
        return;
    }
    DKVectorGlyphs(v, v.layer, DKHDRActions, visit, 0);
    for (UIView *sub in v.subviews) {
        DKVisitListenDouyin(sub, visit, depth + 1);
    }
}

static void DKVisitStoryProgress(UIView *v, DKHDRVisitor visit, unsigned depth) {
    if (depth > 5 || !DKVisible(v)) return;
    UIColor *bg = v.backgroundColor;
    if (bg && CGRectGetHeight(v.bounds) <= 8.0 && CGRectGetWidth(v.bounds) >= 2.0) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (DKHDRColorExtractRGBA(bg, &r, &g, &b, &a) && a >= 0.65 && MIN(r, MIN(g, b)) >= 0.85) {
            visit(v, v.layer, DKHDRProgress);
        }
    }
    for (UIView *sub in v.subviews) {
        DKVisitStoryProgress(sub, visit, depth + 1);
    }
}

static void DKVisitNativeTabBar(UIView *tabBar, DKHDRVisitor visit, unsigned depth) {
    if (depth > 6 || !DKVisible(tabBar)) return;
    if ([tabBar isKindOfClass:UILabel.class]) {
        UILabel *lbl = (UILabel *)tabBar;
        if (lbl.text.length > 0) visit(lbl, nil, DKHDRDockText);
        return;
    }
    if ([tabBar isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)tabBar;
        if (iv.image && CGRectGetWidth(iv.bounds) <= 64.0 && CGRectGetHeight(iv.bounds) <= 64.0) {
            visit(iv, nil, DKHDRDockIcons);
        }
        return;
    }
    for (UIView *sub in tabBar.subviews) {
        DKVisitNativeTabBar(sub, visit, depth + 1);
    }
}

// 原生按钮和自定义图标共用宿主的语义行。不要按屏幕位置或文字猜测控件。
static void DKVisitHUD(UIView *v, DKHDRRole role, DKHDRVisitor visit, unsigned depth) {
    if (depth > 18 || !DKVisible(v)) return;
    if ([v isKindOfClass:UIVisualEffectView.class]) {
        DKVisitHUD(((UIVisualEffectView *)v).contentView, role, visit, depth + 1);
        return;
    }
    if ([v respondsToSelector:@selector(dk_visitHDRControls:)]) {
        [(id<DKHDRElements>)v dk_visitHDRControls:visit];
        return;
    }
    NSString *name = NSStringFromClass(v.class);

    // 1. 「听抖音」控件优先识别（不落入 Music 唱片封面跳过逻辑）
    if (DKViewIsListenDouyinControl(v, name)) {
        DKVisitListenDouyin(v, visit, 0);
        return;
    }

    // 2. 明确保护的全彩媒体视图（音乐封面唱片、贴纸、角标、业务标签），避免人像/封面过曝失真。
    if ([name containsString:@"Music"]) {
        DKHDRRecordUnsupportedControl(@"音乐封面唱片", @"全彩专辑封面为避免色彩过曝失真保持SDR");
        return;
    }
    if ([name containsString:@"Badge"] || [name containsString:@"TagView"] || [name containsString:@"Sticker"]) return;

    // 3. 作者头像容器：不跳过整个容器（保留其中的原生「+ 关注」按钮），仅跳过全彩头像图片视图并记录原因。
    if ([name containsString:@"Avatar"]) {
        if ([v isKindOfClass:UIImageView.class]) {
            DKHDRRecordUnsupportedControl(@"作者头像照片", @"全彩人像头像为避免过曝失真保持SDR");
            return;
        }
        for (UIView *child in v.subviews) {
            if ([child isKindOfClass:UIImageView.class]) {
                DKHDRRecordUnsupportedControl(@"作者头像照片", @"全彩人像头像为避免过曝失真保持SDR");
                continue;
            }
            DKVisitHUD(child, role, visit, depth + 1);
        }
        return;
    }

    // 4. 顶栏语义入口
    if ([name isEqualToString:@"AWEHPTopTabItemTextContentView"] || [name isEqualToString:@"AWEHPTopTabItemImageContentView"]
        || [name isEqualToString:@"AWEHPTopBarCTAItemView"] || [name isEqualToString:@"AWELeftSideBarEntranceView"]
        || [name isEqualToString:@"AWEMultiTabNavigationArrowView"] || [name isEqualToString:@"AWEHPDiscoverFeedEntranceView"]
        || [name isEqualToString:@"AWEHPSearchBubbleEntranceView"] || [name isEqualToString:@"AWEFeedMultiTabSelectedContainerView"]) {
        role = DKHDRTop;
    }

    // 5. 图文/多段视频进度条
    if ([name isEqualToString:@"AWEStoryProgressContainerView"]) {
        DKVisitStoryProgress(v, visit, 0);
        return;
    }

    // 6. 视频主进度条（涵盖 _sliderLeftLayer 与回退 view 轨道）
    if ([name isEqualToString:@"AWEFeedProgressSlider"] || [name containsString:@"ProgressSlider"]) {
        BOOL found = NO;
        static const char *const kLayerIvars[] = { "_sliderLeftLayer", "_leftLayer", "_playedLayer", "_minimumTrackLayer" };
        for (size_t i = 0; i < sizeof(kLayerIvars) / sizeof(kLayerIvars[0]); i++) {
            CALayer *layer = DKReadObjectIvar(v, kLayerIvars[i]);
            if ([layer isKindOfClass:CALayer.class] && layer.superlayer) {
                visit(v, layer, DKHDRProgress);
                found = YES;
                break;
            }
        }
        if (!found) {
            static const char *const kViewIvars[] = { "_sliderLeftView", "_leftView", "_playedView", "_minimumTrackView" };
            for (size_t i = 0; i < sizeof(kViewIvars) / sizeof(kViewIvars[0]); i++) {
                UIView *trackView = DKReadObjectIvar(v, kViewIvars[i]);
                if ([trackView isKindOfClass:UIView.class] && trackView.superview && !trackView.hidden) {
                    visit(trackView, trackView.layer, DKHDRProgress);
                    found = YES;
                    break;
                }
            }
        }
        return;
    }

    // 7. 原生元素语义容器
    if ([name isEqualToString:@"AWEBaseElementView"]) {
        id element = DKInfoRowElement(v);
        NSString *type = NSStringFromClass([element class]);
        if ([type containsString:@"LikeElement"] || [type containsString:@"CommentElement"] ||
            [type containsString:@"FavoriteElement"] || [type containsString:@"ShareElement"] ||
            [type containsString:@"DiggElement"] || [type containsString:@"Listen"]) role = DKHDRActions;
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
        DKVectorGlyphs(v, v.layer, DKHDRActions, visit, 0);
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
    for (UIView *child in v.subviews) DKVisitHUD(child, role, visit, depth + 1);
}

void DKHDRCollectTargets(UIViewController *page, DKHDRVisitor visit) {
    UIView *pageView = page.viewIfLoaded;
    UIWindow *window = pageView.window;
    DKVisitHUD(pageView, DKHDRCount, visit, 0);

    // 1. 顶栏（覆盖原生顶栏、悬浮液态玻璃顶栏与 Instagram 顶栏）
    NSHashTable<UIView *> *visitedTops = [NSHashTable weakObjectsHashTable];
    UIView *knownTops[2] = { DKTopBarMotionContainerCurrent(), DKInstagramTopBarContainerCurrent() };
    for (size_t i = 0; i < 2; i++) {
        UIView *top = knownTops[i];
        if (top && window && top.window == window && DKVisible(top) && ![visitedTops containsObject:top]) {
            [visitedTops addObject:top];
            DKVisitHUD(top, DKHDRTop, visit, 0);
        }
    }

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

    // 2. 底栏（覆盖 Instagram 底栏、悬浮玻璃底栏与抖音原生底栏，严格仅操作非运动颜色/图像属性）
    if (window) {
        if (DKInstagramBottomDockActive()) {
            UIView *insDock = DKInstagramDockViewCurrent();
            if (insDock && insDock.window == window && DKVisible(insDock)
                && [insDock respondsToSelector:@selector(dk_visitHDRControls:)]) {
                [(id<DKHDRElements>)insDock dk_visitHDRControls:visit];
                DKHDRRecordUnsupportedControl(@"液态玻璃透镜背板(_UILiquidLensView)", @"系统UIGlassEffect/CAPortalLayer背景合成由UIKit控制，仅对前景图标/文字/角标数字启用HDR");
            }
        } else if (DKGlassTabBarActive()) {
            DKGlassTabBarVisitHDRControls(visit);
            DKHDRRecordUnsupportedControl(@"液态玻璃透镜背板(_UILiquidLensView)", @"系统UIGlassEffect/CAPortalLayer背景合成由UIKit控制，仅对前景图标/文字/角标数字启用HDR");
        } else {
            UITabBarController *tbc = DKTabBarControllerForView(pageView);
            UIView *aweBar = nil;
            if (tbc) {
                @try { aweBar = [tbc valueForKey:@"awe_tabBar"]; } @catch (__unused NSException *e) {}
            }
            if ([aweBar isKindOfClass:UIView.class] && aweBar.window == window && DKVisible(aweBar)) {
                DKVisitNativeTabBar(aweBar, visit, 0);
            }
        }
    }
}
