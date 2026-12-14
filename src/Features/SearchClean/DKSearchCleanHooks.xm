// 搜索中间页：区块配置来源、整块榜单与语音入口。
#import "DKSearchClean.h"
#import "DKGlassFlexView.h"
#import "DKInteractionAnimations.h"
#import "DKGlassGuard.h"
#import "DKKeys.h"
#import "DKUtils.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static UIColor *DKSearchUnifiedDarkColor(void) {
    return [UIColor colorWithRed:(22.0 / 255.0) green:(24.0 / 255.0) blue:(35.0 / 255.0) alpha:1.0];
}

static BOOL DKSearchResolveColorLuminance(UIColor *color, UITraitCollection *traits, CGFloat *alphaOut, CGFloat *lumOut) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (alphaOut) *alphaOut = a;
        if (lumOut) *lumOut = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        return YES;
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        if (alphaOut) *alphaOut = a;
        if (lumOut) *lumOut = w;
        return YES;
    }
    return NO;
}

static BOOL DKSearchColorIsOpaqueDark(UIColor *color, UITraitCollection *traits) {
    CGFloat a = 0, lum = 1.0;
    if (!DKSearchResolveColorLuminance(color, traits, &a, &lum)) return NO;
    return a >= 0.85 && lum < 0.24;
}

static BOOL DKSearchColorIsOpaqueLight(UIColor *color, UITraitCollection *traits) {
    CGFloat a = 0, lum = 0.0;
    if (!DKSearchResolveColorLuminance(color, traits, &a, &lum)) return NO;
    return a >= 0.85 && lum > 0.62;
}

static BOOL DKSearchDouyinGlobalThemeIsDark(void) {
    @try {
        Class cls = NSClassFromString(@"AWEUIThemeManager");
        if (!cls) return NO;
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if ([cls respondsToSelector:sharedSel]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, sharedSel);
            SEL lightSel = NSSelectorFromString(@"isLightTheme");
            if (mgr && [mgr respondsToSelector:lightSel]) {
                return !((BOOL (*)(id, SEL))objc_msgSend)(mgr, lightSel);
            }
        }
        SEL clsLightSel = NSSelectorFromString(@"isLightTheme");
        if ([cls respondsToSelector:clsLightSel]) {
            return !((BOOL (*)(id, SEL))objc_msgSend)(cls, clsLightSel);
        }
    } @catch (__unused NSException *e) {}
    return NO;
}

static id DKSearchObjProperty(id obj, NSString *selName);

static UIViewController *DKSearchOwningSearchVC(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            NSString *cls = NSStringFromClass(r.class);
            if ([cls isEqualToString:@"AWESearchViewController"]) {
                return (UIViewController *)r;
            }
        }
    }
    return nil;
}

// 抖音把 UIWindow.overrideUserInterfaceStyle 钉死在浅色，应用内暗黑模式与个人主页搜索均通过自身深色背景渲染，
// 不能仅凭 view.traitCollection.userInterfaceStyle 判断，必须结合宿主实际深色底板与 AWEUIThemeManager 综合识别。
static BOOL DKSearchIsDarkAppearanceForVC(UIViewController *vc, UIView *view) {
    UIView *root = vc.viewIfLoaded ?: view;
    UITraitCollection *traits = root.traitCollection ?: view.traitCollection;
    if (root && DKSearchColorIsOpaqueLight(root.backgroundColor, traits)) return NO;
    if (root && DKSearchColorIsOpaqueDark(root.backgroundColor, traits)) return YES;
    for (UIView *anc = view; anc; anc = anc.superview) {
        if (DKSearchColorIsOpaqueLight(anc.backgroundColor, traits)) return NO;
        if (DKSearchColorIsOpaqueDark(anc.backgroundColor, traits)) return YES;
        if (anc == root) break;
    }
    if (vc) {
        for (NSString *prop in @[ @"searchMiddleViewController", @"searchResultViewController", @"searchSugViewController" ]) {
            UIViewController *child = DKSearchObjProperty(vc, prop);
            if ([child isKindOfClass:UIViewController.class] && child.isViewLoaded) {
                UIView *cv = child.view;
                if (DKSearchColorIsOpaqueLight(cv.backgroundColor, cv.traitCollection)) return NO;
                if (DKSearchColorIsOpaqueDark(cv.backgroundColor, cv.traitCollection)) return YES;
            }
        }
    }
    if (traits && traits.userInterfaceStyle == UIUserInterfaceStyleDark) return YES;
    return DKSearchDouyinGlobalThemeIsDark();
}

static BOOL DKSearchIsDarkAppearance(UIView *view) {
    if (!view) return NO;
    return DKSearchIsDarkAppearanceForVC(DKSearchOwningSearchVC(view), view);
}

static UIColor *DKSearchResolveTargetDarkColor(UIViewController *vc, UIView *fallbackRoot) {
    if (vc) {
        for (NSString *prop in @[ @"searchMiddleViewController", @"searchResultViewController", @"searchSugViewController" ]) {
            UIViewController *child = DKSearchObjProperty(vc, prop);
            if (![child isKindOfClass:UIViewController.class] || !child.isViewLoaded) continue;
            UIView *cv = child.view;
            if (!cv || cv.isHidden || cv.alpha < 0.05) continue;
            if (DKSearchColorIsOpaqueDark(cv.backgroundColor, cv.traitCollection)) {
                return [cv.backgroundColor resolvedColorWithTraitCollection:cv.traitCollection] ?: cv.backgroundColor;
            }
        }
        for (UIViewController *child in vc.childViewControllers) {
            if (!child.isViewLoaded) continue;
            UIView *cv = child.view;
            if (!cv || cv.isHidden || cv.alpha < 0.05) continue;
            if (DKSearchColorIsOpaqueDark(cv.backgroundColor, cv.traitCollection)) {
                return [cv.backgroundColor resolvedColorWithTraitCollection:cv.traitCollection] ?: cv.backgroundColor;
            }
        }
    }
    if (fallbackRoot) {
        for (UIView *sub in fallbackRoot.subviews) {
            if (sub.isHidden || sub.alpha < 0.05 || CGRectGetMinY(sub.frame) < 60.0 || CGRectGetHeight(sub.frame) < 200.0) continue;
            if (DKSearchColorIsOpaqueDark(sub.backgroundColor, sub.traitCollection)) {
                return [sub.backgroundColor resolvedColorWithTraitCollection:sub.traitCollection] ?: sub.backgroundColor;
            }
        }
    }
    return DKSearchUnifiedDarkColor();
}

static void DKSearchUnifyDarkSubtree(UIView *node, UIColor *unified, CGFloat pageWidth, NSUInteger depth) {
    if (!node || depth > 5 || !unified) return;
    if ([node isKindOfClass:DKGlassFlexView.class]
        || [node isKindOfClass:UITextField.class]
        || [node isKindOfClass:UITextView.class]
        || [node isKindOfClass:UIControl.class]) {
        return;
    }
    NSString *cls = NSStringFromClass(node.class);
    if ([cls containsString:@"VoiceSearch"] || [cls containsString:@"SearchBar"]) {
        return;
    }
    // 仅统一顶栏与全宽暗色背景容器，绝不覆盖圆角胶囊、搜索输入框底板或功能卡片。
    BOOL isFullWidthSurface = (pageWidth <= 0.0 || CGRectGetWidth(node.bounds) >= pageWidth * 0.92);
    if (isFullWidthSurface && node.layer.cornerRadius < 4.0
        && DKSearchColorIsOpaqueDark(node.backgroundColor, node.traitCollection)) {
        if (![node.backgroundColor isEqual:unified]) {
            node.backgroundColor = unified;
        }
    }
    for (UIView *sub in node.subviews) {
        DKSearchUnifyDarkSubtree(sub, unified, pageWidth, depth + 1);
    }
}

static void DKSearchUnifyDarkHeaderForVC(UIViewController *vc) {
    UIView *root = vc.viewIfLoaded;
    if (!root || !DKSearchIsDarkAppearanceForVC(vc, root)) return;
    UIColor *unified = DKSearchResolveTargetDarkColor(vc, root);
    CGFloat pageW = CGRectGetWidth(root.bounds);
    if (![root.backgroundColor isEqual:unified] && !DKSearchColorIsOpaqueLight(root.backgroundColor, root.traitCollection)) {
        root.backgroundColor = unified;
    }
    for (NSString *prop in @[ @"searchBarContainerView", @"topEcomBgView", @"hiverView", @"panbackBlankView" ]) {
        UIView *v = DKSearchObjProperty(vc, prop);
        if ([v isKindOfClass:UIView.class] && DKSearchColorIsOpaqueDark(v.backgroundColor, v.traitCollection)) {
            if (![v.backgroundColor isEqual:unified]) v.backgroundColor = unified;
        }
    }
    DKSearchUnifyDarkSubtree(root, unified, pageW, 0);
}

static void DKSearchUnifyDarkHeaderInView(UIView *root, NSUInteger depth) {
    if (!root || depth > 5) return;
    UIViewController *ownerVC = DKSearchOwningSearchVC(root);
    if (ownerVC) {
        DKSearchUnifyDarkHeaderForVC(ownerVC);
        return;
    }
    if (!DKSearchIsDarkAppearance(root)) return;
    UIColor *unified = DKSearchResolveTargetDarkColor(nil, root);
    DKSearchUnifyDarkSubtree(root, unified, CGRectGetWidth(root.bounds), depth);
}

#pragma mark - 搜索页左上角返回按钮 (<) 与顶部搜索框胶囊 液态玻璃 / 模糊玻璃

static NSHashTable<UIViewController *> *gDKSearchGlassVCs = nil;
static NSHashTable<UIView *> *gDKSearchGlassBars = nil;

static char kDKSearchBackGlassViewKey;
static char kDKSearchCapsuleGlassViewKey;
static char kDKSearchGlassRimLayerKey;
static char kDKSearchGlassModeSigKey;
static char kDKSearchSavedBgColorKey;
static char kDKSearchSavedHiddenKey;
static char kDKSearchSavedAlphaKey;
static char kDKSearchSavedShiftXKey;
static char kDKSearchBgStrippedFlagKey;

static NSInteger DKSearchCurrentGlassMode(void) {
    if (!DKGlassOSAvailable()) return 0;
    NSInteger mode = DKPrefInteger(DKKeySearchBarGlassStyle);
    return (mode >= 1 && mode <= 2) ? mode : 0;
}

static id DKSearchObjProperty(id obj, NSString *selName) {
    if (!obj || !selName.length) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static void DKSearchConfigureGlassView(DKGlassFlexView *glass, UIView *source, CGRect frame,
                                       NSInteger mode, BOOL dark) {
    if (!glass) return;
    glass.flexSourceView = source;
    glass.userInteractionEnabled = NO;
    glass.hidden = NO;
    if (!CGRectEqualToRect(glass.frame, frame)) {
        glass.frame = frame;
    }
    CGFloat radius = MIN(CGRectGetWidth(frame), CGRectGetHeight(frame)) * 0.5;
    BOOL hasNativeGlass = NO;
    if (@available(iOS 26.0, *)) {
        hasNativeGlass = (NSClassFromString(@"UIGlassEffect") != nil);
    }
    NSString *sig = [NSString stringWithFormat:@"%ld|%d|%d", (long)mode, dark ? 1 : 0, hasNativeGlass ? 1 : 0];
    if (![objc_getAssociatedObject(glass, &kDKSearchGlassModeSigKey) isEqualToString:sig] || !glass.effect) {
        objc_setAssociatedObject(glass, &kDKSearchGlassModeSigKey, sig, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (@available(iOS 26.0, *)) {
            if (hasNativeGlass) {
                BOOL isLiquidClear = (mode == 1);
                UIGlassEffect *effect = [UIGlassEffect effectWithStyle:isLiquidClear
                    ? UIGlassEffectStyleClear : UIGlassEffectStyleRegular];
                if (isLiquidClear) {
                    effect.tintColor = dark
                        ? [UIColor colorWithRed:18.0 / 255.0 green:20.0 / 255.0 blue:30.0 / 255.0 alpha:0.34]
                        : nil;
                } else {
                    effect.tintColor = nil;
                }
                // 强制下发实际暗黑/浅色 trait，防止抖音钉死浅色 window 导致暗黑搜索页出现灰白浅色玻璃胶囊。
                glass.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                effect.interactive = YES;
                glass.effect = effect;
                glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
            }
        }
        if (!hasNativeGlass) {
            UIBlurEffectStyle blur = (mode == 1)
                ? (dark ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemUltraThinMaterialLight)
                : (dark ? UIBlurEffectStyleSystemChromeMaterialDark : UIBlurEffectStyleSystemChromeMaterialLight);
            glass.effect = [UIBlurEffect effectWithStyle:blur];
            glass.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
        }
    }
    if (!hasNativeGlass) {
        glass.layer.cornerRadius = radius;
        glass.layer.masksToBounds = YES;
    }

    CAShapeLayer *rim = objc_getAssociatedObject(glass, &kDKSearchGlassRimLayerKey);
    if (!rim) {
        rim = [CAShapeLayer layer];
        rim.fillColor = UIColor.clearColor.CGColor;
        rim.lineWidth = 0.6;
        [glass.layer addSublayer:rim];
        objc_setAssociatedObject(glass, &kDKSearchGlassRimLayerKey, rim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    rim.frame = glass.bounds;
    CGRect inset = CGRectInset(glass.bounds, 0.3, 0.3);
    CGFloat ir = MAX(0.0, MIN(CGRectGetWidth(inset), CGRectGetHeight(inset)) * 0.5);
    rim.path = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:ir].CGPath;
    CGFloat rimAlpha = (mode == 1) ? (dark ? 0.22 : 0.30) : (dark ? 0.16 : 0.12);
    rim.strokeColor = [UIColor colorWithWhite:(dark ? 1.0 : (mode == 1 ? 1.0 : 0.0)) alpha:rimAlpha].CGColor;
}

static void DKSearchSetOpaqueFillSuppressed(UIView *view, BOOL suppress, BOOL hideCompletely) {
    if (!view) return;
    BOOL applied = [objc_getAssociatedObject(view, &kDKSearchBgStrippedFlagKey) boolValue];
    if (suppress) {
        if (!applied) {
            objc_setAssociatedObject(view, &kDKSearchSavedBgColorKey, view.backgroundColor ?: NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKSearchSavedHiddenKey, @(view.isHidden),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKSearchSavedAlphaKey, @(view.alpha),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kDKSearchBgStrippedFlagKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (view.backgroundColor && CGColorGetAlpha(view.backgroundColor.CGColor) > 0.005) {
            view.backgroundColor = UIColor.clearColor;
        }
        if (hideCompletely) {
            if (view.alpha != 0.0) view.alpha = 0.0;
        }
    } else if (applied) {
        id origBg = objc_getAssociatedObject(view, &kDKSearchSavedBgColorKey);
        NSNumber *origAlpha = objc_getAssociatedObject(view, &kDKSearchSavedAlphaKey);
        view.backgroundColor = [origBg isKindOfClass:UIColor.class] ? (UIColor *)origBg : nil;
        if (hideCompletely && origAlpha) view.alpha = origAlpha.doubleValue;
        objc_setAssociatedObject(view, &kDKSearchSavedBgColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchSavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchBgStrippedFlagKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void DKSearchSyncBarInternalBackgrounds(UIView *searchBar, BOOL glassActive, NSUInteger depth) {
    if (!searchBar || depth > 5) return;
    if ([searchBar isKindOfClass:DKGlassFlexView.class]) return;
    NSString *cls = NSStringFromClass(searchBar.class);
    BOOL isNativeBarBg = [cls containsString:@"UISearchBarBackground"]
        || [cls containsString:@"_UITextFieldImageBackgroundView"]
        || [cls containsString:@"_UISearchBarFieldEditorBackground"];
    if (isNativeBarBg) {
        DKSearchSetOpaqueFillSuppressed(searchBar, glassActive, YES);
        return;
    }
    if (depth == 0 || [searchBar isKindOfClass:UITextField.class] || [cls containsString:@"SearchContainerView"]) {
        DKSearchSetOpaqueFillSuppressed(searchBar, glassActive, NO);
    }
    for (UIView *sub in searchBar.subviews) {
        DKSearchSyncBarInternalBackgrounds(sub, glassActive, depth + 1);
    }
}

static UIImageView *DKSearchFindButtonIcon(UIView *btn) {
    if (!btn) return nil;
    for (UIView *sub in btn.subviews) {
        if ([sub isKindOfClass:UIImageView.class] && !sub.isHidden
            && CGRectGetWidth(sub.bounds) >= 10.0 && CGRectGetHeight(sub.bounds) >= 10.0) {
            return (UIImageView *)sub;
        }
    }
    return nil;
}

static UIView *DKSearchFindSiblingBackButton(UIView *host, UIView *searchBar) {
    if (!host || !searchBar) return nil;
    CGRect barInHost = [searchBar.superview convertRect:searchBar.frame toView:host];
    for (UIView *sub in host.subviews) {
        if (sub == searchBar || sub.isHidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:UIControl.class]) {
            CGRect f = sub.frame;
            if (CGRectGetMinX(f) < 36.0 && CGRectGetMaxX(f) <= CGRectGetMinX(barInHost) + 12.0
                && fabs(CGRectGetMidY(f) - CGRectGetMidY(barInHost)) <= 16.0
                && CGRectGetWidth(f) >= 16.0 && CGRectGetWidth(f) <= 56.0) {
                return sub;
            }
        }
    }
    return nil;
}

static void DKSearchApplyGlassPair(NSObject *ownerKeyObj, UIView *host,
                                   UIView *returnBtn, UIView *searchBar,
                                   UIView *fakeBkg, UIView *searchBtn) {
    if (!ownerKeyObj || !host || !searchBar || !searchBar.superview) return;
    NSInteger mode = DKSearchCurrentGlassMode();
    BOOL active = (mode == 1 || mode == 2);
    BOOL dark = !DKAppearanceFollowsDouyin()
        ? (DKPluginInterfaceStyle(host) == UIUserInterfaceStyleDark)
        : DKSearchIsDarkAppearance(host);

    DKGlassFlexView *backGlass = objc_getAssociatedObject(ownerKeyObj, &kDKSearchBackGlassViewKey);
    DKGlassFlexView *capGlass = objc_getAssociatedObject(ownerKeyObj, &kDKSearchCapsuleGlassViewKey);

    UIView *integratedShadow = DKSearchObjProperty(searchBar, @"integratedInputShadowView");
    UIView *bgImgView = DKSearchObjProperty(searchBar, @"backgroundImageView");

    if (!active) {
        if (backGlass) backGlass.hidden = YES;
        if (capGlass) capGlass.hidden = YES;
        DKSearchSyncBarInternalBackgrounds(searchBar, NO, 0);
        DKSearchSetOpaqueFillSuppressed(fakeBkg, NO, NO);
        DKSearchSetOpaqueFillSuppressed(integratedShadow, NO, YES);
        DKSearchSetOpaqueFillSuppressed(bgImgView, NO, YES);
        if (returnBtn && objc_getAssociatedObject(returnBtn, &kDKSearchSavedShiftXKey)) {
            returnBtn.transform = CGAffineTransformIdentity;
            objc_setAssociatedObject(returnBtn, &kDKSearchSavedShiftXKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    DKSearchSyncBarInternalBackgrounds(searchBar, YES, 0);
    DKSearchSetOpaqueFillSuppressed(integratedShadow, YES, YES);
    DKSearchSetOpaqueFillSuppressed(bgImgView, YES, YES);

    CGRect barFrame = [searchBar.superview convertRect:searchBar.frame toView:host];
    CGRect capFrame = barFrame;
    if (fakeBkg && fakeBkg.superview && !fakeBkg.isHidden && fakeBkg.alpha > 0.01
        && CGRectGetWidth(fakeBkg.bounds) >= CGRectGetWidth(barFrame) * 0.9) {
        capFrame = [fakeBkg.superview convertRect:fakeBkg.frame toView:host];
        DKSearchSetOpaqueFillSuppressed(fakeBkg, YES, NO);
    } else if (searchBtn && searchBtn.superview && !searchBtn.isHidden && searchBtn.alpha > 0.01) {
        // 若右侧「| 搜索」与搜索框同属一体化胶囊（中间有竖线或紧邻），检查外层是否已有灰色圆角壳
        UIView *parent = searchBar.superview;
        if (parent && parent != host && parent.layer.cornerRadius >= 6.0 && CGRectGetWidth(parent.bounds) > CGRectGetWidth(barFrame)) {
            capFrame = [parent.superview convertRect:parent.frame toView:host];
            DKSearchSetOpaqueFillSuppressed(parent, YES, NO);
        }
    }

    if (CGRectGetWidth(capFrame) <= 40.0 || CGRectGetHeight(capFrame) <= 18.0) {
        [CATransaction commit];
        return;
    }

    CGFloat minCapLeft = CGRectGetMinX(capFrame);
    if (returnBtn && returnBtn.superview && !returnBtn.isHidden && returnBtn.alpha > 0.01) {
        CGRect origBtnInHost = [returnBtn.superview convertRect:CGRectApplyAffineTransform(returnBtn.bounds, CGAffineTransformIdentity)
                                                         toView:host];
        // 使用 identity 基准中心计算圆钮位置，避免 layoutSubviews 重入累加偏移
        CGAffineTransform savedT = returnBtn.transform;
        if (!CGAffineTransformIsIdentity(savedT)) returnBtn.transform = CGAffineTransformIdentity;
        origBtnInHost = [returnBtn.superview convertRect:returnBtn.frame toView:host];
        UIImageView *icon = DKSearchFindButtonIcon(returnBtn);
        CGRect iconInHost = icon ? [icon.superview convertRect:icon.frame toView:host] : origBtnInHost;
        returnBtn.transform = savedT;

        CGFloat circleSide = MIN(38.0, MAX(34.0, CGRectGetHeight(capFrame)));
        CGFloat circleLeft = MAX(10.0, MIN(14.0, CGRectGetMinX(origBtnInHost) - 4.0));
        CGFloat circleMidX = circleLeft + circleSide * 0.5;
        CGFloat circleMidY = CGRectGetMidY(capFrame);
        CGRect backCircleFrame = CGRectMake(circleLeft, circleMidY - circleSide * 0.5, circleSide, circleSide);

        // 将 `<` 图标精确平移对齐到液态玻璃圆心，视觉严丝合缝居中
        CGFloat dx = circleMidX - CGRectGetMidX(iconInHost);
        if (fabs(dx) > 0.25 && fabs(dx) < 16.0) {
            CGAffineTransform wantT = CGAffineTransformMakeTranslation(dx, 0.0);
            if (!CGAffineTransformEqualToTransform(returnBtn.transform, wantT)) {
                returnBtn.transform = wantT;
            }
            objc_setAssociatedObject(returnBtn, &kDKSearchSavedShiftXKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (objc_getAssociatedObject(returnBtn, &kDKSearchSavedShiftXKey)) {
            returnBtn.transform = CGAffineTransformIdentity;
            objc_setAssociatedObject(returnBtn, &kDKSearchSavedShiftXKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        if (!backGlass) {
            backGlass = [[DKGlassFlexView alloc] initWithEffect:nil];
            objc_setAssociatedObject(ownerKeyObj, &kDKSearchBackGlassViewKey, backGlass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *btnDirectChild = returnBtn;
        while (btnDirectChild.superview && btnDirectChild.superview != host) btnDirectChild = btnDirectChild.superview;
        if (btnDirectChild.superview == host) {
            if (backGlass.superview != host) [host insertSubview:backGlass belowSubview:btnDirectChild];
        } else if (backGlass.superview != host) {
            [host insertSubview:backGlass atIndex:0];
        }
        DKSearchConfigureGlassView(backGlass, returnBtn, backCircleFrame, mode, dark);
        minCapLeft = MAX(minCapLeft, CGRectGetMaxX(backCircleFrame) + 6.0);
    } else if (backGlass) {
        backGlass.hidden = YES;
    }

    if (minCapLeft > CGRectGetMinX(capFrame) && (CGRectGetMaxX(capFrame) - minCapLeft) > 80.0) {
        capFrame.size.width = CGRectGetMaxX(capFrame) - minCapLeft;
        capFrame.origin.x = minCapLeft;
    }

    if (!capGlass) {
        capGlass = [[DKGlassFlexView alloc] initWithEffect:nil];
        objc_setAssociatedObject(ownerKeyObj, &kDKSearchCapsuleGlassViewKey, capGlass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *barDirectChild = (fakeBkg && fakeBkg.superview && !fakeBkg.isHidden) ? fakeBkg : searchBar;
    while (barDirectChild.superview && barDirectChild.superview != host) barDirectChild = barDirectChild.superview;
    if (barDirectChild.superview == host) {
        if (capGlass.superview != host) [host insertSubview:capGlass belowSubview:barDirectChild];
    } else if (capGlass.superview != host) {
        [host insertSubview:capGlass atIndex:0];
    }
    DKSearchConfigureGlassView(capGlass, searchBar, capFrame, mode, dark);

    [CATransaction commit];
}

static void DKSearchSyncVCGlass(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!gDKSearchGlassVCs) gDKSearchGlassVCs = [NSHashTable weakObjectsHashTable];
    [gDKSearchGlassVCs addObject:vc];

    UIView *searchBar = DKSearchObjProperty(vc, @"searchBar");
    if (![searchBar isKindOfClass:UIView.class] || !searchBar.superview) return;
    UIView *returnBtn = DKSearchObjProperty(vc, @"returnButton");
    UIView *fakeBkg = DKSearchObjProperty(vc, @"fakeSearchBarBKGView");
    UIView *searchBtn = DKSearchObjProperty(vc, @"searchButton");
    UIView *container = DKSearchObjProperty(vc, @"searchBarContainerView");
    UIView *host = ([container isKindOfClass:UIView.class] && [searchBar isDescendantOfView:container])
        ? container : searchBar.superview;
    if (![returnBtn isKindOfClass:UIView.class] || ![returnBtn isDescendantOfView:host]) {
        if ([returnBtn isKindOfClass:UIView.class] && returnBtn.superview && [searchBar isDescendantOfView:returnBtn.superview]) {
            host = returnBtn.superview;
        } else {
            returnBtn = DKSearchFindSiblingBackButton(host, searchBar);
        }
    }
    DKSearchApplyGlassPair(vc, host, returnBtn, searchBar,
                           [fakeBkg isKindOfClass:UIView.class] ? fakeBkg : nil,
                           [searchBtn isKindOfClass:UIView.class] ? searchBtn : nil);
}

static void DKSearchSyncStandaloneSearchBarGlass(UIView *bar) {
    if (!bar || !bar.window || !bar.superview) return;
    if (!gDKSearchGlassBars) gDKSearchGlassBars = [NSHashTable weakObjectsHashTable];
    [gDKSearchGlassBars addObject:bar];

    // 若所属 VC 已是 AWESearchViewController，由 VC 统一同步（可完整拿到 fakeSearchBarBKGView / returnButton）
    for (UIResponder *r = bar.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            if ([NSStringFromClass(r.class) isEqualToString:@"AWESearchViewController"]) {
                DKSearchSyncVCGlass((UIViewController *)r);
                return;
            }
            // 搜索结果页等其它携带 searchBar + returnButton 的控制器同样自动适配
            UIView *vcBar = DKSearchObjProperty(r, @"searchBar");
            if (vcBar == bar) {
                DKSearchSyncVCGlass((UIViewController *)r);
                return;
            }
            break;
        }
    }
    UIView *host = bar.superview;
    UIView *backBtn = DKSearchFindSiblingBackButton(host, bar);
    if (!backBtn && host.superview) {
        UIView *upperBack = DKSearchFindSiblingBackButton(host.superview, bar);
        if (upperBack) {
            host = host.superview;
            backBtn = upperBack;
        }
    }
    DKSearchApplyGlassPair(bar, host, backBtn, bar, nil, nil);
}

void DKSearchTopBarGlassRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSearchTopBarGlassRefresh(); });
        return;
    }
    for (UIViewController *vc in gDKSearchGlassVCs.allObjects) {
        DKSearchSyncVCGlass(vc);
    }
    for (UIView *bar in gDKSearchGlassBars.allObjects) {
        DKSearchSyncStandaloneSearchBarGlass(bar);
    }
}

@interface BDXLynxKitParams : NSObject
@property (nonatomic, copy) NSString *originURL;
@end

@interface AWEVoiceSearchManager : NSObject
- (BOOL)isVoiceSearchMiddlePagePosition:(long long)position;
- (BOOL)isVoiceSearchSugPagePosition:(long long)position;
@end

%group DKSearchRanks
%hook AWESearchMiddleNATabViewComponent
// 移除全部榜单时返回空模型，走原生零尺寸分支。
+ (id)filerTabDataModel:(id)viewModel {
    id model = %orig;
    return DKPrefBool(DKKeySearchRemoveAllRanks) ? nil : model;
}
%end
%end

%group DKSearchSources
// Lynx 卡片的 abParams 与 settings 最终都经此交给 LynxView。
%hook BDXLynxKitParams
- (NSDictionary *)globalProps {
    return DKSearchCleanGlobalProps(%orig, self.originURL);
}
%end

// 原生中间页的各类型取值方法都汇到这里读取区块配置。
%hook AWEBaseSettings
- (id)objectForKeyPath:(NSString *)keyPath defaultValue:(id)defaultValue stable:(BOOL)stable {
    id value = %orig;
    return [keyPath isEqualToString:DKSearchPageConfigKey] ? DKSearchCleanPageConfig(value) : value;
}
%end

%hook AWESearchABTestServiceObjc
+ (BOOL)middlePageRankClose {
    return DKPrefBool(DKKeySearchRemoveAllRanks) || %orig;
}
%end
%end

%group DKSearchVoice
%hook AWEVoiceSearchManager
- (BOOL)shouldHiddenWithPagePositionType:(long long)position {
    if (DKPrefBool(DKKeySearchRemoveVoice) &&
        ([self isVoiceSearchMiddlePagePosition:position] || [self isVoiceSearchSugPagePosition:position])) return YES;
    return %orig;
}
%end
%end

@interface AWESearchMultilayerViewController : UIViewController
@end

static char kSearchEditing, kSearchHasText;

static UIView *DKSearchMotionView(id vc, NSString *name) {
    id view = DKSearchObjProperty(vc, name);
    return [view isKindOfClass:UIView.class] ? view : nil;
}

static UIView *DKSearchMotionSurface(id vc) {
    UIView *glass = objc_getAssociatedObject(vc, &kDKSearchCapsuleGlassViewKey);
    return (glass.window && !glass.hidden) ? glass : DKSearchMotionView(vc, @"searchBar");
}

// 41.5 dispatches both classic searchBar: and component searchTopBar
// callbacks. Animate once per state change, including dictation and paste.
static void DKSearchEditingChanged(UIViewController *vc, BOOL editing) {
    if (!DKInteractionMotionEnabled() || !vc.viewIfLoaded.window) return;
    if ([objc_getAssociatedObject(vc, &kSearchEditing) boolValue] == editing) return;
    objc_setAssociatedObject(vc, &kSearchEditing, @(editing), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (vc.transitionCoordinator.initiallyInteractive) return;
    DKInteractionSearchMotion(DKSearchMotionSurface(vc), DKSearchMotionView(vc, @"cancelButton"), nil, editing);
}

static void DKSearchQueryChanged(UIViewController *vc, id text) {
    if (!DKInteractionMotionEnabled() || !vc.viewIfLoaded.window) return;
    if (![text isKindOfClass:NSString.class]) text = DKSearchObjProperty(vc, @"latestSearchText");
    if (![text isKindOfClass:NSString.class]) return;
    BOOL filled = [(NSString *)text length] > 0;
    if ([objc_getAssociatedObject(vc, &kSearchHasText) boolValue] == filled) return;
    objc_setAssociatedObject(vc, &kSearchHasText, @(filled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id panel = DKSearchObjProperty(vc, filled ? @"searchSugViewController" : @"searchMiddleViewController");
    UIView *body = [panel isKindOfClass:UIViewController.class] ? [panel viewIfLoaded] : nil;
    UIView *button = DKSearchMotionView(vc, filled ? @"clearTextButton" : @"searchButton");
    DKInteractionSearchMotion(DKSearchMotionSurface(vc), button, body, filled);
}

%group DKSearchFieldMotion
%hook AWESearchViewController
- (void)searchBarTextDidBeginEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, YES); }
- (void)searchBarTextDidEndEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, NO); }
- (void)searchBar:(id)bar textDidChange:(id)text { %orig; DKSearchQueryChanged((id)self, text); }
%end
%end

%group DKSearchTopMotion
%hook AWESearchViewController
- (void)searchTopBarDidBeginEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, YES); }
- (void)searchTopBarDidEndEditing:(id)bar { %orig; DKSearchEditingChanged((id)self, NO); }
- (void)searchTopBarTextDidChange:(id)text { %orig; DKSearchQueryChanged((id)self, text); }
%end
%end

%group DKSearchResultsMotion
%hook AWESearchResultViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (id)self;
    if (!vc.transitionCoordinator.initiallyInteractive)
        DKInteractionSearchMotion(nil, nil, vc.viewIfLoaded, YES);
}
%end
%end

%group DKSearchDarkTheme
%hook AWESearchViewController
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
    if (DKInteractionMotionEnabled() && !vc.transitionCoordinator.initiallyInteractive) {
        DKInteractionSearchMotion(DKSearchMotionSurface(vc), DKSearchMotionView(vc, @"returnButton"), nil, YES);
    }
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)setTopBarBackgroundViewIfNeed {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)p_updatePageBackgroundColor {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)updateSearchTheme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)handleUIThemeChangeNotification:(id)note {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)configNewSearchTheme:(unsigned long long)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)configSearchTopBarTheme:(unsigned long long)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
- (void)configNewSearchBarAreaWithTheme:(unsigned long long)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderForVC(vc);
    DKSearchSyncVCGlass(vc);
}
%end

%hook AWESearchMultilayerViewController
- (void)awesearch_addViewController:(id)child viewControllerLayoutBlock:(id)block needTriggerLifeCycleMethod:(BOOL)trigger {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if ([vc isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        DKSearchUnifyDarkHeaderForVC(vc);
        DKSearchSyncVCGlass(vc);
    }
}
- (void)awesearch_showViewController:(id)child viewControllerLayoutBlock:(id)block withAnimationType:(long long)type completion:(id)comp {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    if ([vc isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        DKSearchUnifyDarkHeaderForVC(vc);
        DKSearchSyncVCGlass(vc);
    }
}
%end

%hook AWESearchMiddleBaseViewController
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    if ([vc.parentViewController isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        DKSearchUnifyDarkHeaderForVC(vc.parentViewController);
        DKSearchSyncVCGlass(vc.parentViewController);
    }
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    if ([vc.parentViewController isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        DKSearchUnifyDarkHeaderForVC(vc.parentViewController);
        DKSearchSyncVCGlass(vc.parentViewController);
    }
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    if ([vc.parentViewController isKindOfClass:NSClassFromString(@"AWESearchViewController")]) {
        DKSearchUnifyDarkHeaderForVC(vc.parentViewController);
        DKSearchSyncVCGlass(vc.parentViewController);
    }
}
%end
%end

#pragma mark - 搜索结果页右下角 AI 追问悬浮圆钮与输入条开关

static NSHashTable<UIView *> *gDKSearchMultiRoundAIViews = nil;
static char kDKSearchAISavedHiddenKey;
static char kDKSearchAISavedAlphaKey;
static char kDKSearchAISuppressedKey;
static BOOL gDKSearchApplyingAIState = NO;

static void DKSearchRegisterMultiRoundAIView(UIView *view) {
    if (!view) return;
    if (!gDKSearchMultiRoundAIViews) {
        gDKSearchMultiRoundAIViews = [NSHashTable weakObjectsHashTable];
    }
    [gDKSearchMultiRoundAIViews addObject:view];
}

static void DKSearchDismissMultiRoundAIActiveState(UIView *view) {
    if (!view) return;
    SEL cancelHintSel = NSSelectorFromString(@"cancelFlowerHintAnimation");
    if ([view respondsToSelector:cancelHintSel]) {
        ((void (*)(id, SEL))objc_msgSend)(view, cancelHintSel);
    }
    SEL cancelExpandSel = NSSelectorFromString(@"cancelFirstRoundExpansion");
    if ([view respondsToSelector:cancelExpandSel]) {
        ((void (*)(id, SEL))objc_msgSend)(view, cancelExpandSel);
    }
    SEL dismissSel = NSSelectorFromString(@"dismissInput");
    UIView *textView = DKSearchObjProperty(view, @"inputTextView");
    if ([textView isKindOfClass:UIView.class] && textView.isFirstResponder) {
        if ([view respondsToSelector:dismissSel]) {
            ((void (*)(id, SEL))objc_msgSend)(view, dismissSel);
        }
        [view endEditing:YES];
    }
}

static void DKSearchSyncMultiRoundAIView(UIView *view) {
    if (!view) return;
    DKSearchRegisterMultiRoundAIView(view);
    BOOL removeAI = DKPrefBool(DKKeySearchRemoveAIButton);
    BOOL suppressed = [objc_getAssociatedObject(view, &kDKSearchAISuppressedKey) boolValue];

    if (removeAI) {
        if (!suppressed) {
            if (!objc_getAssociatedObject(view, &kDKSearchAISavedHiddenKey)) {
                objc_setAssociatedObject(view, &kDKSearchAISavedHiddenKey, @(view.isHidden),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!objc_getAssociatedObject(view, &kDKSearchAISavedAlphaKey)) {
                objc_setAssociatedObject(view, &kDKSearchAISavedAlphaKey, @(view.alpha),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(view, &kDKSearchAISuppressedKey, @YES,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKSearchDismissMultiRoundAIActiveState(view);
        BOOL prevGuard = gDKSearchApplyingAIState;
        gDKSearchApplyingAIState = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!view.isHidden) view.hidden = YES;
        if (view.alpha != 0.0) view.alpha = 0.0;
        if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
        [CATransaction commit];
        gDKSearchApplyingAIState = prevGuard;
    } else if (suppressed) {
        NSNumber *savedHidden = objc_getAssociatedObject(view, &kDKSearchAISavedHiddenKey);
        NSNumber *savedAlpha = objc_getAssociatedObject(view, &kDKSearchAISavedAlphaKey);
        objc_setAssociatedObject(view, &kDKSearchAISuppressedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchAISavedHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kDKSearchAISavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        BOOL prevGuard = gDKSearchApplyingAIState;
        gDKSearchApplyingAIState = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        view.userInteractionEnabled = YES;
        view.alpha = savedAlpha ? savedAlpha.doubleValue : 1.0;
        view.hidden = savedHidden ? savedHidden.boolValue : NO;
        [CATransaction commit];
        gDKSearchApplyingAIState = prevGuard;
        [view setNeedsLayout];
    }
}

static void DKSearchCollectMultiRoundAIViewsInTree(UIView *root, Class targetCls, NSUInteger depth) {
    if (!root || !targetCls || depth > 18) return;
    if ([root isKindOfClass:targetCls]) {
        DKSearchRegisterMultiRoundAIView(root);
        return;
    }
    for (UIView *sub in root.subviews) {
        DKSearchCollectMultiRoundAIViewsInTree(sub, targetCls, depth + 1);
    }
}

void DKSearchMultiRoundAIRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKSearchMultiRoundAIRefresh(); });
        return;
    }
    Class targetCls = NSClassFromString(@"AWESearchGeneralMultiRoundInputView");
    if (targetCls) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *win in ((UIWindowScene *)scene).windows) {
                DKSearchCollectMultiRoundAIViewsInTree(win, targetCls, 0);
            }
        }
    }
    for (UIView *view in gDKSearchMultiRoundAIViews.allObjects) {
        DKSearchSyncMultiRoundAIView(view);
        [view.superview setNeedsLayout];
    }
}

%group DKSearchMultiRoundAI
%hook DKSearchMultiRoundInputView

- (id)initWithFrame:(CGRect)frame {
    UIView *v = (UIView *)%orig;
    if (v) {
        DKSearchSyncMultiRoundAIView(v);
    }
    return v;
}

- (void)didMoveToSuperview {
    %orig;
    DKSearchSyncMultiRoundAIView((UIView *)self);
}

- (void)didMoveToWindow {
    %orig;
    DKSearchSyncMultiRoundAIView((UIView *)self);
}

- (void)layoutSubviews {
    %orig;
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        DKSearchSyncMultiRoundAIView((UIView *)self);
    }
}

- (void)setHidden:(BOOL)hidden {
    if (!gDKSearchApplyingAIState) {
        objc_setAssociatedObject(self, &kDKSearchAISavedHiddenKey, @(hidden),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        objc_setAssociatedObject(self, &kDKSearchAISuppressedKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(YES);
        return;
    }
    %orig(hidden);
}

- (void)setAlpha:(CGFloat)alpha {
    if (!gDKSearchApplyingAIState) {
        objc_setAssociatedObject(self, &kDKSearchAISavedAlphaKey, @(alpha),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        objc_setAssociatedObject(self, &kDKSearchAISuppressedKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(0.0);
        return;
    }
    %orig(alpha);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return NO;
    return %orig;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return nil;
    return %orig;
}

%end
%end

%group DKSearchMultiRoundAIExtra
%hook DKSearchMultiRoundInputView

- (void)transitionToStatus:(unsigned long long)status duration:(double)duration options:(unsigned long long)options {
    %orig;
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        DKSearchSyncMultiRoundAIView((UIView *)self);
    }
}

- (BOOL)showFlowerHintText:(id)text sendEnabled:(BOOL)sendEnabled ownerID:(id)ownerID completion:(id)completion {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) {
        DKSearchSyncMultiRoundAIView((UIView *)self);
        return NO;
    }
    return %orig;
}

%end
%end

%group DKSearchMultiRoundAICachalot
%hook DKSearchCachalotVC

- (double)p_contentInsetBottomForMultiRoundInputView:(id)inputView {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return 0.0;
    return %orig;
}

- (id)p_visibleMultiRoundInputViewForAIRoundHistoryWords {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return nil;
    return %orig;
}

- (BOOL)p_shouldExpandFirstRoundInputWithModel:(id)model fromHistoryMultiRound:(BOOL)fromHistory {
    if (DKPrefBool(DKKeySearchRemoveAIButton)) return NO;
    return %orig;
}

%end
%end

%group DKSearchCustomBarGlass
%hook DKCustomSearchBarView
- (void)layoutSubviews {
    %orig;
    DKSearchSyncStandaloneSearchBarGlass((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) {
        DKSearchSyncStandaloneSearchBarGlass((UIView *)self);
    }
}
%end
%end

void DKSearchInstallNativeHooks(void) {
    static BOOL ranksInstalled, voiceInstalled, darkThemeInstalled;
    Class ranks = NSClassFromString(@"AWESearchMiddleNATabViewComponent");
    if (!ranksInstalled && class_getClassMethod(ranks, @selector(filerTabDataModel:))) {
        %init(DKSearchRanks);
        ranksInstalled = YES;
    }
    Class voice = NSClassFromString(@"AWEVoiceSearchManager");
    if (!voiceInstalled && class_getInstanceMethod(voice, @selector(shouldHiddenWithPagePositionType:)) &&
        class_getInstanceMethod(voice, @selector(isVoiceSearchMiddlePagePosition:)) &&
        class_getInstanceMethod(voice, @selector(isVoiceSearchSugPagePosition:))) {
        %init(DKSearchVoice);
        voiceInstalled = YES;
    }
    if (!darkThemeInstalled && (NSClassFromString(@"AWESearchViewController") || NSClassFromString(@"AWESearchMiddleBaseViewController"))) {
        %init(DKSearchDarkTheme);
        darkThemeInstalled = YES;
    }
    static BOOL fieldMotion, topMotion, resultsMotion;
    Class search = NSClassFromString(@"AWESearchViewController");
    if (!fieldMotion && class_getInstanceMethod(search, @selector(searchBarTextDidBeginEditing:))
        && class_getInstanceMethod(search, @selector(searchBarTextDidEndEditing:))
        && class_getInstanceMethod(search, @selector(searchBar:textDidChange:))) {
        %init(DKSearchFieldMotion);
        fieldMotion = YES;
    }
    if (!topMotion && class_getInstanceMethod(search, @selector(searchTopBarDidBeginEditing:))
        && class_getInstanceMethod(search, @selector(searchTopBarDidEndEditing:))
        && class_getInstanceMethod(search, @selector(searchTopBarTextDidChange:))) {
        %init(DKSearchTopMotion);
        topMotion = YES;
    }
    if (!resultsMotion && NSClassFromString(@"AWESearchResultViewController")) {
        %init(DKSearchResultsMotion);
        resultsMotion = YES;
    }
    static BOOL customBarGlassInstalled;
    Class customBarCls = NSClassFromString(@"AWECustomSearchBar");
    if (!customBarGlassInstalled && customBarCls) {
        %init(DKSearchCustomBarGlass, DKCustomSearchBarView=customBarCls);
        customBarGlassInstalled = YES;
    }
    static BOOL multiRoundAIInstalled, multiRoundAIExtraInstalled, multiRoundCachalotInstalled;
    Class multiRoundCls = NSClassFromString(@"AWESearchGeneralMultiRoundInputView");
    if (!multiRoundAIInstalled && multiRoundCls) {
        %init(DKSearchMultiRoundAI, DKSearchMultiRoundInputView=multiRoundCls);
        multiRoundAIInstalled = YES;
        if (!multiRoundAIExtraInstalled
            && class_getInstanceMethod(multiRoundCls, @selector(transitionToStatus:duration:options:))
            && class_getInstanceMethod(multiRoundCls, @selector(showFlowerHintText:sendEnabled:ownerID:completion:))) {
            %init(DKSearchMultiRoundAIExtra, DKSearchMultiRoundInputView=multiRoundCls);
            multiRoundAIExtraInstalled = YES;
        }
        if (DKPrefBool(DKKeySearchRemoveAIButton)) {
            DKSearchMultiRoundAIRefresh();
        }
    }
    Class cachalotCls = NSClassFromString(@"AWEGeneralSearchCachalotViewController");
    if (!multiRoundCachalotInstalled && cachalotCls
        && class_getInstanceMethod(cachalotCls, @selector(p_contentInsetBottomForMultiRoundInputView:))
        && class_getInstanceMethod(cachalotCls, @selector(p_visibleMultiRoundInputViewForAIRoundHistoryWords))
        && class_getInstanceMethod(cachalotCls, @selector(p_shouldExpandFirstRoundInputWithModel:fromHistoryMultiRound:))) {
        %init(DKSearchMultiRoundAICachalot, DKSearchCachalotVC=cachalotCls);
        multiRoundCachalotInstalled = YES;
    }
}

%ctor {
    %init(DKSearchSources);
    [NSNotificationCenter.defaultCenter addObserverForName:DKPluginAppearanceDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        DKSearchTopBarGlassRefresh();
    }];
}
