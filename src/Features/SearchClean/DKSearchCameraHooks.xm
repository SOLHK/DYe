// 搜索框相机入口：隐藏保留命中，移除交由原生显示许可收拢布局。
#import "DKContextSearchRouter.h"
#import "DKSearchClean.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <objc/runtime.h>

@interface AWESearchViewController : UIViewController
- (UIButton *)scanButton;
@end

@interface AWESearchTopBarScanElement : NSObject
- (UIButton *)scanButton;
@end

static NSHashTable<UIView *> *gDKSearchSmartCameras;
static char kDKSearchSmartScopeInactive;

BOOL DKSearchSmartScopeIsActive(UIView *view) {
    for (UIView *ancestor = view; ancestor; ancestor = ancestor.superview) {
        if (objc_getAssociatedObject(ancestor, &kDKSearchSmartScopeInactive)) return NO;
    }
    return YES;
}

// 布局回调只取已创建的按钮，避免通过 getter 触发懒加载。
static UIView *DKSearchExistingCamera(id owner) {
    Ivar ivar = class_getInstanceVariable([owner class], "_scanButton");
    id view = ivar ? object_getIvar(owner, ivar) : nil;
    return [view isKindOfClass:UIView.class] ? view : nil;
}

static void DKSearchApplyCamera(UIView *view) {
    if (!view) return;
    if (!gDKSearchSmartCameras) gDKSearchSmartCameras = [NSHashTable weakObjectsHashTable];
    [gDKSearchSmartCameras addObject:view];
    DKSmartCleanRule rule = { DKSmartCleanVisibilityInherit, 1.0, DKSmartCleanRuleSourceNone, NO };
    BOOL scopeActive = DKSearchSmartScopeIsActive(view);
    if (scopeActive) {
        rule = DKSmartCleanRuleForOwnedView(view, DKSmartCleanSceneSearch, @"search.camera");
    }
    BOOL hide = rule.visibility == DKSmartCleanVisibilityHide;
    DKDisplayMode legacyMode = DKPrefDisplayMode(DKKeySearchCameraMode);
    DKAdjustFade(view, legacyMode == DKDisplayModeHide ? 0.0 : 1.0, view.bounds.size);
    DKAdjustPresentationAlphaForOwner(view, @"search.camera", hide ? 0.0 : 1.0);
    DKSmartCleanSetPassthroughForOwner(view, @"search.camera", hide);
    if (view.window && scopeActive) {
        BOOL alreadyHidden = view.isHidden || legacyMode != DKDisplayModeShow;
        DKSmartCleanReportOutcome(view, DKSmartCleanSceneSearch, @"search.camera", @"search.camera",
                                  hide
                                      ? (alreadyHidden ? DKSmartCleanOutcomeAlreadyHiddenByHostOrIndependent
                                                       : DKSmartCleanOutcomeHiddenBySmart)
                                      : DKSmartCleanOutcomeRestored,
                                  NSStringFromClass(view.class), @"search.camera", @"");
    }
}

static void DKSearchSmartScopeDidChange(UIView *scope, BOOL displaying) {
    if (!scope) return;
    objc_setAssociatedObject(scope, &kDKSearchSmartScopeInactive, displaying ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *view in gDKSearchSmartCameras.allObjects) {
        if ([view isDescendantOfView:scope]) DKSearchApplyCamera(view);
    }
    DKSearchRefreshSmartFooters(scope);
    if (displaying) DKSmartCleanObserveOwnedScene(scope, DKSmartCleanSceneSearch);
}

%group DKSearchCameraPermission
%hook AWESearchRootStateContext
- (BOOL)allowShowScanButton {
    if (DKPrefDisplayMode(DKKeySearchCameraMode) == DKDisplayModeRemove) return NO;
    return %orig;
}
%end
%end

%group DKSearchCameraLegacy
%hook AWESearchViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    DKSearchSmartScopeDidChange(self.viewIfLoaded, YES);
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    DKSearchSmartScopeDidChange(self.viewIfLoaded, NO);
    DKContextSearchDidDismissSearch();
}
- (UIButton *)scanButton {
    UIButton *button = %orig;
    DKSearchApplyCamera(button);
    return button;
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (DKSearchSmartScopeIsActive(self.viewIfLoaded)) DKSmartCleanObserveOwnedScene(self.viewIfLoaded, DKSmartCleanSceneSearch);
    DKSearchApplyCamera(DKSearchExistingCamera(self));
}
%end
%end

%group DKSearchCameraTopBar
%hook AWESearchTopBarScanElement
- (UIButton *)scanButton {
    UIButton *button = %orig;
    DKSearchApplyCamera(button);
    return button;
}
- (void)hostViewDidLayoutSubviews {
    %orig;
    DKSearchApplyCamera(DKSearchExistingCamera(self));
}
%end
%end

void DKSearchInstallCameraHooks(void) {
    static BOOL permissionInstalled, legacyInstalled, topBarInstalled;
    static dispatch_once_t refreshOnce;
    dispatch_once(&refreshOnce, ^{
        DKSmartCleanRegisterRefresh(@"search.camera", ^{
            for (UIView *view in gDKSearchSmartCameras.allObjects) DKSearchApplyCamera(view);
        });
    });
    Class context = NSClassFromString(@"AWESearchRootStateContext");
    if (!permissionInstalled && class_getInstanceMethod(context, @selector(allowShowScanButton))) {
        %init(DKSearchCameraPermission);
        permissionInstalled = YES;
    }
    Class legacy = NSClassFromString(@"AWESearchViewController");
    if (!legacyInstalled && class_getInstanceMethod(legacy, @selector(scanButton)) &&
        class_getInstanceMethod(legacy, @selector(viewDidLayoutSubviews))) {
        %init(DKSearchCameraLegacy);
        legacyInstalled = YES;
    }
    Class topBar = NSClassFromString(@"AWESearchTopBarScanElement");
    if (!topBarInstalled && class_getInstanceMethod(topBar, @selector(scanButton)) &&
        class_getInstanceMethod(topBar, @selector(hostViewDidLayoutSubviews))) {
        %init(DKSearchCameraTopBar);
        topBarInstalled = YES;
    }
}
