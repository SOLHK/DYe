//
//  DKFavoriteToastBlock.xm
//  DYKiller / Dye
//
//  功能：全局「显示收藏成功提示」开关（DKKeyHideFavoriteSuccessToast，反向存值，默认开启）。
//  关闭后在所有界面风格（原生 / Instagram风）与所有 iOS 版本下均屏蔽收藏视频时弹出的底部
//  「收藏成功 · 去看看 >」提示条（AFDSnackBar / AWEFavoriteNoticeView / AWEPlayInteractionSnackBar），
//  不影响收藏本身的业务写入，也不误伤取消收藏或其他业务提示。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

static inline BOOL DKFavoriteToastHidden(void) {
    return DKPrefBool(DKKeyHideFavoriteSuccessToast);
}

static BOOL DKViewContainsFavoriteSuccessText(UIView *view, NSUInteger depth) {
    if (!view || depth > 5) return NO;
    if ([view isKindOfClass:UILabel.class]) {
        NSString *t = ((UILabel *)view).text ?: ((UILabel *)view).attributedText.string;
        if (t.length > 0) {
            if ([t containsString:@"取消收藏"]) return NO;
            if ([t containsString:@"收藏成功"] || [t containsString:@"已加入收藏"] || [t containsString:@"已收藏"]) {
                return YES;
            }
        }
    }
    for (UIView *sub in view.subviews) {
        if (DKViewContainsFavoriteSuccessText(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DKIsFavoriteNoticeAFDSnackBar(AFDSnackBar *bar, UIView *bodyView) {
    if (!bar) return NO;
    id delegate = bar.delegate;
    if (delegate) {
        Class noticeCls = NSClassFromString(@"AWEFavoriteNoticeView");
        if (noticeCls && [delegate isKindOfClass:noticeCls]) return YES;
        NSString *delName = NSStringFromClass([delegate class]);
        if ([delName containsString:@"FavoriteNotice"] || [delName containsString:@"CollectNotice"]) {
            return YES;
        }
    }
    if (DKViewContainsFavoriteSuccessText(bodyView ?: bar.bodyView ?: bar, 0)) {
        return YES;
    }
    return NO;
}

static BOOL DKIsFavoriteSuccessBottomNotification(UIView *bar) {
    if (!bar) return NO;
    if ([bar respondsToSelector:@selector(snakeBarConfig)]) {
        AWEPlayInteractionSnackBarConfig *cfg = ((AWEPlayInteractionSnackBar *)bar).snakeBarConfig;
        NSString *ident = ([cfg respondsToSelector:@selector(identifier)] ? cfg.identifier : nil);
        if ([ident isKindOfClass:NSString.class] && ident.length > 0) {
            NSString *low = ident.lowercaseString;
            if ([low containsString:@"unfavorite"] || [low containsString:@"cancel"]) return NO;
            if ([low containsString:@"favorite"] || [low containsString:@"collect"]) return YES;
        }
    }
    return DKViewContainsFavoriteSuccessText(bar, 0);
}

%group DKFavoriteToastAFDHooks

%hook AFDSnackBar

- (void)showWithBodyView:(UIView *)bodyView {
    if (DKFavoriteToastHidden() && DKIsFavoriteNoticeAFDSnackBar(self, bodyView)) {
        self.hidden = YES;
        self.alpha = 0.0;
        if (self.superview) [self removeFromSuperview];
        return;
    }
    %orig;
}

- (void)didMoveToSuperview {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteNoticeAFDSnackBar(self, self.bodyView)) {
        self.hidden = YES;
        self.alpha = 0.0;
        [self removeFromSuperview];
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteNoticeAFDSnackBar(self, self.bodyView)) {
        self.hidden = YES;
        self.alpha = 0.0;
        [self removeFromSuperview];
    }
}

%end

%end

%group DKFavoriteToastBottomNotifHooks

%hook DUXBottomNotification

- (void)showOnView:(UIView *)view bottomOffset:(double)offset {
    if (DKFavoriteToastHidden() && DKIsFavoriteSuccessBottomNotification(self)) {
        self.hidden = YES;
        self.alpha = 0.0;
        if (self.superview) [self removeFromSuperview];
        return;
    }
    %orig;
}

- (void)didMoveToSuperview {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteSuccessBottomNotification(self)) {
        self.hidden = YES;
        self.alpha = 0.0;
        [self removeFromSuperview];
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteSuccessBottomNotification(self)) {
        self.hidden = YES;
        self.alpha = 0.0;
        [self removeFromSuperview];
    }
}

%end

%end

%ctor {
    DKSettingsRegister(DKKeyHideFavoriteSuccessToast, ^AWESettingItemModel *{
        return DKMakeInvertedSwitch(DKKeyHideFavoriteSuccessToast, @"显示收藏成功提示",
            @"关闭后收藏视频时不再弹出底部「收藏成功 · 去看看」提示条；原生风格与 Instagram风均生效，即时生效。");
    });

    if (NSClassFromString(@"AFDSnackBar")) {
        %init(DKFavoriteToastAFDHooks);
    }
    if (NSClassFromString(@"DUXBottomNotification")) {
        %init(DKFavoriteToastBottomNotifHooks);
    }
}
