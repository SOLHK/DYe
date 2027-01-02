//
//  DKViewAdjust.m
//  DYKiller
//
//  可复位的视图调整，供互动按钮、昵称文案、顶栏与底栏等外观功能共用。
//

#import "DKViewAdjust.h"

#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>

static char kDKAdjustBackgroundKey;
static char kDKAdjustBaseAlphaKey;
static char kDKAdjustAppliedAlphaKey;
static char kDKAdjustBasePresentationAlphaKey;
static char kDKAdjustAppliedPresentationAlphaKey;
static char kDKAdjustPresentationOwnersKey;
static char kDKAdjustSmartCollapsedKey;
static char kDKAdjustRowRemovedKey;
static char kDKHeldLeaf;
static char kDKAdjustBaseTransformKey;
static char kDKAdjustAppliedTransformKey;
static char kDKAdjustDockTransformKey;
static char kDKAdjustFadeMaskKey;

@interface DKAdjustDockTransformState : NSObject
@property (nonatomic) CGAffineTransform appearance;
@property (nonatomic) CGAffineTransform applied;
@property (nonatomic) CGFloat translationY;
@property (nonatomic) CGAffineTransform pose;
@property (nonatomic) BOOL hasPose;
@property (nonatomic) CGPoint hostTempTranslation;
@property (nonatomic) BOOL hostWriting;
@end

@implementation DKAdjustDockTransformState
@end

BOOL DKAdjustTransformEqual(CGAffineTransform lhs, CGAffineTransform rhs) {
    return fabs(lhs.a - rhs.a) < 0.0005 && fabs(lhs.b - rhs.b) < 0.0005
        && fabs(lhs.c - rhs.c) < 0.0005 && fabs(lhs.d - rhs.d) < 0.0005
        && fabs(lhs.tx - rhs.tx) < 0.05 && fabs(lhs.ty - rhs.ty) < 0.05;
}

static CGFloat DKAdjustReadAlpha(CGFloat current, NSNumber *applied, NSNumber *base) {
    return applied && base && fabs(current - applied.doubleValue) < 0.005 ? base.doubleValue : current;
}

static void DKAdjustAlphaWithKeys(UIView *view, CGFloat factor, const void *appliedKey, const void *baseKey) {
    if (!view) return;
    factor = MIN(1.0, MAX(0.0, factor));

    NSNumber *applied = objc_getAssociatedObject(view, appliedKey);
    if (!applied && factor >= 0.9999) return;
    NSNumber *base = objc_getAssociatedObject(view, baseKey);
    CGFloat current = view.alpha;
    CGFloat original = DKAdjustReadAlpha(current, applied, base);

    if (factor >= 0.9999) {
        if (applied && base && fabs(current - original) >= 0.005) view.alpha = original;
        if (base) objc_setAssociatedObject(view, baseKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (applied) objc_setAssociatedObject(view, appliedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    CGFloat target = original * factor;
    if (fabs(current - target) >= 0.005) view.alpha = target;
    else if (applied && base && fabs(target - applied.doubleValue) < 0.005
             && fabs(original - base.doubleValue) < 0.005) return;
    objc_setAssociatedObject(view, baseKey, @(original), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, appliedKey, @(target), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKAdjustAlpha(UIView *view, CGFloat factor) {
    DKAdjustAlphaWithKeys(view, factor, &kDKAdjustAppliedAlphaKey, &kDKAdjustBaseAlphaKey);
}

void DKAdjustPresentationAlphaForOwner(UIView *view, NSString *owner, CGFloat factor) {
    if (!view) return;
    NSString *ownerKey = owner.length ? owner : @"default";
    factor = MIN(1.0, MAX(0.0, factor));

    NSMutableDictionary<NSString *, NSNumber *> *owners = objc_getAssociatedObject(view, &kDKAdjustPresentationOwnersKey);
    if (factor >= 0.9999) {
        if (!owners) return;
        if (owners[ownerKey]) {
            [owners removeObjectForKey:ownerKey];
            if (!owners.count) {
                objc_setAssociatedObject(view, &kDKAdjustPresentationOwnersKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                owners = nil;
            }
        }
    } else {
        if (!owners) {
            owners = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(view, &kDKAdjustPresentationOwnersKey, owners, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *previous = owners[ownerKey];
        if (!previous || previous.doubleValue != factor) owners[ownerKey] = @(factor);
    }

    CGFloat combined = 1.0;
    for (NSString *key in owners) {
        combined *= owners[key].doubleValue;
    }
    DKAdjustAlphaWithKeys(view, combined, &kDKAdjustAppliedPresentationAlphaKey, &kDKAdjustBasePresentationAlphaKey);
}

void DKAdjustPresentationAlpha(UIView *view, CGFloat factor) {
    DKAdjustPresentationAlphaForOwner(view, @"default", factor);
}

BOOL DKAdjustLeafIsHeldHidden(UIView *view) {
    return objc_getAssociatedObject(view, &kDKHeldLeaf) != nil;
}

void DKAdjustHoldLeafHidden(UIView *view, BOOL hold) {
    BOOL held = DKAdjustLeafIsHeldHidden(view);
    if (!hold && !held) return;
    NSString *key = @"DYe.cleanLeafOpacity";
    if (hold && ![view.layer animationForKey:key]) {
        CABasicAnimation *opacity = [CABasicAnimation animationWithKeyPath:@"opacity"];
        opacity.additive = YES;
        opacity.fromValue = opacity.toValue = @(-1.0);
        opacity.duration = 0;
        opacity.fillMode = kCAFillModeForwards;
        opacity.removedOnCompletion = NO;
        [view.layer addAnimation:opacity forKey:key];
    } else if (!hold) {
        [view.layer removeAnimationForKey:key];
    }
    if (hold != held)
        objc_setAssociatedObject(view, &kDKHeldLeaf, hold ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKAdjustSetSmartCollapsed(UIView *view, BOOL collapsed) {
    if (!view || DKAdjustIsSmartCollapsed(view) == collapsed) return;
    objc_setAssociatedObject(view, &kDKAdjustSmartCollapsedKey,
                             collapsed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

BOOL DKAdjustIsSmartCollapsed(UIView *view) {
    return view && objc_getAssociatedObject(view, &kDKAdjustSmartCollapsedKey) != nil;
}

void DKAdjustSetRowRemoved(UIView *view, BOOL removed) {
    if (!view) return;
    objc_setAssociatedObject(view, &kDKAdjustRowRemovedKey,
                             removed ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (removed) DKAdjustSetDockTranslation(view, 0.0);
}

BOOL DKAdjustIsRowRemoved(UIView *view) {
    return view && objc_getAssociatedObject(view, &kDKAdjustRowRemovedKey) != nil;
}

CGFloat DKAdjustLayoutAlpha(UIView *view) {
    NSNumber *applied = objc_getAssociatedObject(view, &kDKAdjustAppliedPresentationAlphaKey);
    if (!applied) return view.alpha;
    return DKAdjustReadAlpha(view.alpha, applied, objc_getAssociatedObject(view, &kDKAdjustBasePresentationAlphaKey));
}

CGRect DKAdjustLayoutFrame(UIView *view) {
    CALayer *layer = view.layer;
    CGSize size = layer.bounds.size;
    return CGRectMake(layer.position.x - layer.anchorPoint.x * size.width,
                      layer.position.y - layer.anchorPoint.y * size.height, size.width, size.height);
}

static BOOL DKAdjustDockTransformsEqual(CGAffineTransform lhs, CGAffineTransform rhs) {
    const CGFloat tolerance = 1e-6;
    return fabs(lhs.a - rhs.a) < tolerance && fabs(lhs.b - rhs.b) < tolerance
        && fabs(lhs.c - rhs.c) < tolerance && fabs(lhs.d - rhs.d) < tolerance
        && fabs(lhs.tx - rhs.tx) < tolerance && fabs(lhs.ty - rhs.ty) < tolerance;
}

static BOOL gDKAdjustWritingDockTransform = NO;

static void DKAdjustStripNonAdditiveTransformAnimations(CALayer *layer) {
    if (!layer) return;
    NSArray<NSString *> *keys = [layer.animationKeys copy];
    for (NSString *key in keys) {
        CAAnimation *anim = [layer animationForKey:key];
        if (![anim isKindOfClass:CAPropertyAnimation.class]) continue;
        CAPropertyAnimation *prop = (CAPropertyAnimation *)anim;
        if (prop.isAdditive) continue;
        NSString *kp = prop.keyPath;
        if ([kp isEqualToString:@"transform"] || [kp hasPrefix:@"transform."]) {
            [layer removeAnimationForKey:key];
        }
    }
}

static void DKAdjustWriteDockTransform(UIView *view, CGAffineTransform target) {
    if (!view) return;
    BOOL previous = gDKAdjustWritingDockTransform;
    gDKAdjustWritingDockTransform = YES;
    // Live Dock updates already group all HUD transforms in one transaction.
    BOOL needsTransaction = !CATransaction.disableActions;
    if (needsTransaction) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
    }
    if (!UIView.areAnimationsEnabled) {
        view.transform = target;
    } else {
        [UIView performWithoutAnimation:^{ view.transform = target; }];
    }
    if (needsTransaction) [CATransaction commit];
    gDKAdjustWritingDockTransform = previous;
}

static void DKAdjustApplyDockTransform(UIView *view, DKAdjustDockTransformState *state,
                                       CGAffineTransform current, CGAffineTransform appearance,
                                       CGFloat translationY) {
    CGAffineTransform target = appearance;
    // Independent, non-accumulating attitude. UIKit and hit testing see the same composed transform.
    if (state.hasPose) {
        CGFloat tx = target.tx, ty = target.ty;
        target.tx = target.ty = 0;
        target = CGAffineTransformConcat(target, state.pose);
        target.tx += tx;
        target.ty += ty;
    }
    // 增加父坐标的位移与宿主临时偏移（如长按倍速），缩放与旋转只保留在原生和外观矩阵里。
    target.tx += state.hostTempTranslation.x;
    target.ty += state.hostTempTranslation.y + translationY;
    if (!DKAdjustDockTransformsEqual(current, target)) DKAdjustWriteDockTransform(view, target);
    state.appearance = appearance;
    state.applied = view.transform;
    state.translationY = translationY;
}

void DKAdjustTransform(UIView *view, CGAffineTransform delta) {
    if (!view) return;
    DKAdjustDockTransformState *dock = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    NSValue *appliedValue = objc_getAssociatedObject(view, &kDKAdjustAppliedTransformKey);
    if (!dock && !appliedValue && CGAffineTransformIsIdentity(delta)) return;
    CGAffineTransform current = view.transform;
    CGAffineTransform appearance = dock && DKAdjustDockTransformsEqual(current, dock.applied)
        ? dock.appearance : current;

    NSValue *baseValue = objc_getAssociatedObject(view, &kDKAdjustBaseTransformKey);
    CGAffineTransform original = appearance;
    if (appliedValue && baseValue && DKAdjustTransformEqual(appearance, appliedValue.CGAffineTransformValue)) {
        original = baseValue.CGAffineTransformValue;
    }

    BOOL clear = DKAdjustTransformEqual(delta, CGAffineTransformIdentity);
    CGAffineTransform target = clear ? original : CGAffineTransformConcat(original, delta);
    if (!clear && appliedValue && baseValue && DKAdjustTransformEqual(appearance, target)
        && DKAdjustTransformEqual(appliedValue.CGAffineTransformValue, target)
        && DKAdjustTransformEqual(baseValue.CGAffineTransformValue, original)
        && (!dock || DKAdjustDockTransformsEqual(current, dock.applied))) return;
    BOOL changed = clear ? (appliedValue && baseValue) : !DKAdjustTransformEqual(appearance, target);
    if (dock) {
        DKAdjustApplyDockTransform(view, dock, current, changed ? target : appearance, dock.translationY);
    } else if (changed) {
        view.transform = target;
    }
    objc_setAssociatedObject(view, &kDKAdjustBaseTransformKey,
                             clear ? nil : [NSValue valueWithCGAffineTransform:original], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kDKAdjustAppliedTransformKey,
                             clear ? nil : [NSValue valueWithCGAffineTransform:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DKAdjustSetPose(UIView *view, CGAffineTransform pose) {
    if (!view) return;
    DKAdjustDockTransformState *state = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    BOOL clear = CGAffineTransformIsIdentity(pose);
    if (state.hostWriting || (clear && !state.hasPose)) return;
    CGAffineTransform current = view.transform;
    BOOL owned = state && DKAdjustDockTransformsEqual(current, state.applied);
    if (!state) {
        state = [DKAdjustDockTransformState new];
        objc_setAssociatedObject(view, &kDKAdjustDockTransformKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!owned && state.translationY == 0) state.hostTempTranslation = CGPointZero;
    state.hasPose = !clear;
    state.pose = pose;
    DKAdjustApplyDockTransform(view, state, current, owned ? state.appearance : current, state.translationY);
    if (clear && state.translationY == 0)
        objc_setAssociatedObject(view, &kDKAdjustDockTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

BOOL DKAdjustApplyPosedGeometry(UIView *view, CGAffineTransform base) {
    DKAdjustDockTransformState *state = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    if (!state.hasPose) return NO;
    DKAdjustApplyDockTransform(view, state, view.transform, base, state.translationY);
    return YES;
}

void DKAdjustSetDockTranslation(UIView *view, CGFloat translationY) {
    if (!view || !isfinite(translationY)) return;
    DKAdjustDockTransformState *state = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    if (!state && translationY == 0.0) return;

    CGAffineTransform current = view.transform;
    BOOL owned = state && DKAdjustDockTransformsEqual(current, state.applied);
    if (translationY == 0.0 && !state.hasPose) {
        if (owned) {
            CGAffineTransform rest = state.appearance;
            rest.tx += state.hostTempTranslation.x;
            rest.ty += state.hostTempTranslation.y;
            if (!CGAffineTransformEqualToTransform(current, rest)) {
                DKAdjustWriteDockTransform(view, rest);
            }
        }
        objc_setAssociatedObject(view, &kDKAdjustDockTransformKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    CGAffineTransform appearance = owned ? state.appearance : current;
    if (!state) {
        state = [DKAdjustDockTransformState new];
        objc_setAssociatedObject(view, &kDKAdjustDockTransformKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DKAdjustApplyDockTransform(view, state, current, appearance, translationY);
}

CGFloat DKAdjustDockTranslation(UIView *view) {
    DKAdjustDockTransformState *state = view ? objc_getAssociatedObject(view, &kDKAdjustDockTransformKey) : nil;
    if (!state) return 0.0;
    CGAffineTransform current = view.transform;
    if (!DKAdjustDockTransformsEqual(current, state.applied)) return 0.0;
    return state.translationY + state.hostTempTranslation.y;
}

static CGAffineTransform DKAdjustExpectedCleanAppearance(UIView *view, DKAdjustDockTransformState *state) {
    NSValue *appliedValue = objc_getAssociatedObject(view, &kDKAdjustAppliedTransformKey);
    return appliedValue ? appliedValue.CGAffineTransformValue : state.appearance;
}

void DKAdjustReassertDockTranslation(UIView *view) {
    if (!view || gDKAdjustWritingDockTransform) return;
    DKAdjustDockTransformState *state = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    if (!state || state.hostWriting || fabs(state.translationY) < 1e-6) return;
    CGAffineTransform current = view.transform;
    if (DKAdjustDockTransformsEqual(current, state.applied)) return;
    CGAffineTransform cleanBase = DKAdjustExpectedCleanAppearance(view, state);
    state.hostTempTranslation = CGPointMake(current.tx - cleanBase.tx, current.ty - cleanBase.ty);
    DKAdjustApplyDockTransform(view, state, current, cleanBase, state.translationY);
}

void DKAdjustBeginHostTransformWrite(UIView *view) {
    if (!view || gDKAdjustWritingDockTransform) return;
    DKAdjustDockTransformState *state = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    if (!state || (!state.hasPose && fabs(state.translationY) < 1e-6)) return;
    // The element stack setTransform: hook must not add the Dock translation
    // inside this write and then let End capture it as the host's own offset.
    state.hostWriting = YES;
    CGAffineTransform current = view.transform;
    if (DKAdjustDockTransformsEqual(current, state.applied)) {
        CGAffineTransform hostOnly = state.appearance;
        hostOnly.tx += state.hostTempTranslation.x;
        hostOnly.ty += state.hostTempTranslation.y;
        DKAdjustWriteDockTransform(view, hostOnly);
    }
}

void DKAdjustEndHostTransformWrite(UIView *view, BOOL hostReturnedToRest) {
    if (!view || gDKAdjustWritingDockTransform) return;
    DKAdjustDockTransformState *state = objc_getAssociatedObject(view, &kDKAdjustDockTransformKey);
    if (!state) return;
    if (state.hasPose && !state.hostWriting) return;
    state.hostWriting = NO;
    CGAffineTransform afterHost = view.transform;
    CGAffineTransform cleanBase = DKAdjustExpectedCleanAppearance(view, state);
    if (hostReturnedToRest) {
        state.hostTempTranslation = CGPointZero;
        DKAdjustApplyDockTransform(view, state, afterHost, cleanBase, state.translationY);
        DKAdjustStripNonAdditiveTransformAnimations(view.layer);
    } else {
        state.hostTempTranslation = CGPointMake(afterHost.tx - cleanBase.tx, afterHost.ty - cleanBase.ty);
        DKAdjustApplyDockTransform(view, state, afterHost, cleanBase, state.translationY);
    }
}

void DKAdjustFade(UIView *view, CGFloat factor, CGSize outset) {
    if (!view) return;
    factor = MIN(1.0, MAX(0.0, factor));

    CALayer *mask = objc_getAssociatedObject(view, &kDKAdjustFadeMaskKey);
    BOOL owned = mask && view.layer.mask == mask;
    if (factor >= 0.9999) {
        if (owned) view.layer.mask = nil;
        if (mask) objc_setAssociatedObject(view, &kDKAdjustFadeMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (view.layer.mask && !owned) return;
    CGRect frame = CGRectInset(view.bounds, -outset.width, -outset.height);
    if (owned && CGRectEqualToRect(mask.frame, frame) && mask.backgroundColor
        && fabs(CGColorGetAlpha(mask.backgroundColor) - factor) < 0.0001) return;

    if (!mask) {
        mask = [CALayer layer];
        objc_setAssociatedObject(view, &kDKAdjustFadeMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = frame;
    mask.backgroundColor = [UIColor colorWithWhite:1.0 alpha:factor].CGColor;
    if (!owned) view.layer.mask = mask;
    [CATransaction commit];
}

CGFloat DKAdjustFadeFactor(UIView *view) {
    CALayer *mask = objc_getAssociatedObject(view, &kDKAdjustFadeMaskKey);
    if (!mask || view.layer.mask != mask) return 1.0;
    return CGColorGetAlpha(mask.backgroundColor);
}

void DKAdjustClearBackground(UIView *view, BOOL clear) {
    if (!view) return;
    id original = objc_getAssociatedObject(view, &kDKAdjustBackgroundKey);
    BOOL isClear = [view.backgroundColor isEqual:UIColor.clearColor];
    if (clear) {
        if (!original || !isClear) {
            objc_setAssociatedObject(view, &kDKAdjustBackgroundKey,
                view.backgroundColor ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!isClear) view.backgroundColor = UIColor.clearColor;
    } else if (original) {
        if (isClear) view.backgroundColor = original == NSNull.null ? nil : original;
        objc_setAssociatedObject(view, &kDKAdjustBackgroundKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

BOOL DKAdjustBackgroundCleared(UIView *view) {
    return objc_getAssociatedObject(view, &kDKAdjustBackgroundKey) != nil;
}

void DKAdjustStackRows(UIStackView *stack, DKStackEdge edge,
                       CGFloat (^scaleForRow)(UIView *row),
                       CGFloat (^contentBottomForRow)(UIView *row)) {
    NSArray<UIView *> *rows = stack.arrangedSubviews;
    CGFloat direction = edge == DKStackEdgeRight ? 1.0 : -1.0;

    // 最底可见行：它内容下方的留白缩掉多少，就整体上提多少，内容底边保持原位。
    CGFloat shift = 0;
    for (UIView *row in rows.reverseObjectEnumerator) {
        if (row.hidden) continue;
        CGFloat scale = scaleForRow(row);
        if (scale != 1.0) {
            CGFloat padding = CGRectGetMaxY(row.bounds) - contentBottomForRow(row);
            shift = -padding * (1.0 - scale);
        }
        break;
    }

    for (UIView *row in rows.reverseObjectEnumerator) {
        if (row.hidden) {
            DKAdjustTransform(row, CGAffineTransformIdentity);
            continue;
        }
        CGFloat scale = scaleForRow(row);
        CGSize size = row.bounds.size;
        DKAdjustTransform(row, CGAffineTransformMake(scale, 0, 0, scale,
                                                     direction * size.width * (1.0 - scale) / 2.0,
                                                     shift + size.height * (1.0 - scale) / 2.0));
        shift += size.height * (1.0 - scale);
    }
}
