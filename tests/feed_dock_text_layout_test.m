#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import "DKFeedDockTextLayout.h"
#import "DKFeedDockPresentation.h"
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
    expect(near(CGRectGetMinY(fixture.dock.frame) - CGRectGetMaxY(fixture.track.frame), DKProgressDockGap),
           @"UIKit progress track stays DKProgressDockGap above the Dock");
    CGFloat upper = fmax(CGRectGetMaxY(renderedText(fixture, FeedTextCollection)),
                         CGRectGetMaxY(renderedText(fixture, FeedTextNextEpisode)));
    expect(near(CGRectGetMinY(fixture.track.frame) - upper, DKProgressDockGap),
           @"UIKit measured related text stays DKProgressDockGap above the progress track");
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
@property (nonatomic) CGPoint position;
@property (nonatomic, strong) id nativeLine;
@end
@implementation FeedTextLineProbe
- (CTLineRef)CTLine { return (__bridge CTLineRef)_nativeLine; }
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

    UIFont *font = [UIFont systemFontOfSize:16.0];
    NSAttributedString *caption = [[NSAttributedString alloc] initWithString:@"展开" attributes:@{NSFontAttributeName:font}];
    CTLineRef native = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)caption);
    CGRect ink = CTLineGetImageBounds(native, NULL);
    shortened.nativeLine = CFBridgingRelease(native);
    shortened.position = CGPointMake(9, 45);
    CGRect fromGlyphs = DKFeedDockTextDrawingRect(renderer);
    expect(near(CGRectGetMaxY(fromGlyphs), 5 + shortened.position.y - CGRectGetMinY(ink)),
           @"the caption edge follows the truncated glyphs rather than the line box");
    shortened.position = CGPointMake(9, 48);
    expect(near(CGRectGetMaxY(DKFeedDockTextDrawingRect(renderer)), CGRectGetMaxY(fromGlyphs) + 3),
           @"a reused Core Text line follows its new baseline");

    UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 440, 956)];
    UIView *left = lane(root, root.bounds), *right = lane(root, root.bounds);
    [left addSubview:renderer];
    UILabel *music = labelRow(right, CGRectMake(350, 160, 60, 36), @"音乐", font, 1);
    DKFeedDockTextLayout *layout = [DKFeedDockTextLayout new];
    [layout measureInRoot:root left:left right:right related:nil];
    CGFloat withMusic = layout.contentBottom;
    DKAdjustHoldLeafHidden(music.superview, YES);
    [layout measureInRoot:root left:left right:right related:nil];
    expect(near(layout.contentBottom, CGRectGetMaxY(fromGlyphs) + 3), @"a held music leaf does not displace visible caption ink");
    DKAdjustHoldLeafHidden(music.superview, NO);
    [layout measureInRoot:root left:left right:right related:nil];
    expect(near(layout.contentBottom, withMusic), @"releasing the hold restores the visible music row");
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


static void checkNoRelatedSpacing(UIView *stage) {
    for (CGFloat width = 320.0; width <= 440.0; width += 120.0) {
        UIView *root = lane(stage, CGRectMake(0, 0, width, 780));
        UIView *left = lane(root, CGRectMake(12, 575, width - 106, 90));
        UIView *right = lane(root, CGRectMake(width - 78, 535, 68, 119));
        UILabel *caption = labelRow(left, CGRectMake(0, 32, width - 112, 45),
                                    @"长昵称与简介\n应保持两行高度", [UIFont systemFontOfSize:15], 2);
        UILabel *count = labelRow(right, CGRectMake(0, 90, 68, 23), @"3477", [UIFont systemFontOfSize:15], 1);
        DKFeedDockTextLayout *layout = [DKFeedDockTextLayout new];
        [root layoutIfNeeded];
        [layout measureInRoot:root left:left right:right related:nil];
        CGRect captionNative = DKFeedDockTextDrawingRect(caption);
        for (int mode = 0; mode < 2; mode++) {
            for (int step = 0; step <= 160; step++) {
                double p = step / 160.0;
                double dockTop;
                if (mode == 0) {
                    DKTikTokDockGeometry s = DKTikTokDockShape(width * 0.64, 58, width * 0.52, 0, 0, 1, p, 0);
                    dockTop = 690.0 + s.capsuleCenterY - s.capsuleHeight * 0.5;
                } else {
                    DKSiriaiLiquidGeometry s = DKSiriaiLiquidShape(width * 0.64, 58, 0, 0, 83, p, 1, 0, 0);
                    dockTop = 690.0 + s.centerY - s.height * 0.5;
                }
                DKProgressDockGeometry spacing = DKProgressDockSolve(681, 4, dockTop, layout.contentBottom, 0, 0);
                expect(spacing.valid && spacing.hasUpper, @"feeds without a collection use actual left and right drawing bounds");
                [layout applyWithLift:spacing.automaticRelatedLift];
                CGRect captionInk = [caption convertRect:captionNative toView:root];
                CGRect countInk = [count convertRect:DKFeedDockTextDrawingRect(count) toView:root];
                CGFloat inkBottom = fmax(CGRectGetMaxY(captionInk), CGRectGetMaxY(countInk));
                expect(CGRectIsEmpty(CGRectIntersection(captionInk, countInk)), @"left and right content remain separate without a collection");
                expect(near(spacing.progressTop - inkBottom, DKProgressDockGap) && near(dockTop - spacing.progressBottom, DKProgressDockGap),
                       @"content and physical Dock keep symmetric DKProgressDockGap on each side of the actual track");
                expect(near(spacing.progressTop - CGRectGetMaxY(captionInk), DKProgressDockGap),
                       @"left caption stays symmetrically aligned above the track even if right rail extends lower");
                expect(near(CGRectGetHeight(captionInk), CGRectGetHeight(captionNative)), @"native UIKit text height remains mode-independent");
            }
        }
        [layout restore];
        [root removeFromSuperview];
    }
}

typedef NS_ENUM(NSUInteger, RefinementAppearance) {
    RefinementRegular,
    RefinementClear,
    RefinementMatte,
    RefinementPinkGlass,
};

static UIView *refinementMaterial(UIView *host, CGRect frame, RefinementAppearance appearance, BOOL light) {
    if (appearance == RefinementMatte) {
        UIView *matte = lane(host, frame);
        matte.backgroundColor = [UIColor colorWithRed:0.96 green:0.94 blue:0.96 alpha:1];
        matte.layer.cornerRadius = CGRectGetHeight(frame) / 2;
        return matte;
    }
    UIGlassEffect *effect = [UIGlassEffect effectWithStyle:appearance == RefinementRegular
        ? UIGlassEffectStyleRegular : UIGlassEffectStyleClear];
    if (appearance == RefinementPinkGlass) {
        effect.tintColor = [UIColor colorWithRed:0.94 green:0.73 blue:0.82 alpha:light ? 0.22 : 0.34];
    } else if (appearance == RefinementClear && !light) {
        effect.tintColor = [UIColor colorWithWhite:0.12 alpha:0.26];
    }
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:effect];
    glass.frame = frame;
    glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    [host addSubview:glass];
    expect([glass.effect isKindOfClass:UIGlassEffect.class], @"fixture uses the system glass effect");
    return glass;
}

static void refinementRenderSample(UIView *page, CGRect frame, BOOL siriAI, RefinementAppearance appearance,
                                   BOOL light, CGFloat p, NSMutableString *output) {
    UIView *sample = lane(page, frame);
    UIView *stripe = lane(sample, CGRectMake(10, 14, CGRectGetWidth(frame) - 20, 11));
    stripe.backgroundColor = light ? [UIColor colorWithWhite:0.67 alpha:1] : [UIColor colorWithWhite:0.25 alpha:1];
    stripe.layer.cornerRadius = 5.5;
    const CGFloat restWidth = CGRectGetWidth(frame) * 0.63;
    const CGFloat restHeight = 37;
    const CGFloat cameraSize = 34;
    const CGFloat gap = 10;
    const CGFloat groupWidth = restWidth + gap + cameraSize;
    const CGFloat left = (CGRectGetWidth(frame) - groupWidth) * 0.5;
    CGRect capFrame;
    CGRect cameraFrame;
    CGFloat glassAlpha = 1, lineOpacity = 0, cameraAlpha = 1, sheen = 0;
    if (siriAI) {
        double material = p == 1 ? DKSiriaiWhiteProgress : 1;
        DKSiriaiLiquidGeometry shape = DKSiriaiLiquidShape(restWidth, restHeight, cameraSize, gap, 50.0, p, material, 0, 0);
        CGFloat diameter = cameraSize * shape.cameraScale;
        capFrame = CGRectMake(left + shape.centerX - shape.width * 0.5, 28 + shape.centerY - shape.height * 0.5,
                              shape.width, shape.height);
        cameraFrame = CGRectMake(left + shape.cameraX - diameter * 0.5, 28 + shape.cameraY - diameter * 0.5,
                                 diameter, diameter);
        glassAlpha = shape.glassAlpha;
        lineOpacity = shape.whiteAmount * shape.surfaceAlpha;
        sheen = shape.luminousSheen;
        cameraAlpha = shape.cameraAlpha;
    } else {
        DKTikTokDockGeometry shape = DKTikTokDockShape(restWidth, restHeight, restWidth * 0.81, cameraSize, gap, 1, p, 0);
        CGFloat diameter = shape.cameraDiameter;
        capFrame = CGRectMake(left + shape.capsuleCenterX - shape.capsuleWidth * 0.5,
                              28 + shape.capsuleCenterY - shape.capsuleHeight * 0.5, shape.capsuleWidth, shape.capsuleHeight);
        cameraFrame = CGRectMake(left + shape.cameraX - diameter * 0.5, 28 + shape.cameraY - diameter * 0.5, diameter, diameter);
    }
    UIView *glass = refinementMaterial(sample, capFrame, appearance, light);
    glass.alpha = glassAlpha;
    expect(near(CGRectGetWidth(glass.frame), CGRectGetWidth(capFrame)), @"appearance preserves capsule geometry");
    if (lineOpacity > 0) {
        UIView *line = lane(sample, capFrame);
        line.layer.cornerRadius = CGRectGetHeight(capFrame) * 0.5;
        DKFeedDockLinePalette palette = DKFeedDockLinePaletteForPage(light, sheen);
        line.backgroundColor = [UIColor colorWithWhite:palette.fillWhite alpha:palette.fillAlpha];
        line.layer.borderWidth = 0.5;
        line.layer.borderColor = [UIColor colorWithWhite:1 alpha:palette.rimAlpha].CGColor;
        line.alpha = lineOpacity;
        line.userInteractionEnabled = NO;
    }
    BOOL canHitCamera = DKFeedDockControlAcceptsTouch(cameraAlpha, CGRectGetWidth(cameraFrame));
    if (!CGRectIsEmpty(cameraFrame)) {
        UIView *camera = refinementMaterial(sample, cameraFrame, appearance, light);
        camera.alpha = cameraAlpha;
        camera.userInteractionEnabled = canHitCamera;
        expect(near(CGRectGetWidth(camera.frame), CGRectGetHeight(camera.frame)), @"each themed camera view stays circular");
        CGPoint center = CGPointMake(CGRectGetMidX(cameraFrame), CGRectGetMidY(cameraFrame));
        UIView *hit = [sample hitTest:center withEvent:nil];
        BOOL hitCamera = hit == camera || [hit isDescendantOfView:camera];
        expect(hitCamera == canHitCamera, @"camera hit testing follows its visible alpha and span");
    }
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, CGRectGetWidth(frame) - 20, 15)];
    label.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
    label.textColor = light ? UIColor.blackColor : UIColor.whiteColor;
    label.text = [NSString stringWithFormat:@"%@ %d%%", siriAI ? @"SiriAI" : @"TikTok", (int)lrint(p * 100)];
    [sample addSubview:label];
    [output appendFormat:@"  %@ width=%.0f p=%.2f capsule=%@ camera=%@ alpha=%.3f line=%.3f hit=%d\n",
        label.text, CGRectGetWidth(frame), p, NSStringFromCGRect(capFrame), NSStringFromCGRect(cameraFrame),
        cameraAlpha, lineOpacity, canHitCamera];
}

static void checkAppearanceMatrix(UIView *stage, NSURL *directory, NSMutableString *output) {
    NSArray<NSString *> *names = @[@"regular", @"clear", @"matte", @"pink-glass"];
    [output appendString:@"\nStage 2 simulator material fixtures (system effect views and matte swatch; no host app rendering)\n"];
    expect(!DKFeedDockControlAcceptsTouch(0.049, 60) && !DKFeedDockControlAcceptsTouch(0.5, 5.99)
           && DKFeedDockControlAcceptsTouch(0.05, 6), @"touch cutoff checks rendered alpha and camera span independently");
    for (NSUInteger i = 0; i < names.count; i++) {
        for (NSUInteger style = 0; style < 2; style++) {
            BOOL light = style != 0;
            NSString *styleName = light ? @"light" : @"dark";
            const CGFloat columns[] = {320, 440};
            for (NSUInteger size = 0; size < 2; size++) {
                CGFloat width = columns[size];
                UIView *page = lane(stage, CGRectMake(0, 0, width, 510));
                page.overrideUserInterfaceStyle = light ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
                page.backgroundColor = light ? [UIColor colorWithWhite:0.94 alpha:1] : [UIColor colorWithWhite:0.08 alpha:1];
                [output appendFormat:@"%@ %@ %.0fpt\n", names[i], styleName, width];
                for (NSUInteger mode = 0; mode < 2; mode++) {
                    for (NSUInteger state = 0; state < 3; state++) {
                        refinementRenderSample(page, CGRectMake(0, (mode * 3 + state) * 85, width, 85),
                                               mode != 0, (RefinementAppearance)i, light, state * 0.5, output);
                    }
                }
                [stage layoutIfNeeded];
                UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:page.bounds.size];
                NSData *png = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *context) {
                    if (![page drawViewHierarchyInRect:page.bounds afterScreenUpdates:YES]) {
                        [page.layer renderInContext:context.CGContext];
                    }
                }];
                NSString *name = [NSString stringWithFormat:@"feed-dock-text-refine-%@-%@-%.0f.png", names[i], styleName, width];
                expect([png writeToURL:[directory URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:nil],
                       @"writes the UIKit material comparison fixture");
                [page removeFromSuperview];
            }
        }
    }
}

static void checkCacheScratchAndLaneLocalInvalidation(UIView *stage, NSMutableString *output) {
    FeedTextFixture *fixture = makeFixture(stage, YES);
    DKFeedDockTextLayout *layout = [DKFeedDockTextLayout new];
    DKFeedDockTextLayoutResetMetrics();

    // 1. First full measure populates cache and runs scratch TextKit for multi-line bio label.
    [layout measureInRoot:fixture.root left:fixture.left right:fixture.right related:fixture.related];
    DKFeedDockTextLayoutMetrics m1 = DKFeedDockTextLayoutGetMetrics();
    expect(!layout.isConservative && isfinite(layout.contentBottom), @"exact measure produces non-conservative anchor");
    expect(m1.fullMeasures == 1 && m1.labelCacheMisses >= 1 && m1.textKitExecutions >= 1,
           @"initial full measure populates label cache and uses reusable TextKit");

    // 2. Repeated full measure on unchanged labels hits bounded cache with zero new TextKit work.
    CGFloat exactBottom = layout.contentBottom;
    [layout measureInRoot:fixture.root left:fixture.left right:fixture.right related:fixture.related];
    DKFeedDockTextLayoutMetrics m2 = DKFeedDockTextLayoutGetMetrics();
    expect(m2.textKitExecutions == m1.textKitExecutions && m2.labelCacheHits > m1.labelCacheHits,
           @"unchanged repeat measure hits bounded label cache without invoking TextKit");
    expect(near(layout.contentBottom, exactBottom), @"cached repeat measure preserves exact contentBottom");

    // 3. Per-lane local invalidation: dirtying ONLY left lane reuses right & related lanes without traversing them.
    fixture.labels[FeedTextBio].text = @"更新后的第一行\n更新后的第二行";
    [layout measureInRoot:fixture.root left:fixture.left right:fixture.right related:fixture.related
               dirtyLanes:DKFeedDockLaneLeft];
    DKFeedDockTextLayoutMetrics m3 = DKFeedDockTextLayoutGetMetrics();
    expect(m3.partialLaneMeasures == m2.partialLaneMeasures + 1,
           @"single-lane invalidation executes a partial lane pass instead of a full 3-lane scan");
    expect(m3.textKitExecutions == m2.textKitExecutions + 1,
           @"changed multi-line text invalidates only the edited label");

    // 4. Cache invalidates on font size and bounds width changes.
    UILabel *bio = fixture.labels[FeedTextBio];
    CGRect beforeResize = DKFeedDockTextDrawingRect(bio);
    bio.font = [UIFont systemFontOfSize:20.0];
    CGRect afterFont = DKFeedDockTextDrawingRect(bio);
    DKFeedDockTextLayoutMetrics m4 = DKFeedDockTextLayoutGetMetrics();
    expect(m4.labelCacheMisses > m3.labelCacheMisses && !CGRectEqualToRect(beforeResize, afterFont),
           @"font size change invalidates cached label fragments");
    CGRect narrowed = bio.frame;
    narrowed.size.width = 90.0;
    bio.frame = narrowed;
    CGRect afterWidth = DKFeedDockTextDrawingRect(bio);
    DKFeedDockTextLayoutMetrics m5 = DKFeedDockTextLayoutGetMetrics();
    expect(m5.labelCacheMisses > m4.labelCacheMisses && !CGRectEqualToRect(afterFont, afterWidth),
           @"bounds width change invalidates cached label fragments");

    // 5. Conservative own-lane fallback: zero TextKit, strictly own-page bounds, never borrows another work.
    DKFeedDockTextLayout *conservative = [DKFeedDockTextLayout new];
    uint64_t tkBefore = DKFeedDockTextLayoutGetMetrics().textKitExecutions;
    [conservative measureConservativeInRoot:fixture.root left:fixture.left right:fixture.right related:fixture.related];
    DKFeedDockTextLayoutMetrics m6 = DKFeedDockTextLayoutGetMetrics();
    expect(conservative.isConservative && isfinite(conservative.contentBottom),
           @"conservative fallback produces a finite own-lane contentBottom");
    expect(m6.conservativeFallbacks == m5.conservativeFallbacks + 1 && m6.textKitExecutions == tkBefore,
           @"conservative fallback performs zero TextKit measurement");
    expect(conservative.contentBottom >= exactBottom - 0.5,
           @"conservative own-lane bounds stay conservative relative to tight glyph ink");

    // 6. Bounded eviction over > 110 distinct labels never crashes or grows unbounded.
    for (NSUInteger i = 0; i < 115; i++) {
        UILabel *temp = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 140, 44)];
        temp.numberOfLines = 2;
        temp.text = [NSString stringWithFormat:@"缓存上限验证 %lu\n第二行", (unsigned long)i];
        CGRect r = DKFeedDockTextDrawingRect(temp);
        expect(!CGRectIsEmpty(r), @"bounded label cache handles eviction cleanly");
    }

    [output appendFormat:@"Cache/Lane/Conservative metrics: %@\n", DKFeedDockTextLayoutMetricsSummary()];
    [layout restore];
    [conservative restore];
    [fixture.root removeFromSuperview];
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
    checkNoRelatedSpacing(stage);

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
    checkAppearanceMatrix(stage, directory, output);
    checkCacheScratchAndLaneLocalInvalidation(stage, output);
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
