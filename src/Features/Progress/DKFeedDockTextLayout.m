#import "DKFeedDockTextLayout.h"
#import "DKFeedDockTextGeometry.h"
#import "DKViewAdjust.h"
#import <CoreText/CoreText.h>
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

@interface DKDockLabelFragments : NSObject
@property(nonatomic, copy) id content;
@property(nonatomic, strong) UIFont *font;
@property(nonatomic) CGRect drawing;
@property(nonatomic) NSInteger lines;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic) NSLineBreakMode breakMode;
@property(nonatomic, copy) NSArray<NSValue *> *rects;
@end
@implementation DKDockLabelFragments
@end
static char kDockLabelFragments;

// A YY line owns an immutable Core Text line, while its baseline may move on
// reflow. Cache glyphs in baseline coordinates so scrolling never reshapes text.
static CGRect DKFeedDockLineInk(CTLineRef text, id line) {
    static char textKey, rectKey;
    if (objc_getAssociatedObject(line, &textKey) == (__bridge id)text)
        return [objc_getAssociatedObject(line, &rectKey) CGRectValue];
    CFArrayRef runs = CTLineGetGlyphRuns(text);
    CGRect ink = CGRectNull;
    for (CFIndex i = 0; i < CFArrayGetCount(runs); i++) {
        CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, i);
        if (CFDictionaryContainsKey(CTRunGetAttributes(run), kCTRunDelegateAttributeName)) continue;
        CGRect rect = CTRunGetImageBounds(run, NULL, CFRangeMake(0, 0));
        if (!CGRectIsEmpty(rect)) ink = CGRectUnion(ink, rect);
    }
    objc_setAssociatedObject(line, &textKey, (__bridge id)text, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(line, &rectKey, [NSValue valueWithCGRect:ink], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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

static void DKFeedDockEnumerateLabel(UILabel *label, DKFeedDockFragment fragment) {
    if (!label.text.length && !label.attributedText.length) return;
    CGRect drawing = [label textRectForBounds:label.bounds limitedToNumberOfLines:label.numberOfLines];
    drawing = CGRectIntersection(drawing, label.bounds);
    if (CGRectIsEmpty(drawing)) return;
    if (label.numberOfLines == 1 || label.adjustsFontSizeToFitWidth) {
        // UIKit owns single-line sizing, truncation, baselineAdjustment and shrink-to-fit.
        fragment(drawing);
        return;
    }

    // Use native drawing bounds as the origin and cap. TextKit provides the
    // occupied fragments for the attributed runs and the configured line limit.
    id content = label.attributedText.length ? (id)label.attributedText : label.text;
    DKDockLabelFragments *cache = objc_getAssociatedObject(label, &kDockLabelFragments);
    if (cache && CGRectEqualToRect(cache.drawing, drawing) && cache.lines == label.numberOfLines
        && cache.alignment == label.textAlignment && cache.breakMode == label.lineBreakMode
        && [cache.font isEqual:label.font] && [cache.content isEqual:content]) {
        for (NSValue *value in cache.rects) fragment(value.CGRectValue);
        return;
    }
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
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:text];
    NSLayoutManager *manager = [NSLayoutManager new];
    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:
        CGSizeMake(CGRectGetWidth(drawing), CGFLOAT_MAX)];
    container.lineFragmentPadding = 0;
    container.maximumNumberOfLines = label.numberOfLines;
    container.lineBreakMode = label.lineBreakMode;
    [manager addTextContainer:container];
    [storage addLayoutManager:manager];
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    DKFeedDockEnumerateTextKit(manager, container, drawing.origin, drawing, ^(CGRect rect) {
        [rects addObject:[NSValue valueWithCGRect:rect]];
    });
    if (!rects.count) [rects addObject:[NSValue valueWithCGRect:drawing]];
    if (!cache) {
        cache = [DKDockLabelFragments new];
        objc_setAssociatedObject(label, &kDockLabelFragments, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    cache.content = content;
    cache.drawing = drawing;
    cache.lines = label.numberOfLines;
    cache.alignment = label.textAlignment;
    cache.breakMode = label.lineBreakMode;
    cache.font = label.font;
    cache.rects = rects;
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
        if (shift == 0) continue;
        UIView *parent = node.superview;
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
@property (nonatomic) CGRect drawing;
@property (nonatomic, copy) NSArray<NSValue *> *fragments;
@property (nonatomic, strong) NSHashTable<UIView *> *seenViews;
@property (nonatomic) CGFloat lift;
@property (nonatomic) CGFloat visibilityLift;
@property (nonatomic) BOOL reservesWhenHidden;
@end
@implementation DKFeedDockTextRow
@end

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
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) append(view.bounds);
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

@interface DKFeedDockTextLayout ()
@property (nonatomic, readwrite) CGFloat contentBottom;
@property (nonatomic, weak) UIView *root;
@property (nonatomic, weak) UIView *left;
@property (nonatomic, weak) UIView *right;
@property (nonatomic, weak) UIView *related;
@property (nonatomic, copy) NSArray<DKFeedDockTextRow *> *rows;
@property (nonatomic) CGFloat appliedLift;
@property (nonatomic) BOOL needsRowPlacement;
@property (nonatomic) CGFloat rootWidth;
@end

@implementation DKFeedDockTextLayout

- (instancetype)init {
    self = [super init];
    if (self) _contentBottom = NAN;
    return self;
}

- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related {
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

    NSMapTable<UIView *, DKFeedDockTextRow *> *previous = [NSMapTable weakToStrongObjectsMapTable];
    for (DKFeedDockTextRow *row in _rows) {
        if (row.view) [previous setObject:row forKey:row.view];
    }
    NSMutableArray<DKFeedDockTextRow *> *rows = [NSMutableArray array];
    CGFloat rootWidth = CGRectGetWidth(root.bounds);
    UIView *lanes[] = {related, left, right};
    for (NSUInteger laneIndex = 0; laneIndex < 3; laneIndex++) {
        UIView *lane = lanes[laneIndex];
        if (!lane || lane.superview != root) continue;
        NSArray<UIView *> *views = [lane isKindOfClass:UIStackView.class]
            ? ((UIStackView *)lane).arrangedSubviews : lane.subviews;
        BOOL reserveSpacing = NO;
        if (fabs(rootWidth - _rootWidth) < 0.01) {
            for (UIView *view in views) {
                if (DKAdjustIsSmartCollapsed(view)) continue;
                DKFeedDockTextRow *prior = [previous objectForKey:view];
                if (prior.lane == lane && prior.reservesWhenHidden && (view.hidden || lane.hidden)) {
                    reserveSpacing = YES;
                    break;
                }
            }
        }
        for (UIView *view in views) {
            if (DKAdjustIsSmartCollapsed(view)) continue;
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
    }
    for (UIView *view in previous) {
        if (!view.superview || [view isDescendantOfView:root]) DKAdjustSetDockTranslation(view, 0);
    }

    // Resolve bottom-to-top in native row order. The native related bar is the
    // last row. Its title and action are separate fragments on either side.
    [rows sortUsingComparator:^NSComparisonResult(DKFeedDockTextRow *a, DKFeedDockTextRow *b) {
        if ((a.laneIndex == 0) != (b.laneIndex == 0)) return a.laneIndex == 0 ? NSOrderedAscending : NSOrderedDescending;
        CGFloat first = CGRectGetMidY(a.drawing), second = CGRectGetMidY(b.drawing);
        if (first != second) return first > second ? NSOrderedAscending : NSOrderedDescending;
        return [@(a.laneIndex) compare:@(b.laneIndex)];
    }];
    CGFloat bottom = NAN;
    NSMutableArray<DKFeedDockTextRow *> *placed = [NSMutableArray arrayWithCapacity:rows.count];
    for (DKFeedDockTextRow *row in rows) {
        CGFloat lift = 0;
        for (DKFeedDockTextRow *lower in placed) {
            // Preserve native whitespace and line spacing. Add a small clearance
            // only where an independently positioned row can intersect.
            lift = MAX(lift, DKFeedDockRowLift(row, lower, row.lane == lower.lane ? 0 : 2));
        }
        row.lift = lift;
        [placed addObject:row];
        CGFloat rowBottom = CGRectGetMaxY(row.drawing) - lift;
        bottom = isfinite(bottom) ? MAX(bottom, rowBottom) : rowBottom;
    }
    _rows = rows;
    _rootWidth = rootWidth;
    _contentBottom = bottom;
    _needsRowPlacement = YES;
}

- (CGFloat)contentBottomBeforeLeftLift:(CGFloat)left rightLift:(CGFloat)right relatedLift:(CGFloat)related {
    if (left == 0 && right == 0 && related == 0) return _contentBottom;
    CGFloat lifts[] = {related, left, right};
    CGFloat bottom = NAN;
    for (DKFeedDockTextRow *row in _rows) {
        CGFloat edge = CGRectGetMaxY(row.drawing) - row.lift + lifts[row.laneIndex];
        bottom = isfinite(bottom) ? MAX(bottom, edge) : edge;
    }
    return bottom;
}

- (void)applyWithLift:(CGFloat)lift {
    _appliedLift = lift;
    if (_related.superview == _root) DKAdjustSetDockTranslation(_related, -lift);
    if (_left.superview == _root) DKAdjustSetDockTranslation(_left, -lift);
    if (_right.superview == _root) DKAdjustSetDockTranslation(_right, -lift);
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
    }
    for (DKFeedDockTextRow *row in _rows) {
        if (!row.view.superview || (row.view.superview == row.lane
            && (!row.lane.superview || row.lane.superview == _root))) DKAdjustSetDockTranslation(row.view, 0);
    }
    _rows = nil;
    _contentBottom = NAN;
    _rootWidth = 0;
    _appliedLift = 0;
    _needsRowPlacement = NO;
}

- (NSString *(^)(void))geometryDescriptionSnapshot {
    NSArray<DKFeedDockTextRow *> *rows = _rows;
    CGFloat lift = _appliedLift;
    return ^{
        NSMutableString *text = [NSMutableString string];
        for (DKFeedDockTextRow *row in rows) {
            CGRect rect = CGRectOffset(row.drawing, 0, -row.lift - lift);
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
