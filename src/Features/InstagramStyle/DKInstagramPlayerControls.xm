//
//  DKInstagramPlayerControls.xm
//  DYKiller / Dye
//
//  INS 播放器控制升级与统一播放器静音管理器实现：
//   - 中央半透明玻璃播放按钮：严格基于「当前 cell 真实用户暂停态」（pauseBySingleClick / isPausedByUserClick / pauseIcon.isStatePaused），
//     绝不把起播缓冲、后台/离屏 cell stop、或评论区开合误判为暂停；
//   - 原生暂停图标抑制：直接 Hook AWEAwemePlayVideoPauseIcon 施加 additive -1.0 合成层透明锁（零闪现、不污染宿主 alpha 逻辑、
//     关闭开关后无损还原），彻底杜绝「两个暂停按钮同时出现」；
//   - 独立圆形静音按钮：仅控制当前播放器音频输出，绝不改动系统音量，不触发播放/暂停；
//   - 统一静音管理器：区分真实静音态、记忆偏好、会话静音、作品/播放器实例切换、直播/广告/图文配乐/合集与后台恢复。
//

#import "DKInstagramPlayerControls.h"
#import "DKInstagramPlayerControlsView.h"
#import "DKInstagramStyle.h"
#import "DKPlayerMutePolicy.h"
#import "DKContentFilter.h"
#import "DKKeys.h"
#import "DKSmartClean.h"
#import "DKSmartCleanChrome.h"
#import "DKTopBarAlpha.h"
#import "DKUtils.h"
#import "DKVideoFullscreen.h"
#import "DKVideoQualityRuntime.h"
#import "DKViewAdjust.h"
#import "DouyinHeaders.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const kDKInsNativePauseOwner = @"ins.native.pause";
static NSString *const kDKInsPauseIconHoldAnimKey = @"DYe.insPauseIconHold";
static char kDKInsControlsViewKey;
static char kDKInsOriginalVolumeKey;
static char kDKInsSuppressedPauseViewsKey;
static char kDKInsCellUserPausedKey;

static DKPlayerMuteState gDKMuteState;
static BOOL gDKMuteStateInited = NO;
static __weak UIViewController *gDKActiveInteractionVC = nil;
static NSHashTable<UIViewController *> *gDKMountedInteractionVCs = nil;
static NSHashTable<UIView *> *gDKSeenPauseIcons = nil;
static NSUInteger gDKAutoHideGeneration = 0;
static NSString *gDKLastMuteBinding = @"none";
static NSString *gDKLastPlayResumeMethod = @"none";
static BOOL gDKInsWritingMute = NO;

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

static BOOL DKInsReadBoolMethod(id obj, NSString *selName, BOOL *foundOut) {
    if (foundOut) *foundOut = NO;
    if (!obj || !selName.length) return NO;
    SEL sel = NSSelectorFromString(selName);
    Class cls = object_getClass(obj);
    if (DKFilterMethod(cls, sel, "B", @[]) || DKFilterMethod(cls, sel, "c", @[])) {
        if (foundOut) *foundOut = YES;
        @try { return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel); }
        @catch (__unused NSException *e) {}
    }
    return NO;
}

#pragma mark - 播放器对象链与同 Cell 兄弟控制器精确定位（绝不跨 Cell 串扰）

static UIViewController *DKInsFindMergeOrVideoVC(UIViewController *interactionVC) {
    if (!interactionVC) return nil;
    Class mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    Class leafCls = NSClassFromString(@"AWEPlayVideoViewController");
    NSInteger depth = 0;
    for (UIViewController *p = interactionVC.parentViewController; p && depth < 3; p = p.parentViewController, depth++) {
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

static UIViewController *DKInsFindSiblingInteractionVC(UIViewController *playerVC) {
    if (!playerVC) return nil;
    Class interCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (!interCls) return nil;
    if ([playerVC isKindOfClass:interCls]) return playerVC;

    // 优先检查宿主直接引用的交互控制器（仅当其确实为 AWEPlayInteractionViewController）
    for (NSString *selName in @[ @"currentInteractionController", @"interactionController", @"interactionDelegate" ]) {
        id candidate = DKFilterObject(playerVC, NSSelectorFromString(selName));
        if (candidate && [candidate isKindOfClass:interCls]) return candidate;
    }

    // 在同一 Cell 容器（向上最多 3 层）内查找兄弟 AWEPlayInteractionViewController，严禁跨 Cell 借用全局 VC！
    NSInteger depth = 0;
    for (UIViewController *p = playerVC.parentViewController; p && depth < 3; p = p.parentViewController, depth++) {
        if ([p isKindOfClass:interCls]) return p;
        for (UIViewController *child in p.childViewControllers) {
            if (child == playerVC) continue;
            if ([child isKindOfClass:interCls]) return child;
            for (UIViewController *grand in child.childViewControllers) {
                if ([grand isKindOfClass:interCls]) return grand;
            }
        }
    }
    return nil;
}

static UIViewController *DKInsFindInteractionForPauseIcon(UIView *pauseIcon) {
    if (!pauseIcon) return nil;
    Class interCls = NSClassFromString(@"AWEPlayInteractionViewController");
    Class mergeCls = NSClassFromString(@"AWEDPlayerViewController_Merge");
    Class leafCls = NSClassFromString(@"AWEPlayVideoViewController");
    for (UIResponder *r = pauseIcon.nextResponder; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) {
            UIViewController *vc = (UIViewController *)r;
            if (interCls && [vc isKindOfClass:interCls]) return vc;
            if ((mergeCls && [vc isKindOfClass:mergeCls]) || (leafCls && [vc isKindOfClass:leafCls])) {
                return DKInsFindSiblingInteractionVC(vc);
            }
            UIViewController *sib = DKInsFindSiblingInteractionVC(vc);
            if (sib) return sib;
        }
    }
    return nil;
}

static BOOL DKInsInteractionIsVisibleInViewport(UIViewController *interactionVC) {
    UIView *root = interactionVC.viewIfLoaded;
    UIWindow *window = root.window;
    if (!window || root.isHidden || root.alpha <= 0.01 || CGRectIsEmpty(root.bounds)) return NO;
    CGRect inWin = [root convertRect:root.bounds toView:window];
    CGRect inter = CGRectIntersection(inWin, window.bounds);
    if (CGRectIsEmpty(inter)) return NO;
    return CGRectGetHeight(inter) >= CGRectGetHeight(window.bounds) * 0.35;
}

static NSArray *DKInsCollectPlayerTargets(UIViewController *interactionVC, id hintPlayer) {
    NSMutableArray *targets = [NSMutableArray arrayWithCapacity:6];
    void (^add)(id) = ^(id obj) {
        if (obj && ![targets containsObject:obj]) [targets addObject:obj];
    };
    UIViewController *holder = DKInsFindMergeOrVideoVC(interactionVC);
    if (holder) {
        add(holder);
        id leaf = DKFilterObject(holder, NSSelectorFromString(@"playerViewController"));
        add(leaf);
        id pc = DKFilterObject(leaf ?: holder, NSSelectorFromString(@"playerController"));
        add(pc);
        id engine = DKFilterObject(pc, NSSelectorFromString(@"videoEngine"));
        add(engine);
    }
    if (hintPlayer) {
        add(hintPlayer);
        id pc = DKFilterObject(hintPlayer, NSSelectorFromString(@"playerController"));
        add(pc);
        add(DKFilterObject(pc, NSSelectorFromString(@"videoEngine")));
    }
    id directPlayer = DKInsSafeKVC(interactionVC, @"videoDelegate") ?: DKInsSafeKVC(interactionVC, @"playerController");
    add(directPlayer);
    if (directPlayer) {
        add(DKFilterObject(directPlayer, NSSelectorFromString(@"playerController")));
        add(DKFilterObject(directPlayer, NSSelectorFromString(@"videoEngine")));
    }
    return targets;
}

/// 严格判断「当前 cell 是否处于用户主动点击暂停态」：
/// 只采信真实用户暂停语义（pauseBySingleClick / isPausedByUserClick / isPausedVideoByHand / pauseIcon.isStatePaused），
/// 绝不把起播缓冲 (!isPlaying)、视频循环瞬态或评论区开关误判为暂停！
static BOOL DKInsReadUserPausedState(UIViewController *interactionVC, id hintPlayer, BOOL *knownOut) {
    if (knownOut) *knownOut = NO;
    NSArray *targets = DKInsCollectPlayerTargets(interactionVC, hintPlayer);
    BOOL sawIndicator = NO;

    for (id obj in targets) {
        BOOL found = NO;
        BOOL val = DKInsReadBoolMethod(obj, @"isPausedByUserClick", &found);
        if (found) {
            sawIndicator = YES;
            if (val) {
                if (knownOut) *knownOut = YES;
                return YES;
            }
        }
        val = DKInsReadBoolMethod(obj, @"pauseBySingleClick", &found);
        if (found) {
            sawIndicator = YES;
            if (val) {
                if (knownOut) *knownOut = YES;
                return YES;
            }
        }
        val = DKInsReadBoolMethod(obj, @"isPausedVideoByHand", &found);
        if (found) {
            sawIndicator = YES;
            if (val) {
                if (knownOut) *knownOut = YES;
                return YES;
            }
        }
        id pauseIcon = DKFilterObject(obj, NSSelectorFromString(@"pauseIcon"));
        if (pauseIcon) {
            BOOL iconFound = NO;
            BOOL iconPaused = DKInsReadBoolMethod(pauseIcon, @"isStatePaused", &iconFound);
            if (iconFound) {
                sawIndicator = YES;
                if (iconPaused) {
                    if (knownOut) *knownOut = YES;
                    return YES;
                }
            }
        }
    }

    if (sawIndicator) {
        if (knownOut) *knownOut = YES;
        return NO;
    }
    NSNumber *cached = objc_getAssociatedObject(interactionVC, &kDKInsCellUserPausedKey);
    if (cached) {
        if (knownOut) *knownOut = YES;
        return cached.boolValue;
    }
    return NO;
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
            @[ @"setMute:", @"mute" ],
            @[ @"setMute:", @"isMute" ],
            @[ @"setMuted:", @"isMuted" ],
            @[ @"setMuted:", @"isMute" ],
            @[ @"setMute:", @"isMuted" ],
            @[ @"setIsMuted:", @"isMuted" ],
        ];
        volPairs = @[
            @[ @"setVolume:", @"volume" ],
        ];
    });

    // 1. 优先使用专用 BOOL 静音接口（AWEDPlayerViewController_Merge / TTVideoEngine / IESVideoPlayer 均无损保留原音量）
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
    BOOL prevWriting = gDKInsWritingMute;
    gDKInsWritingMute = YES;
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
    } @finally {
        gDKInsWritingMute = prevWriting;
    }
}

/// 同步写入整条播放器对象链（MergeVC / PlayVideoVC / PlayerController / VideoEngine），避免宿主子层与外层状态分裂导致滑多几个视频后失灵。
static BOOL DKInsWriteChainMuted(NSArray *targets, BOOL wantMuted, BOOL *actualAfterOut) {
    BOOL anyOK = NO;
    BOOL firstActual = wantMuted;
    BOOL hasFirst = NO;
    for (id obj in targets) {
        SEL s = NULL, g = NULL;
        char at = 0, rt = 0;
        id t = DKInsResolveMuteTarget(@[ obj ], &s, &at, &g, &rt);
        if (!t || !s) continue;
        BOOL actual = wantMuted;
        if (DKInsWriteTargetMuted(t, s, at, g, rt, wantMuted, &actual)) {
            anyOK = YES;
            if (!hasFirst) {
                hasFirst = YES;
                firstActual = actual;
            }
        }
    }
    if (actualAfterOut) *actualAfterOut = firstActual;
    return anyOK;
}

static BOOL DKInsShouldEnforceMuteForPlayerVC(id playerVC) {
    DKInsMuteEnsureInit();
    gDKMuteState.rememberMute = DKPlayerMuteRememberEnabled() ? 1 : 0;
    BOOL wantMute = gDKMuteState.rememberMute
        ? (gDKMuteState.userPreferredMuted != 0)
        : (gDKMuteState.sessionItemMuted != 0);
    if (!wantMute) return NO;
    if (!playerVC) return gDKMuteState.rememberMute != 0;
    id model = DKInsSafeKVC(playerVC, @"model") ?: DKInsSafeKVC(playerVC, @"awemeModel");
    if (!model && [playerVC isKindOfClass:UIViewController.class]) {
        UIViewController *inter = DKInsFindSiblingInteractionVC((UIViewController *)playerVC);
        model = DKInsSafeKVC(inter, @"model") ?: DKInsSafeKVC(inter, @"awemeModel");
    }
    if (model && !DKPlayerContentSupportsAutoMute(DKInsClassifyContentKind(model))) return NO;
    if (!gDKMuteState.rememberMute && model) {
        NSString *itemID = DKInsSafeKVC(model, @"itemID");
        uint64_t h = DKInsHashString(itemID);
        if (h != 0 && gDKMuteState.activeWorkHash != 0 && h != gDKMuteState.activeWorkHash) {
            return NO;
        }
    }
    return YES;
}

static void DKInsEnforceMuteOnPlayerChain(id playerVC) {
    if (!playerVC || gDKInsWritingMute || !DKInsShouldEnforceMuteForPlayerVC(playerVC)) return;
    NSMutableArray *chain = [NSMutableArray arrayWithCapacity:4];
    [chain addObject:playerVC];
    id leaf = DKFilterObject(playerVC, NSSelectorFromString(@"playerViewController"));
    if (leaf && ![chain containsObject:leaf]) [chain addObject:leaf];
    id pc = DKFilterObject(leaf ?: playerVC, NSSelectorFromString(@"playerController"));
    if (pc && ![chain containsObject:pc]) [chain addObject:pc];
    id engine = DKFilterObject(pc, NSSelectorFromString(@"videoEngine"));
    if (engine && ![chain containsObject:engine]) [chain addObject:engine];
    DKInsWriteChainMuted(chain, YES, NULL);
}

static BOOL DKInsResumeRealPlayer(UIViewController *interactionVC) {
    NSArray *targets = DKInsCollectPlayerTargets(interactionVC, nil);
    // 1. 优先调用原生带状态同步的恢复方法（自动清除 pauseBySingleClick / isPausedByUserClick 与 pauseIcon）
    for (id obj in targets) {
        Class cls = object_getClass(obj);
        for (NSString *selName in @[ @"feed_playWithAnimation", @"playWithAnimation" ]) {
            SEL sel = NSSelectorFromString(selName);
            if (DKFilterMethod(cls, sel, "v", @[])) {
                @try {
                    ((void (*)(id, SEL))objc_msgSend)(obj, sel);
                    gDKLastPlayResumeMethod = [NSString stringWithFormat:@"%@.%@", NSStringFromClass(cls), selName];
                    return YES;
                } @catch (__unused NSException *e) {}
            }
        }
    }
    // 2. 次选：先清零用户暂停标志并隐藏 pauseIcon，再调用兼容 BOOL/void 返回类型的 play
    for (id obj in targets) {
        Class cls = object_getClass(obj);
        BOOL isBoolPlay = DKFilterMethod(cls, @selector(play), "B", @[]) || DKFilterMethod(cls, @selector(play), "c", @[]);
        BOOL isVoidPlay = !isBoolPlay && DKFilterMethod(cls, @selector(play), "v", @[]);
        if (!isBoolPlay && !isVoidPlay) continue;
        @try {
            SEL clearClick = NSSelectorFromString(@"updatePauseBySingleClick:");
            if (DKFilterMethod(cls, clearClick, "v", @[@"B"]) || DKFilterMethod(cls, clearClick, "v", @[@"c"])) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, clearClick, NO);
            }
            SEL clearUser = NSSelectorFromString(@"setIsPausedByUserClick:");
            if (DKFilterMethod(cls, clearUser, "v", @[@"B"]) || DKFilterMethod(cls, clearUser, "v", @[@"c"])) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(obj, clearUser, NO);
            }
            SEL hideIcon = NSSelectorFromString(@"hidePauseIcon");
            if (DKFilterMethod(cls, hideIcon, "v", @[])) {
                ((void (*)(id, SEL))objc_msgSend)(obj, hideIcon);
            }
            if (isBoolPlay) {
                ((BOOL (*)(id, SEL))objc_msgSend)(obj, @selector(play));
            } else {
                ((void (*)(id, SEL))objc_msgSend)(obj, @selector(play));
            }
            gDKLastPlayResumeMethod = [NSString stringWithFormat:@"%@.play(%s)", NSStringFromClass(cls), isBoolPlay ? "BOOL" : "void"];
            return YES;
        } @catch (__unused NSException *e) {}
    }
    return NO;
}

#pragma mark - 原生居中暂停图标抑制与还原（严禁重复显示两个播放按钮或暂停/恢复瞬间闪现）

static char kDKInsPauseIconMaskKey;

static void DKInsApplyNativePauseIconHold(UIView *pauseIcon, BOOL hold) {
    if (!pauseIcon) return;
    if (!gDKSeenPauseIcons) gDKSeenPauseIcons = [NSHashTable weakObjectsHashTable];
    [gDKSeenPauseIcons addObject:pauseIcon];
    CALayer *layer = pauseIcon.layer;
    if (!layer) return;
    if (hold) {
        // 1. 模型层 0×0 零透明 CALayer.mask：完全免疫宿主 [layer removeAllAnimations] 与 UIView 显隐动画，
        //    彻底根治单击暂停与单击恢复播放时原生白色暂停三角一闪而过！
        CALayer *mask = objc_getAssociatedObject(pauseIcon, &kDKInsPauseIconMaskKey);
        if (!mask) {
            mask = [CALayer layer];
            mask.backgroundColor = UIColor.clearColor.CGColor;
            mask.opacity = 0.0f;
            mask.bounds = CGRectZero;
            mask.frame = CGRectZero;
            objc_setAssociatedObject(pauseIcon, &kDKInsPauseIconMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (layer.mask != mask) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            layer.mask = mask;
            [CATransaction commit];
        }
        // 2. 合成层加法抑制双保险（kCAFillModeBoth 确保起止零空窗）
        if (![layer animationForKey:kDKInsPauseIconHoldAnimKey]) {
            CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
            op.additive = YES;
            op.fromValue = op.toValue = @(-1.0);
            op.duration = 0.0;
            op.fillMode = kCAFillModeBoth;
            op.removedOnCompletion = NO;
            [layer addAnimation:op forKey:kDKInsPauseIconHoldAnimKey];
        }
    } else {
        CALayer *mask = objc_getAssociatedObject(pauseIcon, &kDKInsPauseIconMaskKey);
        if (mask && layer.mask == mask) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            layer.mask = nil;
            [CATransaction commit];
        }
        objc_setAssociatedObject(pauseIcon, &kDKInsPauseIconMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [layer removeAnimationForKey:kDKInsPauseIconHoldAnimKey];
    }
}

static void DKInsHoldPauseIconOnMerge(id mergeVC) {
    if (!mergeVC || !DKInstagramPlayerControlsActive()) return;
    id icon = DKFilterObject(mergeVC, NSSelectorFromString(@"pauseIcon"));
    if ([icon isKindOfClass:UIView.class]) {
        DKInsApplyNativePauseIconHold((UIView *)icon, YES);
    }
    id leaf = DKFilterObject(mergeVC, NSSelectorFromString(@"playerViewController"));
    id leafIcon = leaf ? DKFilterObject(leaf, NSSelectorFromString(@"pauseIcon")) : nil;
    if ([leafIcon isKindOfClass:UIView.class]) {
        DKInsApplyNativePauseIconHold((UIView *)leafIcon, YES);
    }
}

static void DKInsRestoreSuppressedPauseViews(UIViewController *interactionVC) {
    NSHashTable<UIView *> *set = objc_getAssociatedObject(interactionVC, &kDKInsSuppressedPauseViewsKey);
    for (UIView *v in set.allObjects) {
        DKInsApplyNativePauseIconHold(v, NO);
        DKAdjustPresentationAlphaForOwner(v, kDKInsNativePauseOwner, 1.0);
    }
    [set removeAllObjects];
}

static void DKInsSuppressNativePauseIcons(UIViewController *interactionVC, BOOL suppress) {
    if (!interactionVC) return;
    if (!suppress) {
        DKInsRestoreSuppressedPauseViews(interactionVC);
        return;
    }
    NSHashTable<UIView *> *set = objc_getAssociatedObject(interactionVC, &kDKInsSuppressedPauseViewsKey);
    if (!set) {
        set = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(interactionVC, &kDKInsSuppressedPauseViewsKey, set, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // 直接通过兄弟 AWEDPlayerViewController_Merge / AWEPlayVideoViewController 的 pauseIcon 属性施加合成层压制
    UIViewController *holder = DKInsFindMergeOrVideoVC(interactionVC);
    if (holder) {
        id icon = DKFilterObject(holder, NSSelectorFromString(@"pauseIcon"));
        if ([icon isKindOfClass:UIView.class]) {
            [set addObject:icon];
            DKInsApplyNativePauseIconHold((UIView *)icon, YES);
        }
        id leaf = DKFilterObject(holder, NSSelectorFromString(@"playerViewController"));
        id leafIcon = leaf ? DKFilterObject(leaf, NSSelectorFromString(@"pauseIcon")) : nil;
        if ([leafIcon isKindOfClass:UIView.class]) {
            [set addObject:leafIcon];
            DKInsApplyNativePauseIconHold((UIView *)leafIcon, YES);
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

static void DKInsSyncControlsForInteraction(UIViewController *interactionVC, id hintPlayer,
                                            BOOL hasExplicitPause, BOOL explicitPaused, BOOL animated);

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
        BOOL cellPaused = [objc_getAssociatedObject(vc, &kDKInsCellUserPausedKey) boolValue];
        DKPlayerControlPresentation pres = DKPlayerMuteEvaluatePresentation(&gDKMuteState, cellPaused ? 1 : 0, CACurrentMediaTime());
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
        DKInsSuppressNativePauseIcons(interactionVC, NO);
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
            if (DKInsResumeRealPlayer(vc)) {
                objc_setAssociatedObject(vc, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKInsSyncControlsForInteraction(vc, nil, YES, NO, YES);
            }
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
                BOOL ok = DKInsWriteChainMuted(targets, pres.targetMuted != 0, &actual);
                DKPlayerMuteConfirmWrite(&gDKMuteState, ok ? 1 : 0, actual ? 1 : 0);
                if (ok && gDKMuteState.rememberMute) {
                    [NSUserDefaults.standardUserDefaults setBool:(gDKMuteState.userPreferredMuted != 0)
                                                          forKey:DKKeyPlayerMuteSavedState];
                }
                BOOL cellPaused = [objc_getAssociatedObject(vc, &kDKInsCellUserPausedKey) boolValue];
                pres = DKPlayerMuteEvaluatePresentation(&gDKMuteState, cellPaused ? 1 : 0, CACurrentMediaTime());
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

static BOOL DKInsViewIsVisibleInViewport(UIView *view) {
    UIWindow *window = view.window;
    if (!window || view.isHidden || view.alpha <= 0.01 || CGRectIsEmpty(view.bounds)) return NO;
    CGRect inWin = [view convertRect:view.bounds toView:window];
    CGRect inter = CGRectIntersection(inWin, window.bounds);
    return !CGRectIsEmpty(inter) && CGRectGetHeight(inter) >= 24.0;
}

static void DKInsNotifyPauseStateFallbackIfVisible(UIView *view, BOOL paused, BOOL animated) {
    if (DKInsViewIsVisibleInViewport(view)) {
        DKTopBarPauseVisibilitySetPaused(paused, animated);
    }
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

    // 无论 INS 播放按钮与静音按钮是否开启，均同步当前可见视频的真实暂停态至「暂停时显示顶部按钮」开关。
    BOOL visibleOnScreen = DKInsInteractionIsVisibleInViewport(interactionVC);
    if (visibleOnScreen && !DKCommentFullPanelOnScreen()) {
        BOOL knownPause = NO;
        BOOL realPause = DKInsReadUserPausedState(interactionVC, hintPlayer, &knownPause);
        BOOL resolvedPaused = hasExplicitPause ? explicitPaused : (knownPause ? realPause : NO);
        objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @(resolvedPaused), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKTopBarPauseVisibilitySetPaused(resolvedPaused, animated);
    }

    DKInstagramPlayerControlsView *overlay = DKInsEnsureControlsOverlay(interactionVC);
    if (!overlay) return;

    // 只要 INS 播放按钮开启，即刻压制本 cell 原生 AWEAwemePlayVideoPauseIcon，绝不出现双暂停按钮
    DKInsSuppressNativePauseIcons(interactionVC, DKInstagramPlayerControlsActive());

    // 离屏预加载 cell 或已被滑走的旧 cell 绝不允许篡改全局活跃播放态或把播放按钮留在屏上
    if (!visibleOnScreen) {
        if (!hasExplicitPause || !explicitPaused) {
            objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [overlay applyShowPlay:NO showMute:NO muted:(gDKMuteState.actualPlayerMuted != 0) animated:NO];
        return;
    }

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

    BOOL knownUserPaused = NO;
    BOOL realUserPaused = DKInsReadUserPausedState(interactionVC, hintPlayer, &knownUserPaused);
    BOOL isPaused = hasExplicitPause ? explicitPaused : (knownUserPaused ? realUserPaused : NO);
    objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @(isPaused), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    BOOL nativeMuted = muteTarget ? DKInsReadTargetMuted(muteTarget, getter, retType, gDKMuteState.actualPlayerMuted != 0) : NO;
    uint64_t playerToken = (uint64_t)(uintptr_t)(__bridge void *)(muteTarget ?: targets.firstObject);
    uint64_t workHash = DKInsHashString(awemeID);
    double now = CACurrentMediaTime();

    DKPlayerControlPresentation pres = DKPlayerMuteOnContextSync(
        &gDKMuteState, playerToken, workHash, kind,
        muteTarget != nil ? 1 : 0, nativeMuted ? 1 : 0, isPaused ? 1 : 0, now);

    if (pres.shouldApplyToPlayer && muteTarget) {
        BOOL actualAfter = nativeMuted;
        BOOL ok = DKInsWriteChainMuted(targets, pres.targetMuted != 0, &actualAfter);
        DKPlayerMuteConfirmWrite(&gDKMuteState, ok ? 1 : 0, actualAfter ? 1 : 0);
        pres = DKPlayerMuteEvaluatePresentation(&gDKMuteState, isPaused ? 1 : 0, now);
    }

    BOOL wantInsPlay = DKInstagramPlayerControlsActive() && (kind != DKPlayerContentLive) && pres.showPlayButton;
    [overlay applyShowPlay:wantInsPlay
                  showMute:(pres.showMuteButton != 0)
                     muted:(pres.displayMutedIcon != 0)
                  animated:animated];
    DKInsScheduleMuteAutoHide(interactionVC);
}

#pragma mark - 生命周期事件入口（由 DKSmartCleanRecall 转发）

void DKInsPlayerNotifyPageAppear(UIViewController *interactionVC) {
    // 切入新页面或评论区关闭恢复时，按真实用户暂停态同步，绝不沿用上一页残留 paused 态
    DKInsSyncControlsForInteraction(interactionVC, nil, NO, NO, NO);
}

void DKInsPlayerNotifyPageDisappear(UIViewController *interactionVC) {
    if (!interactionVC) return;
    objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DKInstagramPlayerControlsView *overlay = objc_getAssociatedObject(interactionVC, &kDKInsControlsViewKey);
    [overlay applyShowPlay:NO showMute:NO muted:(gDKMuteState.actualPlayerMuted != 0) animated:NO];
}

void DKInsPlayerNotifyWorkSwitched(UIViewController *interactionVC, id model) {
    (void)model;
    if (interactionVC) {
        objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKInsSyncControlsForInteraction(interactionVC, nil, YES, NO, NO);
}

void DKInsPlayerNotifyPause(UIViewController *interactionVC, id player) {
    // 宿主 stop/pause 回调包含离屏切换、缓冲与评论联动，严禁无条件强置 paused=YES；
    // 必须校验本 cell 的真实用户点击暂停态。
    DKInsSyncControlsForInteraction(interactionVC, player, NO, NO, YES);
}

void DKInsPlayerNotifyPlay(UIViewController *interactionVC, id player, BOOL isPlaying) {
    if (isPlaying) {
        if (interactionVC) {
            objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        DKInsSyncControlsForInteraction(interactionVC, player, YES, NO, YES);
    } else {
        DKInsSyncControlsForInteraction(interactionVC, player, NO, NO, YES);
    }
}

void DKInsPlayerNotifyReady(UIViewController *interactionVC, id player) {
    DKInsSyncControlsForInteraction(interactionVC, player, NO, NO, NO);
}

void DKInsPlayerNotifyControllerChanged(UIViewController *playerOrMergeVC, BOOL paused) {
    // 严格只定位同一 cell 的兄弟 AWEPlayInteractionViewController，严禁退回 gDKActiveInteractionVC 导致离屏 cell 污染当前播放视频！
    UIViewController *interactionVC = DKInsFindSiblingInteractionVC(playerOrMergeVC);
    if (!interactionVC) return;
    if (!paused) {
        objc_setAssociatedObject(interactionVC, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(interactionVC, playerOrMergeVC, YES, NO, YES);
    } else {
        DKInsSyncControlsForInteraction(interactionVC, playerOrMergeVC, NO, NO, YES);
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
    BOOL holdNativePause = DKInstagramPlayerControlsActive();
    for (UIView *icon in gDKSeenPauseIcons.allObjects) {
        DKInsApplyNativePauseIconHold(icon, holdNativePause);
    }
    for (UIViewController *vc in gDKMountedInteractionVCs.allObjects) {
        DKInstagramPlayerControlsView *overlay = objc_getAssociatedObject(vc, &kDKInsControlsViewKey);
        if (overlay) [overlay refreshAppearance];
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

#pragma mark - 原生暂停图标与用户点击暂停状态直接 Hook（根治双暂停按钮与误显）

@interface AWEAwemePlayVideoPauseIcon : UIImageView
@end

%group DKInsPauseIconHooks
%hook AWEAwemePlayVideoPauseIcon

- (instancetype)init {
    id r = %orig;
    if (r && DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold(r, YES);
    }
    return r;
}

- (instancetype)initWithFrame:(CGRect)frame {
    id r = %orig;
    if (r && DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold(r, YES);
    }
    return r;
}

- (void)didMoveToSuperview {
    %orig;
    if (self.superview) {
        DKInsApplyNativePauseIconHold(self, DKInstagramPlayerControlsActive());
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        DKInsApplyNativePauseIconHold(self, DKInstagramPlayerControlsActive());
    }
}

- (void)layoutSubviews {
    %orig;
    if (DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold(self, YES);
    }
}

- (void)setAlpha:(CGFloat)alpha {
    %orig;
    if (DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold(self, YES);
    }
}

- (void)setHidden:(BOOL)hidden {
    %orig;
    if (!hidden && DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold(self, YES);
    }
}

- (void)setImage:(UIImage *)image {
    %orig;
    if (DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold(self, YES);
    }
}

- (void)playAnimationWithPaused:(BOOL)paused duration:(double)duration {
    BOOL hold = DKInstagramPlayerControlsActive();
    DKInsApplyNativePauseIconHold(self, hold);
    %orig;
    // 宿主 %orig 内部会调用 removeAllAnimations 并重写图层动画，必须在 %orig 之后再次锚定 mask + hold，
    // 彻底杜绝点击暂停与点击继续播放时原生暂停图标一闪而过！
    DKInsApplyNativePauseIconHold(self, hold);
    UIViewController *inter = DKInsFindInteractionForPauseIcon(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @(paused), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, nil, YES, paused, YES);
    } else {
        DKInsNotifyPauseStateFallbackIfVisible(self, paused, YES);
    }
}

- (void)playAnimationWithPaused:(BOOL)paused duration:(double)duration customPauseIcon:(id)customIcon {
    BOOL hold = DKInstagramPlayerControlsActive();
    DKInsApplyNativePauseIconHold(self, hold);
    %orig;
    DKInsApplyNativePauseIconHold(self, hold);
    UIViewController *inter = DKInsFindInteractionForPauseIcon(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @(paused), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, nil, YES, paused, YES);
    } else {
        DKInsNotifyPauseStateFallbackIfVisible(self, paused, YES);
    }
}

- (void)dimissPauseIcon {
    BOOL hold = DKInstagramPlayerControlsActive();
    DKInsApplyNativePauseIconHold(self, hold);
    %orig;
    DKInsApplyNativePauseIconHold(self, hold);
    UIViewController *inter = DKInsFindInteractionForPauseIcon(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, nil, YES, NO, YES);
    } else {
        DKInsNotifyPauseStateFallbackIfVisible(self, NO, YES);
    }
}

- (void)reset {
    BOOL hold = DKInstagramPlayerControlsActive();
    DKInsApplyNativePauseIconHold(self, hold);
    %orig;
    DKInsApplyNativePauseIconHold(self, hold);
    UIViewController *inter = DKInsFindInteractionForPauseIcon(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, nil, YES, NO, NO);
    } else {
        DKInsNotifyPauseStateFallbackIfVisible(self, NO, NO);
    }
}

%end
%end

%group DKInsMergePlayerPauseHooks
%hook AWEDPlayerViewController_Merge

- (void)setPauseIcon:(id)pauseIcon {
    %orig;
    if ([pauseIcon isKindOfClass:UIView.class] && DKInstagramPlayerControlsActive()) {
        DKInsApplyNativePauseIconHold((UIView *)pauseIcon, YES);
    }
}

- (void)showPauseIcon {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, YES, YES);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, YES, YES);
    }
}

- (void)hidePauseIcon {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, NO, YES);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, NO, YES);
    }
}

- (void)resetPauseIcon {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, NO, NO);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, NO, NO);
    }
}

- (void)pauseWithAnimation {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
}

- (void)feed_pauseWithAnimation {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
}

- (void)updatePauseBySingleClick:(BOOL)paused {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @(paused), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, paused, YES);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, paused, YES);
    }
}

- (void)setIsPausedByUserClick:(BOOL)paused {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @(paused), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, paused, YES);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, paused, YES);
    }
}

- (void)feed_playWithAnimation {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, NO, YES);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, NO, YES);
    }
}

- (void)playWithAnimation {
    DKInsHoldPauseIconOnMerge(self);
    %orig;
    DKInsHoldPauseIconOnMerge(self);
    DKInsEnforceMuteOnPlayerChain(self);
    UIViewController *inter = DKInsFindSiblingInteractionVC(self);
    if (inter) {
        objc_setAssociatedObject(inter, &kDKInsCellUserPausedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        DKInsSyncControlsForInteraction(inter, self, YES, NO, YES);
    } else if (self.isViewLoaded) {
        DKInsNotifyPauseStateFallbackIfVisible(self.view, NO, YES);
    }
}

- (void)setMute:(BOOL)mute {
    if (!gDKInsWritingMute && !mute && DKInsShouldEnforceMuteForPlayerVC(self)) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setMuted:(BOOL)muted {
    if (!gDKInsWritingMute && !muted && DKInsShouldEnforceMuteForPlayerVC(self)) {
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setMuteWithInactiveAudio:(BOOL)mute {
    if (!gDKInsWritingMute && !mute && DKInsShouldEnforceMuteForPlayerVC(self)) {
        %orig(YES);
        return;
    }
    %orig;
}

- (BOOL)play {
    DKInsEnforceMuteOnPlayerChain(self);
    BOOL r = %orig;
    DKInsEnforceMuteOnPlayerChain(self);
    return r;
}

- (void)prepareForDisplay {
    %orig;
    DKInsEnforceMuteOnPlayerChain(self);
}

- (void)playerDidReadyForDisplay:(id)player {
    %orig;
    DKInsEnforceMuteOnPlayerChain(self);
}

%end
%end

%group DKInsLeafVideoMuteHooks
%hook AWEPlayVideoViewController

- (void)setMute:(BOOL)mute {
    if (!gDKInsWritingMute && !mute && DKInsShouldEnforceMuteForPlayerVC(self)) {
        %orig(YES);
        return;
    }
    %orig;
}

%end
%end

%group DKInsLeafVideoMutedHooks
%hook AWEPlayVideoViewController

- (void)setMuted:(BOOL)muted {
    if (!gDKInsWritingMute && !muted && DKInsShouldEnforceMuteForPlayerVC(self)) {
        %orig(YES);
        return;
    }
    %orig;
}

%end
%end

%ctor {
    if (NSClassFromString(@"AWEAwemePlayVideoPauseIcon")) {
        %init(DKInsPauseIconHooks);
    }
    if (NSClassFromString(@"AWEDPlayerViewController_Merge")) {
        %init(DKInsMergePlayerPauseHooks);
    }
    Class leafCls = NSClassFromString(@"AWEPlayVideoViewController");
    if (leafCls && class_getInstanceMethod(leafCls, @selector(setMute:))) {
        %init(DKInsLeafVideoMuteHooks);
    }
    if (leafCls && class_getInstanceMethod(leafCls, @selector(setMuted:))) {
        %init(DKInsLeafVideoMutedHooks);
    }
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
