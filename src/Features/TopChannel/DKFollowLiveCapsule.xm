//
//  DKFollowLiveCapsule.xm
//  DYKiller / Dye
//
//  功能：单独隐藏关注页顶部下方的「N 个直播 ▾」悬浮胶囊（AWEConcernSkylightCapsuleView）。
//  开启后阻止该胶囊展示并隐藏已挂载实例；关闭后实时恢复，不影响其他页面与原生天窗逻辑。
//

#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

@interface AWEConcernSkylightCapsuleView : UIView
+ (BOOL)shouldShowWithFollowFeedDataCount:(long long)dataCount liveCount:(long long)liveCount;
+ (BOOL)shouldShowWithLiveCount:(long long)liveCount;
- (void)showWithAnimated:(BOOL)animated completion:(id)completion;
@end

@interface AWEFollowContainerViewController : UIViewController
- (void)updateSkylightCapsuleView:(BOOL)animated;
@end

static NSHashTable<UIView *> *gDKFollowLiveCapsules = nil;
static NSHashTable<UIViewController *> *gDKFollowContainers = nil;
static BOOL gDKCapsuleApplying = NO;

static inline BOOL DKFollowLiveCapsuleHidden(void) {
    return DKPrefBool(DKKeyHideFollowLiveCapsule);
}

static void DKTrackFollowLiveCapsule(UIView *capsule) {
    if (!capsule) return;
    if (!gDKFollowLiveCapsules) gDKFollowLiveCapsules = [NSHashTable weakObjectsHashTable];
    [gDKFollowLiveCapsules addObject:capsule];
}

static void DKSyncFollowLiveCapsule(UIView *capsule) {
    if (!capsule) return;
    DKTrackFollowLiveCapsule(capsule);
    BOOL hide = DKFollowLiveCapsuleHidden();
    gDKCapsuleApplying = YES;
    if (hide) {
        capsule.hidden = YES;
        capsule.alpha = 0.0;
        capsule.userInteractionEnabled = NO;
    } else {
        capsule.userInteractionEnabled = YES;
    }
    gDKCapsuleApplying = NO;
}

static void DKFollowLiveCapsuleRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKFollowLiveCapsuleRefresh(); });
        return;
    }
    BOOL hide = DKFollowLiveCapsuleHidden();
    for (UIView *capsule in gDKFollowLiveCapsules.allObjects) {
        gDKCapsuleApplying = YES;
        if (hide) {
            capsule.hidden = YES;
            capsule.alpha = 0.0;
            capsule.userInteractionEnabled = NO;
        } else {
            capsule.userInteractionEnabled = YES;
            capsule.hidden = NO;
            capsule.alpha = 1.0;
        }
        gDKCapsuleApplying = NO;
    }
    if (!hide) {
        SEL updateSel = @selector(updateSkylightCapsuleView:);
        for (UIViewController *vc in gDKFollowContainers.allObjects) {
            if ([vc respondsToSelector:updateSel]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, updateSel, NO);
            }
        }
    }
}

%group DKFollowLiveCapsuleBase

%hook AWEConcernSkylightCapsuleView

- (void)didMoveToSuperview {
    %orig;
    DKSyncFollowLiveCapsule(self);
}

- (void)layoutSubviews {
    %orig;
    if (DKFollowLiveCapsuleHidden()) {
        DKSyncFollowLiveCapsule(self);
    } else {
        DKTrackFollowLiveCapsule(self);
    }
}

- (void)setHidden:(BOOL)hidden {
    if (!gDKCapsuleApplying && DKFollowLiveCapsuleHidden()) {
        DKTrackFollowLiveCapsule(self);
        %orig(YES);
        return;
    }
    %orig;
}

- (void)setAlpha:(CGFloat)alpha {
    if (!gDKCapsuleApplying && DKFollowLiveCapsuleHidden()) {
        DKTrackFollowLiveCapsule(self);
        %orig(0.0);
        return;
    }
    %orig;
}

%end

%end

%group DKFollowLiveCapsuleShowHook

%hook AWEConcernSkylightCapsuleView

- (void)showWithAnimated:(BOOL)animated completion:(id)completion {
    DKTrackFollowLiveCapsule(self);
    if (DKFollowLiveCapsuleHidden()) {
        DKSyncFollowLiveCapsule(self);
        if (completion) {
            void (^blk)(void) = completion;
            blk();
        }
        return;
    }
    %orig;
}

%end

%end

%group DKFollowLiveCapsuleClassDataCountHook

%hook AWEConcernSkylightCapsuleView

+ (BOOL)shouldShowWithFollowFeedDataCount:(long long)dataCount liveCount:(long long)liveCount {
    if (DKFollowLiveCapsuleHidden()) return NO;
    return %orig;
}

%end

%end

%group DKFollowLiveCapsuleClassLiveCountHook

%hook AWEConcernSkylightCapsuleView

+ (BOOL)shouldShowWithLiveCount:(long long)liveCount {
    if (DKFollowLiveCapsuleHidden()) return NO;
    return %orig;
}

%end

%end

%group DKFollowContainerTrackHook

%hook AWEFollowContainerViewController

- (void)viewDidLoad {
    %orig;
    if (!gDKFollowContainers) gDKFollowContainers = [NSHashTable weakObjectsHashTable];
    [gDKFollowContainers addObject:self];
}

%end

%end

%ctor {
    DKSettingsRegister(DKKeyHideFollowLiveCapsule, ^AWESettingItemModel *{
        AWESettingItemModel *item = DKMakeSwitch(DKKeyHideFollowLiveCapsule, @"隐藏关注页直播胶囊",
            @"隐藏关注页顶部下方的「N 个直播 ▾」悬浮提示胶囊；开启后不再显示，关闭后实时恢复。");
        DKSettingsOnChange(item, ^{ DKFollowLiveCapsuleRefresh(); });
        return item;
    });

    Class capsuleCls = NSClassFromString(@"AWEConcernSkylightCapsuleView");
    if (capsuleCls) {
        %init(DKFollowLiveCapsuleBase);
        if (class_getInstanceMethod(capsuleCls, @selector(showWithAnimated:completion:))) {
            %init(DKFollowLiveCapsuleShowHook);
        }
        if (class_getClassMethod(capsuleCls, @selector(shouldShowWithFollowFeedDataCount:liveCount:))) {
            %init(DKFollowLiveCapsuleClassDataCountHook);
        }
        if (class_getClassMethod(capsuleCls, @selector(shouldShowWithLiveCount:))) {
            %init(DKFollowLiveCapsuleClassLiveCountHook);
        }
    }
    if (NSClassFromString(@"AWEFollowContainerViewController")) {
        %init(DKFollowContainerTrackHook);
    }
}
