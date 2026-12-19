//
//  DKFavoriteToastBlock.xm
//  DYKiller / Dye
//
//  功能：全局「显示收藏提示」开关（DKKeyHideFavoriteSuccessToast，反向存值，默认开启）。
//  关闭后在所有界面风格（原生 / Instagram风）与所有 iOS 版本下均同时屏蔽收藏与取消收藏提示：
//   - 「收藏成功 · 去看看 >」底部通知条（AFDSnackBar / AWEFavoriteNoticeView / AWEPlayInteractionSnackBar）
//   - 「取消收藏 / 已取消收藏」底部通知条与轻提示（ios_unfavorite_bottom_notification / DUXBottomNotification / DUXToast）
//  不影响收藏/取消收藏本身的业务写入，也不误伤其它业务提示。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import <objc/runtime.h>

static inline BOOL DKFavoriteToastHidden(void) {
    return DKPrefBool(DKKeyHideFavoriteSuccessToast);
}

static BOOL DKTextMatchesFavoriteOrUnfavoriteNotice(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length == 0) return NO;
    return ([text containsString:@"收藏成功"]
            || [text containsString:@"已加入收藏"]
            || [text containsString:@"已收藏"]
            || [text containsString:@"取消收藏"]
            || [text containsString:@"已取消收藏"]);
}

static BOOL DKViewContainsFavoriteOrUnfavoriteText(UIView *view, NSUInteger depth) {
    if (!view || depth > 6) return NO;
    if ([view isKindOfClass:UILabel.class]) {
        NSString *t = ((UILabel *)view).text ?: ((UILabel *)view).attributedText.string;
        if (DKTextMatchesFavoriteOrUnfavoriteNotice(t)) {
            return YES;
        }
    } else if ([view isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)view;
        NSString *bt = btn.currentTitle ?: btn.currentAttributedTitle.string;
        if (DKTextMatchesFavoriteOrUnfavoriteNotice(bt)) {
            return YES;
        }
    }
    if (DKTextMatchesFavoriteOrUnfavoriteNotice(view.accessibilityLabel)) {
        return YES;
    }
    for (UIView *sub in view.subviews) {
        if (DKViewContainsFavoriteOrUnfavoriteText(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DKIsFavoriteOrUnfavoriteAFDSnackBar(AFDSnackBar *bar, UIView *bodyView) {
    if (!bar) return NO;
    id delegate = [bar respondsToSelector:@selector(delegate)] ? bar.delegate : nil;
    if (delegate) {
        Class noticeCls = NSClassFromString(@"AWEFavoriteNoticeView");
        if (noticeCls && [delegate isKindOfClass:noticeCls]) return YES;
        NSString *delName = NSStringFromClass([delegate class]);
        if ([delName containsString:@"FavoriteNotice"]
            || [delName containsString:@"CollectNotice"]
            || [delName containsString:@"UnfavoriteNotice"]) {
            return YES;
        }
    }
    UIView *body = bodyView ?: ([bar respondsToSelector:@selector(bodyView)] ? bar.bodyView : nil);
    if (body && DKViewContainsFavoriteOrUnfavoriteText(body, 0)) return YES;
    return DKViewContainsFavoriteOrUnfavoriteText(bar, 0);
}

static BOOL DKIsFavoriteOrUnfavoriteBottomNotification(UIView *bar) {
    if (!bar) return NO;
    if ([bar respondsToSelector:@selector(snakeBarConfig)]) {
        AWEPlayInteractionSnackBarConfig *cfg = ((AWEPlayInteractionSnackBar *)bar).snakeBarConfig;
        NSString *ident = ([cfg respondsToSelector:@selector(identifier)] ? cfg.identifier : nil);
        if ([ident isKindOfClass:NSString.class] && ident.length > 0) {
            NSString *low = ident.lowercaseString;
            if ([low containsString:@"favorite"]
                || [low containsString:@"unfavorite"]
                || [low containsString:@"collect"]) {
                return YES;
            }
        }
    }
    return DKViewContainsFavoriteOrUnfavoriteText(bar, 0);
}

static void DKSuppressFavoriteNoticeView(UIView *view) {
    if (!view) return;
    view.hidden = YES;
    view.alpha = 0.0;
    view.userInteractionEnabled = NO;
    if (view.superview) {
        [view removeFromSuperview];
    }
}

%group DKFavoriteToastAFDHooks

%hook AFDSnackBar

- (void)showWithBodyView:(UIView *)bodyView {
    if (DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteAFDSnackBar(self, bodyView)) {
        DKSuppressFavoriteNoticeView(self);
        return;
    }
    %orig;
}

- (void)didMoveToSuperview {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteAFDSnackBar(self, self.bodyView)) {
        DKSuppressFavoriteNoticeView(self);
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteAFDSnackBar(self, self.bodyView)) {
        DKSuppressFavoriteNoticeView(self);
    }
}

%end

%end

%group DKFavoriteToastBottomNotifHooks

%hook DUXBottomNotification

- (void)showOnView:(UIView *)view bottomOffset:(double)offset {
    if (DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteBottomNotification(self)) {
        DKSuppressFavoriteNoticeView(self);
        return;
    }
    %orig;
}

- (void)didMoveToSuperview {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteBottomNotification(self)) {
        DKSuppressFavoriteNoticeView(self);
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteBottomNotification(self)) {
        DKSuppressFavoriteNoticeView(self);
    }
}

%end

%end

%group DKFavoriteToastPlaySnackHooks

%hook AWEPlayInteractionSnackBar

- (void)showOnView:(UIView *)view bottomOffset:(double)offset {
    if (DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteBottomNotification(self)) {
        DKSuppressFavoriteNoticeView(self);
        return;
    }
    %orig;
}

- (void)didMoveToSuperview {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteBottomNotification(self)) {
        DKSuppressFavoriteNoticeView(self);
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.superview && DKFavoriteToastHidden() && DKIsFavoriteOrUnfavoriteBottomNotification(self)) {
        DKSuppressFavoriteNoticeView(self);
    }
}

%end

%end

@interface DUXToast : UIView
+ (void)showText:(NSString *)text;
+ (void)showText:(NSString *)text withCenterPoint:(CGPoint)point;
@end

%group DKFavoriteToastDUXTextHooks
%hook DUXToast
+ (void)showText:(NSString *)text {
    if (DKFavoriteToastHidden() && DKTextMatchesFavoriteOrUnfavoriteNotice(text)) return;
    %orig;
}
%end
%end

%group DKFavoriteToastDUXCenterHooks
%hook DUXToast
+ (void)showText:(NSString *)text withCenterPoint:(CGPoint)point {
    if (DKFavoriteToastHidden() && DKTextMatchesFavoriteOrUnfavoriteNotice(text)) return;
    %orig;
}
%end
%end

%ctor {
    DKSettingsRegister(DKKeyHideFavoriteSuccessToast, ^AWESettingItemModel *{
        return DKMakeInvertedSwitch(DKKeyHideFavoriteSuccessToast, @"显示收藏提示",
            @"关闭后收藏或取消收藏作品时均不再弹出底部「收藏成功 · 去看看」与「取消收藏」提示；原生风格与 Instagram风均生效，即时生效。");
    });

    if (NSClassFromString(@"AFDSnackBar")) {
        %init(DKFavoriteToastAFDHooks);
    }
    if (NSClassFromString(@"DUXBottomNotification")) {
        %init(DKFavoriteToastBottomNotifHooks);
    }
    if (NSClassFromString(@"AWEPlayInteractionSnackBar")) {
        %init(DKFavoriteToastPlaySnackHooks);
    }
    Class duxToastCls = NSClassFromString(@"DUXToast");
    if (duxToastCls) {
        if (class_getClassMethod(duxToastCls, @selector(showText:))) {
            %init(DKFavoriteToastDUXTextHooks);
        }
        if (class_getClassMethod(duxToastCls, @selector(showText:withCenterPoint:))) {
            %init(DKFavoriteToastDUXCenterHooks);
        }
    }
}
