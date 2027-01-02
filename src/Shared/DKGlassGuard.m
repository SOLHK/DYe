//
//  DKGlassGuard.m
//

#import "DKGlassGuard.h"
#import "DKKeys.h"

static NSSet<NSString *> *DKGlassGatedKeySet(void) {
    static NSSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSSet setWithObjects:
               @"DYKillerGlassMotion.settings",
               @"DYKillerGlassMotion.enabled",
               DKKeyCommentGlass,
               DKKeyCommentGlassClear,
               DKKeySharePanelGlass,
               DKKeySharePanelGlassClear,
               DKKeyFeedMenuGlass,
               DKKeyFeedMenuGlassClear,
               DKKeyInnerNotiGlass,
               DKKeyInnerNotiGlassClear,
               DKKeyInnerNotiCorner,
               DKKeyTipsGlass,
               DKKeyTipsGlassClear,
               DKKeyChatInputGlass,
               DKKeyChatInputGlassClear,
               DKKeyChatTopCustomPage,
               DKKeyChatTopBlur,
               DKKeyChatTopCenter,
               DKKeyChatTopStreakPosition,
               DKKeyChatTopOnlinePosition,
               DKKeyNoteDetailGlass,
               DKKeyNoteDetailGlassClear,
               DKKeySearchBarGlassStyle,
               DKKeyPureControlsGlassStyle,
               DKKeyListenFeedGlass,
               DKKeyListenFeedGlassClear,
               DKKeyTopBarGlass,
               DKKeyTopBarGlassClear,
               DKKeyTopBarGlassMatte,
               DKKeyTopBarGlassPinkMist,
               DKKeyTopBarSelectedStyle,
               DKKeyTopBarGlassHeight,
               DKKeyTopBarGlassLength,
               DKKeyTopBarGlassCollapse,
               DKKeyTopBarSiriaiHideLine,
               DKKeyGlassTabBar,
               DKKeyGlassTabBarClear,
               DKKeyGlassTabBarMatte,
               DKKeyGlassTabBarPinkMist,
               DKKeyGlassTabBarSelectedStyle,
               DKKeyGlassTabBarSelectedInk,
               DKKeyGlassTabBarPadPosition,
               DKKeyGlassTabBarCapsuleHeight,
               DKKeyGlassTabBarCapsuleLength,
               DKKeyGlassTabBarPlusSize,
               DKKeyGlassTabBarCollapse,
               DKKeyGlassTabBarCollapseHideDot,
               DKKeySiriaiHideLine,
               DKKeyDockVelocityAdaptiveSpeed,
               DKKeyAudioVizPosition,
               DKKeyAudioVizStyle,
               DKKeyMediaSaveGlass,
               DKKeyMediaSaveGlassClear,
               DKKeySettingsPageGlass,
               nil];
    });
    return set;
}

BOOL DKGlassOSAvailable(void) {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (@available(iOS 26.0, *)) {
            available = YES;
        } else {
            available = NO;
        }
    });
    return available;
}

BOOL DKGlassIsGatedKey(NSString *key) {
    return key.length && [DKGlassGatedKeySet() containsObject:key];
}

// 低系统清掉旧版留下的开值，设置项显示为关；升到 iOS 26 后按默认关。
static void DKGlassResetPrefsIfUnsupported(void) {
    if (DKGlassOSAvailable()) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    for (NSString *key in DKGlassGatedKeySet()) {
        [defaults removeObjectForKey:key];
    }
    [defaults synchronize];
}

__attribute__((constructor))
static void DKGlassGuardCtor(void) {
    DKGlassResetPrefsIfUnsupported();
}
