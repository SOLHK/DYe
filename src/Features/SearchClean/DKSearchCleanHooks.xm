// 搜索中间页：区块配置来源、整块榜单与语音入口。
#import "DKSearchClean.h"
#import "DKGlassFlexView.h"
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

static BOOL DKSearchIsDarkAppearance(UIView *view) {
    if (!view) return NO;
    return view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

static BOOL DKSearchColorIsMismatchedDarkHeader(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([resolved getRed:&r green:&g blue:&b alpha:&a]) {
        if (a < 0.85) return NO;
        // 仅匹配抖音暗黑搜索顶栏 #1F1F1F（~0.122）附近的深灰底色，不误伤输入框、图标或浅色模式。
        return (r > 0.09 && r < 0.17 && g > 0.09 && g < 0.17 && b > 0.09 && b < 0.17
                && fabs(r - g) < 0.02 && fabs(g - b) < 0.02);
    }
    CGFloat w = 0;
    if ([resolved getWhite:&w alpha:&a]) {
        return (a >= 0.85 && w > 0.09 && w < 0.17);
    }
    return NO;
}

static void DKSearchUnifyDarkHeaderInView(UIView *root, NSUInteger depth) {
    if (!root || depth > 5 || !DKSearchIsDarkAppearance(root)) return;
    UIColor *unified = DKSearchUnifiedDarkColor();
    UITraitCollection *traits = root.traitCollection;
    if (DKSearchColorIsMismatchedDarkHeader(root.backgroundColor, traits)) {
        root.backgroundColor = unified;
    }
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:UITextField.class] || [sub isKindOfClass:UITextView.class]) continue;
        DKSearchUnifyDarkHeaderInView(sub, depth + 1);
    }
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
                    effect.tintColor = [UIColor colorWithWhite:(dark ? 0.08 : 1.0) alpha:(dark ? 0.24 : 0.16)];
                    glass.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
                } else {
                    effect.tintColor = nil;
                    glass.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
                }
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
    BOOL dark = DKSearchIsDarkAppearance(host);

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

%group DKSearchDarkTheme
%hook AWESearchViewController
- (void)viewDidLoad {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
- (void)p_updatePageBackgroundColor {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
- (void)updateSearchTheme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
- (void)configSearchTopBarTheme:(id)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
- (void)configNewSearchBarAreaWithTheme:(id)theme {
    %orig;
    UIViewController *vc = (UIViewController *)self;
    DKSearchUnifyDarkHeaderInView(vc.viewIfLoaded, 0);
    DKSearchSyncVCGlass(vc);
}
%end

%hook AWESearchMiddleBaseViewController
- (void)viewDidLoad {
    %orig;
    DKSearchUnifyDarkHeaderInView(((UIViewController *)self).viewIfLoaded, 0);
}
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSearchUnifyDarkHeaderInView(((UIViewController *)self).viewIfLoaded, 0);
}
- (void)viewDidLayoutSubviews {
    %orig;
    DKSearchUnifyDarkHeaderInView(((UIViewController *)self).viewIfLoaded, 0);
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
    static BOOL customBarGlassInstalled;
    Class customBarCls = NSClassFromString(@"AWECustomSearchBar");
    if (!customBarGlassInstalled && customBarCls) {
        %init(DKSearchCustomBarGlass, DKCustomSearchBarView=customBarCls);
        customBarGlassInstalled = YES;
    }
}

%ctor {
    %init(DKSearchSources);
}
