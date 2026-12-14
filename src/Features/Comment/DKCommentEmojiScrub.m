//
//  DKCommentEmojiScrub.m
//  DYKiller
//
//  Horizontal scrub-to-select & pull-up-to-cancel interaction for the quick
//  emoji accessory bar (AWECommentMiniEmoticonPanelView).
//

#import "DKCommentEmojiScrub.h"
#import "DKCommentEmojiScrubMath.h"
#import "DKUtils.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static char kDKScrubControllerKey;
static char kDKScrubOwnedViewKey;
static char kDKScrubSavedTransformKey;
static char kDKScrubSavedAlphaKey;
static char kDKScrubSavedScrollEnabledKey;

#pragma mark - Scoped Synthetic Tap Location (Layer 3 / 4 Fallback)

static __weak UITapGestureRecognizer *gDKScrubSynthTap = nil;
static __weak UIView *gDKScrubSynthCoordView = nil;
static CGPoint gDKScrubSynthPoint = {0.0, 0.0};

static CGPoint (*gDKOrigTapLocationInView)(id, SEL, UIView *) = NULL;
static UIGestureRecognizerState (*gDKOrigTapState)(id, SEL) = NULL;

static CGPoint DKScrubSwizzledTapLocationInView(id self, SEL _cmd, UIView *view) {
    if (self == gDKScrubSynthTap && gDKScrubSynthCoordView) {
        UIView *coord = gDKScrubSynthCoordView;
        return view ? [coord convertPoint:gDKScrubSynthPoint toView:view]
                    : [coord convertPoint:gDKScrubSynthPoint toView:nil];
    }
    return gDKOrigTapLocationInView ? gDKOrigTapLocationInView(self, _cmd, view) : CGPointZero;
}

static UIGestureRecognizerState DKScrubSwizzledTapState(id self, SEL _cmd) {
    if (self == gDKScrubSynthTap) {
        return UIGestureRecognizerStateEnded;
    }
    return gDKOrigTapState ? gDKOrigTapState(self, _cmd) : UIGestureRecognizerStatePossible;
}

static void DKScrubInstallTapHookOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method locM = class_getInstanceMethod(UITapGestureRecognizer.class, @selector(locationInView:));
        if (locM) {
            gDKOrigTapLocationInView = (CGPoint (*)(id, SEL, UIView *))method_getImplementation(locM);
            method_setImplementation(locM, (IMP)DKScrubSwizzledTapLocationInView);
        }
        Method stateM = class_getInstanceMethod(UITapGestureRecognizer.class, @selector(state));
        if (stateM) {
            gDKOrigTapState = (UIGestureRecognizerState (*)(id, SEL))method_getImplementation(stateM);
            method_setImplementation(stateM, (IMP)DKScrubSwizzledTapState);
        }
    });
}

static BOOL DKScrubInvokeTapGesture(UITapGestureRecognizer *tap, UIView *coordView, CGPoint pointInCoordView) {
    if (!tap || !tap.enabled) return NO;
    id targets = nil;
    @try {
        targets = [tap valueForKey:@"_targets"];
    } @catch (__unused NSException *e) {
        targets = nil;
    }
    if (![targets isKindOfClass:NSArray.class] || [(NSArray *)targets count] == 0) return NO;

    DKScrubInstallTapHookOnce();
    BOOL invoked = NO;
    for (id pair in (NSArray *)targets) {
        id target = nil;
        SEL action = NULL;
        Ivar targetIvar = class_getInstanceVariable([pair class], "_target");
        Ivar actionIvar = class_getInstanceVariable([pair class], "_action");
        if (targetIvar) target = object_getIvar(pair, targetIvar);
        if (actionIvar) {
            const char *enc = ivar_getTypeEncoding(actionIvar);
            if (enc && enc[0] == ':') {
                action = *(SEL *)((char *)(__bridge void *)pair + ivar_getOffset(actionIvar));
            }
        }
        if (!target || !action || ![target respondsToSelector:action]) continue;
        NSMethodSignature *sig = [target methodSignatureForSelector:action];
        if (!sig) continue;

        UITapGestureRecognizer *prevTap = gDKScrubSynthTap;
        UIView *prevCoord = gDKScrubSynthCoordView;
        CGPoint prevPt = gDKScrubSynthPoint;
        gDKScrubSynthTap = tap;
        gDKScrubSynthCoordView = coordView ?: tap.view;
        gDKScrubSynthPoint = pointInCoordView;
        @try {
            if (sig.numberOfArguments == 2) {
                ((void (*)(id, SEL))objc_msgSend)(target, action);
                invoked = YES;
            } else if (sig.numberOfArguments == 3) {
                const char *argType = [sig getArgumentTypeAtIndex:2];
                if (argType && argType[0] == '@') {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, action, tap);
                    invoked = YES;
                }
            }
        } @catch (__unused NSException *e) {
        } @finally {
            gDKScrubSynthTap = prevTap;
            gDKScrubSynthCoordView = prevCoord;
            gDKScrubSynthPoint = prevPt;
        }
        if (invoked) break;
    }
    return invoked;
}

#pragma mark - Helpers (Glass, Item Discovery, Preview Extraction)

static void DKScrubMarkOwned(UIView *view) {
    if (!view) return;
    objc_setAssociatedObject(view, &kDKScrubOwnedViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

BOOL DKCommentEmojiScrubOwnsView(UIView *view) {
    for (UIView *cur = view; cur; cur = cur.superview) {
        if ([objc_getAssociatedObject(cur, &kDKScrubOwnedViewKey) boolValue]) return YES;
    }
    return NO;
}

static BOOL DKScrubIsDarkStyle(UIView *refView) {
    return DKPluginInterfaceStyle(refView) == UIUserInterfaceStyleDark;
}

static UIVisualEffect *DKScrubGlassEffect(BOOL dark, BOOL cancelled, BOOL isLoupe) {
    if (@available(iOS 26.0, *)) {
        if (NSClassFromString(@"UIGlassEffect")) {
            UIGlassEffectStyle style = isLoupe ? UIGlassEffectStyleRegular : UIGlassEffectStyleClear;
            UIGlassEffect *glass = [UIGlassEffect effectWithStyle:style];
            if (cancelled) {
                glass.tintColor = [UIColor colorWithRed:1.0 green:0.24 blue:0.28 alpha:dark ? 0.28 : 0.20];
            } else if (isLoupe) {
                glass.tintColor = dark ? [UIColor colorWithWhite:0.12 alpha:0.20]
                                       : [UIColor colorWithWhite:1.0 alpha:0.26];
            } else {
                glass.tintColor = dark ? [UIColor colorWithWhite:1.0 alpha:0.14]
                                       : [UIColor colorWithWhite:1.0 alpha:0.32];
            }
            glass.interactive = NO;
            return glass;
        }
    }
    return [UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleSystemThinMaterialDark
                                              : UIBlurEffectStyleSystemThinMaterialLight];
}

static UICollectionView *DKScrubFindCollectionView(UIView *root, NSUInteger depth) {
    if (!root || depth > 3) return nil;
    for (UIView *sub in root.subviews) {
        if (DKCommentEmojiScrubOwnsView(sub) || sub.hidden || sub.alpha <= 0.01) continue;
        if ([sub isKindOfClass:UICollectionView.class] && CGRectGetWidth(sub.bounds) > 100.0) {
            return (UICollectionView *)sub;
        }
        UICollectionView *found = DKScrubFindCollectionView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void DKScrubCollectControls(UIView *root, NSUInteger depth, NSMutableArray<UIView *> *outControls) {
    if (!root || depth > 4) return;
    for (UIView *sub in root.subviews) {
        if (DKCommentEmojiScrubOwnsView(sub) || sub.hidden || sub.alpha <= 0.01) continue;
        CGSize sz = sub.bounds.size;
        if ([sub isKindOfClass:UIControl.class]
            && sz.width >= 16.0 && sz.width <= 84.0
            && sz.height >= 16.0 && sz.height <= 72.0) {
            [outControls addObject:sub];
            continue;
        }
        DKScrubCollectControls(sub, depth + 1, outControls);
    }
}

static void DKScrubCollectLeafImageItems(UIView *root, UIView *bar, NSUInteger depth, NSMutableArray<UIView *> *outItems) {
    if (!root || depth > 4) return;
    for (UIView *sub in root.subviews) {
        if (DKCommentEmojiScrubOwnsView(sub) || sub.hidden || sub.alpha <= 0.01) continue;
        CGSize sz = sub.bounds.size;
        if ([sub isKindOfClass:UIImageView.class]
            && sz.width >= 16.0 && sz.width <= 72.0
            && sz.height >= 16.0 && sz.height <= 72.0
            && (((UIImageView *)sub).image != nil || sub.subviews.count == 0)) {
            UIView *candidate = sub;
            UIView *parent = sub.superview;
            if (parent && parent != bar && ![parent isKindOfClass:UIScrollView.class]
                && CGRectGetWidth(parent.bounds) <= 84.0 && CGRectGetHeight(parent.bounds) <= 72.0
                && parent.subviews.count <= 2) {
                candidate = parent;
            }
            if (![outItems containsObject:candidate]) {
                [outItems addObject:candidate];
            }
            continue;
        }
        DKScrubCollectLeafImageItems(sub, bar, depth + 1, outItems);
    }
}

static NSArray<UIView *> *DKScrubDiscoverItems(UIView *bar, UICollectionView **outCollectionView) {
    if (outCollectionView) *outCollectionView = nil;
    if (!bar || CGRectIsEmpty(bar.bounds)) return @[];

    NSMutableArray<UIView *> *items = [NSMutableArray arrayWithCapacity:10];
    UICollectionView *cv = DKScrubFindCollectionView(bar, 0);
    if (outCollectionView) *outCollectionView = cv;
    if (cv) {
        for (UICollectionViewCell *cell in cv.visibleCells) {
            if (cell.hidden || cell.alpha <= 0.01) continue;
            CGSize sz = cell.bounds.size;
            if (sz.width >= 16.0 && sz.height >= 16.0) {
                [items addObject:cell];
            }
        }
    }
    if (items.count < 2) {
        [items removeAllObjects];
        DKScrubCollectControls(bar, 0, items);
    }
    if (items.count < 2) {
        [items removeAllObjects];
        DKScrubCollectLeafImageItems(bar, bar, 0, items);
    }
    if (items.count < 2) return @[];

    [items sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat ax = CGRectGetMidX([a convertRect:a.bounds toView:bar]);
        CGFloat bx = CGRectGetMidX([b convertRect:b.bounds toView:bar]);
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return items;
}

static UIImage *DKScrubExtractEmojiImage(UIView *root, NSUInteger depth) {
    if (!root || depth > 4) return nil;
    if ([root isKindOfClass:UIButton.class]) {
        UIButton *btn = (UIButton *)root;
        UIImage *img = btn.currentImage ?: btn.imageView.image;
        if (img) return img;
    }
    if ([root isKindOfClass:UIImageView.class]) {
        UIImage *img = ((UIImageView *)root).image;
        if (img) return img;
    }
    UIImage *best = nil;
    CGFloat bestArea = 0.0;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        UIImage *img = DKScrubExtractEmojiImage(sub, depth + 1);
        if (img) {
            CGFloat area = CGRectGetWidth(sub.bounds) * CGRectGetHeight(sub.bounds);
            if (!best || area > bestArea) {
                best = img;
                bestArea = area;
            }
        }
    }
    return best;
}

static UIImage *DKScrubSnapshotFallbackImage(UIView *item) {
    if (!item || CGRectGetWidth(item.bounds) < 4.0 || CGRectGetHeight(item.bounds) < 4.0) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:item.bounds.size format:fmt];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [item.layer renderInContext:ctx.CGContext];
    }];
}

static NSString *DKScrubExtractEmojiText(UIView *root, NSUInteger depth) {
    if (!root || depth > 4) return nil;
    if ([root isKindOfClass:UILabel.class]) {
        NSString *t = ((UILabel *)root).text;
        if (t.length > 0 && t.length <= 6) return t;
    }
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        NSString *t = DKScrubExtractEmojiText(sub, depth + 1);
        if (t.length > 0) return t;
    }
    return nil;
}

static UIControl *DKScrubFindActionableControl(UIView *root, NSUInteger depth) {
    if (!root || depth > 3) return nil;
    if ([root isKindOfClass:UIControl.class]) {
        UIControl *ctrl = (UIControl *)root;
        if (ctrl.enabled && ctrl.allTargets.count > 0) return ctrl;
    }
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        UIControl *found = DKScrubFindActionableControl(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UITapGestureRecognizer *DKScrubFindSingleTap(UIView *root, NSUInteger depth) {
    if (!root || depth > 2) return nil;
    for (UIGestureRecognizer *gr in root.gestureRecognizers) {
        if ([gr isKindOfClass:UITapGestureRecognizer.class] && gr.enabled) {
            UITapGestureRecognizer *tap = (UITapGestureRecognizer *)gr;
            if (tap.numberOfTapsRequired <= 1) return tap;
        }
    }
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        UITapGestureRecognizer *found = DKScrubFindSingleTap(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static BOOL DKScrubTriggerNativeSelection(UIView *bar, UICollectionView *collectionView, UIView *item) {
    if (!bar || !item) return NO;

    // Layer 1: UIControl (UIButton) with registered targets
    UIControl *control = DKScrubFindActionableControl(item, 0);
    if (control) {
        BOOL sent = NO;
        for (id target in control.allTargets) {
            if ([control actionsForTarget:target forControlEvent:UIControlEventTouchUpInside].count > 0) {
                [control sendActionsForControlEvents:UIControlEventTouchUpInside];
                sent = YES;
                break;
            }
            if ([control actionsForTarget:target forControlEvent:UIControlEventPrimaryActionTriggered].count > 0) {
                [control sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
                sent = YES;
                break;
            }
        }
        if (sent) return YES;
    }

    // Layer 2: UICollectionViewCell -> collectionView:didSelectItemAtIndexPath:
    UICollectionViewCell *cell = nil;
    for (UIView *cur = item; cur && cur != bar; cur = cur.superview) {
        if ([cur isKindOfClass:UICollectionViewCell.class]) {
            cell = (UICollectionViewCell *)cur;
            break;
        }
    }
    UICollectionView *cv = collectionView;
    if (!cv && cell) {
        for (UIView *cur = cell.superview; cur && cur != bar.superview; cur = cur.superview) {
            if ([cur isKindOfClass:UICollectionView.class]) {
                cv = (UICollectionView *)cur;
                break;
            }
        }
    }
    if (cv && cell) {
        NSIndexPath *ip = [cv indexPathForCell:cell];
        if (ip && [cv.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) {
            [cv.delegate collectionView:cv didSelectItemAtIndexPath:ip];
            return YES;
        }
    }

    // Layer 3: UITapGestureRecognizer attached to the item or its descendant
    CGPoint centerInItem = CGPointMake(CGRectGetMidX(item.bounds), CGRectGetMidY(item.bounds));
    UITapGestureRecognizer *itemTap = DKScrubFindSingleTap(item, 0);
    if (itemTap && DKScrubInvokeTapGesture(itemTap, item, centerInItem)) {
        return YES;
    }

    // Layer 4: UITapGestureRecognizer attached to an ancestor strip or the bar itself
    CGPoint centerInBar = [item convertPoint:centerInItem toView:bar];
    for (UIView *anc = item.superview; anc; anc = anc.superview) {
        for (UIGestureRecognizer *gr in anc.gestureRecognizers) {
            if ([gr isKindOfClass:UITapGestureRecognizer.class] && gr.enabled) {
                UITapGestureRecognizer *tap = (UITapGestureRecognizer *)gr;
                if (tap.numberOfTapsRequired <= 1
                    && DKScrubInvokeTapGesture(tap, bar, centerInBar)) {
                    return YES;
                }
            }
        }
        if (anc == bar) break;
    }
    return NO;
}

#pragma mark - Floating Liquid Glass Magnifier Loupe

@interface DKCommentEmojiScrubLoupeView : UIView
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, strong) UIView *rimView;
@property (nonatomic, strong) UIImageView *emojiImageView;
@property (nonatomic, strong) UILabel *emojiTextLabel;
@property (nonatomic, strong) UIStackView *cancelStack;
@property (nonatomic, strong) UIImageView *cancelIconView;
@property (nonatomic, strong) UILabel *cancelLabel;
@property (nonatomic, assign) BOOL cancelledAppearance;
@property (nonatomic, assign) BOOL darkAppearance;
- (void)applyStyleDark:(BOOL)dark cancelled:(BOOL)cancelled;
- (void)setPreviewImage:(UIImage *)image fallbackText:(NSString *)text animated:(BOOL)animated;
@end

@implementation DKCommentEmojiScrubLoupeView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    DKScrubMarkOwned(self);
    self.userInteractionEnabled = NO;
    self.clipsToBounds = NO;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.22f;
    self.layer.shadowRadius = 14.0;
    self.layer.shadowOffset = CGSizeMake(0.0, 6.0);

    _glassView = [[UIVisualEffectView alloc] initWithEffect:nil];
    _glassView.frame = self.bounds;
    _glassView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _glassView.clipsToBounds = YES;
    _glassView.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:_glassView];

    _rimView = [[UIView alloc] initWithFrame:self.bounds];
    _rimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _rimView.userInteractionEnabled = NO;
    _rimView.layer.cornerCurve = kCACornerCurveContinuous;
    _rimView.layer.borderWidth = 0.75;
    [_glassView.contentView addSubview:_rimView];

    _emojiImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _emojiImageView.contentMode = UIViewContentModeScaleAspectFit;
    _emojiImageView.userInteractionEnabled = NO;
    [_glassView.contentView addSubview:_emojiImageView];

    _emojiTextLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emojiTextLabel.font = [UIFont systemFontOfSize:30.0 weight:UIFontWeightSemibold];
    _emojiTextLabel.textAlignment = NSTextAlignmentCenter;
    _emojiTextLabel.hidden = YES;
    [_glassView.contentView addSubview:_emojiTextLabel];

    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.0
                                                                                         weight:UIImageSymbolWeightSemibold];
    _cancelIconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"xmark.circle.fill"
                                                                 withConfiguration:symCfg]];
    _cancelIconView.contentMode = UIViewContentModeScaleAspectFit;
    _cancelIconView.tintColor = [UIColor colorWithRed:1.0 green:0.32 blue:0.34 alpha:1.0];

    _cancelLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _cancelLabel.text = @"松手取消";
    _cancelLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    _cancelLabel.textAlignment = NSTextAlignmentCenter;

    _cancelStack = [[UIStackView alloc] initWithArrangedSubviews:@[ _cancelIconView, _cancelLabel ]];
    _cancelStack.axis = UILayoutConstraintAxisHorizontal;
    _cancelStack.alignment = UIStackViewAlignmentCenter;
    _cancelStack.spacing = 5.0;
    _cancelStack.alpha = 0.0;
    [_glassView.contentView addSubview:_cancelStack];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat radius = h * 0.5;
    _glassView.frame = self.bounds;
    _glassView.layer.cornerRadius = radius;
    _rimView.frame = self.bounds;
    _rimView.layer.cornerRadius = radius;

    CGFloat iconSide = MIN(38.0, MIN(w, h) - 14.0);
    _emojiImageView.bounds = CGRectMake(0.0, 0.0, iconSide, iconSide);
    _emojiImageView.center = CGPointMake(w * 0.5, h * 0.5);
    _emojiTextLabel.frame = CGRectInset(self.bounds, 6.0, 4.0);

    CGSize stackSize = [_cancelStack systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    _cancelStack.bounds = CGRectMake(0.0, 0.0, MIN(w - 16.0, stackSize.width), MIN(h - 6.0, stackSize.height));
    _cancelStack.center = CGPointMake(w * 0.5, h * 0.5);
}

- (void)applyStyleDark:(BOOL)dark cancelled:(BOOL)cancelled {
    _darkAppearance = dark;
    _cancelledAppearance = cancelled;
    _glassView.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    _glassView.effect = DKScrubGlassEffect(dark, cancelled, YES);
    if (cancelled) {
        _rimView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.34 blue:0.36 alpha:0.55].CGColor;
        _cancelLabel.textColor = dark ? [UIColor colorWithRed:1.0 green:0.56 blue:0.58 alpha:1.0]
                                      : [UIColor colorWithRed:0.86 green:0.16 blue:0.20 alpha:1.0];
        _cancelIconView.tintColor = _cancelLabel.textColor;
    } else {
        _rimView.layer.borderColor = (dark ? [UIColor colorWithWhite:1.0 alpha:0.22]
                                           : [UIColor colorWithWhite:1.0 alpha:0.65]).CGColor;
    }
    self.layer.shadowOpacity = dark ? 0.34f : 0.16f;
}

- (void)setPreviewImage:(UIImage *)image fallbackText:(NSString *)text animated:(BOOL)animated {
    if (image) {
        _emojiImageView.image = image;
        _emojiImageView.hidden = NO;
        _emojiTextLabel.hidden = YES;
    } else if (text.length > 0) {
        _emojiImageView.image = nil;
        _emojiImageView.hidden = YES;
        _emojiTextLabel.text = text;
        _emojiTextLabel.textColor = _darkAppearance ? UIColor.whiteColor : UIColor.labelColor;
        _emojiTextLabel.hidden = NO;
    }
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        UIView *target = image ? (UIView *)_emojiImageView : (UIView *)_emojiTextLabel;
        target.transform = CGAffineTransformMakeScale(0.68, 0.68);
        [UIView animateWithDuration:0.24
                              delay:0.0
             usingSpringWithDamping:0.62
              initialSpringVelocity:0.9
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            target.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}

@end

#pragma mark - Scrub Controller

@interface DKCommentEmojiScrubController : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *bar;
@property (nonatomic, weak) UICollectionView *collectionView;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, strong) NSArray<UIView *> *activeItems;
@property (nonatomic, strong) UIVisualEffectView *slidingPill;
@property (nonatomic, strong) DKCommentEmojiScrubLoupeView *loupeView;
@property (nonatomic, strong) UISelectionFeedbackGenerator *selectionHaptic;
@property (nonatomic, strong) UIImpactFeedbackGenerator *impactHaptic;
@property (nonatomic, assign) NSInteger activeIndex;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, assign) BOOL scrubbing;
@property (nonatomic, assign) BOOL lastDarkStyle;
@property (nonatomic, assign) BOOL hadSavedBarClips;
@property (nonatomic, assign) BOOL savedBarClips;
@property (nonatomic, assign) BOOL hadSavedCVClips;
@property (nonatomic, assign) BOOL savedCVClips;
@property (nonatomic, assign) CGSize lastLoupeLayoutSize;
@end

@implementation DKCommentEmojiScrubController

- (instancetype)initWithBar:(UIView *)bar {
    self = [super init];
    if (!self) return nil;
    _bar = bar;
    _activeIndex = -1;
    _panGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    _panGesture.delegate = self;
    _panGesture.maximumNumberOfTouches = 1;
    _panGesture.cancelsTouchesInView = YES;
    _panGesture.delaysTouchesBegan = NO;
    _panGesture.delaysTouchesEnded = NO;
    [bar addGestureRecognizer:_panGesture];
    return self;
}

- (void)syncScrollViewInteraction {
    UIView *bar = _bar;
    if (!bar || CGRectIsEmpty(bar.bounds)) return;
    UICollectionView *cv = DKScrubFindCollectionView(bar, 0);
    _collectionView = cv;
    if (!cv) return;
    BOOL fitsInBar = (cv.contentSize.width <= CGRectGetWidth(cv.bounds) + 12.0);
    if (fitsInBar) {
        if (!objc_getAssociatedObject(cv, &kDKScrubSavedScrollEnabledKey)) {
            objc_setAssociatedObject(cv, &kDKScrubSavedScrollEnabledKey, @(cv.scrollEnabled), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (cv.scrollEnabled) cv.scrollEnabled = NO;
        if (cv.alwaysBounceHorizontal) cv.alwaysBounceHorizontal = NO;
    } else {
        NSNumber *saved = objc_getAssociatedObject(cv, &kDKScrubSavedScrollEnabledKey);
        if (saved && cv.scrollEnabled != saved.boolValue) {
            cv.scrollEnabled = saved.boolValue;
        }
    }
}

#pragma mark - UIGestureRecognizerDelegate

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer != _panGesture) return YES;
    UIView *bar = _bar;
    if (!bar || !bar.window || CGRectIsEmpty(bar.bounds)) return NO;

    UICollectionView *cv = nil;
    NSArray<UIView *> *items = DKScrubDiscoverItems(bar, &cv);
    if (items.count < 2) return NO;

    CGPoint v = [_panGesture velocityInView:bar];
    // Allow horizontal scrubbing and upward pull-to-cancel, while leaving steep
    // downward swipes (interactive keyboard dismissal) untouched.
    if (v.y > 40.0 && v.y > fabs(v.x) * 1.5) return NO;
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    if (gestureRecognizer == _panGesture
        && [otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]
        && [otherGestureRecognizer.view isKindOfClass:UIScrollView.class]
        && [otherGestureRecognizer.view isDescendantOfView:_bar]) {
        return YES;
    }
    return NO;
}

#pragma mark - Visual Setup & Teardown

- (void)ensurePillInBar:(UIView *)bar dark:(BOOL)dark {
    if (!_slidingPill) {
        _slidingPill = [[UIVisualEffectView alloc] initWithFrame:CGRectMake(0.0, 0.0, 44.0, 34.0)];
        DKScrubMarkOwned(_slidingPill);
        _slidingPill.userInteractionEnabled = NO;
        _slidingPill.clipsToBounds = YES;
        _slidingPill.layer.cornerCurve = kCACornerCurveContinuous;
        _slidingPill.alpha = 0.0;
    }
    if (_slidingPill.superview != bar) {
        [bar insertSubview:_slidingPill atIndex:0];
    }
    _slidingPill.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    _slidingPill.effect = DKScrubGlassEffect(dark, NO, NO);
}

- (void)ensureLoupeInWindow:(UIWindow *)window dark:(BOOL)dark {
    if (!window) return;
    if (!_loupeView) {
        _loupeView = [[DKCommentEmojiScrubLoupeView alloc] initWithFrame:CGRectMake(0.0, 0.0, 58.0, 58.0)];
        _loupeView.alpha = 0.0;
    }
    if (_loupeView.superview != window) {
        [window addSubview:_loupeView];
    } else {
        [window bringSubviewToFront:_loupeView];
    }
    [_loupeView layoutIfNeeded];
    [_loupeView applyStyleDark:dark cancelled:NO];
}

- (void)restoreClippingState {
    if (_hadSavedBarClips && _bar) {
        _bar.clipsToBounds = _savedBarClips;
    }
    _hadSavedBarClips = NO;
    if (_hadSavedCVClips && _collectionView) {
        _collectionView.clipsToBounds = _savedCVClips;
    }
    _hadSavedCVClips = NO;
}

- (void)saveBaseStatesForItems:(NSArray<UIView *> *)items {
    for (UIView *item in items) {
        if (!objc_getAssociatedObject(item, &kDKScrubSavedTransformKey)) {
            objc_setAssociatedObject(item, &kDKScrubSavedTransformKey,
                                     [NSValue valueWithCGAffineTransform:item.transform],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!objc_getAssociatedObject(item, &kDKScrubSavedAlphaKey)) {
            objc_setAssociatedObject(item, &kDKScrubSavedAlphaKey,
                                     @(item.alpha),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

- (void)restoreItemsAnimated:(BOOL)animated confirmedItem:(UIView *)confirmedItem {
    NSArray<UIView *> *items = _activeItems;
    _activeItems = nil;
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled() || !animated;
    void (^resetAll)(void) = ^{
        for (UIView *item in items) {
            NSValue *savedT = objc_getAssociatedObject(item, &kDKScrubSavedTransformKey);
            NSNumber *savedA = objc_getAssociatedObject(item, &kDKScrubSavedAlphaKey);
            item.transform = savedT ? savedT.CGAffineTransformValue : CGAffineTransformIdentity;
            item.alpha = savedA ? savedA.doubleValue : 1.0;
            objc_setAssociatedObject(item, &kDKScrubSavedTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(item, &kDKScrubSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    };
    if (reduce) {
        resetAll();
        return;
    }
    if (confirmedItem) {
        // Play a crisp confirmation bounce on the selected icon while neighbors relax.
        NSValue *savedConfirmedT = objc_getAssociatedObject(confirmedItem, &kDKScrubSavedTransformKey);
        CGAffineTransform baseConfirmedT = savedConfirmedT ? savedConfirmedT.CGAffineTransformValue : CGAffineTransformIdentity;
        NSNumber *savedConfirmedA = objc_getAssociatedObject(confirmedItem, &kDKScrubSavedAlphaKey);
        CGFloat baseConfirmedA = savedConfirmedA ? savedConfirmedA.doubleValue : 1.0;

        NSMutableArray<NSValue *> *neighborTransforms = [NSMutableArray arrayWithCapacity:items.count];
        NSMutableArray<NSNumber *> *neighborAlphas = [NSMutableArray arrayWithCapacity:items.count];
        for (UIView *item in items) {
            NSValue *savedT = objc_getAssociatedObject(item, &kDKScrubSavedTransformKey);
            NSNumber *savedA = objc_getAssociatedObject(item, &kDKScrubSavedAlphaKey);
            [neighborTransforms addObject:savedT ?: [NSValue valueWithCGAffineTransform:CGAffineTransformIdentity]];
            [neighborAlphas addObject:savedA ?: @(1.0)];
            objc_setAssociatedObject(item, &kDKScrubSavedTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(item, &kDKScrubSavedAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        [UIView animateWithDuration:0.26
                              delay:0.0
             usingSpringWithDamping:0.78
              initialSpringVelocity:0.3
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            for (NSUInteger i = 0; i < items.count; i++) {
                UIView *item = items[i];
                if (item == confirmedItem) continue;
                item.transform = neighborTransforms[i].CGAffineTransformValue;
                item.alpha = neighborAlphas[i].doubleValue;
            }
        } completion:nil];

        [UIView animateKeyframesWithDuration:0.28
                                       delay:0.0
                                     options:UIViewKeyframeAnimationOptionBeginFromCurrentState | UIViewKeyframeAnimationOptionAllowUserInteraction
                                  animations:^{
            [UIView addKeyframeWithRelativeStartTime:0.0 relativeDuration:0.30 animations:^{
                confirmedItem.transform = CGAffineTransformScale(baseConfirmedT, 0.86, 0.86);
                confirmedItem.alpha = baseConfirmedA;
            }];
            [UIView addKeyframeWithRelativeStartTime:0.30 relativeDuration:0.35 animations:^{
                confirmedItem.transform = CGAffineTransformScale(baseConfirmedT, 1.12, 1.12);
            }];
            [UIView addKeyframeWithRelativeStartTime:0.65 relativeDuration:0.35 animations:^{
                confirmedItem.transform = baseConfirmedT;
            }];
        } completion:nil];
    } else {
        [UIView animateWithDuration:0.24
                              delay:0.0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.2
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:resetAll
                         completion:nil];
    }
}

- (void)cleanupImmediately {
    _scrubbing = NO;
    _activeIndex = -1;
    _cancelled = NO;
    [self restoreClippingState];
    [self restoreItemsAnimated:NO confirmedItem:nil];
    [_slidingPill removeFromSuperview];
    _slidingPill = nil;
    [_loupeView removeFromSuperview];
    _loupeView = nil;
    _lastLoupeLayoutSize = CGSizeZero;
}

#pragma mark - Pan Gesture State Machine

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *bar = _bar;
    UIWindow *window = bar.window;
    if (!bar || !window) {
        [self cleanupImmediately];
        return;
    }

    UIGestureRecognizerState state = gesture.state;
    if (state == UIGestureRecognizerStateBegan) {
        UICollectionView *cv = nil;
        NSArray<UIView *> *items = DKScrubDiscoverItems(bar, &cv);
        if (items.count < 2) {
            gesture.enabled = NO;
            gesture.enabled = YES;
            return;
        }
        _collectionView = cv;
        _activeItems = items;
        _activeIndex = -1;
        _cancelled = NO;
        _scrubbing = YES;
        _lastDarkStyle = DKScrubIsDarkStyle(bar);
        [self saveBaseStatesForItems:items];
        if (!_hadSavedBarClips) {
            _savedBarClips = bar.clipsToBounds;
            _hadSavedBarClips = YES;
            bar.clipsToBounds = NO;
        }
        if (cv && cv.contentSize.width <= CGRectGetWidth(cv.bounds) + 12.0 && !_hadSavedCVClips) {
            _savedCVClips = cv.clipsToBounds;
            _hadSavedCVClips = YES;
            cv.clipsToBounds = NO;
        }

        if (!_selectionHaptic) _selectionHaptic = [UISelectionFeedbackGenerator new];
        [_selectionHaptic prepare];
        if (!_impactHaptic) _impactHaptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [_impactHaptic prepare];

        [self ensurePillInBar:bar dark:_lastDarkStyle];
        [self ensureLoupeInWindow:window dark:_lastDarkStyle];
        [self updateScrubForGesture:gesture isInitial:YES];
    } else if (state == UIGestureRecognizerStateChanged) {
        if (!_scrubbing) return;
        [self updateScrubForGesture:gesture isInitial:NO];
    } else if (state == UIGestureRecognizerStateEnded) {
        if (!_scrubbing) return;
        [self finishScrubCommitted:!_cancelled];
    } else if (state == UIGestureRecognizerStateCancelled || state == UIGestureRecognizerStateFailed) {
        if (!_scrubbing) return;
        [self finishScrubCommitted:NO];
    }
}

- (void)updateScrubForGesture:(UIPanGestureRecognizer *)gesture isInitial:(BOOL)isInitial {
    UIView *bar = _bar;
    UIWindow *window = bar.window;
    NSArray<UIView *> *items = _activeItems;
    NSInteger count = (NSInteger)items.count;
    if (!bar || !window || count < 2) return;

    CGPoint pt = [gesture locationInView:bar];
    CGPoint vel = [gesture velocityInView:bar];
    CGFloat barH = CGRectGetHeight(bar.bounds);

    double centersStack[32];
    double *centers = centersStack;
    BOOL heapCenters = (count > 32);
    if (heapCenters) centers = (double *)malloc((size_t)count * sizeof(double));
    for (NSInteger i = 0; i < count; i++) {
        UIView *item = items[i];
        CGPoint itemCenterInBar = item.superview
            ? [item.superview convertPoint:item.center toView:bar]
            : CGPointMake(CGRectGetMidX(bar.bounds), CGRectGetMidY(bar.bounds));
        centers[i] = (double)itemCenterInBar.x;
    }

    int nextIndex = DKCommentEmojiScrubNearestIndex(centers, (int)count, (double)pt.x, (int)_activeIndex, 0.10);
    bool nextCancelled = DKCommentEmojiScrubCancelUpdate((double)pt.y, (double)barH, _cancelled);
    double pullUpProgress = DKCommentEmojiScrubPullUpProgress((double)pt.y);
    double rubberOffsetY = DKCommentEmojiScrubPullUpRubberOffset((double)pt.y);
    double tiltRad = 0.0, pillStretchX = 1.0;
    DKCommentEmojiScrubVelocityKinematics((double)vel.x, &tiltRad, &pillStretchX);

    BOOL indexChanged = (nextIndex != _activeIndex);
    BOOL cancelChanged = (nextCancelled != _cancelled);
    _activeIndex = nextIndex;
    _cancelled = nextCancelled;

    if (heapCenters) free(centers);

    if (cancelChanged) {
        UIImpactFeedbackGenerator *soft = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [soft impactOccurred];
        [_loupeView applyStyleDark:_lastDarkStyle cancelled:_cancelled];
    } else if (indexChanged && !_cancelled) {
        [_selectionHaptic selectionChanged];
        [_selectionHaptic prepare];
    }

    UIView *activeItem = (_activeIndex >= 0 && _activeIndex < count) ? items[_activeIndex] : nil;
    if (activeItem && (indexChanged || isInitial)) {
        UIImage *img = DKScrubExtractEmojiImage(activeItem, 0);
        NSString *txt = img ? nil : DKScrubExtractEmojiText(activeItem, 0);
        if (!img && txt.length == 0) {
            img = DKScrubSnapshotFallbackImage(activeItem);
        }
        [_loupeView setPreviewImage:img fallbackText:txt animated:!isInitial];
    }

    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    CGFloat duration = reduce ? 0.0 : (cancelChanged ? 0.26 : (indexChanged ? 0.20 : 0.14));
    CGFloat damping = cancelChanged ? 0.78 : (indexChanged ? 0.78 : 0.86);

    // Target geometry for sliding in-bar glass pill
    CGRect pillBounds = CGRectMake(0.0, 0.0, 42.0, MIN(36.0, MAX(28.0, barH - 6.0)));
    CGPoint pillCenter = activeItem ? [activeItem.superview convertPoint:activeItem.center toView:bar]
                                    : CGPointMake(pt.x, barH * 0.5);
    if (activeItem && !_cancelled) {
        CGFloat dxBar = MIN(10.0, MAX(-10.0, (pt.x - pillCenter.x) * 0.22));
        pillCenter.x += dxBar;
    }
    if (activeItem) {
        CGFloat itemW = CGRectGetWidth(activeItem.bounds);
        pillBounds.size.width = MIN(52.0, MAX(38.0, itemW + 8.0));
    }
    pillBounds.size.height = MIN(38.0, MAX(30.0, barH - 6.0));

    // Target geometry for floating unclipped magnifier loupe in bar.window
    CGRect barInWin = [bar convertRect:bar.bounds toView:window];
    CGPoint fingerInWin = [bar convertPoint:pt toView:window];
    CGPoint itemCenterInWin = activeItem ? [activeItem.superview convertPoint:activeItem.center toView:window]
                                         : fingerInWin;
    CGFloat rawLoupeX = itemCenterInWin.x;
    if (activeItem && !_cancelled) {
        CGFloat dxWin = MIN(14.0, MAX(-14.0, (fingerInWin.x - itemCenterInWin.x) * 0.28));
        rawLoupeX += dxWin;
    }
    CGSize loupeSize = _cancelled ? CGSizeMake(108.0, 36.0) : CGSizeMake(58.0, 58.0);
    CGFloat minX = 12.0 + loupeSize.width * 0.5;
    CGFloat maxX = CGRectGetWidth(window.bounds) - 12.0 - loupeSize.width * 0.5;
    CGFloat targetLoupeX = MIN(maxX, MAX(minX, rawLoupeX));
    CGFloat targetLoupeY = CGRectGetMinY(barInWin) - (_cancelled ? 34.0 : 38.0) + (CGFloat)rubberOffsetY;
    targetLoupeY = MAX(window.safeAreaInsets.top + loupeSize.height * 0.5 + 8.0, targetLoupeY);

    if (isInitial) {
        _slidingPill.bounds = pillBounds;
        _slidingPill.layer.cornerRadius = pillBounds.size.height * 0.5;
        _slidingPill.center = pillCenter;
        _slidingPill.transform = CGAffineTransformMakeScale(0.76, 0.76);

        _loupeView.bounds = CGRectMake(0.0, 0.0, loupeSize.width, loupeSize.height);
        _loupeView.center = CGPointMake(targetLoupeX, CGRectGetMinY(barInWin) - 10.0);
        _loupeView.transform = CGAffineTransformMakeScale(0.54, 0.54);
        [_loupeView layoutIfNeeded];
        _lastLoupeLayoutSize = loupeSize;
    }

    void (^applyPose)(void) = ^{
        // 1. Row Dock-wave animation
        for (NSInteger i = 0; i < count; i++) {
            UIView *item = items[i];
            NSValue *savedT = objc_getAssociatedObject(item, &kDKScrubSavedTransformKey);
            CGAffineTransform baseT = savedT ? savedT.CGAffineTransformValue : CGAffineTransformIdentity;
            double scale = 1.0, liftY = 0.0, alpha = 1.0;
            DKCommentEmojiScrubWavePose((int)i, (int)self->_activeIndex, self->_cancelled, pullUpProgress,
                                        &scale, &liftY, &alpha);
            if (reduce) {
                scale = (i == self->_activeIndex && !self->_cancelled) ? 1.12 : 1.0;
                liftY = 0.0;
            }
            CGAffineTransform t = CGAffineTransformTranslate(baseT, 0.0, (CGFloat)liftY);
            t = CGAffineTransformScale(t, (CGFloat)scale, (CGFloat)scale);
            if (!reduce && i == self->_activeIndex && !self->_cancelled) {
                t = CGAffineTransformRotate(t, (CGFloat)(tiltRad * 0.45));
            }
            item.transform = t;
            item.alpha = (CGFloat)alpha;
        }

        // 2. Sliding Liquid Glass pill inside bar
        self->_slidingPill.bounds = pillBounds;
        self->_slidingPill.layer.cornerRadius = pillBounds.size.height * 0.5;
        self->_slidingPill.center = pillCenter;
        CGFloat sx = reduce ? 1.0 : (CGFloat)pillStretchX;
        CGFloat sy = reduce ? 1.0 : (1.0 / sqrt(MAX(1.0, sx)));
        self->_slidingPill.transform = self->_cancelled
            ? CGAffineTransformMakeScale(0.72, 0.72)
            : CGAffineTransformMakeScale(sx, sy);
        self->_slidingPill.alpha = self->_cancelled ? 0.0 : (CGFloat)(1.0 - 0.55 * pullUpProgress);

        // 3. Floating Liquid Glass Magnifier Loupe / Cancel Pill
        self->_loupeView.bounds = CGRectMake(0.0, 0.0, loupeSize.width, loupeSize.height);
        self->_loupeView.center = CGPointMake(targetLoupeX, targetLoupeY);
        CGFloat preCancelScale = self->_cancelled ? 1.0 : (CGFloat)(1.0 - 0.10 * pullUpProgress);
        CGAffineTransform loupeT = CGAffineTransformMakeScale(preCancelScale, preCancelScale);
        if (!reduce && !self->_cancelled) {
            loupeT = CGAffineTransformRotate(loupeT, (CGFloat)tiltRad);
        }
        self->_loupeView.transform = loupeT;
        self->_loupeView.alpha = 1.0;
        self->_loupeView.emojiImageView.alpha = self->_cancelled ? 0.0 : 1.0;
        self->_loupeView.emojiTextLabel.alpha = self->_cancelled ? 0.0 : 1.0;
        self->_loupeView.cancelStack.alpha = self->_cancelled ? 1.0 : 0.0;
        if (!CGSizeEqualToSize(self->_lastLoupeLayoutSize, loupeSize)) {
            self->_lastLoupeLayoutSize = loupeSize;
            [self->_loupeView layoutIfNeeded];
        }
    };

    if (duration <= 0.0) {
        applyPose();
    } else {
        [UIView animateWithDuration:duration
                              delay:0.0
             usingSpringWithDamping:damping
              initialSpringVelocity:0.6
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:applyPose
                         completion:nil];
    }
}

- (void)finishScrubCommitted:(BOOL)committed {
    _scrubbing = NO;
    UIView *bar = _bar;
    UICollectionView *cv = _collectionView;
    NSArray<UIView *> *items = _activeItems;
    UIView *selectedItem = (committed && _activeIndex >= 0 && _activeIndex < (NSInteger)items.count)
        ? items[_activeIndex] : nil;
    _activeIndex = -1;
    _cancelled = NO;

    BOOL inserted = NO;
    if (selectedItem) {
        [_impactHaptic impactOccurred];
        inserted = DKScrubTriggerNativeSelection(bar, cv, selectedItem);
    }

    [self restoreItemsAnimated:YES confirmedItem:(inserted ? selectedItem : nil)];
    [self restoreClippingState];

    UIVisualEffectView *pill = _slidingPill;
    DKCommentEmojiScrubLoupeView *loupe = _loupeView;
    _slidingPill = nil;
    _loupeView = nil;

    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    if (reduce) {
        [pill removeFromSuperview];
        [loupe removeFromSuperview];
        return;
    }

    // Dismiss sliding pill smoothly
    if (pill) {
        [UIView animateWithDuration:0.20
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            pill.alpha = 0.0;
            pill.transform = inserted ? CGAffineTransformMakeScale(1.18, 1.18)
                                      : CGAffineTransformMakeScale(0.76, 0.76);
        } completion:^(__unused BOOL finished) {
            [pill removeFromSuperview];
        }];
    }

    // Dismiss floating loupe: launch upward into input box on confirm, shrink cleanly on cancel
    if (loupe) {
        if (inserted) {
            [UIView animateKeyframesWithDuration:0.26
                                           delay:0.0
                                         options:UIViewKeyframeAnimationOptionBeginFromCurrentState
                                      animations:^{
                [UIView addKeyframeWithRelativeStartTime:0.0 relativeDuration:0.35 animations:^{
                    loupe.transform = CGAffineTransformConcat(
                        CGAffineTransformMakeScale(1.18, 1.18),
                        CGAffineTransformMakeTranslation(0.0, -10.0)
                    );
                }];
                [UIView addKeyframeWithRelativeStartTime:0.35 relativeDuration:0.65 animations:^{
                    loupe.transform = CGAffineTransformConcat(
                        CGAffineTransformMakeScale(0.56, 0.56),
                        CGAffineTransformMakeTranslation(0.0, -30.0)
                    );
                    loupe.alpha = 0.0;
                }];
            } completion:^(__unused BOOL finished) {
                [loupe removeFromSuperview];
            }];
        } else {
            [UIView animateWithDuration:0.18
                                  delay:0.0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                             animations:^{
                loupe.transform = CGAffineTransformMakeScale(0.76, 0.76);
                loupe.alpha = 0.0;
            } completion:^(__unused BOOL finished) {
                [loupe removeFromSuperview];
            }];
        }
    }
}

@end

#pragma mark - Public API

void DKCommentEmojiScrubAttach(UIView *bar) {
    if (!bar || !bar.window || CGRectIsEmpty(bar.bounds)) return;
    DKCommentEmojiScrubController *ctrl = objc_getAssociatedObject(bar, &kDKScrubControllerKey);
    if (!ctrl) {
        ctrl = [[DKCommentEmojiScrubController alloc] initWithBar:bar];
        objc_setAssociatedObject(bar, &kDKScrubControllerKey, ctrl, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [ctrl syncScrollViewInteraction];
}

void DKCommentEmojiScrubDetach(UIView *bar) {
    if (!bar) return;
    DKCommentEmojiScrubController *ctrl = objc_getAssociatedObject(bar, &kDKScrubControllerKey);
    [ctrl cleanupImmediately];
}
