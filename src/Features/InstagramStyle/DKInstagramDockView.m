//
//  DKInstagramDockView.m
//  DYKiller / Dye
//
//  Instagram Reels 深色磨砂玻璃五栏导航栏实现（纯图标 + 灰半透明胶囊 + 未读角标 + TikTok/SiriAI 动态收缩适配）。
//

#import "DKInstagramDockView.h"
#import "DKInstagramIconView.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CGFloat kDKInsDockHeight = 56.0;
static const CGFloat kDKInsDockHorizontalInset = 18.0;
static const CGFloat kDKInsDockMaxWidth = 404.0;
static const CGFloat kDKInsDockPillInset = 4.0;
static const CGFloat kDKInsDockIconSide = 25.0;

@implementation DKInstagramDockView {
    UIView *_capsuleContainer;
    UIVisualEffectView *_blurView;
    UIView *_tintOverlay;
    CAGradientLayer *_topSheenLayer;
    UIView *_selectionPill;
    NSArray<UIButton *> *_buttons;
    UILabel *_directBadgeLabel;
    CALayer *_siriaiLineLayer;

    DKInsBottomTab _selectedTab;
    NSString *_badgeValue;
    CGFloat _collapseProgress;
    BOOL _siriaiMode;
    CGFloat _shellY;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        _selectedTab = DKInsBottomTabReels;

        _capsuleContainer = [[UIView alloc] init];
        _capsuleContainer.backgroundColor = UIColor.clearColor;
        _capsuleContainer.layer.cornerRadius = kDKInsDockHeight * 0.5;
        _capsuleContainer.layer.masksToBounds = YES;
        _capsuleContainer.layer.borderWidth = 0.75;
        _capsuleContainer.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.17].CGColor;
        _capsuleContainer.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
        [self addSubview:_capsuleContainer];

        // 深色磨砂玻璃基底（兼容 iOS 14–27，视觉与参考图二深色毛玻璃一致）
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurView.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_blurView];

        _tintOverlay = [[UIView alloc] init];
        _tintOverlay.backgroundColor = [UIColor colorWithRed:18.0 / 255.0 green:18.0 / 255.0 blue:20.0 / 255.0 alpha:0.52];
        _tintOverlay.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_tintOverlay];

        // 细微顶部边缘高光
        _topSheenLayer = [CAGradientLayer layer];
        _topSheenLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.14].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        ];
        _topSheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _topSheenLayer.endPoint = CGPointMake(0.5, 1.0);
        [_capsuleContainer.layer addSublayer:_topSheenLayer];

        // 选中状态：灰色半透明胶囊（绝不使用抖音红色选中态）
        _selectionPill = [[UIView alloc] init];
        _selectionPill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        _selectionPill.layer.borderWidth = 0.5;
        _selectionPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        _selectionPill.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_selectionPill];

        NSArray<NSString *> *a11yTitles = @[ @"首页", @"Reels", @"消息", @"搜索", @"我" ];
        NSMutableArray<UIButton *> *btns = [NSMutableArray arrayWithCapacity:5];
        for (NSInteger i = 0; i < 5; i++) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.tag = i;
            btn.backgroundColor = UIColor.clearColor;
            btn.accessibilityLabel = a11yTitles[i];
            btn.adjustsImageWhenHighlighted = NO;
            [btn addTarget:self action:@selector(handleTabTap:) forControlEvents:UIControlEventTouchUpInside];
            [btn addTarget:self action:@selector(handleTabDown:)
          forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
            [btn addTarget:self action:@selector(handleTabUp:)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
            [_capsuleContainer addSubview:btn];
            [btns addObject:btn];
        }
        _buttons = [btns copy];

        // Direct（消息）真实未读角标
        _directBadgeLabel = [[UILabel alloc] init];
        _directBadgeLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightBold];
        _directBadgeLabel.textColor = UIColor.whiteColor;
        _directBadgeLabel.backgroundColor = [UIColor colorWithRed:1.0 green:(48.0 / 255.0) blue:(64.0 / 255.0) alpha:1.0];
        _directBadgeLabel.textAlignment = NSTextAlignmentCenter;
        _directBadgeLabel.layer.masksToBounds = YES;
        _directBadgeLabel.hidden = YES;
        _directBadgeLabel.userInteractionEnabled = NO;
        [_capsuleContainer addSubview:_directBadgeLabel];

        // SiriAI 最小化短线指示条（仅在 SiriAI 收缩态显现）
        _siriaiLineLayer = [CALayer layer];
        _siriaiLineLayer.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.86].CGColor;
        _siriaiLineLayer.opacity = 0.0f;
        [self.layer addSublayer:_siriaiLineLayer];

        [self refreshButtonImages];
    }
    return self;
}

- (void)refreshButtonImages {
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        BOOL sel = (i == (NSInteger)_selectedTab);
        UIImage *img = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)i
                                                        selected:sel
                                                            side:kDKInsDockIconSide];
        [_buttons[i] setImage:img forState:UIControlStateNormal];
    }
}

- (CGRect)restCapsuleFrame {
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 1.0 || h <= 1.0) return CGRectZero;
    CGFloat capW = MIN(kDKInsDockMaxWidth, MAX(240.0, w - kDKInsDockHorizontalInset * 2.0));
    CGFloat safeBottom = self.safeAreaInsets.bottom;
    CGFloat capY = (h > kDKInsDockHeight + safeBottom + 4.0)
        ? (h - safeBottom - kDKInsDockHeight - 4.0)
        : MAX(0.0, (h - kDKInsDockHeight) * 0.5 - (safeBottom > 0.0 ? 8.0 : 0.0));
    return CGRectMake((w - capW) * 0.5, capY, capW, kDKInsDockHeight);
}

- (CGRect)pillFrameForTab:(DKInsBottomTab)tab inCapsuleSize:(CGSize)capSize {
    CGFloat innerW = MAX(1.0, capSize.width - kDKInsDockPillInset * 2.0);
    CGFloat slotW = innerW / 5.0;
    CGFloat pillH = MAX(1.0, capSize.height - kDKInsDockPillInset * 2.0);
    NSInteger idx = MAX(0, MIN(4, (NSInteger)tab));
    return CGRectMake(kDKInsDockPillInset + slotW * idx, kDKInsDockPillInset, slotW, pillH);
}

- (CGRect)capsuleFrameInSelf {
    return _capsuleContainer.frame;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    _capsuleContainer.bounds = CGRectMake(0.0, 0.0, rest.size.width, rest.size.height);
    _capsuleContainer.center = CGPointMake(CGRectGetMidX(rest), CGRectGetMidY(rest));
    _capsuleContainer.layer.cornerRadius = rest.size.height * 0.5;

    _blurView.frame = _capsuleContainer.bounds;
    _tintOverlay.frame = _capsuleContainer.bounds;
    _topSheenLayer.frame = CGRectMake(0.0, 0.0, rest.size.width, 16.0);

    CGRect pill = [self pillFrameForTab:_selectedTab inCapsuleSize:rest.size];
    _selectionPill.frame = pill;
    _selectionPill.layer.cornerRadius = pill.size.height * 0.5;

    CGFloat innerW = rest.size.width - kDKInsDockPillInset * 2.0;
    CGFloat slotW = innerW / 5.0;
    for (NSInteger i = 0; i < (NSInteger)_buttons.count; i++) {
        _buttons[i].frame = CGRectMake(kDKInsDockPillInset + slotW * i, 0.0, slotW, rest.size.height);
    }

    [self layoutDirectBadge];
    [self applyCurrentCollapseTransform];
}

- (void)layoutDirectBadge {
    if (!_badgeValue) {
        _directBadgeLabel.hidden = YES;
        return;
    }
    _directBadgeLabel.hidden = NO;
    CGRect directFrame = _buttons[DKInsBottomTabDirect].frame;
    if (_badgeValue.length == 0) {
        CGFloat dot = 8.0;
        _directBadgeLabel.text = @"";
        _directBadgeLabel.frame = CGRectMake(CGRectGetMidX(directFrame) + 7.0,
                                             CGRectGetMidY(directFrame) - 14.0, dot, dot);
        _directBadgeLabel.layer.cornerRadius = dot * 0.5;
    } else {
        _directBadgeLabel.text = _badgeValue;
        CGSize sz = [_directBadgeLabel sizeThatFits:CGSizeMake(40.0, 17.0)];
        CGFloat bh = 17.0;
        CGFloat bw = MAX(bh, ceil(sz.width) + 8.0);
        _directBadgeLabel.frame = CGRectMake(CGRectGetMidX(directFrame) + 5.0,
                                             CGRectGetMidY(directFrame) - 16.0, bw, bh);
        _directBadgeLabel.layer.cornerRadius = bh * 0.5;
    }
}

- (void)setSelectedTab:(DKInsBottomTab)selectedTab animated:(BOOL)animated {
    if (selectedTab < DKInsBottomTabHome || selectedTab > DKInsBottomTabProfile) return;
    BOOL changed = (_selectedTab != selectedTab);
    _selectedTab = selectedTab;
    [self refreshButtonImages];
    if (!changed) return;

    CGRect targetPill = [self pillFrameForTab:selectedTab inCapsuleSize:_capsuleContainer.bounds.size];
    if (animated && !UIAccessibilityIsReduceMotionEnabled() && !CGRectIsEmpty(targetPill)) {
        [UIView animateWithDuration:0.34 delay:0.0 usingSpringWithDamping:0.80 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self->_selectionPill.frame = targetPill;
            self->_selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
        } completion:nil];
    } else if (!CGRectIsEmpty(targetPill)) {
        _selectionPill.frame = targetPill;
        _selectionPill.layer.cornerRadius = targetPill.size.height * 0.5;
    }
}

- (void)setDirectBadgeValue:(NSString *)badgeValue {
    if (_badgeValue == badgeValue || [_badgeValue isEqualToString:badgeValue]) return;
    _badgeValue = [badgeValue copy];
    [self layoutDirectBadge];
}

- (void)applyCollapseProgress:(CGFloat)progress siriai:(BOOL)siriai shellY:(CGFloat)shellY {
    _collapseProgress = fmax(-0.08, fmin(1.08, progress));
    _siriaiMode = siriai;
    _shellY = shellY;
    [self applyCurrentCollapseTransform];
}

- (void)applyCurrentCollapseTransform {
    CGFloat p = fmax(0.0, fmin(1.0, _collapseProgress));
    CGRect rest = [self restCapsuleFrame];
    if (CGRectIsEmpty(rest)) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (p <= 0.0005 && fabs(_shellY) < 0.05) {
        _capsuleContainer.transform = CGAffineTransformIdentity;
        _capsuleContainer.alpha = 1.0;
        _capsuleContainer.userInteractionEnabled = YES;
        _siriaiLineLayer.opacity = 0.0f;
        [CATransaction commit];
        return;
    }

    if (_siriaiMode) {
        CGFloat sx = 1.0 - 0.66 * p;
        CGFloat sy = 1.0 - 0.86 * p;
        CGFloat dy = 18.0 * p + _shellY * (1.0 - p);
        _capsuleContainer.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, dy), sx, sy);
        _capsuleContainer.alpha = fmax(0.0, 1.0 - p * 1.15);
        _capsuleContainer.userInteractionEnabled = (p < 0.55);

        CGFloat lineW = 108.0;
        CGFloat lineH = 4.5;
        _siriaiLineLayer.bounds = CGRectMake(0.0, 0.0, lineW, lineH);
        _siriaiLineLayer.position = CGPointMake(CGRectGetMidX(rest), CGRectGetMaxY(rest) - 6.0);
        _siriaiLineLayer.cornerRadius = lineH * 0.5;
        _siriaiLineLayer.opacity = (float)fmax(0.0, fmin(1.0, (p - 0.55) / 0.45));
    } else {
        // TikTok 动态交互：平滑紧凑下贴，保持可点与完整玻璃形态
        CGFloat sx = 1.0 - 0.22 * p;
        CGFloat sy = 1.0 - 0.24 * p;
        CGFloat dy = 11.0 * p + _shellY * 0.65;
        _capsuleContainer.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0.0, dy), sx, sy);
        _capsuleContainer.alpha = 1.0 - 0.14 * p;
        _capsuleContainer.userInteractionEnabled = YES;
        _siriaiLineLayer.opacity = 0.0f;
    }
    [CATransaction commit];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isHidden || self.alpha < 0.01) return nil;
    // SiriAI 短线态下允许点击短线直接展开 Dock
    if (_siriaiMode && _collapseProgress > 0.55) {
        CGRect hitRect = CGRectInset(_siriaiLineLayer.frame, -28.0, -18.0);
        if (CGRectContainsPoint(hitRect, point)) {
            return self;
        }
        return nil;
    }
    CGPoint inCap = [self convertPoint:point toView:_capsuleContainer];
    if (CGRectContainsPoint(CGRectInset(_capsuleContainer.bounds, -6.0, -6.0), inCap)) {
        UIView *hit = [_capsuleContainer hitTest:inCap withEvent:event];
        return hit ?: _capsuleContainer;
    }
    return nil;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (_siriaiMode && _collapseProgress > 0.55) {
        DKInstagramDockSetCompact(NO, YES);
    }
}

#pragma mark - 按钮按压反馈与触发

- (void)handleTabDown:(UIButton *)btn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.09 animations:^{
        btn.transform = CGAffineTransformMakeScale(0.84, 0.84);
    }];
}

- (void)handleTabUp:(UIButton *)btn {
    [UIView animateWithDuration:0.24 delay:0.0 usingSpringWithDamping:0.70 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        btn.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)handleTabTap:(UIButton *)btn {
    DKInsBottomTab tab = (DKInsBottomTab)btn.tag;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    // Search 为 push 原生搜索页，不把底栏永久切离当前页面；其余 4 项立即平滑滑动灰胶囊。
    if (tab != DKInsBottomTabSearch) {
        [self setSelectedTab:tab animated:YES];
    }
    if (self.onSelectTab) self.onSelectTab(tab);
}

@end
