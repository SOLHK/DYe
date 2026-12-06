//
//  DKInstagramPlayerControls.xm
//  DYKiller / Dye
//
//  INS 播放器控制升级与统一播放器静音管理器实现：
//   - 中央半透明玻璃播放按钮：严格基于真实播放器状态（绝不靠按钮自身显示状态反推）
//   - 独立圆形静音按钮：仅控制当前播放器音频输出，绝不改动系统音量，不触发播放/暂停
//   - 统一静音管理器：区分真实静音态、记忆偏好、会话静音、作品/播放器实例切换、直播/广告/图文配乐/合集与后台恢复
//   - 抑制原生居中暂停图标：仅在 INS 玻璃播放按钮激活时通过独立透明度通道压制，关闭后无损复原
//

#import "DKInstagramPlayerControls.h"
#import "DKInstagramPlayerControlsView.h"
#import "DKInstagramStyle.h"
#import "DKPlayerMutePolicy.h"
#import "DKContentFilter.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKSmartCleanChrome.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKVideoQualityRuntime.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kDKInsNativePauseOwner = @"ins.native.pause";
static char kDKInsControlsViewKey;
static char kDKInsOriginalVolumeKey;
static char kDKInsSuppressedPauseViewsKey;

static DKPlayerMuteState gDKMuteState;
static BOOL gDKMuteStateInited = NO;
static __weak UIViewController *gDKActiveInteractionVC = nil;
static NSHashTable<UIViewController *> *gDKMountedInteractionVCs = nil;
static NSUInteger gDKAutoHideGeneration = 0;
static NSString *gDKLastMuteBinding = @"none";
static NSString *gDKLastPlayResumeMethod = @"none";

static void DKInsMuteEnsureInit(void) {
    if (gDKMuteStateInited) return;
    gDKMuteStateInited = YES;
    BOOL showMute = DKPlayerMuteButtonEnabled();
    BOOL remember = DKPlayerMuteRememberEnabled();
    BOOL saved = remember ? DKPrefBool(DKKeyPlayerMuteSavedState) : NO;
    DKPlayerMuteStateInit(&gDKMuteState, showMute ? 1 : 0, remember ? 1 : 0, saved ? 1 : 0);
}

static uint64_t DKInsHashString(NSString *str) {
    if (!str.length) return 0;
    uint64_t h = 1469598103934665603ULL;
    const char *utf8 = str.UTF8String;
    if (!utf8) return 0;
    while (*utf8) {
        h ^= (uint64_t)(unsigned char)(*utf8++);
        h *= 1099511628211ULL;
    }
    return h ? h : 1;
}

static id DKInsSafeKVC(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

#pragma mark - 播放器对象链与真实状态 / ABI 校验静音读写

static UIViewController *DKInsFindMergeOrVideoVC(UIViewController *interactionVC) {
    if (!interactionVC) return nil;
    // 向上或向兄弟查找对应的 AWEDPlayerViewController_Merge / AWEPlayVideoViewController
    Class mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    Class leafCls = NSClassFromString(@"AWEPlayVideoViewController");
    for (UIViewController *p = interactionVC.parentViewController; p; p = p.parentViewController) {
        if ((mergeCls && [p isKindOfClass:mergeCls]) || (leafCls && [p isKindOfClass:leafCls])) {
            return p;
        }
        for (UIViewController *sibling in p.childViewControllers) {
            if (sibling == interactionVC) continue;
            if ((mergeCls && [sibling isKindOfClass:mergeCls]) || (leafCls && [sibling isKindOfClass:leafCls])) {
                return sibling;
            }
        }
    }
    return nil;
}

static NSArray *DKInsCollectPlayerTargets(UIViewController *interactionVC, id hintPlayer) {
    NSMutableArray *targets = [NSMutableArray arrayWithCapacity:6];
    void (^add)(id) = ^(id obj) {
        if (obj && ![targets containsObject:obj]) [targets addObject:obj];
    };
    add(hintPlayer);
    UIViewController *holder = DKInsFindMergeOrVideoVC(interactionVC);
    if (holder) {
        id leaf = DKFilterObject(holder, NSSelectorFromString(@"playerViewController"));
        add(leaf);
        add(holder);
        id pc = DKFilterObject(leaf ?: holder, NSSelectorFromString(@"playerController"));
        add(pc);
        id engine = DKFilterObject(pc, NSSelectorFromString(@"videoEngine"));
        add(engine);
    }
    id directPlayer = DKInsSafeKVC(interactionVC, @"videoDelegate") ?: DKInsSafeKVC(interactionVC, @"playerController");
    add(directPlayer);
    if (directPlayer) {
        add(DKFilterObject(directPlayer, NSSelectorFromString(@"playerController")));
        add(DKFilterObject(directPlayer, NSSelectorFromString(@"videoEngine")));
    }
    return targets;
}

static BOOL DKInsReadRealPlayingState(UIViewController *interactionVC, id hintPlayer, BOOL *knownOut) {
    if (knownOut) *knownOut = NO;
    NSArray *targets = DKInsCollectPlayerTargets(interactionVC, hintPlayer);
    for (id obj in targets) {
        Class cls = object_getClass(obj);
        if (DKFilterMethod(cls, @selector(isPlaying), "B", @[]) || DKFilterMethod(cls, @selector(isPlaying), "c", @[])) {
            if (knownOut) *knownOut = YES;
            return ((BOOL (*)(id, SEL))objc_msgSend)(obj, @selector(isPlaying));
        }
        SEL pausedByHand = NSSelectorFromString(@"isPausedByUserClick");
        if (DKFilterMethod(cls, pausedByHand, "B", @[]) || DKFilterMethod(cls, pausedByHand, "c", @[])) {
            if (knownOut) *knownOut = YES;
            return !((BOOL (*)(id, SEL))objc_msgSend)(obj, pausedByHand);
        }
    }
    return YES;
}

static DKPlayerContentKind DKInsClassifyContentKind(id model) {
    if (!model) return DKPlayerContentVideo;
    if (DKFilterIsLive(model)) return DKPlayerContentLive;
    if (DKFilterAdModel(model) != DKFilterAdNone) return DKPlayerContentAd;
    NSNumber *awemeType = DKInsSafeKVC(model, @"awemeType");
    id albumImages = DKInsSafeKVC(model, @"albumImages");
    if (([awemeType isKindOfClass:NSNumber.class] && awemeType.integerValue == 68)
        || ([albumImages isKindOfClass:NSArray.class] && [(NSArray *)albumImages count] > 0)) {
        return DKPlayerContentPhotoMusic;
    }
    if (DKInsSafeKVC(model, @"mixInfo") != nil) return DKPlayerContentCollection;
    return DKPlayerContentVideo;
}

/// 探测当前播放器链是否存在 ABI 校验通过的安全静音接口（绝不修改系统音量）。
static id DKInsResolveMuteTarget(NSArray *targets, SEL *setterOut, char *argTypeOut, SEL *getterOut, char *retTypeOut) {
    static NSArray<NSArray<NSString *> *> *boolPairs;
    static NSArray<NSArray<NSString *> *> *volPairs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        boolPairs = @[
            @[ @"setMuted:", @"isMuted" ],
            @[ @"setMute:", @"mute" ],
            @[ @"setMute:", @"isMuted" ],
            @[ @"setIsMuted:", @"isMuted" ],
        ];
        volPairs = @[
            @[ @"setVolume:", @"volume" ],
        ];
    });

    // 1. 优先使用专用 BOOL 静音接口（TTVideoEngine / IESVideoPlayer / AVPlayer 均无损保留原音量）
    for (id obj in targets) {
        Class cls = object_getClass(obj);
        for (NSArray<NSString *> *pair in boolPairs) {
            SEL setSel = NSSelectorFromString(pair[0]);
            char argType = 0;
            if (DKFilterMethod(cls, setSel, "v", @[@"B"])) argType = 'B';
            else if (DKFilterMethod(cls, setSel, "v", @[@"c"])) argType = 'c';
            if (!argType) continue;

            SEL getSel = NSSelectorFromString(pair[1]);
            char retType = 0;
            if (DKFilterMethod(cls, getSel, "B", @[])) retType = 'B';
            else if (DKFilterMethod(cls, getSel, "c", @[])) retType = 'c';
            if (setterOut) *setterOut = setSel;
            if (argTypeOut) *argTypeOut = argType;
            if (getterOut) *getterOut = retType ? getSel : NULL;
            if (retTypeOut) *retTypeOut = retType;
            return obj;
        }
    }

    // 2. 次选：实例级 setVolume:（严格仅作用于单个播放器对象，绝不碰 AVAudioSession 或 MPVolumeView）
    for (id obj in targets) {
        Class cls = object_getClass(obj);
        for (NSArray<NSString *> *pair in volPairs) {
            SEL setSel = NSSelectorFromString(pair[0]);
            char argType = 0;
            if (DKFilterMethod(cls, setSel, "v", @[@"f"])) argType = 'f';
            else if (DKFilterMethod(cls, setSel, "v", @[@"d"])) argType = 'd';
            if (!argType) continue;

            SEL getSel = NSSelectorFromString(pair[1]);
            char retType = 0;
            if (DKFilterMethod(cls, getSel, "f", @[])) retType = 'f';
            else if (DKFilterMethod(cls, getSel, "d", @[])) retType = 'd';
            if (setterOut) *setterOut = setSel;
            if (argTypeOut) *argTypeOut = argType;
            if (getterOut) *getterOut = retType ? getSel : NULL;
            if (retTypeOut) *retTypeOut = retType;
            return obj;
        }
    }
    return nil;
}

static BOOL DKInsReadTargetMuted(id target, SEL getter, char retType, BOOL fallbackValue) {
    if (!target || !getter) return fallbackValue;
    @try {
        if (retType == 'B' || retType == 'c') {
            return ((BOOL (*)(id, SEL))objc_msgSend)(target, getter);
        }
        if (retType == 'f') {
            return ((float (*)(id, SEL))objc_msgSend)(target, getter) <= 0.001f;
        }
        if (retType == 'd') {
            return ((double (*)(id, SEL))objc_msgSend)(target, getter) <= 0.001;
        }
    } @catch (__unused NSException *e) {}
    return fallbackValue;
}

static BOOL DKInsWriteTargetMuted(id target, SEL setter, char argType, SEL getter, char retType,
                                  BOOL wantMuted, BOOL *actualAfterOut) {
    if (!target || !setter) return NO;
    @try {
        if (argType == 'B' || argType == 'c') {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(target, setter, wantMuted);
        } else if (argType == 'f' || argType == 'd') {
            double restoreVol = 1.0;
            NSNumber *saved = objc_getAssociatedObject(target, &kDKInsOriginalVolumeKey);
            if (wantMuted) {
                if (!saved && getter) {
                    double cur = (retType == 'f')
                        ? (double)((float (*)(id, SEL))objc_msgSend)(target, getter)
                        : ((double (*)(id, SEL))objc_msgSend)(target, getter);
                    if (isfinite(cur) && cur > 0.02) {
                        objc_setAssociatedObject(target, &kDKInsOriginalVolumeKey, @(cur), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                }
                restoreVol = 0.0;
            } else {
                restoreVol = (saved && saved.doubleValue > 0.02) ? saved.doubleValue : 1.0;
            }
            if (argType == 'f') ((void (*)(id, SEL, float))objc_msgSend)(target, setter, (float)restoreVol);
            else ((void (*)(id, SEL, double))objc_msgSend)(target, setter, restoreVol);
        } else {
            return NO;
        }
        BOOL actual = DKInsReadTargetMuted(target, getter, retType, wantMuted);
        if (actualAfterOut) *actualAfterOut = actual;
        gDKLastMuteBinding = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(object_getClass(target)), NSStringFromSelector(setter)];
        return YES;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static BOOL DKInsResumeRealPlayer(UIViewController *interactionVC) {
    NSArray *targets = DKInsCollectPlayerTargets(interactionVC, nil);
    for (id obj in targets) {
        Class cls = object_getClass(obj);
        if (DKFilterMethod(cls, @selector(play), "v", @[])) {
            ((void (*)(id, SEL))objc_msgSend)(obj, @selector(play));
            gDKLastPlayResumeMethod = [NSString stringWithFormat:@"%@.play", NSStringFromClass(cls)];
            return YES;
        }
    }
    return NO;
}

#pragma mark - 原生居中暂停图标抑制与还原（严禁重复显示两个播放按钮）

static void DKInsRestoreSuppressedPauseViews(UIViewController *interactionVC) {
    NSHashTable<UIView *> *set = objc_getAssociatedObject(interactionVC, &kDKInsSuppressedPauseViewsKey);
    for (UIView *v in set.allObjects) {
        DKAdjustPresentationAlphaForOwner(v, kDKInsNativePauseOwner, 1.0);
    }
    [set removeAllObjects];
}

static BOOL DKInsLooksLikeNativePauseIcon(UIView *v, UIView *root, UIView *ourOverlay) {
    if (!v || v == root || v == ourOverlay || [v isDescendantOfView:ourOverlay]) return NO;
    if (v.isHidden || v.alpha < 0.01) return NO;
    NSString *cls = NSStringFromClass(v.class);
    BOOL tokenMatch = ([cls rangeOfString:@"PauseIcon" options:NSCaseInsensitiveSearch].location != NSNotFound)
        || ([cls rangeOfString:@"PauseImage" options:NSCaseInsensitiveSearch].location != NSNotFound)
        || ([cls rangeOfString:@"PlayPauseIcon" options:NSCaseInsensitiveSearch].location != NSNotFound);
    if (tokenMatch) return YES;

    if ([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image != nil) {
        CGRect f = [v convertRect:v.bounds toView:root];
        CGFloat bw = CGRectGetWidth(f), bh = CGRectGetHeight(f);
        if (bw >= 28.0 && bw <= 116.0 && bh >= 28.0 && bh <= 116.0 && fabs(bw - bh) <= 18.0) {
            CGFloat dx = fabs(CGRectGetMidX(f) - CGRectGetMidX(root.bounds));
            CGFloat dy = fabs(CGRectGetMidY(f) - CGRectGetMidY(root.bounds));
            if (dx <= 26.0 && dy <= 44.0) {
                // 确保不是进度条或作者头像组件
                if ([cls rangeOfString:@"Avatar" options:NSCaseInsensitiveSearch].location == NSNotFound
                    && [cls rangeOfString:@"Cover" options:NSCaseInsensitiveSearch].location == NSNotFound) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

static void DKInsSuppressNativePauseIcons(UIViewController *interactionVC, UIView *ourOverlay, BOOL suppress) {
    if (!interactionVC || !interactionVC.isViewLoaded) return;
    if (!suppress) {
        DKInsRestoreSuppressedPauseViews(interactionVC);
        return;
    }
    UIView *root = interactionVC.view;
    NSHashTable<UIView *> *set = objc_getAssociatedObject(interactionVC, &kDKInsSuppressedPauseViewsKey);
    if (!set) {
        set = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(interactionVC, &kDKInsSuppressedPauseViewsKey, set, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 扫描交互容器及其直接父容器（部分版本暂停图标挂载在视频容器视图层）
    NSMutableArray<UIView *> *roots = [NSMutableArray arrayWithObject:root];
    if (root.superview && root.superview != root.window) [roots addObject:root.superview];
    for (UIView *scanRoot in roots) {
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:scanRoot];
        NSUInteger visited = 0;
        while (stack.count > 0 && visited < 80) {
            UIView *cur = stack.lastObject;
            [stack removeLastObject];
            visited++;
            if (cur == ourOverlay) continue;
            if (DKInsLooksLikeNativePauseIcon(cur, root, ourOverlay)) {
                [set addObject:cur];
                DKAdjustPresentationAlphaForOwner(cur, kDKInsNativePauseOwner, 0.0);
                continue;
            }
            for (UIView *sub in cur.subviews) [stack addObject:sub];
        }
    }
}

#pragma mark - 视图挂载与刷新协调

static BOOL DKInsShouldShowControlsOverlay(void) {
    return DKInstagramPlayerControlsActive() || DKPlayerMuteButtonEnabled();
}

static CGRect DKInsDetectVideoRectInInteraction(UIViewController *interactionVC) {
    UIView *root = interactionVC.viewIfLoaded;
    if (!root) return CGRectZero;
    UIViewController *holder = DKInsFindMergeOrVideoVC(interactionVC);
    UIView *holderView = holder.viewIfLoaded;
    if (holderView && holderView.window == root.window) {
        Class displayCls = NSClassFromString(@"TTSampleBufferDisplayLayerView");
        if (displayCls) {
            NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:holderView];
            NSUInteger visited = 0;
            while (stack.count > 0 && visited < 48) {
                UIView *cur = stack.lastObject;
                [stack removeLastObject];
                visited++;
                if ([cur isKindOfClass:displayCls] && !cur.isHidden && CGRectGetWidth(cur.bounds) > 40.0) {
                    return [cur convertRect:cur.bounds toView:root];
                }
                for (UIView *sub in cur.subviews) [stack addObject:sub];
            }
        }
    }
    return root.bounds;
}

static void DKInsScheduleMuteAutoHide(UIViewController *interactionVC) {
    if (!gDKMuteState.controlsTemporarilyAwake || gDKMuteState.isPaused) return;
    double remain = gDKMuteState.tempAwakeUntil - CACurrentMediaTime();
    if (remain <= 0.05) remain = 0.05;
    NSUInteger gen = ++gDKAutoHideGeneration;
    __weak UIViewController *weakVC = interactionVC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(remain * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gen != gDKAutoHideGeneration) return;
        UIViewController *vc = weakVC;
        if (!vc || !vc.isViewLoaded) return;
        DKInstagramPlayerControlsView *overlay = objc_getAssociatedObject(vc, &kDKInsControlsViewKey);
        if (!overlay) return;
        DKPlayerControlPresentation pres = DKPlayerMuteEvaluatePresentation(&gDKMuteState, gDKMuteState.isPaused, CACurrentMediaTime());
        BOOL wantPlay = DKInstagramPlayerControlsActive() && pres.showPlayButton;
        [overlay applyShowPlay:wantPlay showMute:(pres.showMuteButton != 0) muted:(pres.displayMutedIcon != 0) animated:YES];
    });
}

static DKInstagramPlayerControlsView *DKInsEnsureControlsOverlay(UIViewController *interactionVC) {
    if (!interactionVC || !interactionVC.isViewLoaded) return nil;
    if (!gDKMountedInteractionVCs) gDKMountedInteractionVCs = [NSHashTable weakObjectsHashTable];
    [gDKMountedInteractionVCs addObject:interactionVC];

    DKInstagramPlayerControlsView *overlay = objc_getAssociatedObject(interactionVC, &kDKInsControlsViewKey);
    if (!DKInsShouldShowControlsOverlay()) {
        if (overlay) {
            [overlay removeFromSuperview];
            objc_setAssociatedObject(interactionVC, &kDKInsControlsViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKInsSuppressNativePauseIcons(interactionVC, nil, NO);
        return nil;
    }

    UIView *root = interactionVC.view;
    if (!overlay) {
        overlay = [[DKInstagramPlayerControlsView alloc] initWithFrame:root.bounds];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        __weak UIViewController *weakVC = interactionVC;
        overlay.onTapPlay = ^{
            UIViewController *vc = weakVC;
            if (!vc) return;
            DKInsResumeRealPlayer(vc);
        };
        overlay.onTapMute = ^{
            UIViewController *vc = weakVC;
            if (!vc) return;
            DKInsMuteEnsureInit();
            NSArray *targets = DKInsCollectPlayerTargets(vc, nil);
            SEL setter = NULL, getter = NULL;
            char argType = 0, retType = 0;
            id target = DKInsResolveMuteTarget(targets, &setter, &argType, &getter, &retType);
            if (!target) return;

            DKPlayerControlPresentation pres = DKPlayerMuteOnUserToggle(&gDKMuteState, CACurrentMediaTime());
            if (pres.shouldApplyToPlayer) {
                BOOL actual = NO;
                BOOL ok = DKInsWriteTargetMuted(target, setter, argType, getter, retType,
                                                pres.targetMuted != 0, &actual);
                DKPlayerMuteConfirmWrite(&gDKMuteState, ok ? 1 : 0, actual ? 1 : 0);
                if (ok && gDKMuteState.rememberMute) {
                    [NSUserDefaults.standardUserDefaults setBool:(gDKMuteState.userPreferredMuted != 0)
                                                          forKey:DKKeyPlayerMuteSavedState];
                }
                pres = DKPlayerMuteEvaluatePresentation(&gDKMuteState, gDKMuteState.isPaused, CACurrentMediaTime());
            }
            DKInstagramPlayerControlsView *ov = objc_getAssociatedObject(vc, &kDKInsControlsViewKey);
            BOOL wantPlay = DKInstagramPlayerControlsActive() && pres.showPlayButton;
            [ov applyShowPlay:wantPlay showMute:(pres.showMuteButton != 0) muted:(pres.displayMutedIcon != 0) animated:YES];
            DKInsScheduleMuteAutoHide(vc);
        };
        objc_setAssociatedObject(interactionVC, &kDKInsControlsViewKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (overlay.superview != root) [root addSubview:overlay];
    else if (root.subviews.lastObject != overlay) [root bringSubviewToFront:overlay];
    if (!CGRectEqualToRect(overlay.frame, root.bounds)) overlay.frame = root.bounds;
    [overlay setVideoPresentationRect:DKInsDetectVideoRectInInteraction(interactionVC)];
    return overlay;
}

static void DKInsSyncControlsForInteraction(UIViewController *interactionVC, id hintPlayer,
                                            BOOL hasExplicitPause, BOOL explicitPaused, BOOL animated) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKInsSyncControlsForInteraction(interactionVC, hintPlayer, hasExplicitPause, explicitPaused, animated);
        });
        return;
    }
    if (!interactionVC || !interactionVC.isViewLoaded || !interactionVC.view.window) return;
    DKInsMuteEnsureInit();
    gDKMuteState.muteButtonEnabled = DKPlayerMuteButtonEnabled() ? 1 : 0;
    gDKMuteState.rememberMute = DKPlayerMuteRememberEnabled() ? 1 : 0;

    DKInstagramPlayerControlsView *overlay = DKInsEnsureControlsOverlay(interactionVC);
    if (!overlay) return;

    // 评论展开或智能纯净隐藏态时不叠显播放按钮
    if (DKCommentFullPanelOnScreen() || DKSmartCleanChromeIsHidden(interactionVC.view)) {
        [overlay applyShowPlay:NO showMute:NO muted:(gDKMuteState.actualPlayerMuted != 0) animated:NO];
        return;
    }

    gDKActiveInteractionVC = interactionVC;
    id model = DKInsSafeKVC(interactionVC, @"model") ?: DKInsSafeKVC(interactionVC, @"awemeModel");
    NSString *awemeID = DKVideoQualityAwemeID(model);
    DKPlayerContentKind kind = DKInsClassifyContentKind(model);

    NSArray *targets = DKInsCollectPlayerTargets(interactionVC, hintPlayer);
    SEL setter = NULL, getter = NULL;
    char argType = 0, retType = 0;
    id muteTarget = DKInsResolveMuteTarget(targets, &setter, &argType, &getter, &retType);

    BOOL knownPlaying = NO;
    BOOL realPlaying = DKInsReadRealPlayingState(interactionVC, hintPlayer, &knownPlaying);
    BOOL isPaused = hasExplicitPause ? explicitPaused : (knownPlaying ? !realPlaying : (gDKMuteState.isPaused != 0));
    BOOL nativeMuted = muteTarget ? DKInsReadTargetMuted(muteTarget, getter, retType, gDKMuteState.actualPlayerMuted != 0) : NO;

    uint64_t playerToken = (uint64_t)(uintptr_t)(__bridge void *)(muteTarget ?: targets.firstObject);
    uint64_t workHash = DKInsHashString(awemeID);
    double now = CACurrentMediaTime();

    DKPlayerControlPresentation pres = DKPlayerMuteOnContextSync(
        &gDKMuteState, playerToken, workHash, kind,
        muteTarget != nil ? 1 : 0, nativeMuted ? 1 : 0, isPaused ? 1 : 0, now);

    if (pres.shouldApplyToPlayer && muteTarget) {
        BOOL actualAfter = nativeMuted;
        BOOL ok = DKInsWriteTargetMuted(muteTarget, setter, argType, getter, retType,
                                        pres.targetMuted != 0, &actualAfter);
        DKPlayerMuteConfirmWrite(&gDKMuteState, ok ? 1 : 0, actualAfter ? 1 : 0);
        pres = DKPlayerMuteEvaluatePresentation(&gDKMuteState, isPaused ? 1 : 0, now);
    }

    BOOL wantInsPlay = DKInstagramPlayerControlsActive() && (kind != DKPlayerContentLive) && pres.showPlayButton;
    DKInsSuppressNativePauseIcons(interactionVC, overlay, wantInsPlay);
    [overlay applyShowPlay:wantInsPlay
                  showMute:(pres.showMuteButton != 0)
                     muted:(pres.displayMutedIcon != 0)
                  animated:animated];
    DKInsScheduleMuteAutoHide(interactionVC);
}

#pragma mark - 生命周期事件入口（由 DKSmartCleanRecall 转发，零重复 Hook）

void DKInsPlayerNotifyPageAppear(UIViewController *interactionVC) {
    DKInsSyncControlsForInteraction(interactionVC, nil, NO, NO, NO);
}

void DKInsPlayerNotifyPageDisappear(UIViewController *interactionVC) {
    if (!interactionVC) return;
    DKInstagramPlayerControlsView *overlay = objc_getAssociatedObject(interactionVC, &kDKInsControlsViewKey);
    [overlay applyShowPlay:NO showMute:NO muted:(gDKMuteState.actualPlayerMuted != 0) animated:NO];
    DKInsSuppressNativePauseIcons(interactionVC, overlay, NO);
}

void DKInsPlayerNotifyWorkSwitched(UIViewController *interactionVC, id model) {
    (void)model;
    DKInsSyncControlsForInteraction(interactionVC, nil, NO, NO, NO);
}

void DKInsPlayerNotifyPause(UIViewController *interactionVC, id player) {
    DKInsSyncControlsForInteraction(interactionVC, player, YES, YES, YES);
}

void DKInsPlayerNotifyPlay(UIViewController *interactionVC, id player, BOOL isPlaying) {
    DKInsSyncControlsForInteraction(interactionVC, player, YES, !isPlaying, YES);
}

void DKInsPlayerNotifyReady(UIViewController *interactionVC, id player) {
    DKInsSyncControlsForInteraction(interactionVC, player, NO, NO, NO);
}

void DKInsPlayerNotifyControllerChanged(UIViewController *playerOrMergeVC, BOOL paused) {
    UIViewController *interactionVC = nil;
    if ([playerOrMergeVC respondsToSelector:NSSelectorFromString(@"currentInteractionController")]) {
        interactionVC = DKFilterObject(playerOrMergeVC, NSSelectorFromString(@"currentInteractionController"));
    }
    if (!interactionVC) interactionVC = gDKActiveInteractionVC;
    if (interactionVC) {
        DKInsSyncControlsForInteraction(interactionVC, playerOrMergeVC, YES, paused, YES);
    }
}

BOOL DKInsPlayerControlsOwnsView(UIView *view) {
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:DKInstagramPlayerControlsView.class]) return YES;
    }
    return NO;
}

void DKInstagramPlayerControlsRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKInstagramPlayerControlsRefresh(); });
        return;
    }
    DKInsMuteEnsureInit();
    gDKMuteState.muteButtonEnabled = DKPlayerMuteButtonEnabled() ? 1 : 0;
    BOOL remember = DKPlayerMuteRememberEnabled();
    gDKMuteState.rememberMute = remember ? 1 : 0;
    if (remember) {
        gDKMuteState.userPreferredMuted = DKPrefBool(DKKeyPlayerMuteSavedState) ? 1 : 0;
    } else {
        gDKMuteState.userPreferredMuted = 0;
    }
    for (UIViewController *vc in gDKMountedInteractionVCs.allObjects) {
        if (!DKInsShouldShowControlsOverlay()) {
            DKInsEnsureControlsOverlay(vc);
        } else if (vc.isViewLoaded && vc.view.window) {
            DKInsSyncControlsForInteraction(vc, nil, NO, NO, NO);
        }
    }
}

NSString *DKInstagramPlayerControlsStatus(void) {
    DKInsMuteEnsureInit();
    return [NSString stringWithFormat:
        @"PlayerControls: insPlay=%d muteBtn=%d remember=%d prefMuted=%d sessionMuted=%d actualMuted=%d "
        @"supported=%d paused=%d binding=[%@] resume=[%@]",
        DKInstagramPlayerControlsActive(),
        gDKMuteState.muteButtonEnabled,
        gDKMuteState.rememberMute,
        gDKMuteState.userPreferredMuted,
        gDKMuteState.sessionItemMuted,
        gDKMuteState.actualPlayerMuted,
        gDKMuteState.activePlayerSupported,
        gDKMuteState.isPaused,
        gDKLastMuteBinding,
        gDKLastPlayResumeMethod];
}

%ctor {
    // 从后台恢复前台时重新同步真实播放器静音态，避免宿主 AudioSession 重建导致静音失效。
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        UIViewController *vc = gDKActiveInteractionVC;
        if (vc && vc.isViewLoaded && vc.view.window) {
            DKInsSyncControlsForInteraction(vc, nil, NO, NO, NO);
        }
    }];
}
