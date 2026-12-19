// 信息流和详情视频的正在播放信息写入开关。
// 兼容抖音 41.5+：解耦宿主私有类 selector 守卫，并直接兜底拦截 MPNowPlayingInfoCenter，
// 防止视频播放经由任意 ObjC/Swift 链路占用灵动岛与控制中心；「听抖音」与音乐播放不受影响。

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <MediaPlayer/MPNowPlayingInfoCenter.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSHashTable<AWEFeedBackgroundPlayManager *> *gDKFeedNowPlayingManagers;
static BOOL gDKClearingFeedNowPlaying;

static BOOL DKFeedNowPlayingBlocked(void) {
    return DKPrefBool(DKKeyBlockFeedNowPlaying) && !(NSThread.isMainThread && gDKClearingFeedNowPlaying);
}

static BOOL DKVCNameIsAudioExperience(NSString *clsName) {
    if (!clsName.length) return NO;
    return [clsName containsString:@"ListenFeed"]
        || [clsName containsString:@"AWEMusic"]
        || [clsName containsString:@"MusicPlayer"]
        || [clsName containsString:@"MusicDetail"]
        || [clsName containsString:@"LunaMusic"]
        || [clsName containsString:@"IESAudio"];
}

static BOOL DKActiveSceneAllowsNowPlaying(UIViewController *vc, NSUInteger depth) {
    if (!vc || depth > 6) return NO;
    if (DKVCNameIsAudioExperience(NSStringFromClass(vc.class))) return YES;
    if (vc.presentedViewController && DKActiveSceneAllowsNowPlaying(vc.presentedViewController, depth + 1)) {
        return YES;
    }
    if ([vc isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (UINavigationController *)vc;
        if (DKActiveSceneAllowsNowPlaying(nav.topViewController, depth + 1)) return YES;
    } else if ([vc isKindOfClass:UITabBarController.class]) {
        UITabBarController *tbc = (UITabBarController *)vc;
        if (DKActiveSceneAllowsNowPlaying(tbc.selectedViewController, depth + 1)) return YES;
    } else {
        for (UIViewController *child in vc.childViewControllers) {
            if (child.isViewLoaded && !child.view.hidden && child.view.alpha > 0.05
                && DKActiveSceneAllowsNowPlaying(child, depth + 1)) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL DKShouldBlockSystemNowPlayingWrite(void) {
    if (!DKFeedNowPlayingBlocked()) return NO;
    if (!NSThread.isMainThread) return YES;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *win in ws.windows) {
            if (win.hidden || win.windowLevel != UIWindowLevelNormal) continue;
            if (DKActiveSceneAllowsNowPlaying(win.rootViewController, 0)) {
                return NO;
            }
        }
    }
    return YES;
}

static BOOL DKTrackFeedManagerAndCheckBlock(AWEFeedBackgroundPlayManager *manager) {
    if (manager) {
        @synchronized (gDKFeedNowPlayingManagers) {
            [gDKFeedNowPlayingManagers addObject:manager];
        }
    }
    return DKFeedNowPlayingBlocked();
}

static void DKClearSystemNowPlayingCenter(void) {
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    center.nowPlayingInfo = nil;
    center.playbackState = MPNowPlayingPlaybackStateStopped;
}

static void DKClearFeedNowPlaying(void) {
    if (!DKPrefBool(DKKeyBlockFeedNowPlaying)) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKClearFeedNowPlaying(); });
        return;
    }
    NSArray<AWEFeedBackgroundPlayManager *> *managers;
    @synchronized (gDKFeedNowPlayingManagers) {
        managers = gDKFeedNowPlayingManagers.allObjects;
    }
    gDKClearingFeedNowPlaying = YES;
    for (AWEFeedBackgroundPlayManager *manager in managers) {
        if ([manager respondsToSelector:@selector(clearNowPlayingInfo)]) [manager clearNowPlayingInfo];
    }
    gDKClearingFeedNowPlaying = NO;
    if (DKShouldBlockSystemNowPlayingWrite()) DKClearSystemNowPlayingCenter();
}

%group DKFeedNowPlayingManagerPlayback
%hook AWEFeedBackgroundPlayManager
- (void)updateNowPlayingInfoPlayback { if (!DKTrackFeedManagerAndCheckBlock(self)) %orig; }
%end
%end

%group DKFeedNowPlayingManagerRefresh
%hook AWEFeedBackgroundPlayManager
- (void)refreshNowPlayingInfo { if (!DKTrackFeedManagerAndCheckBlock(self)) %orig; }
%end
%end

%group DKFeedNowPlayingManagerRefreshForce
%hook AWEFeedBackgroundPlayManager
- (void)refreshNowPlayingInfoIsForce:(BOOL)force { if (!DKTrackFeedManagerAndCheckBlock(self)) %orig; }
%end
%end

%group DKFeedNowPlayingManagerSetInfo
%hook AWEFeedBackgroundPlayManager
- (void)setNowPlayingInfo:(id)info {
    if (DKTrackFeedManagerAndCheckBlock(self) && info != nil) {
        %orig(nil);
        return;
    }
    %orig(info);
}
%end
%end

%group DKFeedNowPlayingModuleRefresh
%hook AWEAwemeBackgroundPlayModule
- (void)refreshNowPlayingInfoIfNeeded { if (!DKFeedNowPlayingBlocked()) %orig; }
%end
%end

%group DKFeedNowPlayingModuleAfterModel
%hook AWEAwemeBackgroundPlayModule
- (void)updateNowPlayingInfoAfterSetModel { if (!DKFeedNowPlayingBlocked()) %orig; }
%end
%end

%group DKFeedNowPlayingModulePlayback
%hook AWEAwemeBackgroundPlayModule
- (void)updateNowPlayingInfoPlayback { if (!DKFeedNowPlayingBlocked()) %orig; }
%end
%end

%group DKFeedNowPlayingModuleResign
%hook AWEAwemeBackgroundPlayModule
- (BOOL)updateNowPlayingInfoWhenResiginActive { return DKFeedNowPlayingBlocked() ? NO : %orig; }
%end
%end

// The 41.5 video player also decides whether to expose transport controls and
// whether to retain Now Playing on background transitions.
static BOOL DKBlockVideoRemoteControl(AWEPlayVideoViewController *player) {
    if (!NSThread.isMainThread || !DKFeedNowPlayingBlocked()) return NO;
    BOOL video = NO;
    for (UIViewController *vc = player; vc; vc = vc.parentViewController) {
        if (DKVCNameIsAudioExperience(NSStringFromClass(vc.class))) return NO;
        if ([vc isKindOfClass:NSClassFromString(@"AWEFeedTableViewController")]
            || [vc isKindOfClass:NSClassFromString(@"AWEAwemeDetailTableViewController")]) video = YES;
    }
    return video && DKShouldBlockSystemNowPlayingWrite();
}

%group DKVideoRemoteControlEligibility
%hook AWEPlayVideoViewController
- (BOOL)remoteControlActionEnableWithModel:(id)model {
    return DKBlockVideoRemoteControl(self) ? NO : %orig(model);
}
%end
%end

%group DKVideoNowPlayingResignation
%hook AWEPlayVideoViewController
- (BOOL)backgroundPlayForbidResignNowPlaying {
    return DKBlockVideoRemoteControl(self) ? NO : %orig;
}
%end
%end

@interface DKSystemNowPlayingCenterTarget : NSObject
- (void)setNowPlayingInfo:(id)info;
- (void)setPlaybackState:(NSUInteger)state;
@end

%group DKFeedSystemNowPlayingInfoHooks
%hook DKSystemNowPlayingCenterTarget
- (void)setNowPlayingInfo:(id)info {
    if (info != nil && DKShouldBlockSystemNowPlayingWrite()) {
        %orig(nil);
        return;
    }
    %orig(info);
}
%end
%end

%group DKFeedSystemNowPlayingStateHooks
%hook DKSystemNowPlayingCenterTarget
- (void)setPlaybackState:(NSUInteger)state {
    if (state != MPNowPlayingPlaybackStateStopped && DKShouldBlockSystemNowPlayingWrite()) {
        %orig(MPNowPlayingPlaybackStateStopped);
        return;
    }
    %orig(state);
}
%end
%end

%ctor {
    DKSettingsRegister(DKKeyBlockFeedNowPlaying, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyBlockFeedNowPlaying, @"屏蔽视频占用灵动岛",
            @"信息流和详情视频不再写入灵动岛与控制中心的正在播放信息。「听抖音」与音乐播放不受影响。"),
            ^{ DKClearFeedNowPlaying(); });
    });

    gDKFeedNowPlayingManagers = [NSHashTable weakObjectsHashTable];

    Class manager = NSClassFromString(@"AWEFeedBackgroundPlayManager");
    if (manager) {
        if (class_getInstanceMethod(manager, @selector(updateNowPlayingInfoPlayback))) {
            %init(DKFeedNowPlayingManagerPlayback);
        }
        if (class_getInstanceMethod(manager, @selector(refreshNowPlayingInfo))) {
            %init(DKFeedNowPlayingManagerRefresh);
        }
        if (class_getInstanceMethod(manager, @selector(refreshNowPlayingInfoIsForce:))) {
            %init(DKFeedNowPlayingManagerRefreshForce);
        }
        if (class_getInstanceMethod(manager, @selector(setNowPlayingInfo:))) {
            %init(DKFeedNowPlayingManagerSetInfo);
        }
    }

    Class module = NSClassFromString(@"AWEAwemeBackgroundPlayModule");
    if (module) {
        if (class_getInstanceMethod(module, @selector(refreshNowPlayingInfoIfNeeded))) {
            %init(DKFeedNowPlayingModuleRefresh);
        }
        if (class_getInstanceMethod(module, @selector(updateNowPlayingInfoAfterSetModel))) {
            %init(DKFeedNowPlayingModuleAfterModel);
        }
        if (class_getInstanceMethod(module, @selector(updateNowPlayingInfoPlayback))) {
            %init(DKFeedNowPlayingModulePlayback);
        }
        Method resign = class_getInstanceMethod(module, @selector(updateNowPlayingInfoWhenResiginActive));
        if (resign) {
            char type[8] = {0};
            method_getReturnType(resign, type, sizeof(type));
            if (strcmp(type, @encode(BOOL)) == 0) %init(DKFeedNowPlayingModuleResign);
        }
    }

    Class player = NSClassFromString(@"AWEPlayVideoViewController");
    if (class_getInstanceMethod(player, @selector(remoteControlActionEnableWithModel:))) {
        %init(DKVideoRemoteControlEligibility);
    }
    if (class_getInstanceMethod(player, @selector(backgroundPlayForbidResignNowPlaying))) {
        %init(DKVideoNowPlayingResignation);
    }

    Class centerCls = MPNowPlayingInfoCenter.class;
    if (centerCls) {
        if (class_getInstanceMethod(centerCls, NSSelectorFromString(@"setNowPlayingInfo:"))) {
            %init(DKFeedSystemNowPlayingInfoHooks, DKSystemNowPlayingCenterTarget = centerCls);
        }
        if (class_getInstanceMethod(centerCls, NSSelectorFromString(@"setPlaybackState:"))) {
            %init(DKFeedSystemNowPlayingStateHooks, DKSystemNowPlayingCenterTarget = centerCls);
        }
    }

    if (DKPrefBool(DKKeyBlockFeedNowPlaying)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            DKClearFeedNowPlaying();
        });
    }
}
