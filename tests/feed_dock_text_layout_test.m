#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKFeedDockTextLayout.h"
#import "DKProgressDockGeometry.h"
#import "DKSiriaiDockMotion.h"
#import "DKViewAdjust.h"

static NSUInteger checks;

static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"FeedDockTextRegression" reason:message userInfo:nil];
}

static BOOL near(CGFloat actual, CGFloat expected) {
    return isfinite(actual) && fabs(actual - expected) < 0.02;
}

static UIView *lane(UIView *root, CGRect frame) {
    UIView *view = [[UIView alloc] initWithFrame:frame];
    [root addSubview:view];
    return view;
}

static UILabel *labelRow(UIView *host, CGRect frame, NSString *text, UIFont *font, NSInteger lines) {
    UIView *row = lane(host, frame);
    UILabel *label = [[UILabel alloc] initWithFrame:row.bounds];
    label.text = text;
    label.font = font;
    label.numberOfLines = lines;
    label.lineBreakMode = lines == 1 ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
    label.textColor = UIColor.whiteColor;
    [row addSubview:label];
    return label;
}

static UIView *baselineMarker(UILabel *label) {
    UIView *marker = [UIView new];
    marker.translatesAutoresizingMaskIntoConstraints = NO;
    marker.userInteractionEnabled = NO;
    UIView *row = label.superview;
    [row addSubview:marker];
    [NSLayoutConstraint activateConstraints:@[
        [marker.topAnchor constraintEqualToAnchor:label.firstBaselineAnchor],
        [marker.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [marker.widthAnchor constraintEqualToConstant:0.0],
        [marker.heightAnchor constraintEqualToConstant:0.0],
    ]];
    return marker;
}

@interface FeedTextFixture : NSObject
@property (nonatomic, strong) UIView *root;
@property (nonatomic, strong) UIView *left;
@property (nonatomic, strong) UIView *right;
@property (nonatomic, strong) UIView *related;
@property (nonatomic, strong) UIView *track;
@property (nonatomic, strong) UIView *dock;
@property (nonatomic, strong) NSArray<UILabel *> *labels;
@property (nonatomic, strong) NSArray<UIView *> *markers;
@end

@implementation FeedTextFixture
@end

typedef NS_ENUM(NSUInteger, FeedTextRow) {
    FeedTextNickname,
    FeedTextBio,
    FeedTextTimestamp,
    FeedTextLikes,
    FeedTextShare,
    FeedTextMusic,
    FeedTextCollection,
    FeedTextNextEpisode,
};

static FeedTextFixture *makeFixture(UIView *stage, BOOL longText) {
    FeedTextFixture *fixture = [FeedTextFixture new];
    fixture.root = lane(stage, stage.bounds);
    fixture.root.backgroundColor = [UIColor colorWithRed:0.05 green:0.08 blue:0.12 alpha:1.0];
    CGFloat width = CGRectGetWidth(fixture.root.bounds);
    CGFloat foot = CGRectGetHeight(fixture.root.bounds) - 128.0;
    CGFloat leftWidth = width - 100.0;
    fixture.left = lane(fixture.root, CGRectMake(12.0, foot - 132.0, leftWidth, 132.0));
    fixture.right = lane(fixture.root, CGRectMake(width - 76.0, foot - 310.0, 70.0, 310.0));
    fixture.related = lane(fixture.root, CGRectMake(0, foot - 23.0, width, 40.0));
    fixture.related.clipsToBounds = YES;

    UIFont *semibold = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    UIFont *regular = [UIFont systemFontOfSize:15.0];
    UIFont *small = [UIFont systemFontOfSize:13.0];
    UILabel *name = labelRow(fixture.left, CGRectMake(0, 14, leftWidth, 24),
        longText ? @"@一个用于测试截断与长字形的很长的作者昵称" : @"@小林", semibold, 1);
    UILabel *bio = labelRow(fixture.left, CGRectMake(0, 43, leftWidth, 61),
        longText ? @"三行简介测试\n第二行包含英文 gyp 和中文\n第三行保持原有行距" : @"一行简短的简介", regular, 3);
    UILabel *timestamp = labelRow(fixture.left, CGRectMake(0, 109, leftWidth, 20),
        @"2026-12-01 19:36:04 河南 焦作", small, 1);
    timestamp.textColor = UIColor.lightGrayColor;
    UILabel *likes = labelRow(fixture.right, CGRectMake(0, 130, 66, 20), @"3.2万", regular, 1);
    UILabel *share = labelRow(fixture.right, CGRectMake(0, 221, 66, 20), @"3477", regular, 1);
    UILabel *music = labelRow(fixture.right, CGRectMake(0, 280, 66, 25), @"拍同款", regular, 1);
    for (UILabel *label in @[likes, share, music]) label.textAlignment = NSTextAlignmentCenter;
    UIView *collectionRow = lane(fixture.related, fixture.related.bounds);
    UILabel *collection = labelRow(collectionRow, CGRectMake(12, 9, leftWidth, 21),
        longText ? @"合集 · 长标题用于检查文字不覆盖昵称、简介或时间" : @"合集 · 有点深度的视频", regular, 1);
    UILabel *nextEpisode = labelRow(collectionRow, CGRectMake(width - 78, 9, 69, 21), @"下一集", regular, 1);
    nextEpisode.textAlignment = NSTextAlignmentCenter;

    fixture.labels = @[name, bio, timestamp, likes, share, music, collection, nextEpisode];
    NSMutableArray<UIView *> *markers = [NSMutableArray array];
    for (UILabel *label in fixture.labels) [markers addObject:baselineMarker(label)];
    fixture.markers = markers;

    fixture.track = lane(fixture.root, CGRectZero);
    fixture.track.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.6];
    fixture.dock = lane(fixture.root, CGRectZero);
    fixture.dock.backgroundColor = [UIColor colorWithRed:0.53 green:0.66 blue:0.94 alpha:0.9];
    [fixture.root setNeedsLayout];
    [fixture.root layoutIfNeeded];
    return fixture;
}

static void measure(DKFeedDockTextLayout *layout, FeedTextFixture *fixture) {
    [layout measureInRoot:fixture.root left:fixture.left right:fixture.right related:fixture.related];
    expect(isfinite(layout.contentBottom), @"native drawing bounds produce a finite Dock anchor");
}

static CGRect renderedText(FeedTextFixture *fixture, FeedTextRow row) {
    UILabel *label = fixture.labels[row];
    CGRect ink = DKFeedDockTextDrawingRect(label);
    expect(!CGRectIsNull(ink) && !CGRectIsEmpty(ink), @"native text measurement returns a drawing rect for every row");
    return [label convertRect:ink toView:fixture.root];
}

static CGFloat baseline(FeedTextFixture *fixture, FeedTextRow row) {
    return [fixture.markers[row] convertPoint:CGPointZero toView:fixture.root].y;
}

static NSArray<NSValue *> *drawnRects(FeedTextFixture *fixture) {
    NSMutableArray<NSValue *> *rectangles = [NSMutableArray array];
    for (NSUInteger i = 0; i < fixture.labels.count; i++) {
        [rectangles addObject:[NSValue valueWithCGRect:renderedText(fixture, (FeedTextRow)i)]];
    }
    return rectangles;
}

static BOOL sameRects(NSArray<NSValue *> *first, NSArray<NSValue *> *second) {
    if (first.count != second.count) return NO;
    for (NSUInteger i = 0; i < first.count; i++) {
        CGRect a = first[i].CGRectValue, b = second[i].CGRectValue;
        if (!near(a.origin.x, b.origin.x) || !near(a.origin.y, b.origin.y)
            || !near(a.size.width, b.size.width) || !near(a.size.height, b.size.height)) return NO;
    }
    return YES;
}

static void checkNoOverlap(FeedTextFixture *fixture) {
    NSArray<NSValue *> *rectangles = drawnRects(fixture);
    for (NSUInteger i = 0; i < rectangles.count; i++) {
        for (NSUInteger j = i + 1; j < rectangles.count; j++) {
            CGRect overlap = CGRectIntersection(rectangles[i].CGRectValue, rectangles[j].CGRectValue);
            expect(CGRectIsNull(overlap) || CGRectIsEmpty(overlap),
                   [NSString stringWithFormat:@"text rows %lu and %lu remain separate", (unsigned long)i, (unsigned long)j]);
        }
    }
}

static void applySample(DKFeedDockTextLayout *layout, FeedTextFixture *fixture, BOOL siriAI,
                        double progress, double materialProgress) {
    CGFloat width = CGRectGetWidth(fixture.root.bounds);
    CGFloat restingTop = CGRectGetHeight(fixture.root.bounds) - 87.0;
    CGFloat dockWidth = 264.0, dockHeight = 56.0, dockTop = restingTop;
    CGFloat dockAlpha = 1.0;
    if (siriAI) {
        DKSiriaiLiquidGeometry shape = DKSiriaiLiquidShape(dockWidth, dockHeight, 0.0, 0.0, 84.0,
                                                            progress, materialProgress, 0.0, 0.0);
        dockTop += shape.centerY - shape.height * 0.5;
        dockWidth = shape.width;
        dockHeight = shape.height;
        dockAlpha = shape.surfaceAlpha;
    } else {
        DKTikTokDockGeometry shape = DKTikTokDockShape(dockWidth, dockHeight, 198.0, 0.0, 0.0, 1.0, progress, 0.0);
        dockTop += shape.capsuleCenterY - shape.capsuleHeight * 0.5;
        dockWidth = shape.capsuleWidth;
        dockHeight = shape.capsuleHeight;
    }
    DKProgressDockGeometry geometry = DKProgressDockSolve(restingTop - 2.0, 4.0, dockTop, layout.contentBottom, 0.0, 0.0);
    expect(geometry.valid && geometry.hasUpper, @"feed text sample yields valid native progress geometry");
    fixture.dock.frame = CGRectMake((width - dockWidth) * 0.5, dockTop, dockWidth, dockHeight);
    fixture.dock.alpha = dockAlpha;
    fixture.dock.layer.cornerRadius = dockHeight * 0.5;
    fixture.track.frame = CGRectMake(12.0, geometry.progressTop, width - 24.0, 4.0);
    [layout applyWithLift:geometry.automaticRelatedLift];
    expect(near(CGRectGetMinY(fixture.dock.frame) - CGRectGetMaxY(fixture.track.frame), 12.0),
           @"UIKit progress track stays 12pt above the Dock");
    CGFloat upper = fmax(CGRectGetMaxY(renderedText(fixture, FeedTextCollection)),
                         CGRectGetMaxY(renderedText(fixture, FeedTextNextEpisode)));
    expect(near(CGRectGetMinY(fixture.track.frame) - upper, 12.0),
           @"UIKit measured related text stays 12pt above the progress track");
}

static void logAndCapture(NSMutableString *output, NSURL *directory, FeedTextFixture *fixture, DKFeedDockTextLayout *layout,
                          NSString *mode, NSString *state) {
    [output appendFormat:@"%@ %@ track=%@ dock=%@ dockAlpha=%.2f\n", mode, state,
        NSStringFromCGRect(fixture.track.frame), NSStringFromCGRect(fixture.dock.frame), fixture.dock.alpha];
    for (NSUInteger i = 0; i < fixture.labels.count; i++) {
        UILabel *label = fixture.labels[i];
        [output appendFormat:@"  row=%lu ink=%@ baselineY=%.3f font=%@ pointSize=%.2f nativeLineHeight=%.3f maxLines=%ld\n",
            (unsigned long)i, NSStringFromCGRect(renderedText(fixture, (FeedTextRow)i)),
            baseline(fixture, (FeedTextRow)i), label.font.fontName, label.font.pointSize, label.font.lineHeight,
            (long)label.numberOfLines];
    }
    [output appendFormat:@"  measured rows%@\n", layout.geometryDescription];
    CGSize size = fixture.root.bounds.size;
    CGFloat cropHeight = fmin(size.height, 370.0);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size.width, cropHeight)];
    NSData *png = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextTranslateCTM(context.CGContext, 0.0, cropHeight - size.height);
        [fixture.root.layer renderInContext:context.CGContext];
    }];
    NSString *name = [NSString stringWithFormat:@"feed-dock-text-%@-%@.png", mode.lowercaseString, state];
    expect([png writeToURL:[directory URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:nil],
           @"writes UIKit fixture screenshot");
}

static void checkTextKitFragments(NSMutableString *output) {
    UITextView *view = [UITextView textViewUsingTextLayoutManager:NO];
    view.frame = CGRectMake(0, 0, 140, 85);
    view.textContainerInset = UIEdgeInsetsMake(5, 7, 5, 7);
    view.textContainer.lineFragmentPadding = 2;
    view.font = [UIFont systemFontOfSize:16];
    view.text = @"第一行\nSecond line gyp\n第三行";
    NSLayoutManager *manager = view.layoutManager;
    [manager ensureLayoutForTextContainer:view.textContainer];
    __block NSUInteger lines = 0;
    __block CGRect nativeInk = CGRectNull;
    NSRange glyphs = [manager glyphRangeForTextContainer:view.textContainer];
    [manager enumerateLineFragmentsForGlyphRange:glyphs usingBlock:^(CGRect fragment, CGRect used,
        NSTextContainer *container, NSRange range, BOOL *stop) {
        (void)container;
        (void)stop;
        lines++;
        nativeInk = CGRectUnion(nativeInk, used);
        [output appendFormat:@"TextKit line=%lu fragment=%@ used=%@ baselineY=%.3f\n", (unsigned long)lines,
            NSStringFromCGRect(fragment), NSStringFromCGRect(used),
            fragment.origin.y + [manager locationForGlyphAtIndex:range.location].y + view.textContainerInset.top];
    }];
    CGRect measured = DKFeedDockTextDrawingRect(view);
    expect(lines == 3 && !CGRectIsNull(measured), @"native TextKit layout returns three drawn lines");
    expect(CGRectGetHeight(measured) > 2.0 * view.font.lineHeight && CGRectGetHeight(measured) <= CGRectGetHeight(nativeInk) + 1.0,
           @"multiline drawing rect contains actual text rows without counting the entire enclosing frame");
}

// The simulator fixture cannot load Aweme's YYLabel subclass. Exercise the
// same native layout selectors with independent fragment and truncation geometry.
@interface FeedTextLineProbe : NSObject
@property (nonatomic) CGRect bounds;
@end
@implementation FeedTextLineProbe
@end

@interface FeedTextLayoutProbe : NSObject
@property (nonatomic, copy) NSArray<FeedTextLineProbe *> *lines;
@property (nonatomic, strong) FeedTextLineProbe *truncatedLine;
@property (nonatomic) CGRect textBoundingRect;
@end
@implementation FeedTextLayoutProbe
@end

@interface FeedTextRendererProbe : UIView
@property (nonatomic, strong) FeedTextLayoutProbe *textLayout;
@end
@implementation FeedTextRendererProbe
- (CGRect)_convertRectFromLayout:(CGRect)rect { return CGRectOffset(rect, 3.0, 5.0); }
@end

static void checkNativeLayoutSelectors(void) {
    FeedTextRendererProbe *renderer = [[FeedTextRendererProbe alloc] initWithFrame:CGRectMake(0, 0, 150, 90)];
    FeedTextLineProbe *first = [FeedTextLineProbe new];
    FeedTextLineProbe *last = [FeedTextLineProbe new];
    FeedTextLineProbe *shortened = [FeedTextLineProbe new];
    first.bounds = CGRectMake(9.0, 10.0, 50.0, 18.0);
    last.bounds = CGRectMake(9.0, 32.0, 180.0, 18.0);
    shortened.bounds = CGRectMake(9.0, 32.0, 80.0, 18.0);
    renderer.textLayout = [FeedTextLayoutProbe new];
    renderer.textLayout.textBoundingRect = CGRectMake(0, 0, 150.0, 90.0);
    renderer.textLayout.lines = @[first, last];
    renderer.textLayout.truncatedLine = shortened;
    CGRect drawn = DKFeedDockTextDrawingRect(renderer);
    expect(CGRectEqualToRect(drawn, CGRectMake(12.0, 15.0, 80.0, 40.0)),
           @"native selector path converts individual fragments and honors the actual truncated line");
}

static void checkTransforms(void) {
    UIView *view = [UIView new];
    CGAffineTransform native = CGAffineTransformMake(1.1, 0.07, 0.03, 0.94, 3.0, 6.0);
    view.transform = native;
    DKAdjustSetDockTranslation(view, 8.25);
    CGAffineTransform expected = native;
    expected.ty += 8.25;
    expect(DKAdjustTransformEqual(view.transform, expected), @"Dock moves only in its parent's Y axis under native scale and shear");
    CGAffineTransform delta = CGAffineTransformMakeTranslation(-3.0, -4.0);
    DKAdjustTransform(view, delta);
    expected = CGAffineTransformConcat(native, delta);
    expected.ty += 8.25;
    expect(DKAdjustTransformEqual(view.transform, expected) && near(DKAdjustDockTranslation(view), 8.25),
           @"native appearance updates keep the current Dock translation");
    DKAdjustSetDockTranslation(view, 8.25);
    expect(DKAdjustTransformEqual(view.transform, expected), @"repeated application does not accumulate transform");
    expected.ty -= 13.50;
    DKAdjustSetDockTranslation(view, -5.25);
    expect(DKAdjustTransformEqual(view.transform, expected) && near(DKAdjustDockTranslation(view), -5.25),
           @"reversal switches to an absolute negative translation");
    DKAdjustSetDockTranslation(view, 0.0);
    expect(DKAdjustTransformEqual(view.transform, CGAffineTransformConcat(native, delta)),
           @"clearing Dock position preserves the configured appearance");
    DKAdjustSetDockTranslation(view, 8.25);
    view.transform = CGAffineTransformMakeScale(0.9, 1.05);
    CGAffineTransform replacement = view.transform;
    expect(near(DKAdjustDockTranslation(view), 0.0), @"a UIKit transform overwrite invalidates the old applied Dock offset");
    DKAdjustSetDockTranslation(view, -3.0);
    DKAdjustSetDockTranslation(view, 0.0);
    expect(DKAdjustTransformEqual(view.transform, replacement), @"new native geometry becomes the restore baseline");
}

static void checkHiddenArrangedRow(UIView *stage) {
    UIView *root = lane(stage, stage.bounds);
    UILabel *label = [UILabel new];
    label.text = @"暂时隐藏的昵称";
    UILabel *sibling = [UILabel new];
    sibling.text = @"保持基线的简介";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[sibling, label]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 5;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-30.0],
        [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:12.0],
        [stack.widthAnchor constraintEqualToConstant:180.0],
    ]];
    [root layoutIfNeeded];
    DKFeedDockTextLayout *layout = [DKFeedDockTextLayout new];
    [layout measureInRoot:root left:stack right:nil related:nil];
    CGFloat nativeBottom = layout.contentBottom;
    expect(isfinite(nativeBottom), @"visible arranged row has an anchor");
    [layout applyWithLift:12.5];
    CGRect visibleBaseline = [sibling convertRect:DKFeedDockTextDrawingRect(sibling) toView:root];
    label.hidden = YES;
    [root layoutIfNeeded];
    expect(CGRectGetHeight(label.bounds) < 0.02, @"UIStackView collapses its hidden arranged row");
    [layout measureInRoot:root left:stack right:nil related:nil];
    expect(near(layout.contentBottom, nativeBottom), @"hidden arranged row retains its measured native anchor");
    [layout applyWithLift:12.5];
    expect(near(CGRectGetMinY([sibling convertRect:DKFeedDockTextDrawingRect(sibling) toView:root]),
                CGRectGetMinY(visibleBaseline)), @"hiding a row keeps the other baseline in a bottom-pinned stack");
    [layout restore];
    [root removeFromSuperview];
}

static void checkCadence(DKFeedDockTextLayout *layout, FeedTextFixture *fixture, BOOL siriAI, double refreshRate, double swipeSpeed) {
    double position = 0.20, velocity = 0.0, goal = 1.0;
    if (siriAI) DKSiriaiApplySwipeImpulse(position, goal, &velocity, -swipeSpeed);
    else DKFeedApplySwipeImpulse(position, goal, &velocity, -swipeSpeed);
    applySample(layout, fixture, siriAI, position, 1.0);
    CGFloat previous = baseline(fixture, FeedTextNickname);
    CGFloat previousRight = baseline(fixture, FeedTextShare);
    DKFeedSpringConfig config = siriAI ? DKSiriaiResolveSpringConfig(0, 0, swipeSpeed, 0)
                                      : DKFeedResolveSpringConfig(0, 0, swipeSpeed, 0);
    for (NSUInteger frame = 1; frame <= (NSUInteger)(refreshRate * 0.5); frame++) {
        if (frame == (NSUInteger)(refreshRate * 0.10)) {
            goal = 0.0;
            if (siriAI) config = DKSiriaiResolveSpringConfig(0, 0, swipeSpeed, 1);
            [fixture.root setNeedsLayout];
            [fixture.root layoutIfNeeded];
            measure(layout, fixture);
            applySample(layout, fixture, siriAI, fmax(0.0, fmin(1.0, position)), 1.0);
            expect(near(baseline(fixture, FeedTextNickname), previous),
                   @"layout at reversal begins at the displayed baseline");
        }
        position = DKFeedSpringStepConfigured(position, goal, &velocity, 1.0 / refreshRate, config);
        applySample(layout, fixture, siriAI, fmax(0.0, fmin(1.0, position)), 1.0);
        CGFloat current = baseline(fixture, FeedTextNickname);
        CGFloat currentRight = baseline(fixture, FeedTextShare);
        expect(near(current - previous, currentRight - previousRight), @"both stacks track the same frame progress");
        expect(fabs(current - previous) < 15.0, @"fast and slow swipes have bounded baseline movement per frame");
        previous = current;
        previousRight = currentRight;
    }
}

static void runTests(UIWindow *window, NSURL *directory, NSMutableString *output) {
    UIViewController *controller = [UIViewController new];
    window.rootViewController = controller;
    [window makeKeyAndVisible];
    UIView *stage = controller.view;
    [stage layoutIfNeeded];
    checkTextKitFragments(output);
    checkNativeLayoutSelectors();
    checkTransforms();
    checkHiddenArrangedRow(stage);

    for (NSUInteger variant = 0; variant < 2; variant++) {
        FeedTextFixture *fixture = makeFixture(stage, variant == 1);
        DKFeedDockTextLayout *layout = [DKFeedDockTextLayout new];
        NSArray<NSValue *> *native = drawnRects(fixture);
        expect(!CGRectIsEmpty(CGRectIntersection(native[FeedTextTimestamp].CGRectValue, native[FeedTextCollection].CGRectValue)),
               @"fixture begins with the left content and collection in conflict");
        expect(!CGRectIsEmpty(CGRectIntersection(native[FeedTextMusic].CGRectValue, native[FeedTextNextEpisode].CGRectValue)),
               @"fixture begins with the right caption and next-episode action in conflict");
        NSMutableArray<NSNumber *> *nativeBaselines = [NSMutableArray array];
        for (NSUInteger i = 0; i < fixture.labels.count; i++) {
            [nativeBaselines addObject:@(baseline(fixture, (FeedTextRow)i) - CGRectGetMinY(native[i].CGRectValue))];
        }
        measure(layout, fixture);
        for (NSUInteger mode = 0; mode < 2; mode++) {
            BOOL siriAI = mode == 1;
            NSString *name = siriAI ? @"SiriAI" : @"TikTok";
            for (NSUInteger sample = 0; sample <= 4; sample++) {
                applySample(layout, fixture, siriAI, sample / 4.0, 1.0);
                checkNoOverlap(fixture);
                NSArray<NSValue *> *rendered = drawnRects(fixture);
                for (NSUInteger i = 0; i < native.count; i++) {
                    expect(near(CGRectGetHeight(native[i].CGRectValue), CGRectGetHeight(rendered[i].CGRectValue)),
                           @"every UIKit glyph region keeps its native visual height");
                    expect(near(baseline(fixture, (FeedTextRow)i) - CGRectGetMinY(rendered[i].CGRectValue),
                                nativeBaselines[i].doubleValue), @"row baseline stays fixed relative to its actual glyphs");
                }
                if (variant == 1) logAndCapture(output, directory, fixture, layout, name,
                                                [NSString stringWithFormat:@"%03lu", (unsigned long)(25 * sample)]);
            }
            if (siriAI) {
                applySample(layout, fixture, YES, 1.0, DKSiriaiWhiteProgress);
                NSArray<NSValue *> *line = drawnRects(fixture);
                if (variant == 1) logAndCapture(output, directory, fixture, layout, name, @"short-line");
                applySample(layout, fixture, YES, 1.0, DKSiriaiHiddenProgress);
                expect(sameRects(drawnRects(fixture), line), @"SiriAI line fade keeps every text drawing rect at the prior position");
                if (variant == 1) logAndCapture(output, directory, fixture, layout, name, @"hidden");
            }

            applySample(layout, fixture, siriAI, 0.5, 1.0);
            NSArray<NSValue *> *mid = drawnRects(fixture);
            for (NSUInteger repeat = 0; repeat < 20; repeat++) {
                [fixture.root setNeedsLayout];
                [fixture.root layoutIfNeeded];
                measure(layout, fixture);
                applySample(layout, fixture, siriAI, 0.5, 1.0);
                expect(sameRects(drawnRects(fixture), mid), @"repeated native layout and apply do not accumulate offset");
            }
            UILabel *title = fixture.labels[FeedTextCollection];
            title.alpha = 0.0;
            title.hidden = YES;
            measure(layout, fixture);
            applySample(layout, fixture, siriAI, 0.5, 1.0);
            title.hidden = NO;
            title.alpha = 1.0;
            expect(sameRects(drawnRects(fixture), mid), @"visibility changes keep occupied height stable");

            for (NSUInteger rate = 60; rate <= 120; rate *= 2) {
                for (NSUInteger speed = 180; speed <= 1080; speed *= 6) {
                    checkCadence(layout, fixture, siriAI, rate, speed);
                }
            }
        }

        applySample(layout, fixture, YES, 0.47, 1.0);
        NSArray<NSValue *> *beforeComment = drawnRects(fixture);
        fixture.root.transform = CGAffineTransformMakeScale(0.92, 0.92);
        UIView *comments = lane(stage, CGRectInset(stage.bounds, 30.0, 45.0));
        expect(sameRects(drawnRects(fixture), beforeComment),
               @"the native comment transition keeps the last Dock placement in page coordinates");
        [comments removeFromSuperview];
        fixture.root.transform = CGAffineTransformIdentity;
        measure(layout, fixture);
        applySample(layout, fixture, YES, 0.47, 1.0);
        expect(sameRects(drawnRects(fixture), beforeComment), @"closing comments rejoins the current Dock progress");

        FeedTextFixture *next = makeFixture(stage, variant == 0);
        NSArray<NSValue *> *nextNative = drawnRects(next);
        [layout restore];
        [fixture.root removeFromSuperview];
        expect(sameRects(drawnRects(fixture), native), @"offscreen page restores its original geometry before reuse");
        measure(layout, next);
        applySample(layout, next, YES, 0.47, 1.0);
        checkNoOverlap(next);
        next.labels[FeedTextNickname].text = @"@复用后更新的作者";
        next.labels[FeedTextBio].text = @"复用页的新简介\n第二行";
        measure(layout, next);
        applySample(layout, next, YES, 0.47, 1.0);
        checkNoOverlap(next);
        [layout restore];
        expect(near(CGRectGetHeight(renderedText(next, FeedTextTimestamp)), CGRectGetHeight(nextNative[FeedTextTimestamp].CGRectValue)),
               @"changing a reused video preserves unchanged rows' native height");
        [next.root removeFromSuperview];
    }
}

void DKRunFeedDockTextLayoutTests(UIWindow *window, NSURL *directory) {
    NSMutableString *output = [NSMutableString stringWithString:@"UIKit feed text fixture. Points in the simulated page coordinate system.\n"];
    @try {
        runTests(window, directory, output);
        [output appendFormat:@"PASS %lu feed Dock text UIKit regression checks\n", (unsigned long)checks];
    } @catch (NSException *exception) {
        [output appendFormat:@"FAIL after %lu checks: %@\n", (unsigned long)checks, exception.reason];
    }
    [output writeToURL:[directory URLByAppendingPathComponent:@"feed-dock-text-result.txt"]
            atomically:YES encoding:NSUTF8StringEncoding error:nil];
    expect([output containsString:@"\nPASS "], @"Feed Dock UIKit test details are in feed-dock-text-result.txt");
}
