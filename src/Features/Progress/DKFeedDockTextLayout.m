#import "DKFeedDockTextLayout.h"
#import "DKFeedDockTextGeometry.h"
#import "DKViewAdjust.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// The captured description view is a YYLabel. These are the layout and
// coordinate-conversion selectors present on that native renderer.
@protocol DKFeedYYLabel
- (id)textLayout;
- (CGRect)_convertRectFromLayout:(CGRect)rect;
@end

@protocol DKFeedYYLayout <NSObject>
- (NSArray *)lines;
- (id)truncatedLine;
- (CGRect)textBoundingRect;
@end

@protocol DKFeedYYLine <NSObject>
- (CGRect)bounds;
- (CTLineRef)CTLine;
- (CGPoint)position;
- (BOOL)vertical;
- (NSArray *)attachments;
- (NSArray<NSValue *> *)attachmentRects;
@end

@protocol DKFeedYYAttachment <NSObject>
- (id)content;
- (UIEdgeInsets)contentInsets;
@end

typedef void (^DKFeedDockFragment)(CGRect);

static DKFeedDockTextLayoutMetrics gDKTextLayoutMetrics = {0};

DKFeedDockTextLayoutMetrics DKFeedDockTextLayoutGetMetrics(void) {
    return gDKTextLayoutMetrics;
}

void DKFeedDockTextLayoutResetMetrics(void) {
    gDKTextLayoutMetrics = (DKFeedDockTextLayoutMetrics){0};
}

void DKFeedDockTextLayoutRecordPrewarm(BOOL isHit) {
    if (isHit) gDKTextLayoutMetrics.prewarmHits++;
    else gDKTextLayoutMetrics.prewarmMeasures++;
}

NSString *DKFeedDockTextLayoutMetricsSummary(void) {
    DKFeedDockTextLayoutMetrics m = gDKTextLayoutMetrics;
    uint64_t totalMeasures = m.fullMeasures + m.partialLaneMeasures + m.conservativeFallbacks;
    double avgUs = totalMeasures > 0 ? (double)m.totalMeasureUs / (double)totalMeasures : 0.0;
    return [NSString stringWithFormat:
        @"完整测量 %llu · 局部栈 %llu · 保守兜底 %llu · 预热 %llu(命中 %llu) · 标签缓存 命中 %llu / 未中 %llu · TextKit %llu · 均值 %.0fus / 峰值 %lluus",
        (unsigned long long)m.fullMeasures,
        (unsigned long long)m.partialLaneMeasures,
        (unsigned long long)m.conservativeFallbacks,
        (unsigned long long)m.prewarmMeasures,
        (unsigned long long)m.prewarmHits,
        (unsigned long long)m.labelCacheHits,
        (unsigned long long)m.labelCacheMisses,
        (unsigned long long)m.textKitExecutions,
        avgUs,
        (unsigned long long)m.maxMeasureUs];
}

@interface DKDockLabelFragments : NSObject
@property(nonatomic, copy) id content;
@property(nonatomic, strong) UIFont *font;
@property(nonatomic) CGRect labelBounds;
@property(nonatomic) NSInteger lines;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic) NSLineBreakMode breakMode;
@property(nonatomic) BOOL adjustsFontSizeToFitWidth;
@property(nonatomic) CGFloat minimumScaleFactor;
@property(nonatomic, copy) NSArray<NSValue *> *rects;
@end
@implementation DKDockLabelFragments
@end

static char kDockLabelFragments;
enum {
    kDKLabelCacheCapacity = 96,
    kDKLineInkCacheCapacity = 128,
};
static __weak UILabel *gDKLabelCacheRing[kDKLabelCacheCapacity];
static NSUInteger gDKLabelCacheCursor = 0;

static void DKFeedDockRegisterLabelCache(UILabel *label, DKDockLabelFragments *cache) {
    UILabel *evict = gDKLabelCacheRing[gDKLabelCacheCursor];
    if (evict && evict != label) {
        objc_setAssociatedObject(evict, &kDockLabelFragments, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    gDKLabelCacheRing[gDKLabelCacheCursor] = label;
    gDKLabelCacheCursor = (gDKLabelCacheCursor + 1) % kDKLabelCacheCapacity;
    objc_setAssociatedObject(label, &kDockLabelFragments, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static char kDKLineInkTextKey, kDKLineInkRectKey;
static __weak id gDKLineInkCacheRing[kDKLineInkCacheCapacity];
static NSUInteger gDKLineInkCacheCursor = 0;

// A YY line owns an immutable Core Text line, while its baseline may move on
// reflow. Cache glyphs in baseline coordinates with bounded eviction so
// scrolling never reshapes text or grows associated state without bound.
static CGRect DKFeedDockLineInk(CTLineRef text, id line) {
    if (objc_getAssociatedObject(line, &kDKLineInkTextKey) == (__bridge id)text)
        return [objc_getAssociatedObject(line, &kDKLineInkRectKey) CGRectValue];
    // The typographic descent is not the bottom of the drawn glyphs. Cache
    // actual ink per immutable line. Bitmap emoji may have no outline in a
    // context-free query, so reserve descent only for those individual runs.
    CGRect ink = CTLineGetImageBounds(text, NULL);
    CFArrayRef runs = CTLineGetGlyphRuns(text);
    for (CFIndex i = 0; i < CFArrayGetCount(runs); ++i) {
        CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, i);
        CFDictionaryRef attrs = CTRunGetAttributes(run);
        if (CFDictionaryContainsKey(attrs, kCTRunDelegateAttributeName)) continue;
        CTFontRef font = (CTFontRef)CFDictionaryGetValue(attrs, kCTFontAttributeName);
        if (!font || !(CTFontGetSymbolicTraits(font) & kCTFontTraitColorGlyphs) || !CTRunGetGlyphCount(run)) continue;
        CGPoint origin;
        CTRunGetPositions(run, CFRangeMake(0, 1), &origin);
        CGFloat ascent = 0, descent = 0;
        CGFloat width = CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &ascent, &descent, NULL);
        CGRect color = CGRectMake(origin.x, origin.y - descent, width, ascent + descent);
        if (!CGRectIsEmpty(color)) ink = CGRectIsEmpty(ink) ? color : CGRectUnion(ink, color);
    }
    if (CGRectIsEmpty(ink)) ink = CTLineGetBoundsWithOptions(text, kCTLineBoundsExcludeTypographicLeading);
    id evict = gDKLineInkCacheRing[gDKLineInkCacheCursor];
    if (evict && evict != line) {
        objc_setAssociatedObject(evict, &kDKLineInkTextKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(evict, &kDKLineInkRectKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    gDKLineInkCacheRing[gDKLineInkCacheCursor] = line;
    gDKLineInkCacheCursor = (gDKLineInkCacheCursor + 1) % kDKLineInkCacheCapacity;
    objc_setAssociatedObject(line, &kDKLineInkTextKey, (__bridge id)text, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(line, &kDKLineInkRectKey, [NSValue valueWithCGRect:ink], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return ink;
}

static void DKFeedDockEnumerateTextKit(NSLayoutManager *manager, NSTextContainer *container,
                                      CGPoint origin, CGRect clip, DKFeedDockFragment fragment) {
    NSRange glyphs = [manager glyphRangeForTextContainer:container];
    [manager enumerateLineFragmentsForGlyphRange:glyphs
        usingBlock:^(__unused CGRect line, CGRect used, __unused NSTextContainer *textContainer,
                     NSRange glyphRange, __unused BOOL *stop) {
        if (!glyphRange.length || CGRectIsEmpty(used)) return;
        CGRect rect = CGRectIntersection(CGRectOffset(used, origin.x, origin.y), clip);
        if (!CGRectIsEmpty(rect)) fragment(rect);
    }];
}

// Reuse one main-thread TextKit pipeline across multi-line label misses instead
// of allocating NSTextStorage / NSLayoutManager / NSTextContainer per label.
static void DKFeedDockRunScratchTextKit(NSAttributedString *text, CGSize widthCap,
                                        NSInteger maxLines, NSLineBreakMode breakMode,
                                        CGPoint origin, CGRect clip, NSMutableArray<NSValue *> *rects) {
    static NSTextStorage *sStorage = nil;
    static NSLayoutManager *sManager = nil;
    static NSTextContainer *sContainer = nil;
    static NSAttributedString *sEmpty = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sStorage = [NSTextStorage new];
        sManager = [NSLayoutManager new];
        sContainer = [[NSTextContainer alloc] initWithSize:CGSizeMake(0, CGFLOAT_MAX)];
        sContainer.lineFragmentPadding = 0;
        [sManager addTextContainer:sContainer];
        [sStorage addLayoutManager:sManager];
        sEmpty = [[NSAttributedString alloc] init];
    });
    gDKTextLayoutMetrics.textKitExecutions++;
    sContainer.size = CGSizeMake(widthCap.width, CGFLOAT_MAX);
    sContainer.maximumNumberOfLines = maxLines > 0 ? (NSUInteger)maxLines : 0;
    sContainer.lineBreakMode = breakMode;
    [sStorage setAttributedString:text];
    DKFeedDockEnumerateTextKit(sManager, sContainer, origin, clip, ^(CGRect rect) {
        [rects addObject:[NSValue valueWithCGRect:rect]];
    });
    // Release attributed string references immediately after measurement.
    [sStorage setAttributedString:sEmpty];
}

static BOOL DKFeedDockLabelCacheMatches(DKDockLabelFragments *cache, UILabel *label, id content) {
    if (!cache) return NO;
    if (!CGRectEqualToRect(cache.labelBounds, label.bounds)) return NO;
    if (cache.lines != label.numberOfLines) return NO;
    if (cache.alignment != label.textAlignment) return NO;
    if (cache.breakMode != label.lineBreakMode) return NO;
    if (cache.adjustsFontSizeToFitWidth != label.adjustsFontSizeToFitWidth) return NO;
    if (fabs(cache.minimumScaleFactor - label.minimumScaleFactor) > 1e-4) return NO;
    if (cache.font != label.font && ![cache.font isEqual:label.font]) return NO;
    if (cache.content != content && ![cache.content isEqual:content]) return NO;
    return YES;
}

static void DKFeedDockEnumerateLabel(UILabel *label, DKFeedDockFragment fragment) {
    if (!NSThread.isMainThread) return;
    if (!label.text.length && !label.attributedText.length) return;
    id content = label.attributedText.length ? (id)label.attributedText : label.text;
    DKDockLabelFragments *cache = objc_getAssociatedObject(label, &kDockLabelFragments);
    if (DKFeedDockLabelCacheMatches(cache, label, content)) {
        gDKTextLayoutMetrics.labelCacheHits++;
        for (NSValue *value in cache.rects) fragment(value.CGRectValue);
        return;
    }
    gDKTextLayoutMetrics.labelCacheMisses++;
    CGRect drawing = [label textRectForBounds:label.bounds limitedToNumberOfLines:label.numberOfLines];
    drawing = CGRectIntersection(drawing, label.bounds);
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    if (!CGRectIsEmpty(drawing)) {
        if (label.numberOfLines == 1 || label.adjustsFontSizeToFitWidth) {
            // UIKit owns single-line sizing, truncation, baselineAdjustment and shrink-to-fit.
            [rects addObject:[NSValue valueWithCGRect:drawing]];
        } else {
            NSMutableAttributedString *text = label.attributedText.mutableCopy;
            if (!text.length) text = [[NSMutableAttributedString alloc] initWithString:label.text];
            NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
            style.alignment = label.textAlignment;
            style.lineBreakMode = label.lineBreakMode;
            [text.copy enumerateAttributesInRange:NSMakeRange(0, text.length) options:0
                usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attributes, NSRange range, __unused BOOL *stop) {
                if (!attributes[NSFontAttributeName] && label.font) [text addAttribute:NSFontAttributeName value:label.font range:range];
                if (!attributes[NSParagraphStyleAttributeName]) [text addAttribute:NSParagraphStyleAttributeName value:style range:range];
            }];
            DKFeedDockRunScratchTextKit(text, drawing.size, label.numberOfLines, label.lineBreakMode,
                                        drawing.origin, drawing, rects);
            if (!rects.count) [rects addObject:[NSValue valueWithCGRect:drawing]];
        }
    }
    BOOL isNewCache = (cache == nil);
    if (!cache) cache = [DKDockLabelFragments new];
    cache.content = content;
    cache.labelBounds = label.bounds;
    cache.lines = label.numberOfLines;
    cache.alignment = label.textAlignment;
    cache.breakMode = label.lineBreakMode;
    cache.adjustsFontSizeToFitWidth = label.adjustsFontSizeToFitWidth;
    cache.minimumScaleFactor = label.minimumScaleFactor;
    cache.font = label.font;
    cache.rects = rects;
    if (isNewCache) DKFeedDockRegisterLabelCache(label, cache);
    for (NSValue *value in rects) fragment(value.CGRectValue);
}

static void DKFeedDockEnumerateText(UIView *view, DKFeedDockFragment fragment) {
    if (CGRectIsEmpty(view.bounds)) return;
    if ([view isKindOfClass:UILabel.class]) {
        DKFeedDockEnumerateLabel((UILabel *)view, fragment);
        return;
    }
    if ([view isKindOfClass:UITextView.class]) {
        UITextView *textView = (UITextView *)view;
        if (!textView.text.length && !textView.attributedText.length) return;
        UIEdgeInsets inset = textView.textContainerInset;
        DKFeedDockEnumerateTextKit(textView.layoutManager, textView.textContainer,
                                   CGPointMake(inset.left, inset.top), textView.bounds, fragment);
        return;
    }
    if (![view respondsToSelector:@selector(textLayout)]
        || ![view respondsToSelector:@selector(_convertRectFromLayout:)]) return;
    id<DKFeedYYLabel> label = (id)view;
    id<DKFeedYYLayout> layout = [label textLayout];
    if (![layout respondsToSelector:@selector(textBoundingRect)]) return;

    NSArray *lines = [layout respondsToSelector:@selector(lines)] ? [layout lines] : nil;
    id<DKFeedYYLine> truncated = [layout respondsToSelector:@selector(truncatedLine)] ? [layout truncatedLine] : nil;
    DKFeedDockFragment emit = ^(CGRect nativeRect) {
        CGRect local = CGRectOffset([label _convertRectFromLayout:nativeRect],
                                   CGRectGetMinX(view.bounds), CGRectGetMinY(view.bounds));
        local = CGRectIntersection(local, view.bounds);
        if (!CGRectIsEmpty(local)) fragment(local);
    };
    if (!lines.count) {
        emit([layout textBoundingRect]);
        return;
    }
    for (id<DKFeedYYLine> line in lines) {
        id<DKFeedYYLine> drawn = (line == lines.lastObject && truncated) ? truncated : line;
        CTLineRef text = [drawn respondsToSelector:@selector(CTLine)] ? drawn.CTLine : NULL;
        if (!text || ![drawn respondsToSelector:@selector(position)]
            || ([drawn respondsToSelector:@selector(vertical)] && drawn.vertical)) {
            emit(drawn.bounds);
            continue;
        }
        CGRect ink = DKFeedDockLineInk(text, drawn);
        if (!CGRectIsEmpty(ink)) {
            CGPoint baseline = drawn.position;
            emit(CGRectMake(baseline.x + CGRectGetMinX(ink), baseline.y - CGRectGetMaxY(ink),
                            CGRectGetWidth(ink), CGRectGetHeight(ink)));
        }
        NSArray *attachments = [drawn respondsToSelector:@selector(attachments)] ? drawn.attachments : nil;
        NSArray<NSValue *> *rects = [drawn respondsToSelector:@selector(attachmentRects)] ? drawn.attachmentRects : nil;
        for (NSUInteger i = 0; i < MIN(attachments.count, rects.count); i++) {
            id<DKFeedYYAttachment> attachment = attachments[i];
            // Embedded UIViews (including the expand label and arrow) are
            // measured at their own drawing edges by the normal descent.
            id content = [attachment respondsToSelector:@selector(content)] ? attachment.content : nil;
            if (!content || [content isKindOfClass:UIView.class]) continue;
            CGRect rect = rects[i].CGRectValue;
            if ([attachment respondsToSelector:@selector(contentInsets)]) rect = UIEdgeInsetsInsetRect(rect, attachment.contentInsets);
            if (!CGRectIsEmpty(rect)) emit(rect);
        }
    }
}

CGRect DKFeedDockTextDrawingRect(UIView *view) {
    __block CGRect result = CGRectNull;
    DKFeedDockEnumerateText(view, ^(CGRect rect) { result = CGRectUnion(result, rect); });
    return result;
}

static CGRect DKFeedDockRestRect(UIView *view, CGRect localRect, UIView *root) {
    CGRect rect = [view convertRect:localRect toView:root];
    for (UIView *node = view; node && node != root; node = node.superview) {
        CGFloat shift = DKAdjustDockTranslation(node);
        if (fabs(shift) <= 1e-6) continue;
        UIView *parent = node.superview;
        if (parent == root && CGAffineTransformIsIdentity(root.transform)) {
            rect.origin.y -= shift;
            continue;
        }
        CGPoint zero = [parent convertPoint:CGPointZero toView:root];
        CGPoint delta = [parent convertPoint:CGPointMake(0, shift) toView:root];
        rect = CGRectOffset(rect, zero.x - delta.x, zero.y - delta.y);
    }
    return rect;
}

static CGRect DKFeedDockClippedRestRect(UIView *view, CGRect localRect, UIView *root, UIView *lane) {
    CGRect rect = DKFeedDockRestRect(view, localRect, root);
    for (UIView *parent = view.superview; parent && parent != root; parent = parent.superview) {
        if (parent.clipsToBounds) rect = CGRectIntersection(rect, DKFeedDockRestRect(parent, parent.bounds, root));
        if (parent == lane) break;
    }
    return rect;
}

@interface DKFeedDockTextRow : NSObject
@property (nonatomic, weak) UIView *view;
@property (nonatomic) Class viewClass;
@property (nonatomic, weak) UIView *lane;
@property (nonatomic) NSUInteger laneIndex;
@property (nonatomic) NSInteger stackOrderIndex;
@property (nonatomic) CGRect drawing;
@property (nonatomic, copy) NSArray<NSValue *> *fragments;
@property (nonatomic, strong) NSHashTable<UIView *> *seenViews;
@property (nonatomic) CGFloat lift;
@property (nonatomic) CGFloat visibilityLift;
@property (nonatomic) BOOL reservesWhenHidden;
@end
@protocol DKFeedDockOpticalBoundsProviding <NSObject>
- (CGRect)dk_dockOpticalBounds;
@end

@implementation DKFeedDockTextRow
@end

static BOOL DKFeedDockViewHasVisiblePillChrome(UIView *view, UIView *lane) {
    if (!view || view == lane || [view isKindOfClass:UIStackView.class]
        || [view isKindOfClass:UIScrollView.class] || [view isKindOfClass:UILabel.class]
        || [view isKindOfClass:UITextView.class] || [view isKindOfClass:UIImageView.class]) {
        return NO;
    }
    CGSize sz = view.bounds.size;
    if (!isfinite(sz.width) || !isfinite(sz.height) || sz.width < 28.0 || sz.height < 16.0 || sz.height > 68.0) {
        return NO;
    }
    NSString *clsName = NSStringFromClass(view.class);
    if ([clsName containsString:@"FastReply"]
        || [clsName hasPrefix:@"AWEFeedBottomButton"]
        || [clsName containsString:@"DanmakuInputContain"]) {
        return YES;
    }
    if ([view isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)view).effect != nil) {
        return YES;
    }
    if (view.layer.cornerRadius >= 4.0) {
        UIColor *bg = view.backgroundColor;
        if (bg && CGColorGetAlpha(bg.CGColor) >= 0.08) return YES;
        if (view.layer.borderWidth >= 0.25 && view.layer.borderColor
            && CGColorGetAlpha(view.layer.borderColor) >= 0.08) {
            return YES;
        }
    }
    return NO;
}

static void DKFeedDockCollect(UIView *view, UIView *root, UIView *lane, BOOL ancestorHidden,
                              NSHashTable<UIView *> *seenViews, NSMutableArray<NSValue *> *fragments) {
    if (DKAdjustLeafIsHeldHidden(view)) return;
    BOOL hidden = ancestorHidden || view.hidden || DKAdjustLayoutAlpha(view) <= 0.01 || DKAdjustFadeFactor(view) <= 0.01;
    if (hidden && ![seenViews containsObject:view]) return;
    if (CGRectIsEmpty(view.bounds)) return;
    if (!hidden) [seenViews addObject:view];
    void (^append)(CGRect) = ^(CGRect local) {
        CGRect rect = DKFeedDockClippedRestRect(view, local, root, lane);
        if (!CGRectIsEmpty(rect)) [fragments addObject:[NSValue valueWithCGRect:rect]];
    };
    DKFeedDockEnumerateText(view, append);
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) {
        append(view.bounds);
    } else if ([view respondsToSelector:@selector(dk_dockOpticalBounds)]) {
        append([(id<DKFeedDockOpticalBoundsProviding>)view dk_dockOpticalBounds]);
    } else if (DKFeedDockViewHasVisiblePillChrome(view, lane)) {
        append(view.bounds);
    }
    for (UIView *child in view.subviews) DKFeedDockCollect(child, root, lane, hidden, seenViews, fragments);
}

static DKFeedDockTextRect DKFeedDockRect(CGRect rect) {
    return (DKFeedDockTextRect){CGRectGetMinX(rect), CGRectGetMinY(rect), CGRectGetMaxX(rect), CGRectGetMaxY(rect)};
}

static CGFloat DKFeedDockRowLift(DKFeedDockTextRow *row, DKFeedDockTextRow *lower, CGFloat gap) {
    CGFloat lift = 0;
    for (NSValue *part in row.fragments) {
        for (NSValue *other in lower.fragments) {
            CGRect shifted = CGRectOffset(other.CGRectValue, 0, -lower.lift);
            lift = MAX(lift, DKFeedDockTextClearance(DKFeedDockRect(part.CGRectValue), DKFeedDockRect(shifted), gap));
        }
    }
    return lift;
}

@interface DKFeedDockTextLayout () {
    CGPoint _laneRestOrigin[3];
    BOOL _laneHidden[3];
    NSUInteger _laneViewCount[3];
    uint64_t _laneGeometrySig[3];
    BOOL _laneValid[3];
}
@property (nonatomic, readwrite) CGFloat contentBottom;
@property (nonatomic, readwrite) BOOL isConservative;
@property (nonatomic, weak) UIView *root;
@property (nonatomic, weak) UIView *left;
@property (nonatomic, weak) UIView *right;
@property (nonatomic, weak) UIView *related;
@property (nonatomic, copy) NSArray<DKFeedDockTextRow *> *rows;
@property (nonatomic) CGFloat appliedLift;
@property (nonatomic) CGFloat appliedRightLift;
@property (nonatomic, readwrite) CGFloat leftGapCorrection;
@property (nonatomic) BOOL needsRowPlacement;
@property (nonatomic) CGFloat rootWidth;
@end

@implementation DKFeedDockTextLayout

- (instancetype)init {
    self = [super init];
    if (self) _contentBottom = NAN;
    return self;
}

static void DKFeedDockRecordTiming(CFTimeInterval start) {
    CFTimeInterval elapsed = CACurrentMediaTime() - start;
    if (!isfinite(elapsed) || elapsed < 0.0) return;
    uint64_t us = (uint64_t)llround(elapsed * 1e6);
    gDKTextLayoutMetrics.totalMeasureUs += us;
    if (us > gDKTextLayoutMetrics.maxMeasureUs) gDKTextLayoutMetrics.maxMeasureUs = us;
}

static CGFloat DKFeedDockLeftGapCorrection(NSArray<DKFeedDockTextRow *> *rows,
                                           CGFloat nativeContentBottom,
                                           CGFloat leftManualLift,
                                           CGFloat rightManualLift) {
    if (!isfinite(nativeContentBottom)) return 0.0;
    BOOL hasRelated = NO, hasLeft = NO, hasRight = NO;
    CGFloat leftBottom = NAN;
    CGFloat leftMaxX = -CGFLOAT_MAX;
    CGFloat rightMinX = CGFLOAT_MAX;
    CGFloat lifts[3] = { 0.0, leftManualLift, rightManualLift };
    for (DKFeedDockTextRow *row in rows) {
        CGFloat rowBottom = CGRectGetMaxY(row.drawing) - row.lift + lifts[row.laneIndex];
        if (row.laneIndex == 0) {
            hasRelated = YES;
        } else if (row.laneIndex == 1) {
            hasLeft = YES;
            leftBottom = isfinite(leftBottom) ? MAX(leftBottom, rowBottom) : rowBottom;
            leftMaxX = MAX(leftMaxX, CGRectGetMaxX(row.drawing));
        } else if (row.laneIndex == 2) {
            hasRight = YES;
            rightMinX = MIN(rightMinX, CGRectGetMinX(row.drawing));
        }
    }
    // 无底部相关栏目且左右两栏水平完全分离时：若右侧互动栏比左侧文案更靠下，
    // 按扣除手动偏移后的原生底边对齐左侧文案基准，确保进度条上下间距严格一致且不抵消手动位移设置。
    if (hasRelated || !hasLeft || !hasRight || leftMaxX >= rightMinX - 2.0) return 0.0;
    CGFloat gap = nativeContentBottom - leftBottom;
    if (gap <= 0.01) return 0.0;
    return MIN(18.0, gap);
}

static inline BOOL DKFeedDockViewIsCollapsedRow(UIView *view) {
    return DKAdjustIsSmartCollapsed(view) || DKAdjustIsRowRemoved(view);
}

static uint64_t DKFeedDockComputeLaneGeometrySig(NSArray<UIView *> *views) {
    uint64_t hash = 1469598103934665603ULL;
    for (UIView *v in views) {
        if (DKFeedDockViewIsCollapsedRow(v)) continue;
        CGFloat untranY = v.center.y - DKAdjustDockTranslation(v);
        CGFloat childMaxY = 0.0;
        NSUInteger visChildren = 0;
        for (UIView *sub in v.subviews) {
            if (sub.hidden || sub.alpha <= 0.01 || CGRectIsEmpty(sub.bounds)) continue;
            visChildren++;
            CGFloat my = CGRectGetMaxY(sub.frame) - DKAdjustDockTranslation(sub);
            if (my > childMaxY) childMaxY = my;
        }
        int64_t qy = (int64_t)llround(untranY * 4.0);
        int64_t qh = (int64_t)llround(CGRectGetHeight(v.bounds) * 4.0);
        int64_t qw = (int64_t)llround(CGRectGetWidth(v.bounds) * 2.0);
        int64_t qch = (int64_t)llround(childMaxY * 2.0);
        uint64_t token = ((uint64_t)(qy & 0xFFFFF) << 24)
                       ^ ((uint64_t)(qh & 0xFFF) << 12)
                       ^ (uint64_t)(qw & 0xFFF)
                       ^ ((uint64_t)(qch & 0x7FF) << 46)
                       ^ ((uint64_t)(visChildren & 0xF) << 57)
                       ^ ((uint64_t)v.isHidden << 45);
        hash ^= token;
        hash *= 1099511628211ULL;
    }
    return hash;
}

static CGFloat DKFeedDockSolveRowClearance(NSMutableArray<DKFeedDockTextRow *> *rows) {
    // Plain subviews are in z-order, so give them equal indices and compare drawing positions.
    // Within the same UIStackView lane,
    // preserve arrangedSubviews order strictly so a freshly expanded multi-line
    // caption never sorts below its own timestamp row before stack relayout finishes.
    [rows sortUsingComparator:^NSComparisonResult(DKFeedDockTextRow *a, DKFeedDockTextRow *b) {
        if ((a.laneIndex == 0) != (b.laneIndex == 0)) return a.laneIndex == 0 ? NSOrderedAscending : NSOrderedDescending;
        if (a.lane != nil && a.lane == b.lane && a.stackOrderIndex != b.stackOrderIndex) {
            return a.stackOrderIndex > b.stackOrderIndex ? NSOrderedAscending : NSOrderedDescending;
        }
        CGFloat first = CGRectGetMidY(a.drawing), second = CGRectGetMidY(b.drawing);
        if (first != second) return first > second ? NSOrderedAscending : NSOrderedDescending;
        return [@(a.laneIndex) compare:@(b.laneIndex)];
    }];
    CGFloat bottom = NAN;
    NSMutableArray<DKFeedDockTextRow *> *placed = [NSMutableArray arrayWithCapacity:rows.count];
    for (DKFeedDockTextRow *row in rows) {
        CGFloat lift = 0;
        for (DKFeedDockTextRow *lower in placed) {
            if (row.lane != nil && row.lane == lower.lane && row.stackOrderIndex > lower.stackOrderIndex) {
                continue;
            }
            // Preserve native whitespace and line spacing. Add a small clearance
            // only where an independently positioned row can intersect.
            lift = MAX(lift, DKFeedDockRowLift(row, lower, row.lane == lower.lane ? 0 : 2));
        }
        row.lift = lift;
        [placed addObject:row];
        CGFloat rowBottom = CGRectGetMaxY(row.drawing) - lift;
        bottom = isfinite(bottom) ? MAX(bottom, rowBottom) : rowBottom;
    }
    return bottom;
}

- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related {
    [self measureInRoot:root left:left right:right related:related dirtyLanes:DKFeedDockLaneAll];
}

- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related
           dirtyLanes:(DKFeedDockLaneMask)dirtyLanes {
    [self measureInRoot:root left:left right:right related:related dirtyLanes:dirtyLanes allowStackLayout:YES];
}

- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related
           dirtyLanes:(DKFeedDockLaneMask)dirtyLanes allowStackLayout:(BOOL)allowStackLayout {
    if (!NSThread.isMainThread || !root) return;
    CFTimeInterval start = CACurrentMediaTime();
    if (left.superview != root) left = nil;
    if (right.superview != root) right = nil;
    if (related.superview != root) related = nil;
    UIView *prevLanes[3] = {_related, _left, _right};
    UIView *prevRoot = _root;
    if (_left != left && (!_left.superview || _left.superview == _root)) DKAdjustSetDockTranslation(_left, 0);
    if (_right != right && (!_right.superview || _right.superview == _root)) DKAdjustSetDockTranslation(_right, 0);
    if (_related != related && (!_related.superview || _related.superview == _root)) DKAdjustSetDockTranslation(_related, 0);
    _root = root;
    _left = left;
    _right = right;
    _related = related;

    NSMapTable<UIView *, DKFeedDockTextRow *> *previous = [NSMapTable weakToStrongObjectsMapTable];
    NSMutableArray<DKFeedDockTextRow *> *previousByLane[3] = {
        [NSMutableArray array], [NSMutableArray array], [NSMutableArray array]
    };
    for (DKFeedDockTextRow *row in _rows) {
        if (row.view) {
            [previous setObject:row forKey:row.view];
            if (row.laneIndex < 3) [previousByLane[row.laneIndex] addObject:row];
        }
    }
    NSMutableArray<DKFeedDockTextRow *> *rows = [NSMutableArray array];
    CGFloat rootWidth = CGRectGetWidth(root.bounds);
    BOOL sameRootAndWidth = !self.isConservative && prevRoot == root && fabs(rootWidth - _rootWidth) < 0.01;
    UIView *lanes[3] = {related, left, right};
    NSUInteger reusedLanes = 0, measuredLanes = 0;

    for (NSUInteger laneIndex = 0; laneIndex < 3; laneIndex++) {
        UIView *lane = lanes[laneIndex];
        DKFeedDockLaneMask laneBit = (DKFeedDockLaneMask)(1U << laneIndex);
        if (!lane || lane.superview != root || (laneIndex == 0 && (lane.hidden || CGRectIsEmpty(lane.bounds)))) {
            _laneValid[laneIndex] = NO;
            continue;
        }
        if (allowStackLayout && (dirtyLanes & laneBit) && [lane isKindOfClass:UIStackView.class]
            && !lane.hidden && CGRectGetWidth(lane.bounds) > 1.0) {
            BOOL needsStackLayout = NO;
            for (UIView *arranged in ((UIStackView *)lane).arrangedSubviews) {
                if (!arranged.hidden && CGRectIsEmpty(arranged.bounds)) {
                    needsStackLayout = YES;
                    break;
                }
            }
            if (needsStackLayout) [lane layoutIfNeeded];
        }
        UIStackView *stack = [lane isKindOfClass:UIStackView.class] ? (UIStackView *)lane : nil;
        NSArray<UIView *> *views = stack ? stack.arrangedSubviews : lane.subviews;
        NSUInteger activeViewCount = 0;
        for (UIView *view in views) {
            if (!DKFeedDockViewIsCollapsedRow(view)) activeViewCount++;
        }
        uint64_t geomSig = DKFeedDockComputeLaneGeometrySig(views);
        CGPoint restOrigin = DKFeedDockRestRect(lane, lane.bounds, root).origin;
        BOOL canReuse = sameRootAndWidth && !(dirtyLanes & laneBit) && _laneValid[laneIndex]
            && lane == prevLanes[laneIndex] && lane.hidden == _laneHidden[laneIndex]
            && activeViewCount == _laneViewCount[laneIndex]
            && geomSig == _laneGeometrySig[laneIndex];
        if (canReuse) {
            for (DKFeedDockTextRow *prior in previousByLane[laneIndex]) {
                if (!prior.view || prior.view.superview != lane || DKFeedDockViewIsCollapsedRow(prior.view)) {
                    canReuse = NO;
                    break;
                }
            }
        }
        if (canReuse) {
            CGFloat dx = restOrigin.x - _laneRestOrigin[laneIndex].x;
            CGFloat dy = restOrigin.y - _laneRestOrigin[laneIndex].y;
            BOOL shifted = fabs(dx) > 0.001 || fabs(dy) > 0.001;
            for (DKFeedDockTextRow *prior in previousByLane[laneIndex]) {
                if (shifted) {
                    prior.drawing = CGRectOffset(prior.drawing, dx, dy);
                    NSMutableArray<NSValue *> *moved = [NSMutableArray arrayWithCapacity:prior.fragments.count];
                    for (NSValue *part in prior.fragments) {
                        [moved addObject:[NSValue valueWithCGRect:CGRectOffset(part.CGRectValue, dx, dy)]];
                    }
                    prior.fragments = moved;
                }
                [rows addObject:prior];
                [previous removeObjectForKey:prior.view];
            }
            _laneRestOrigin[laneIndex] = restOrigin;
            reusedLanes++;
            continue;
        }

        measuredLanes++;
        BOOL reserveSpacing = NO;
        if (fabs(rootWidth - _rootWidth) < 0.01 && !self.isConservative) {
            for (UIView *view in views) {
                if (DKFeedDockViewIsCollapsedRow(view)) continue;
                DKFeedDockTextRow *prior = [previous objectForKey:view];
                if (prior.lane == lane && prior.reservesWhenHidden && (view.hidden || lane.hidden)) {
                    reserveSpacing = YES;
                    break;
                }
            }
        }
        NSInteger orderIdx = 0;
        for (UIView *view in views) {
            NSInteger currentOrder = stack ? orderIdx++ : 0;
            if (DKFeedDockViewIsCollapsedRow(view)) continue;
            // A removed related-search row must not keep its old 40 pt
            // reservation when a preloaded cell becomes the current page.
            if (laneIndex == 0 && view.hidden) continue;
            NSMutableArray<NSValue *> *fragments = [NSMutableArray array];
            DKFeedDockTextRow *prior = [previous objectForKey:view];
            NSHashTable<UIView *> *seen = prior.lane == lane ? prior.seenViews : [NSHashTable weakObjectsHashTable];
            DKFeedDockCollect(view, root, lane, lane.hidden, seen, fragments);
            BOOL hidden = view.hidden || lane.hidden;
            if (!fragments.count) {
                // A temporarily hidden arranged view can be laid out at zero height.
                // Keep its space while it remains in this lane.
                if (!reserveSpacing || !hidden || prior.lane != lane) continue;
                [fragments addObjectsFromArray:prior.fragments];
            }
            DKFeedDockTextRow *row = [DKFeedDockTextRow new];
            row.view = view;
            row.viewClass = view.class;
            row.lane = lane;
            row.laneIndex = laneIndex;
            row.stackOrderIndex = currentOrder;
            row.seenViews = seen;
            row.reservesWhenHidden = !hidden || (prior.lane == lane && prior.reservesWhenHidden);
            CGRect drawing = CGRectNull;
            for (NSValue *part in fragments) drawing = CGRectUnion(drawing, part.CGRectValue);
            // A hidden arranged row can move the other rows of a bottom-pinned
            // stack. Keep their previous baselines if the text still lays out
            // to the same shape. Actual content and width changes are remeasured.
            if (reserveSpacing && prior.lane == lane && prior.fragments.count == fragments.count
                && fabs(CGRectGetWidth(prior.drawing) - CGRectGetWidth(drawing)) < 0.01
                && fabs(CGRectGetHeight(prior.drawing) - CGRectGetHeight(drawing)) < 0.01) {
                row.visibilityLift = CGRectGetMinY(drawing) - CGRectGetMinY(prior.drawing);
                drawing = CGRectOffset(drawing, 0, -row.visibilityLift);
                for (NSUInteger i = 0; i < fragments.count; i++) {
                    fragments[i] = [NSValue valueWithCGRect:CGRectOffset(fragments[i].CGRectValue, 0, -row.visibilityLift)];
                }
            }
            row.fragments = fragments;
            row.drawing = drawing;
            [rows addObject:row];
            [previous removeObjectForKey:view];
        }
        _laneRestOrigin[laneIndex] = restOrigin;
        _laneHidden[laneIndex] = lane.hidden;
        _laneViewCount[laneIndex] = activeViewCount;
        _laneGeometrySig[laneIndex] = geomSig;
        _laneValid[laneIndex] = YES;
    }
    for (UIView *view in previous) {
        if (!view.superview || [view isDescendantOfView:root]) DKAdjustSetDockTranslation(view, 0);
    }

    _rows = rows;
    _rootWidth = rootWidth;
    _contentBottom = DKFeedDockSolveRowClearance(rows);
    _leftGapCorrection = DKFeedDockLeftGapCorrection(rows, _contentBottom, 0.0, 0.0);
    _isConservative = NO;
    _needsRowPlacement = YES;
    if (reusedLanes > 0 && measuredLanes > 0) gDKTextLayoutMetrics.partialLaneMeasures++;
    else if (measuredLanes > 0 || reusedLanes == 0) gDKTextLayoutMetrics.fullMeasures++;
    DKFeedDockRecordTiming(start);
}

- (void)measureConservativeInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related {
    if (!NSThread.isMainThread || !root) return;
    CFTimeInterval start = CACurrentMediaTime();
    if (left.superview != root) left = nil;
    if (right.superview != root) right = nil;
    if (related.superview != root) related = nil;
    if (_left != left && (!_left.superview || _left.superview == _root)) DKAdjustSetDockTranslation(_left, 0);
    if (_right != right && (!_right.superview || _right.superview == _root)) DKAdjustSetDockTranslation(_right, 0);
    if (_related != related && (!_related.superview || _related.superview == _root)) DKAdjustSetDockTranslation(_related, 0);
    _root = root;
    _left = left;
    _right = right;
    _related = related;

    NSMutableArray<DKFeedDockTextRow *> *rows = [NSMutableArray array];
    UIView *lanes[3] = {related, left, right};
    for (NSUInteger laneIndex = 0; laneIndex < 3; laneIndex++) {
        _laneValid[laneIndex] = NO;
        UIView *lane = lanes[laneIndex];
        if (!lane || lane.superview != root || lane.hidden
            || DKAdjustLayoutAlpha(lane) <= 0.01 || DKAdjustFadeFactor(lane) <= 0.01) continue;
        UIStackView *stack = [lane isKindOfClass:UIStackView.class] ? (UIStackView *)lane : nil;
        NSArray<UIView *> *views = stack ? stack.arrangedSubviews : lane.subviews;
        NSInteger orderIdx = 0;
        for (UIView *view in views) {
            NSInteger currentOrder = stack ? orderIdx++ : 0;
            if (DKFeedDockViewIsCollapsedRow(view) || DKAdjustLeafIsHeldHidden(view)) continue;
            if (view.hidden || DKAdjustLayoutAlpha(view) <= 0.01 || DKAdjustFadeFactor(view) <= 0.01) continue;
            if (CGRectIsEmpty(view.bounds)) continue;
            CGRect localBounds = [view respondsToSelector:@selector(dk_dockOpticalBounds)]
                ? [(id<DKFeedDockOpticalBoundsProviding>)view dk_dockOpticalBounds]
                : view.bounds;
            if (CGRectIsEmpty(localBounds)) localBounds = view.bounds;
            CGRect rect = DKFeedDockClippedRestRect(view, localBounds, root, lane);
            if (CGRectIsEmpty(rect)) continue;
            DKFeedDockTextRow *row = [DKFeedDockTextRow new];
            row.view = view;
            row.viewClass = view.class;
            row.lane = lane;
            row.laneIndex = laneIndex;
            row.stackOrderIndex = currentOrder;
            row.fragments = @[ [NSValue valueWithCGRect:rect] ];
            row.drawing = rect;
            row.reservesWhenHidden = NO;
            [rows addObject:row];
        }
    }

    _rows = rows;
    _rootWidth = CGRectGetWidth(root.bounds);
    _contentBottom = DKFeedDockSolveRowClearance(rows);
    _leftGapCorrection = DKFeedDockLeftGapCorrection(rows, _contentBottom, 0.0, 0.0);
    _isConservative = YES;
    _needsRowPlacement = YES;
    gDKTextLayoutMetrics.conservativeFallbacks++;
    DKFeedDockRecordTiming(start);
}

- (CGFloat)contentBottomBeforeLeftLift:(CGFloat)left rightLift:(CGFloat)right relatedLift:(CGFloat)related {
    if (left == 0 && right == 0 && related == 0) {
        _leftGapCorrection = DKFeedDockLeftGapCorrection(_rows, _contentBottom, 0.0, 0.0);
        return _contentBottom;
    }
    CGFloat lifts[] = {related, left, right};
    CGFloat bottom = NAN;
    for (DKFeedDockTextRow *row in _rows) {
        CGFloat edge = CGRectGetMaxY(row.drawing) - row.lift + lifts[row.laneIndex];
        bottom = isfinite(bottom) ? MAX(bottom, edge) : edge;
    }
    _leftGapCorrection = DKFeedDockLeftGapCorrection(_rows, bottom, left, right);
    return bottom;
}

- (CGFloat)rightContentBottomBeforeRightLift:(CGFloat)right {
    CGFloat bottom = NAN;
    for (DKFeedDockTextRow *row in _rows) {
        if (row.laneIndex != 2) continue;
        CGFloat edge = CGRectGetMaxY(row.drawing) - row.lift + right;
        bottom = isfinite(bottom) ? MAX(bottom, edge) : edge;
    }
    return bottom;
}

- (CGRect)drawingBeforeLiftForRow:(UIView *)view {
    for (DKFeedDockTextRow *row in _rows) {
        if (row.view != view) continue;
        CGFloat correction = row.laneIndex == 1 ? _leftGapCorrection : 0;
        return CGRectOffset(row.drawing, 0, correction - row.lift);
    }
    return CGRectNull;
}

- (void)applyWithLift:(CGFloat)lift {
    [self applyWithLift:lift rightLift:lift];
}

- (void)applyWithLift:(CGFloat)lift rightLift:(CGFloat)rightLift {
    _appliedLift = lift;
    _appliedRightLift = rightLift;
    if (_related.superview == _root) DKAdjustSetDockTranslation(_related, -lift);
    if (_left.superview == _root) DKAdjustSetDockTranslation(_left, -lift + _leftGapCorrection);
    if (_right.superview == _root) DKAdjustSetDockTranslation(_right, -rightLift);
    if (!_needsRowPlacement) return;
    _needsRowPlacement = NO;
    for (DKFeedDockTextRow *row in _rows) {
        if (row.view.superview != row.lane || row.lane.superview != _root) continue;
        // A row translation is in lane points. Convert the solved root points
        // without inheriting any Dock stretch, rounding, or previous lift.
        UIView *root = row.lane.superview;
        CGPoint origin = [root convertPoint:CGPointZero toView:row.lane];
        CGPoint end = [root convertPoint:CGPointMake(0, -row.lift - row.visibilityLift) toView:row.lane];
        DKAdjustSetDockTranslation(row.view, end.y - origin.y);
    }
}

- (void)restore {
    UIView *lanes[] = {_related, _left, _right};
    for (NSUInteger index = 0; index < 3; index++) {
        UIView *lane = lanes[index];
        if (!lane.superview || lane.superview == _root) DKAdjustSetDockTranslation(lane, 0);
        _laneValid[index] = NO;
    }
    for (DKFeedDockTextRow *row in _rows) {
        if (!row.view.superview || (row.view.superview == row.lane
            && (!row.lane.superview || row.lane.superview == _root))) DKAdjustSetDockTranslation(row.view, 0);
    }
    _rows = nil;
    _contentBottom = NAN;
    _leftGapCorrection = 0;
    _isConservative = NO;
    _rootWidth = 0;
    _appliedLift = 0;
    _appliedRightLift = 0;
    _needsRowPlacement = NO;
}

- (NSString *(^)(void))geometryDescriptionSnapshot {
    NSArray<DKFeedDockTextRow *> *rows = _rows;
    CGFloat lift = _appliedLift;
    CGFloat rightLift = _appliedRightLift;
    CGFloat leftCorr = _leftGapCorrection;
    return ^{
        NSMutableString *text = [NSMutableString string];
        for (DKFeedDockTextRow *row in rows) {
            CGFloat extra = (row.laneIndex == 1) ? leftCorr : 0.0;
            CGFloat laneLift = (row.laneIndex == 2) ? rightLift : lift;
            CGRect rect = CGRectOffset(row.drawing, 0, -row.lift - laneLift + extra);
            [text appendFormat:@"\n      %@/%@ xywh=%@ fragments=%lu relativeLift=%.3f",
                @[@"related", @"left", @"right"][row.laneIndex], NSStringFromClass(row.viewClass),
                NSStringFromCGRect(rect), (unsigned long)row.fragments.count, row.lift];
        }
        return (NSString *)text;
    };
}

- (NSString *)geometryDescription {
    return [self geometryDescriptionSnapshot]();
}

@end
