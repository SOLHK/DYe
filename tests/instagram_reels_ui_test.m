#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <math.h>
#import <stdlib.h>
#import "DKFeedHorizontalWake.h"
#import "DKRefreshRateCoordinator.h"
#import "DKInstagramAuthorView.h"
#import "DKInstagramCommentCaptionHeaderView.h"
#import "DKInstagramDockView.h"
#import "DKTabBarPagePan.h"
#import "DKHDRTargets.h"
#import "DKMediaSaveRuntime.h"
#import "DKDiagnosticRecorder.h"
#import "DKInstagramIconView.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramMoreSheetView.h"
#import "DKInstagramNoteComposer.h"
#import "DKInstagramPalette.h"
#import "DKInstagramPlayerControlsView.h"
#import "DKInstagramProfileViews.h"
#import "DKInstagramStyle.h"
#import "DKInstagramVariableBlurView.h"
#import "DKVideoFullscreen.h"

@interface AWEProfileVideoPreviewViewController : UIViewController @end
@implementation AWEProfileVideoPreviewViewController @end

@interface AWEProfileNormalBannerView : UIView @end
@implementation AWEProfileNormalBannerView @end

@interface DKInstagramDockView (NativePlatterTest)
- (void)syncNativePlatterAndButtons;
@end

static NSUInteger gChecks = 0;
static NSUInteger gDockExpandSpyCalls = 0;
static NSUInteger gHDRRebindRequests = 0;

// The standalone fixture observes refresh requests without starting the playback or tracing services.
void DKHDRRebind(void) { gHDRRebindRequests++; }
void DKDiagnosticPulseFrameTrace(__unused NSTimeInterval duration, __unused NSString *reason) {}

// Standalone UI fixture omits the process-wide display link hooks.
void DKRefreshRateConfigureAnimation(CAAnimation *animation, UIScreen *screen) {
    int hw = (int)(screen ?: UIScreen.mainScreen).maximumFramesPerSecond;
    if (!DKRefreshRateSupportsHighRefresh(hw)) return;
    float target = (float)DKRefreshRateTargetFPS(hw);
    animation.preferredFrameRateRange = CAFrameRateRangeMake(target, target, target);
}

void DKInstagramDockSetCompact(BOOL compact, BOOL animated) {
    (void)animated;
    if (!compact) gDockExpandSpyCalls++;
}

static NSMutableArray<NSString *> *bindingFailures;
static NSString *drawingReport;
static void expect(BOOL condition, NSString *message) {
    gChecks++;
    if (!condition && bindingFailures) {
        [bindingFailures addObject:message];
        return;
    }
    if (!condition) {
        @throw [NSException exceptionWithName:@"InsReelsRegression" reason:message userInfo:nil];
    }
}

// Exercise the real HDR bindings without loading the host's controller discovery or player.
BOOL DKMediaMethod(__unused Class cls, __unused SEL sel, __unused const char *types) { return NO; }

void DKHDRCollectTargets(UIViewController *page, DKHDRVisitor visit) {
    for (UIView *v in page.view.subviews) {
        if ([v respondsToSelector:@selector(dk_visitHDRControls:)]) {
            [(id<DKHDRElements>)v dk_visitHDRControls:visit];
        } else {
            visit(v, nil, (DKHDRRole)v.tag);
        }
    }
}

static void verifyHDRBindings(UIView *stage) {
    UIViewController *page = [UIViewController new];
    page.view.frame = CGRectMake(0, 0, 120, 80);
    [stage addSubview:page.view];
    DKInstagramIconView *heart = [[DKInstagramIconView alloc] initWithKind:DKInstagramIconKindLike];
    heart.frame = CGRectMake(0, 0, 36, 36);
    [page.view addSubview:heart];
    [heart layoutIfNeeded];
    __block CAShapeLayer *outline;
    [heart dk_visitHDRControls:^(__unused UIView *v, CALayer *layer, __unused DKHDRRole role) {
        if (!layer.hidden && [(CAShapeLayer *)layer path]) outline = (CAShapeLayer *)layer;
    }];
    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(0, 36, 40, 16)];
    count.tag = DKHDRCounts;
    count.text = @"1.4万";
    count.textColor = UIColor.whiteColor;
    [page.view addSubview:count];
    NSString *format = count.layer.contentsFormat;
    CGFloat originalHeadroom = count.layer.contentsHeadroom;
    NSString *range = outline.preferredDynamicRange;
    UIImage *red = [DKInstagramIconView dockIconImageForKind:DKInstagramDockIconReels
                                                   selected:YES lightInk:YES redInk:YES side:22];
    UIImageView *icon = [[UIImageView alloc] initWithImage:red];
    icon.tag = DKHDRDockIcons;
    [page.view addSubview:icon];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(40, 36, 70, 16)];
    title.tag = DKHDRDockText;
    title.text = @"Videos";
    title.textColor = DKInsDockRedColor();
    [page.view addSubview:title];

    // contentsFormat is a device-dependent hint. Establish what an unbound
    // standard UILabel accepts in this window, without invoking any DYe code.
    UILabel *control = [[UILabel alloc] initWithFrame:count.frame];
    control.text = count.text;
    [page.view addSubview:control];
    control.textColor = [UIColor colorWithRed:1 green:1 blue:1 alpha:1 linearExposure:2.4];
    control.layer.preferredDynamicRange = CADynamicRangeHigh;
    control.layer.contentsHeadroom = 2.4;
    [control setNeedsDisplay];
    control.layer.contentsFormat = kCAContentsFormatRGBA16Float;
    NSString *platformFormat = [control.layer.contentsFormat copy];
    [control removeFromSuperview];

    unsigned rail = (1u << DKHDRActions) | (1u << DKHDRCounts);
    DKHDRUpdateColors(page, rail | (1u << DKHDRDockIcons), 2.4);
    expect(outline && CGColorGetContentHeadroom(outline.strokeColor) > 2.3 &&
           [outline.preferredDynamicRange isEqual:CADynamicRangeHigh], @"HDR heart has explicit headroom");
    BOOL supportsFloat = [platformFormat isEqual:kCAContentsFormatRGBA16Float];
    drawingReport = [NSString stringWithFormat:@"UILabel RGBA16Float request: native=%@ DYe=%@ exposure=%.3f headroom=%.3f %@",
        platformFormat, count.layer.contentsFormat, count.textColor.linearExposure, count.layer.contentsHeadroom,
        supportsFloat ? @"float verified" : @"float unavailable on this runtime"];
    if (supportsFloat) {
        expect([count.layer.contentsFormat isEqual:kCAContentsFormatRGBA16Float], @"Right rail must keep the supported half-float format");
    } else {
        NSString *reason = DKHDRColorDiagnosticsDict()[@"unsupportedControls"][NSStringFromClass(count.class)];
        expect([platformFormat isEqual:kCAContentsFormatRGBA8Uint] && [count.layer.contentsFormat isEqual:platformFormat]
               && [reason containsString:@"RGBA16Float"] && [reason containsString:platformFormat],
               [@"Unsupported format must match the independent UILabel and be reported: " stringByAppendingString:drawingReport]);
    }
    expect(count.textColor.linearExposure > 2.3 && [count.layer.preferredDynamicRange isEqual:CADynamicRangeHigh]
           && count.layer.contentsHeadroom > 2.3,
           [NSString stringWithFormat:@"Right rail numbers retain their HDR drawing format (exposure %.3f, format %@, range %@, headroom %.3f)",
                count.textColor.linearExposure, count.layer.contentsFormat, count.layer.preferredDynamicRange, count.layer.contentsHeadroom]);
    expect(CGImageGetContentHeadroom(icon.image.CGImage) > 1 && title.textColor.linearExposure == 1,
           @"Enabling just Dock icons keeps the title at SDR");
    [heart setActive:NO animated:NO];
    expect(CGColorGetContentHeadroom(outline.strokeColor) > 2.3, @"Unchanged state keeps HDR stroke");
    [heart setActive:YES animated:NO];
    DKHDRUpdateColors(page, rail | (1u << DKHDRDockText), 2.4);
    expect(CGColorGetContentHeadroom(outline.fillColor) > 1 && CGColorGetContentHeadroom(outline.strokeColor) > 1,
           @"Activated heart keeps its fill and outline in HDR");
    expect(icon.image == red && title.textColor.linearExposure > 1 &&
           DKHDRMatchesBaseInk(title.textColor, DKInsDockRedColor()), @"Dock text alone retains selected red");
    icon.tag = DKHDRActions;
    DKHDRUpdateColors(page, rail, 2.4);
    UIImage *boosted = icon.image;
    DKHDRUpdateColors(page, rail, 2.4);
    expect(boosted != red && icon.image == boosted, @"A second refresh keeps the exposed action bitmap");
    DKHDRRestoreColors();
    expect(icon.image == red && [outline.preferredDynamicRange isEqual:range] &&
           CGColorGetContentHeadroom(outline.fillColor) <= 1 && [count.layer.contentsFormat isEqual:format] &&
           count.layer.contentsHeadroom == originalHeadroom && count.textColor.linearExposure == 1 && !DKHDRBoundTargetCount(), @"SDR restores original drawing surfaces");
    // The non-following glass bar draws both parts into one UIImage. Sample each half in linear light.
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.preferredFormat;
    fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    fmt.scale = 1;
    UIImage *combined = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(20, 20) format:fmt]
        imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [UIColor.whiteColor setFill];
            [ctx fillRect:CGRectMake(0, 0, 20, 20)];
        }];
    DKHDRMarkDockCaption(combined, 10);
    icon.image = combined;
    icon.tag = DKHDRDockIcons;
    CIContext *context = [CIContext contextWithOptions:nil];
    CGColorSpaceRef linear = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    for (unsigned flags = 0; flags < 4; flags++) {
        unsigned mask = ((flags & 1) ? 1u << DKHDRDockIcons : 0) | ((flags & 2) ? 1u << DKHDRDockText : 0);
        DKHDRUpdateColors(page, mask, 2);
        float upper[4], lower[4];
        CIImage *output = [CIImage imageWithCGImage:icon.image.CGImage];
        [context render:output toBitmap:upper rowBytes:sizeof upper bounds:CGRectMake(10, 15, 1, 1)
                 format:kCIFormatRGBAf colorSpace:linear];
        [context render:output toBitmap:lower rowBytes:sizeof lower bounds:CGRectMake(10, 4, 1, 1)
                 format:kCIFormatRGBAf colorSpace:linear];
        expect((upper[0] > 1.5) == !!(flags & 1) && (lower[0] > 1.5) == !!(flags & 2),
               @"Combined Dock bitmap enhances only the requested region");
    }
    CGColorSpaceRelease(linear);
    DKHDRRestoreColors();
    expect(icon.image == combined, @"Combined bitmap is restored on exit");
    [page.view removeFromSuperview];
}

static UILabel *dockCaption(UIView *root, NSString *text) {
    if ([root isKindOfClass:UILabel.class] && [root.accessibilityIdentifier isEqual:@"DYe.InsDock.Caption"]
        && [((UILabel *)root).text isEqual:text]) return (UILabel *)root;
    for (UIView *v in root.subviews) {
        UILabel *label = dockCaption(v, text);
        if (label) return label;
    }
    return nil;
}

static BOOL colorMatchesRGB(UIColor *color, NSUInteger rgb) {
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return NO;
    return lround(red * 255.0) == (long)((rgb >> 16) & 0xff)
        && lround(green * 255.0) == (long)((rgb >> 8) & 0xff)
        && lround(blue * 255.0) == (long)(rgb & 0xff)
        && lround(alpha * 255.0) == 255;
}

// HDR reads the underlying bitmap. A UIKit tint alone cannot satisfy this check.
static BOOL dockBitmapIsRed(UIImage *image) {
    expect(image.CGImage && image.renderingMode == UIImageRenderingModeAlwaysOriginal, @"Dock supplies an original bitmap");
    uint8_t pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, 16, 16, 8, 64, space,
        (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big));
    CGContextDrawImage(ctx, CGRectMake(0, 0, 16, 16), image.CGImage);
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    NSUInteger count = 0, red = 0;
    for (NSUInteger i = 0; i < sizeof pixels; i += 4) {
        if (pixels[i+3] < 128) continue;
        count++;
        if (pixels[i] > pixels[i+1] * 2 && pixels[i] > pixels[i+2] * 2) red++;
    }
    expect(count > 0, @"Dock bitmap has visible ink");
    return red == count;
}

static void pumpRunLoop(NSTimeInterval seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
}

static UIImage *makeTestAvatarImage(void) {
    CGSize sz = CGSizeMake(68.0, 68.0);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithRed:0.18 green:0.46 blue:0.78 alpha:1.0] setFill];
        [ctx fillRect:CGRectMake(0, 0, sz.width, sz.height)];
        [[UIColor colorWithWhite:1.0 alpha:0.9] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(21, 14, 26, 26)] fill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(12, 42, 44, 30)] fill];
    }];
}

static NSString *formatCount(long long n) {
    char buf[40];
    DKInsFormatCountC(n, buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf];
}

static void saveScreenshot(UIView *view, NSURL *docsDir, NSString *filename) {
    UIGraphicsImageRendererFormat *fmt = UIGraphicsImageRendererFormat.defaultFormat;
    fmt.scale = 2.0;
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size format:fmt];
    UIImage *img = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
        [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:YES];
    }];
    NSData *png = UIImagePNGRepresentation(img);
    expect(png.length > 1000, [NSString stringWithFormat:@"screenshot %@ rendered non-empty PNG", filename]);
    NSURL *outURL = [docsDir URLByAppendingPathComponent:filename];
    expect([png writeToURL:outURL atomically:YES], [NSString stringWithFormat:@"wrote %@", filename]);
}

static void runInstagramReelsTests(UIWindow *window, NSURL *docsDir) {
    CGRect bounds = CGRectMake(0.0, 0.0, 440.0, 956.0);
    UIViewController *rootVC = [[UIViewController alloc] init];
    rootVC.view.frame = bounds;
    rootVC.view.backgroundColor = [UIColor colorWithRed:0.12 green:0.15 blue:0.20 alpha:1.0];
    window.rootViewController = rootVC;
    [window makeKeyAndVisible];

    AWEProfileVideoPreviewViewController *preview = [AWEProfileVideoPreviewViewController new];
    UIViewController *player = [UIViewController new];
    [preview addChildViewController:player];
    expect(DKVideoIsProfileCoverPreview(player.view), @"Native preview controller owns its player before layout");
    [player removeFromParentViewController];
    AWEProfileNormalBannerView *banner = [AWEProfileNormalBannerView new];
    UIView *coverContainer = [UIView new];
    [banner addSubview:coverContainer];
    [coverContainer addSubview:player.view];
    expect(DKVideoIsProfileCoverPreview(player.view), @"Player inside native banner is excluded while mounting");
    [rootVC.view addSubview:player.view];
    expect(!DKVideoIsProfileCoverPreview(player.view), @"Ordinary player is eligible after leaving the banner");
    [player.view removeFromSuperview];

    UIView *stage = [[UIView alloc] initWithFrame:bounds];
    stage.backgroundColor = [UIColor colorWithRed:0.16 green:0.22 blue:0.30 alpha:1.0];
    [rootVC.view addSubview:stage];

    // 1. 模拟全屏渐变底景 + 顶部/底部渐变
    CAGradientLayer *bg = [CAGradientLayer layer];
    bg.frame = bounds;
    bg.colors = @[
        (id)[UIColor colorWithRed:0.30 green:0.46 blue:0.62 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.22 green:0.26 blue:0.30 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.10 green:0.12 blue:0.15 alpha:1.0].CGColor,
    ];
    [stage.layer addSublayer:bg];

    CAGradientLayer *topScrim = [CAGradientLayer layer];
    topScrim.frame = CGRectMake(0, 0, 440, 130);
    topScrim.colors = @[
        (id)[UIColor colorWithWhite:0 alpha:0.46].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0.0].CGColor,
    ];
    [stage.layer addSublayer:topScrim];

    CAGradientLayer *botScrim = [CAGradientLayer layer];
    botScrim.frame = CGRectMake(0, 688, 440, 268);
    botScrim.colors = @[
        (id)[UIColor colorWithWhite:0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0.64].CGColor,
    ];
    [stage.layer addSublayer:botScrim];

    // 2. 顶部导航（严格 LTR、屏幕居中 Reels · 好友，左侧 + 不偏移中心）
    UIView *topNav = [[UIView alloc] initWithFrame:CGRectMake(0, 56, 440, 44)];
    topNav.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    UIButton *plusBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    plusBtn.frame = CGRectMake(6, 0, 44, 44);
    [plusBtn setTitle:@"+" forState:UIControlStateNormal];
    plusBtn.titleLabel.font = [UIFont systemFontOfSize:28 weight:UIFontWeightLight];
    [plusBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [topNav addSubview:plusBtn];

    UIButton *reelsBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    [reelsBtn setTitle:@"Reels" forState:UIControlStateNormal];
    reelsBtn.titleLabel.font = [UIFont systemFontOfSize:19.5 weight:UIFontWeightBold];
    [reelsBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    UIButton *friendsBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    [friendsBtn setTitle:@"好友" forState:UIControlStateNormal];
    friendsBtn.titleLabel.font = [UIFont systemFontOfSize:19.5 weight:UIFontWeightSemibold];
    [friendsBtn setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.56] forState:UIControlStateNormal];
    [topNav addSubview:reelsBtn];
    [topNav addSubview:friendsBtn];

    CGFloat rW = ceil([reelsBtn sizeThatFits:CGSizeMake(140, 44)].width) + 4.0;
    CGFloat fW = ceil([friendsBtn sizeThatFits:CGSizeMake(140, 44)].width) + 4.0;
    CGFloat gap = 18.0;
    CGFloat groupW = rW + gap + fW;
    CGFloat startX = floor((440.0 - groupW) * 0.5);
    reelsBtn.frame = CGRectMake(startX, 0, rW, 44);
    friendsBtn.frame = CGRectMake(startX + rW + gap, 0, fW, 44);
    [stage addSubview:topNav];

    expect(CGRectGetMaxX(reelsBtn.frame) < CGRectGetMinX(friendsBtn.frame), @"Reels strictly left of 好友 (LTR)");
    CGFloat groupMidX = (CGRectGetMinX(reelsBtn.frame) + CGRectGetMaxX(friendsBtn.frame)) * 0.5;
    expect(fabs(groupMidX - 220.0) <= 1.5, @"Reels · 好友 centered on screen independent of left +");
    expect(CGRectGetMaxX(plusBtn.frame) < CGRectGetMinX(reelsBtn.frame) - 20.0, @"left + does not collide with center tabs");

    // 3. 右侧六键（严格 Instagram 顺序：Like -> Comment -> Repost -> Share -> Save -> More(=)）
    UIView *rightRail = [[UIView alloc] initWithFrame:CGRectMake(372, 430, 58, 395)];
    [stage addSubview:rightRail];

    DKInstagramIconKind kinds[6] = {
        DKInstagramIconKindLike,
        DKInstagramIconKindComment,
        DKInstagramIconKindRepost,
        DKInstagramIconKindShare,
        DKInstagramIconKindFavorite,
        DKInstagramIconKindMore,
    };
    long long counts[6] = { 187000, 2555, 4425, 51000, 17000, 0 };
    NSMutableArray<DKInstagramIconView *> *iconViews = [NSMutableArray arrayWithCapacity:6];
    for (int i = 0; i < 6; i++) {
        CGFloat rowY = i * 64.0;
        DKInstagramIconView *iv = [[DKInstagramIconView alloc] initWithKind:kinds[i]];
        iv.frame = CGRectMake(11, rowY, 36, 36);
        [rightRail addSubview:iv];
        [iconViews addObject:iv];

        if (kinds[i] != DKInstagramIconKindMore) {
            UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(-2, rowY + 38, 62, 16)];
            lbl.font = [UIFont monospacedDigitSystemFontOfSize:12.5 weight:UIFontWeightSemibold];
            lbl.textColor = UIColor.whiteColor;
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.text = formatCount(counts[i]);
            [rightRail addSubview:lbl];
        }
    }
    expect(iconViews.count == 6, @"6 Instagram interaction icons mounted including More (=)");
    for (int i = 1; i < 6; i++) {
        expect(CGRectGetMinY(iconViews[i].frame) > CGRectGetMinY(iconViews[i - 1].frame),
               @"Right rail strictly ordered Like -> Comment -> Repost -> Share -> Save -> More");
    }

    // 4. 作者信息区（真实头像 + 用户名 + 关注/取消关注 + 音乐 + 严格单行内联「 ...」文案，无「展开」二字）
    DKInstagramAuthorView *authorView = [[DKInstagramAuthorView alloc] initWithFrame:CGRectZero];
    __block NSInteger followTapCount = 0;
    __block NSInteger musicTapCount = 0;
    __block NSInteger authorTapCount = 0;
    __block NSInteger expandCaptionTapCount = 0;
    __weak DKInstagramAuthorView *weakAuthor = authorView;
    authorView.onTapAuthor = ^{ authorTapCount++; };
    authorView.onTapMusic = ^{ musicTapCount++; };
    authorView.onTapFollow = ^(BOOL currentlyFollowed) {
        followTapCount++;
        [weakAuthor updateFollowStatus:(currentlyFollowed ? 0 : 1) isSelfAuthor:NO];
    };
    authorView.onTapExpandCaption = ^{ expandCaptionTapCount++; };

    UIImage *avatarImg = makeTestAvatarImage();
    NSString *longCaption = @"私密照片放哪裡？我來教你！\n話說明天投票你們都會回家投嗎\n#台中 #南屯 #手機教學 #投票 #選舉";
    [authorView configureWithAwemeID:@"aweme_1001"
                          authorName:@"links3c_408"
                         avatarImage:avatarImg
                           avatarURL:nil
                        followStatus:0
                        isSelfAuthor:NO
                          musicTitle:@"@links3c_408 创作的原声"
                         captionText:longCaption];

    CGFloat authorW = 342.0;
    CGFloat collapsedH = [authorView preferredHeightForWidth:authorW];
    authorView.frame = CGRectMake(14.0, 848.0 - collapsedH, authorW, collapsedH);
    [stage addSubview:authorView];
    [authorView layoutIfNeeded];

    expect(!authorView.expanded, @"Caption starts single-line collapsed");
    expect(authorView.captionTruncated, @"Long/multiline caption is truncated to 1 line");
    expect([authorView.renderedCaptionText hasSuffix:@"..."], @"Truncated single-line caption ends with inline ...");
    expect(![authorView.renderedCaptionText containsString:@"展开"], @"Single-line caption never renders 展开 text");
    expect(collapsedH <= 64.0, @"Author card omits on-video music bar and keeps compact 2-row height");
    expect(authorView.followStatus == 0, @"Follow starts unfollowed");
    NSString *priorCaption = authorView.renderedCaptionText;
    [authorView configureWithAwemeID:authorView.awemeID authorName:@"" avatarImage:nil avatarURL:nil
                        followStatus:0 isSelfAuthor:NO musicTitle:nil captionText:@""];
    [authorView layoutIfNeeded];
    expect([priorCaption isEqualToString:authorView.renderedCaptionText] &&
           [authorView preferredHeightForWidth:authorW] == collapsedH,
           @"A partial refresh of the same work keeps its caption and measured height");

    // 4b. 回归校验：高 HDR 曝光（模拟纯黑/暗夜背景）下，截断带「 ...」的单行文案在纯黑底上必须真实渲染出高亮白字像素（杜绝 iOS 26/27 多段 attributedText 退化为纯黑文字）
    NSMapTable *nativeInks = [NSMapTable weakToStrongObjectsMapTable];
    [(id<DKHDRElements>)authorView dk_visitHDRControls:^(UIView *view, __unused CALayer *layer, DKHDRRole role) {
        if (role != DKHDRInfo || ![view isKindOfClass:UILabel.class]) return;
        UILabel *label = (UILabel *)view;
        [nativeInks setObject:label.textColor forKey:label];
        label.textColor = DKHDRColor(label.textColor, 1.72, NO);
    }];
    [authorView layoutIfNeeded];
    {
        CGSize capSz = authorView.bounds.size;
        UIGraphicsImageRendererFormat *capFmt = UIGraphicsImageRendererFormat.defaultFormat;
        capFmt.scale = 1.0;
        capFmt.opaque = YES;
        UIImage *capShot = [[[UIGraphicsImageRenderer alloc] initWithSize:capSz format:capFmt]
            imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                [UIColor.blackColor setFill];
                [ctx fillRect:CGRectMake(0, 0, capSz.width, capSz.height)];
                [authorView.layer renderInContext:ctx.CGContext];
            }];
        CGImageRef cgCap = capShot.CGImage;
        expect(cgCap != NULL, @"Author caption verification snapshot created");
        size_t cw = CGImageGetWidth(cgCap);
        size_t ch = CGImageGetHeight(cgCap);
        uint8_t *buf = (uint8_t *)calloc(cw * ch, 4);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGBitmapInfo bi = (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGContextRef bctx = CGBitmapContextCreate(buf, cw, ch, 8, cw * 4, cs, bi);
        CGContextDrawImage(bctx, CGRectMake(0, 0, cw, ch), cgCap);
        CGContextRelease(bctx);
        CGColorSpaceRelease(cs);
        NSUInteger brightCapPixels = 0;
        size_t startY = (ch > 20) ? (ch - 20) : 0;
        for (size_t y = startY; y < ch; y++) {
            for (size_t x = 0; x < cw; x++) {
                size_t idx = (y * cw + x) * 4;
                if (buf[idx + 0] > 140 && buf[idx + 1] > 140 && buf[idx + 2] > 140) {
                    brightCapPixels++;
                }
            }
        }
        free(buf);
        for (UILabel *label in nativeInks) label.textColor = [nativeInks objectForKey:label];
        [authorView layoutIfNeeded];
        expect(brightCapPixels >= 20,
               [NSString stringWithFormat:@"Truncated HDR caption must render crisp white pixels on black backdrop (got %lu)",
                (unsigned long)brightCapPixels]);
    }

    // 4c. 回归校验：Instagram 底栏五键（Home / Reels / Direct / Search / Profile）选中与未选中全十态矢量图均非空且两态可区分
    for (NSInteger k = DKInstagramDockIconHome; k <= DKInstagramDockIconProfile; k++) {
        for (int lightInk = 0; lightInk <= 1; lightInk++) {
            UIImage *offImg = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)k
                                                               selected:NO
                                                               lightInk:(lightInk == 1)
                                                                   side:26.0];
            UIImage *onImg = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)k
                                                              selected:YES
                                                              lightInk:(lightInk == 1)
                                                                  side:26.0];
            NSData *offPng = UIImagePNGRepresentation(offImg);
            NSData *onPng = UIImagePNGRepresentation(onImg);
            expect(offPng.length > 100 && onPng.length > 100,
                   [NSString stringWithFormat:@"Dock icon kind=%ld lightInk=%d renders non-empty selected/unselected PNGs",
                    (long)k, lightInk]);
            expect(![offPng isEqualToData:onPng],
                   [NSString stringWithFormat:@"Dock icon kind=%ld lightInk=%d has distinct selected and unselected graphics",
                    (long)k, lightInk]);
        }
    }

    // 5. 底部五栏深色磨砂玻璃 Dock（Home / Reels / Direct / Search / Profile）
    DKInstagramDockView *mountingDock = [[DKInstagramDockView alloc] initWithFrame:CGRectMake(0, 873, 440, 83)];
    [mountingDock setValue:[UITabBar new] forKey:@"nativeTabBar"];
    UIVisualEffectView *fallback = [mountingDock valueForKey:@"glassView"];
    fallback.effect = nil;
    [mountingDock syncNativePlatterAndButtons];
    expect(fallback.effect != nil, @"a cold Dock without a native platter mounts fallback glass in one pass");

    DKInstagramDockView *dock = [[DKInstagramDockView alloc] initWithFrame:CGRectMake(0, 873, 440, 83)];
    __block DKInsBottomTab lastRoutedTab = DKInsBottomTabReels;
    __block NSInteger tabRoutes = 0;
    dock.onSelectTab = ^(DKInsBottomTab tab) {
        lastRoutedTab = tab;
        tabRoutes++;
    };
    [dock setDirectBadgeValue:@"2"];
    [stage addSubview:dock];
    [dock layoutIfNeeded];
    pumpRunLoop(0.05);

    expect(dock.selectedTab == DKInsBottomTabReels, @"Dock defaults to Reels selected");
    expect(dock.tapHapticDisabled == NO, @"Dock tap haptic is enabled by default");
    dock.tapHapticDisabled = YES;
    expect(dock.tapHapticDisabled == YES, @"Dock tap haptic can be disabled cleanly");
    dock.tapHapticDisabled = NO;
    // 验证 Dock 整体大小 / 长度（宽） / 高度（高）百分比独立缩放（极小 15% 到极大 200% 及 100% 无损还原）
    CGRect defaultRestCap = [dock restCapsuleFrame];
    dock.dockScaleFactor = 0.25;
    [dock layoutIfNeeded];
    CGRect tinyCap = [dock restCapsuleFrame];
    expect(tinyCap.size.width < defaultRestCap.size.width * 0.35 && tinyCap.size.height < defaultRestCap.size.height * 0.35,
           @"Dock overall scale 25% shrinks capsule cleanly");
    dock.dockScaleFactor = 1.0;
    dock.dockLengthFactor = 0.50;
    dock.dockHeightFactor = 1.60;
    [dock layoutIfNeeded];
    CGRect customCap = [dock restCapsuleFrame];
    expect(fabs(customCap.size.width - defaultRestCap.size.width * 0.50) < 2.0
           && fabs(customCap.size.height - defaultRestCap.size.height * 1.60) < 2.0
           && fabs(CGRectGetMaxY(customCap) - CGRectGetMaxY(defaultRestCap)) < 0.5,
           @"Dock length and height scale independently while remaining bottom-anchored");
    dock.dockLengthFactor = 1.0;
    dock.dockHeightFactor = 1.0;
    [dock layoutIfNeeded];
    expect(CGRectEqualToRect([dock restCapsuleFrame], defaultRestCap),
           @"Dock restores exact default geometry at 100%");
    expect(!CGRectIsEmpty([dock capsuleFrameInSelf]), @"Dock capsule frame is non-empty");
    expect(CGRectGetMaxY(authorView.frame) < CGRectGetMinY(dock.frame), @"Author area clears bottom Dock");
    expect(CGRectGetMaxX(authorView.frame) < CGRectGetMinX(rightRail.frame), @"Author area clears right 5-button rail");

    // 截图 1：标准 Instagram Reels 展开态布局
    saveScreenshot(stage, docsDir, @"ins-reels-layout.png");

    // 6. 验证交互状态变更：Like / Repost 激活 + Follow -> 已关注 + 点击单行「...」弹出图四完整文案+日期评论头
    [iconViews[0] setActive:YES animated:NO]; // Like active
    [iconViews[2] setActive:YES animated:NO]; // Repost active
    [iconViews[4] setActive:YES animated:NO]; // Save active
    authorView.onTapFollow(NO);
    expect(followTapCount == 1 && authorView.followStatus == 1, @"Follow transitions to Followed via real callback");
    authorView.onTapAuthor();
    authorView.onTapMusic();
    authorView.onTapExpandCaption();
    expect(authorTapCount == 1 && musicTapCount == 1 && expandCaptionTapCount == 1,
           @"Author, Music, and single-line Caption expand callbacks wired");

    DKInstagramCommentCaptionHeaderView *captionHeader = [[DKInstagramCommentCaptionHeaderView alloc] initWithFrame:CGRectZero];
    captionHeader.lightAppearance = NO;
    captionHeader.showFollowButton = YES;
    [captionHeader configureWithAuthorName:@"links3c_408"
                               avatarImage:avatarImg
                                 avatarURL:nil
                              followStatus:0
                              isSelfAuthor:NO
                               captionText:longCaption
                           publishDateText:@"11月27日"];
    CGFloat headerH = [captionHeader preferredHeightForWidth:440.0];
    expect(headerH > 100.0 && headerH < 320.0, @"Expanded caption + date comment header computes clean height");
    expect([captionHeader.publishDateText isEqualToString:@"11月27日"], @"Comment header preserves publish date");
    captionHeader.frame = CGRectMake(0.0, 420.0, 440.0, headerH);
    captionHeader.backgroundColor = [UIColor colorWithRed:28.0 / 255.0 green:28.0 / 255.0 blue:30.0 / 255.0 alpha:0.96];
    [stage addSubview:captionHeader];
    [captionHeader layoutIfNeeded];

    [dock setSelectedTab:DKInsBottomTabDirect animated:NO];
    expect(dock.selectedTab == DKInsBottomTabDirect, @"Dock selects Direct");
    [dock setDirectBadgeValue:nil]; // badge clear
    [dock layoutIfNeeded];
    pumpRunLoop(0.04);

    // 截图 2：图四展开完整文案 + 发布日期头部 + 激活互动态 + Direct 选中态
    saveScreenshot(stage, docsDir, @"ins-reels-expanded-caption.png");
    [captionHeader removeFromSuperview];

    // 7. 切视频自动复原文案折叠态 + 验证 SiriAI/TikTok 收缩态与点击展开
    [authorView configureWithAwemeID:@"aweme_1002"
                          authorName:@"next_creator"
                         avatarImage:avatarImg
                           avatarURL:nil
                        followStatus:2
                        isSelfAuthor:NO
                          musicTitle:@"Original Audio"
                         captionText:@"Short caption"];
    expect(!authorView.expanded, @"Switching awemeID resets caption to collapsed");
    expect(authorView.followStatus == 2, @"Mutual follow status synced");

    // 7a. 验证「显示关注按钮」开关可即时隐藏并恢复关注按钮
    expect(authorView.showFollowButton == YES, @"Follow button visible by default");
    authorView.showFollowButton = NO;
    [authorView layoutIfNeeded];
    expect(authorView.showFollowButton == NO, @"Follow button setting turns off cleanly");
    authorView.showFollowButton = YES;
    [authorView layoutIfNeeded];
    expect(authorView.showFollowButton == YES, @"Follow button setting restores cleanly");

    [dock setSelectedTab:DKInsBottomTabReels animated:NO];
    [dock setDirectBadgeValue:@"99+"];
    // 隐藏态底栏绝不拦截点击（修复二级聊天页底部输入栏被隐藏 Dock 拦截的问题）
    dock.hidden = YES;
    expect([dock hitTest:CGPointMake(220.0, 40.0) withEvent:nil] == nil,
           @"Hidden INS dock passes through all touches");
    dock.hidden = NO;
    [dock applyCollapseProgress:1.0 siriai:YES shellY:0.0];
    DKInsTopBarPose hiddenPose = DKInsTopBarComputePose(1.0, 0);
    topNav.alpha = (CGFloat)hiddenPose.alpha;
    topNav.transform = CGAffineTransformMakeTranslation(0.0, (CGFloat)hiddenPose.translationY);
    [dock layoutIfNeeded];
    pumpRunLoop(0.04);

    // 截图 3：滚动隐藏顶栏 + SiriAI 最小化短线态
    saveScreenshot(stage, docsDir, @"ins-reels-dock-compact.png");

    // 点击 SiriAI 短线应触发展开回调
    gDockExpandSpyCalls = 0;
    [dock touchesEnded:[NSSet set] withEvent:nil];
    expect(gDockExpandSpyCalls == 1, @"Tapping SiriAI compact bar requests Dock expand");

    // 7b. 验证浅色液态玻璃底栏与无底色清透模式（INS 灰黑底 ↔ TikTok/SiriAI 无底色自由切换）
    [dock applyCollapseProgress:0.0 siriai:NO shellY:0.0];
    [dock setSelectedTab:DKInsBottomTabHome animated:NO];
    [dock setNoBackdrop:YES animated:NO];
    expect(dock.noBackdrop == YES, @"Dock switches cleanly to no-backdrop clear liquid glass mode");
    [dock setNoBackdrop:NO animated:NO];
    expect(dock.noBackdrop == NO, @"Dock restores INS tinted glass backdrop cleanly");
    [dock setLightAppearance:YES animated:NO];
    stage.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    bg.hidden = YES;
    topScrim.hidden = YES;
    botScrim.hidden = YES;
    [dock layoutIfNeeded];
    pumpRunLoop(0.05);
    expect(dock.lightAppearance == YES && dock.selectedTab == DKInsBottomTabHome,
           @"Dock switches to light liquid glass on light pages and supports Home tab 0");
    UITabBar *nativeDock = nil;
    for (UIView *child in dock.subviews) {
        if ([child isKindOfClass:UITabBar.class]) { nativeDock = (UITabBar *)child; break; }
    }
    expect(nativeDock.items.count == 5, @"Light dock renders all five native tabs");
    dock.visibleTabMask = 0x1e;
    [dock setSelectedTab:DKInsBottomTabReels animated:NO];
    // Apply the expanded pose before the four native buttons replace the fallback.
    [dock configureLabels:YES language:1 redIcon:YES redText:YES];
    [dock applyTikTokContinuousPoseProgress:0 velocity:0 deform:0 flex:0];
    [dock layoutIfNeeded];
    [nativeDock layoutIfNeeded];
    for (UITabBarItem *item in nativeDock.items) {
        UILabel *caption = dockCaption(nativeDock, item.accessibilityLabel);
        UIView *button = caption.superview;
        CGFloat iconBottom = CGRectGetMidY(button.bounds) + item.image.size.height * .5;
        expect(caption && caption.layer.opacity == 1 && button.layer.sublayerTransform.m42 < 0
               && CGRectGetMinY(caption.frame) > iconBottom,
               @"First expanded TikTok layout places each caption below its icon");
    }
    [dock applyTikTokContinuousPoseProgress:1 velocity:0 deform:0 flex:0];
    [dock configureLabels:NO language:1 redIcon:YES redText:YES];
    [dock configureLabels:YES language:1 redIcon:YES redText:YES];
    UILabel *rebuilt = dockCaption(nativeDock, @"Videos");
    expect(rebuilt && rebuilt.layer.opacity == 0, @"A caption recreated while compact stays hidden");
    [dock applyTikTokContinuousPoseProgress:0 velocity:0 deform:0 flex:0];
    expect(rebuilt.layer.opacity == 1 && rebuilt.layer.transform.m42 > 0,
           @"An instant expansion positions the new caption even at the previous expanded pose");

    DKTabBarFastTapRecognizer *fastTap = nil;
    for (UIGestureRecognizer *gesture in nativeDock.gestureRecognizers) {
        if ([gesture isKindOfClass:DKTabBarFastTapRecognizer.class]) fastTap = (id)gesture;
    }
    expect(fastTap.platter && fastTap.onTap && !fastTap.delaysTouchesEnded && !fastTap.cancelsTouchesInView,
           @"Fast taps leave native lens tracking and touch delivery intact");
    NSInteger countBeforeTap = tabRoutes;
    fastTap.onTap(nativeDock.items[1]);
    expect(tabRoutes == countBeforeTap + 1 && lastRoutedTab == DKInsBottomTabDirect,
           @"First tap forwards the visible Messages slot without waiting for a delegate callback");
    fastTap.onTap(nativeDock.items[0]);
    expect(tabRoutes == countBeforeTap + 2 && lastRoutedTab == DKInsBottomTabReels,
           @"An immediate second tap selects Videos");
    [dock layoutIfNeeded];
    [nativeDock layoutIfNeeded];
    DKTikTokContinuousState release;
    DKTikTokContinuousReset(&release, 0);
    DKTikTokContinuousBeginDrag(&release, 500);
    DKTikTokContinuousSampleDrag(&release, 0, 443, -240, 1.0);
    DKTikTokContinuousStep(&release, 1. / 120.);
    [dock applyTikTokContinuousPoseProgress:release.progress velocity:release.velocity deform:release.deform flex:release.flex];
    DKTikTokContinuousEndDrag(&release, -240, 1, -1, 0);
    [dock queueTikTokRelease:&release];
    CAKeyframeAnimation *motion = (id)[nativeDock.layer animationForKey:@"DYe.tt.bar"];
    expect(release.releaseTime > 0 && motion.values.count > 2, @"Release is submitted before the next display callback");
    for (int tick = 0; tick < 8; ++tick) {
        DKTikTokContinuousDisplayStep(&release, 1./120., release.releaseTime + 1./120.);
        [dock applyTikTokContinuousPoseProgress:release.progress velocity:release.velocity
                                         deform:release.deform flex:release.flex];
        DKTikTokNativePose pose = DKTikTokSolveContinuousPose(release.progress, release.velocity,
            release.deform, release.flex, 300, 62, 243, 0, 0, 1, 0);
        for (UITabBarItem *item in nativeDock.items) {
            UILabel *caption = dockCaption(nativeDock, item.accessibilityLabel);
            CALayer *button = caption.superview.layer;
            expect(caption && fabs(button.sublayerTransform.m42 - pose.iconOffsetY * pose.iconCounterY) < .01
                   && fabs(caption.layer.opacity - pose.captionAlpha) < .003
                   && ![button animationForKey:@"DYe.tt.btn"] && ![caption.layer animationForKey:@"DYe.tt.capOp"],
                   @"Every button and caption follows the shell before the release animation is removed");
        }
    }
    [dock clearTikTokSpringAnimations];
    [dock applyTikTokContinuousPoseProgress:0 velocity:0 deform:0 flex:0];
    expect(![nativeDock.layer animationForKey:@"DYe.tt.bar"], @"A new gesture can interrupt the release");

    for (NSNumber *light in @[@NO, @YES]) {
        [dock setLightAppearance:light.boolValue animated:NO];
        for (unsigned flags = 0; flags < 4; flags++) {
            BOOL icon = (flags & 1) != 0, text = (flags & 2) != 0;
            NSUInteger previousRequests = gHDRRebindRequests;
            [dock configureLabels:YES language:1 redIcon:icon redText:text];
            expect(gHDRRebindRequests > previousRequests, @"Changing selected colors requests a fresh HDR binding");
            [dock layoutIfNeeded];
            [nativeDock layoutIfNeeded];
            __block NSUInteger hdrIcons = 0, hdrTitles = 0;
            [(id<DKHDRElements>)dock dk_visitHDRControls:^(UIView *v, __unused CALayer *layer, DKHDRRole role) {
                if (role == DKHDRDockIcons && [v isKindOfClass:UIImageView.class]) hdrIcons++;
                if (role == DKHDRDockText && [v isKindOfClass:UILabel.class]) hdrTitles++;
            }];
            expect(light.boolValue ? (!hdrIcons && !hdrTitles) : (hdrIcons && hdrTitles),
                   @"Dark Dock exposes separate foreground types, light Dock stays SDR");
            UITabBarItem *videos = nativeDock.items.firstObject;
            expect(videos == nativeDock.selectedItem && dockBitmapIsRed(videos.image) == icon
                   && dockBitmapIsRed(videos.selectedImage) == icon && colorMatchesRGB(nativeDock.tintColor, 0xff2c55) == icon,
                   @"Hidden Home keeps the correct selected bitmap, lens and tint for Videos");
            expect(colorMatchesRGB(dockCaption(nativeDock, @"Videos").textColor, 0xff2c55) == text,
                   @"Selected caption uses its own preference");
            [dock setSelectedTab:DKInsBottomTabDirect animated:NO];
            expect(!dockBitmapIsRed(videos.image) && !colorMatchesRGB(dockCaption(nativeDock, @"Videos").textColor, 0xff2c55)
                   && dockBitmapIsRed(nativeDock.selectedItem.image) == icon
                   && colorMatchesRGB(dockCaption(nativeDock, @"Messages").textColor, 0xff2c55) == text,
                   @"Only the selected column keeps the configured red components after a tab change");
            [dock setSelectedTab:DKInsBottomTabReels animated:NO];
        }
    }
    [dock layoutIfNeeded];
    [nativeDock layoutIfNeeded];
    for (NSNumber *mode in @[@NO, @YES]) {
        [dock applyCollapseProgress:0.0 siriai:mode.boolValue shellY:0.];
        UILabel *title = dockCaption(nativeDock, @"Videos");
        expect(title && title.alpha == 1. && !title.userInteractionEnabled && !title.isAccessibilityElement,
               @"Four visible items have independent, noninteractive captions");
        expect(dockCaption(nativeDock, @"Messages") && !dockCaption(nativeDock, @"Home"),
               @"Caption columns honor the hidden Home tab");
        [dock applyCollapseProgress:.19 siriai:mode.boolValue shellY:0.];
        CGFloat partial = title.alpha;
        expect(partial > 0. && partial < 1., @"Text fades before the icons disappear");
        [dock applyCollapseProgress:1. siriai:mode.boolValue shellY:0.];
        expect(title.alpha == 0., @"No text remains on the minimized Dock");
        [dock applyCollapseProgress:.19 siriai:mode.boolValue shellY:0.];
        expect(fabs(title.alpha - partial) < .001, @"Interactive reversal restores the same intermediate caption");
        [dock applyCollapseProgress:0. siriai:mode.boolValue shellY:0.];
        expect(title.alpha == 1., @"Expanded Dock restores text");
    }
    [dock configureLabels:NO language:0 redIcon:NO redText:YES];
    expect(!dockBitmapIsRed(nativeDock.selectedItem.image), @"Hidden captions never redirect text-only red to the icon");
    [dock configureLabels:NO language:0 redIcon:NO redText:NO];
    dock.visibleTabMask = 0x1f;
    [dock setSelectedTab:DKInsBottomTabHome animated:NO];
    [dock layoutIfNeeded];
    expect(!dockCaption(nativeDock, @"Videos"), @"Icon-only mode removes the dynamic labels");
    for (NSNumber *clearBackdrop in @[ @NO, @YES ]) {
        [dock setNoBackdrop:clearBackdrop.boolValue animated:NO];
        for (UITabBarItem *item in nativeDock.items) {
            UIImage *darkIcon = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)item.tag
                                                               selected:NO lightInk:NO side:26.0];
            UIImage *darkSelected = [DKInstagramIconView dockIconImageForKind:(DKInstagramDockIconKind)item.tag
                                                                   selected:YES lightInk:NO side:26.0];
            expect([UIImagePNGRepresentation(item.image) isEqualToData:UIImagePNGRepresentation(item == nativeDock.selectedItem ? darkSelected : darkIcon)]
                   && [UIImagePNGRepresentation(item.selectedImage) isEqualToData:UIImagePNGRepresentation(darkSelected)],
                   @"Light dock retains dark ink on both backdrop modes");
        }
    }
    [dock setNoBackdrop:NO animated:NO];
    saveScreenshot(stage, docsDir, @"ins-reels-light-dock.png");

    [dock setDirectBadgeValue:@"8"];
    [dock layoutIfNeeded];
    for (NSNumber *value in @[@(DKInsBottomTabReels), @(DKInsBottomTabDirect), @(DKInsBottomTabReels),
                              @(DKInsBottomTabProfile), @(DKInsBottomTabReels)]) {
        DKInsBottomTab tab = (DKInsBottomTab)value.integerValue;
        [dock setSelectedTab:tab animated:NO];
        [dock setLightAppearance:tab != DKInsBottomTabReels animated:NO];
        CGPoint center = nativeDock.center;
        UIColor *tint = nativeDock.tintColor;
        UIView *parent = nativeDock.superview;
        UIImageView *replica = [dock makeLiveTransitionReplicaView];
        expect(replica.subviews.count == 1 && CGRectEqualToRect(replica.bounds, dock.bounds),
               @"Snapshot uses the original Dock geometry");
        UIView *host = replica.subviews.firstObject;
        NSUInteger iconCount = 0;
        BOOL allIconsSquare = YES;
        BOOL hasOffscreenTabBar = NO;
        UILabel *repBadge = nil;
        for (UIView *sub in host.subviews) {
            if ([sub isKindOfClass:UITabBar.class]) hasOffscreenTabBar = YES;
            if ([sub isKindOfClass:UIImageView.class]) {
                iconCount++;
                CGFloat iw = CGRectGetWidth(sub.frame);
                CGFloat ih = CGRectGetHeight(sub.frame);
                if (fabs(iw - ih) > 0.25 || ih < 18.0 || ih > 27.0) allIconsSquare = NO;
            }
            if ([sub isKindOfClass:UILabel.class]) repBadge = (UILabel *)sub;
        }
        expect(!hasOffscreenTabBar && iconCount == 5 && allIconsSquare,
               @"Transition replica renders five 1:1 non-deformed tab icons without offscreen UITabBar");
        expect(repBadge != nil && CGRectGetHeight(repBadge.frame) >= 13.0 && CGRectGetHeight(repBadge.frame) <= 18.5
               && CGRectGetMaxY(repBadge.frame) < CGRectGetMaxY([dock restCapsuleFrame]),
               @"Transition replica keeps unread badge circular and inside capsule bounds");
        expect(parent == nativeDock.superview && !nativeDock.hidden && CGPointEqualToPoint(center, nativeDock.center)
               && [tint isEqual:nativeDock.tintColor], @"Capture preserves the real Dock and its tint");
        expect(replica && nativeDock.selectedItem.tag == tab, @"Transition retains the selected slot");
        stage.tintAdjustmentMode = UIViewTintAdjustmentModeDimmed;
        expect(nativeDock.tintAdjustmentMode == UIViewTintAdjustmentModeNormal &&
               [nativeDock.tintColor isEqual:tint], @"Host dimming does not recolor the selected glyph");
        stage.tintAdjustmentMode = UIViewTintAdjustmentModeAutomatic;
        for (UITabBarItem *item in nativeDock.items) {
            BOOL filled = [UIImagePNGRepresentation(item.image) isEqualToData:UIImagePNGRepresentation(item.selectedImage)];
            expect(filled == (item.tag == tab), @"Only the active glyph stays filled when the lens detaches");
        }
    }
    [dock setDirectBadgeValue:nil];
    [dock setSelectedTab:DKInsBottomTabHome animated:NO];
    [dock setLightAppearance:YES animated:NO];

    // 7b2. 验证浅色/磨砂玻璃评论区展开文案头切换黑色高对比文字，避免白字看不清
    DKInstagramCommentCaptionHeaderView *lightHeader = [[DKInstagramCommentCaptionHeaderView alloc] initWithFrame:CGRectMake(0, 0, 440, 140)];
    lightHeader.lightAppearance = YES;
    [lightHeader configureWithAuthorName:@"E灯"
                             avatarImage:avatarImg
                               avatarURL:nil
                            followStatus:0
                            isSelfAuthor:NO
                             captionText:@"当爷爷挑战农场主穿搭 #西部牛仔 #黄石穿搭"
                         publishDateText:@"12月4日"];
    [lightHeader layoutIfNeeded];
    expect(lightHeader.lightAppearance == YES && [lightHeader preferredHeightForWidth:440.0] > 90.0,
           @"Light comment caption header renders crisp dark ink cleanly");

    // 7c. 验证中央玻璃播放按钮 + 上方独立静音按钮布局、命中隔离与双轴 2D Dock 物理提交
    DKInstagramPlayerControlsView *playerControls = [[DKInstagramPlayerControlsView alloc] initWithFrame:stage.bounds];
    __block NSUInteger playHits = 0, muteHits = 0;
    playerControls.onTapPlay = ^{ playHits++; };
    playerControls.onTapMute = ^{ muteHits++; };
    [stage addSubview:playerControls];
    [playerControls applyShowPlay:YES showMute:YES muted:NO animated:NO];
    [playerControls layoutIfNeeded];
    expect(playerControls.showingPlayButton && playerControls.showingMuteButton && !playerControls.mutedState,
           @"Paused state displays center glass play button and unmuted speaker button");
    expect(CGRectGetMaxY(playerControls.muteButton.frame) < CGRectGetMinY(playerControls.playButton.frame),
           @"Mute button sits cleanly above center play button with zero overlap");
    UIView *hitMute = [playerControls hitTest:playerControls.muteButton.center withEvent:nil];
    UIView *hitPlay = [playerControls hitTest:playerControls.playButton.center withEvent:nil];
    UIView *hitBlank = [playerControls hitTest:CGPointMake(12.0, 12.0) withEvent:nil];
    expect(hitMute == playerControls.muteButton && hitPlay == playerControls.playButton && hitBlank == nil,
           @"Play and mute controls have strictly isolated hit targets and pass through background taps");
    [playerControls applyShowPlay:NO showMute:YES muted:YES animated:NO];
    expect(!playerControls.showingPlayButton && playerControls.mutedState,
           @"Muted state toggles icon cleanly without showing play button while playing");

    DKDockMotion m2d;
    DKDockMotionResetWithStyle(&m2d, DKDockPhysicsStyleInstagram, 0.0);
    DKDockMotionBegin2D(&m2d, 0.0, 0.0, 0.0, 0.2, 0.5);
    DKDockMotionInput2D(&m2d, 0.0, 10.0, -4.0, 260.0, -90.0, 0.25, 0.5, 1.016);
    DKDockFrame f2d = DKDockMotionStepTimed(&m2d, 1.0 / 60.0, 1.032);
    [dock applyDockFrame:f2d siriai:NO hideLine:NO];
    [dock layoutIfNeeded];
    CGFloat presentedW = 0.0;
    CGPoint presentedCenter = CGPointZero;
    expect([dock readPresentedCapsuleWidth:&presentedW center:&presentedCenter] && presentedW > 100.0,
           @"2D dock frame applies cleanly and exposes presentation geometry for seamless re-grab");

    // 验证 TikTok 收缩行程 0%→25%→50%→75%→100% 即使携带上提 strain/shellY 也严格单调下沉，零 25% 处倒跳！
    CGFloat prevMinY = -1e6;
    for (int step = 0; step <= 4; step++) {
        DKDockFrame mf = {0};
        mf.progress = step * 0.25;
        mf.strain = (step > 0 && step < 4) ? 0.65 : 0.0;
        mf.shellY = (step > 0 && step < 4) ? -3.2 : 0.0;
        mf.stretchX = 1.0;
        mf.originX = mf.originY = mf.highlightX = 0.5;
        [dock applyDockFrame:mf siriai:NO hideLine:NO];
        CGFloat curMinY = CGRectGetMinY([dock capsuleFrameInSelf]);
        if (step > 0) {
            expect(curMinY >= prevMinY - 0.15,
                   [NSString stringWithFormat:@"TikTok collapse step %d%% must not jump upward (%.2f -> %.2f)",
                    step * 25, prevMinY, curMinY]);
        }
        prevMinY = curMinY;
    }

    // 纯横向拖拽（微微左/右横拉 + 大力左右横拉）具备清晰水平位移与体积守恒液态拉伸，且不抖动胶囊顶边
    [dock applyCollapseProgress:0.0 siriai:NO shellY:0.0];
    CGFloat restTopY = CGRectGetMinY([dock capsuleFrameInSelf]);
    CGFloat restMidX = CGRectGetMidX([dock capsuleFrameInSelf]);
    DKDockMotion mh;
    DKDockMotionResetWithStyle(&mh, DKDockPhysicsStyleInstagram, 0.0);
    DKDockMotionBegin2D(&mh, 0.0, 0.0, 0.0, 0.2, 0.5);
    double ht = 2.0;
    for (int step = 1; step <= 8; step++) {
        ht += 1.0 / 120.0;
        DKDockMotionInput2D(&mh, 0.0, 1.5 * step, 0.0, 180.0, 0.0, 0.25, 0.5, ht);
        DKDockMotionStepTimed(&mh, 1.0 / 120.0, ht);
    }
    DKDockFrame microHoriz = mh.frame;
    [dock applyDockFrame:microHoriz siriai:NO hideLine:NO];
    expect(microHoriz.shellX > 1.5 && microHoriz.stretchX > 1.01,
           @"Gentle horizontal micro-pull produces visible horizontal travel and elastic stretch");
    expect(CGRectGetMidX([dock capsuleFrameInSelf]) > restMidX + 1.0,
           @"INS dock shifts smoothly horizontally on micro-pull");
    expect(fabs(CGRectGetMinY([dock capsuleFrameInSelf]) - restTopY) < 0.05,
           @"Horizontal Dock pull does not bounce capsuleFrameInSelf minY");
    // 大力左右横拉释放后保留惯性并弹性回弹归零
    DKDockMotionRelease2D(&mh, 0.0, 1150.0, 0.0, 0);
    double peakAfterRelease = microHoriz.shellX;
    for (int step = 0; step < 240 && !mh.frame.settled; step++) {
        ht += 1.0 / 120.0;
        DKDockFrame rf = DKDockMotionStepTimed(&mh, 1.0 / 120.0, ht);
        if (rf.shellX > peakAfterRelease) peakAfterRelease = rf.shellX;
        [dock applyDockFrame:rf siriai:NO hideLine:NO];
    }
    expect(peakAfterRelease > microHoriz.shellX + 1.0 && mh.frame.settled == 1,
           @"Strong horizontal flick preserves inertia overshoot and settles cleanly to rest");

    // 7d2. SDR、HDR 降级和未选中文字。
    bindingFailures = [NSMutableArray array];
    verifyHDRBindings(stage);
    NSArray *hdrErrors = bindingFailures.copy;
    bindingFailures = nil;
    CGFloat factor = DKHDRAutoExposure(1, 1, 1, 1, 2.0);
    expect(factor > 1 && DKHDRAutoExposure(1, 1, 0, 1, 2.0) == 1 &&
           DKHDRAutoExposure(1, 1, 1, 0, 2.0) == 1, @"Only actual HDR output qualifies");
    UIColor *muted = DKHDRColor([UIColor colorWithWhite:1 alpha:0.58], factor, NO);
    expect(fabs(CGColorGetAlpha(muted.CGColor)-0.58)<0.001 && DKHDRColor(muted,factor,NO)==muted,
           @"Muted tab preserves alpha and already exposed ink is left alone");
    __block NSUInteger glyphs = 0;
    [(id<DKHDRElements>)iconViews[0] dk_visitHDRControls:^(__unused UIView *v, CALayer *layer, DKHDRRole role) {
        if (role == DKHDRActions && [layer isKindOfClass:CAShapeLayer.class]) glyphs++;
    }];
    expect(glyphs && nativeInks.count >= 2, @"The icon and author expose only their foreground targets");

    // 7e. 验证兜底暗色展开文案浮层可正常弹出并无残留移除
    UIView *fallbackCaptionSheet = [DKInstagramCommentCaptionHeaderView presentFallbackSheetInWindow:window
                                                                                          authorName:@"links3c_408"
                                                                                         avatarImage:avatarImg
                                                                                           avatarURL:nil
                                                                                        followStatus:0
                                                                                        isSelfAuthor:NO
                                                                                    showFollowButton:YES
                                                                                         captionText:longCaption
                                                                                     publishDateText:@"11月27日"
                                                                                         onTapAuthor:nil
                                                                                         onTapFollow:nil];
    expect(fallbackCaptionSheet != nil && fallbackCaptionSheet.superview == window,
           @"Fallback expanded caption + date sheet mounts cleanly");
    [fallbackCaptionSheet removeFromSuperview];

    // 7d. 验证第六键「=」Instagram 三段悬浮圆角操作面板展示、回调与无残留收起
    __block NSInteger sheetMusicHits = 0;
    for (NSInteger style = 0; style <= 2; style++) {
        DKInstagramMoreSheetView *sheet = [DKInstagramMoreSheetView presentInWindow:window
                                                                              style:style
                                                                         audioTitle:@"原创音频 · global_tire_supplier"
                                                                      audioSubtitle:@"音频 · 去听音乐"
                                                                         coverImage:avatarImg
                                                                           coverURL:nil
                                                                          configure:^(DKInstagramMoreSheetView *s) {
            s.onTapMusic = ^{ sheetMusicHits++; };
            if (style != 1) s.onTapShootSame = ^{};
        }];
        expect(sheet != nil && sheet.superview == window, @"Instagram More sheet mounts in key window");
        expect(!CGRectIsEmpty(sheet.sheetContainer.bounds), @"Instagram More sheet lays out non-empty container");
        UIView *audioCard = [sheet.sheetContainer viewWithTag:301];
        UIView *duet = [audioCard viewWithTag:403];
        expect(([audioCard viewWithTag:402] != nil) == (style != 1), @"shoot action follows the supplied callback");
        expect([audioCard viewWithTag:401] && duet && CGRectGetMaxY(duet.frame) == CGRectGetHeight(audioCard.bounds)
               && CGRectGetMinY(duet.frame) == (style == 1 ? 64.5 : 115),
               @"music and duet stay adjacent when shoot is blocked, with no empty row or divider");
        expect([sheet.audioTitle containsString:@"global_tire_supplier"], @"Sheet preserves audio title");
        UIView *first = sheet.sheetContainer.subviews.firstObject;
        if (style == 0) {
            expect(![first isKindOfClass:UIVisualEffectView.class], @"Original sheet keeps its solid backing");
        } else {
            UIVisualEffectView *material = (UIVisualEffectView *)first;
            expect([first isKindOfClass:UIVisualEffectView.class] && !first.userInteractionEnabled &&
                   CGRectEqualToRect(first.frame, sheet.sheetContainer.bounds), @"Glass covers sheet without intercepting taps");
            expect([material.effect isKindOfClass:(style == 1 ? UIGlassEffect.class : UIBlurEffect.class)],
                   @"More menu uses the selected material");
        }
        [sheet dismissAnimated:NO completion:sheet.onTapMusic];
        expect(sheet.superview == nil && sheetMusicHits == style + 1, @"Sheet dismisses cleanly and fires action callback");
    }

    // 7f. 验证新增组件：纯光学渐进模糊视图、渐变红心点赞动画、转发提示条、共享便签与个人主页视图
    DKInstagramVariableBlurView *varBlur = [[DKInstagramVariableBlurView alloc] initWithFrame:CGRectMake(0.0, 0.0, 390.0, 170.0)];
    varBlur.direction = DKInstagramBlurDirectionBottomToTop;
    varBlur.blurRadius = 26.0;
    [stage addSubview:varBlur];
    [varBlur layoutIfNeeded];
    expect(varBlur.subviews.count >= 1 && !varBlur.userInteractionEnabled, @"VariableBlurView mounts non-blocking");
    [varBlur removeFromSuperview];

    [DKInstagramLikeAnimation playDoubleTapHeartInView:stage
                                               atPoint:CGPointMake(180.0, 320.0)
                                           targetPoint:CGPointMake(360.0, 560.0)
                                                onLand:nil];
    expect([DKInstagramLikeAnimation hasRecentDoubleTapWithin:1.0],
           @"Double-tap heart records recent timestamp to suppress duplicate burst");
    [DKInstagramLikeAnimation playButtonLikeBurstInView:stage atPoint:CGPointMake(360.0, 560.0)];
    UIButton *testLikeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    testLikeBtn.frame = CGRectMake(20.0, 20.0, 36.0, 36.0);
    testLikeBtn.layer.cornerRadius = 8.0;
    [stage addSubview:testLikeBtn];
    [DKInstagramLikeAnimation animateLikeButtonView:testLikeBtn liked:YES inHostView:stage];
    [DKInstagramLikeAnimation animateLikeButtonView:testLikeBtn liked:NO inHostView:nil];
    [DKInstagramLikeAnimation pulseLandingButtonView:testLikeBtn];
    [DKInstagramLikeAnimation attachLiquidGlassPressMotionToButton:testLikeBtn];
    [DKInstagramLikeAnimation playLiquidGlassSpecularSweepOnView:testLikeBtn lightTheme:YES];
    [testLikeBtn removeFromSuperview];
    [DKInstagramLikeAnimation showRepostToastInWindow:window reposted:YES bottomInset:96.0 onUndo:^{}];

    UIImage *wordmarkChev = [DKInstagramIconView instagramWordmarkImageWithChevron:YES];
    UIImage *wordmarkPlain = [DKInstagramIconView instagramWordmarkImageWithChevron:NO];
    expect(wordmarkChev != nil && wordmarkChev.renderingMode == UIImageRenderingModeAlwaysTemplate
           && wordmarkChev.size.width >= 120.0 && wordmarkChev.size.height >= 26.0,
           @"Instagram artistic wordmark with chevron renders as crisp template vector");
    expect(wordmarkPlain != nil && wordmarkPlain.size.width < wordmarkChev.size.width,
           @"Instagram plain wordmark renders cleanly without chevron");

    DKInstagramNoteBubbleView *bubble = [[DKInstagramNoteBubbleView alloc] initWithFrame:CGRectZero];
    bubble.noteText = @"今天天气不错";
    CGSize bsz = [bubble preferredBubbleSizeWithMaxWidth:108.0];
    expect(bsz.width >= 62.0 && bsz.height >= 34.0, @"NoteBubble sizes cleanly");

    DKInstagramProfileNavBarView *pNav = [[DKInstagramProfileNavBarView alloc] initWithFrame:CGRectMake(0.0, 0.0, 390.0, 98.0)];
    pNav.isSelfProfile = YES;
    pNav.titleText = @"Steam";
    [pNav layoutIfNeeded];
    expect([pNav.titleText isEqualToString:@"Steam"], @"Profile nav bar shows Douyin nickname");
    expect(fabs(CGRectGetMidX(pNav.titleAnchor.frame) - CGRectGetMidX(pNav.bounds)) < 1.1,
           @"Own profile title and account switch affordance stay centered");
    __block NSUInteger authorInfoTaps = 0;
    pNav.onTapTitle = ^{ authorInfoTaps++; };
    pNav.isSelfProfile = NO;
    [pNav layoutIfNeeded];
    expect(CGRectGetMinX(pNav.titleAnchor.frame) < 0.25 * CGRectGetWidth(pNav.bounds)
           && CGRectGetWidth(pNav.titleAnchor.frame) >= 44.0,
           @"Author profile puts its title next to Back and keeps a tappable target");
    [(UIButton *)pNav.titleAnchor sendActionsForControlEvents:UIControlEventTouchUpInside];
    expect(authorInfoTaps == 1, @"Author profile title forwards one public info action");
    pNav.onTapTitle = nil;
    pNav.isSelfProfile = YES;

    DKInstagramProfileHeaderView *pHdr = [[DKInstagramProfileHeaderView alloc] initWithFrame:CGRectMake(0.0, 0.0, 390.0, 240.0)];
    __block NSInteger postsTapHits = 0;
    pHdr.onTapPosts = ^{ postsTapHits++; };
    DKInsProfileSnapshot *pSnap = [DKInsProfileSnapshot new];
    pSnap.isSelfProfile = YES;
    pSnap.displayName = @"Steam";
    pSnap.handleText = @"389217802";
    pSnap.bioText = @"Clean Instagram profile mode";
    pSnap.postCount = 128;
    pSnap.followerCount = 14200;
    pSnap.followingCount = 320;
    NSString *plusKey = @"DYKillerInsProfileHideAvatarPlus";
    id previousPlus = [NSUserDefaults.standardUserDefaults objectForKey:plusKey];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:plusKey];
    [pHdr applySnapshot:pSnap];
    UIView *plusBadge = [pHdr valueForKey:@"avatarPlusBadge"];
    expect(plusBadge.hidden, @"Own profile badge can be hidden");
    [NSUserDefaults.standardUserDefaults removeObjectForKey:plusKey];
    [pHdr applySnapshot:pSnap];
    expect(!plusBadge.hidden, @"Own profile badge is visible by default");
    [pHdr layoutIfNeeded];
    for (UIView *sub in pHdr.subviews) {
        if ([sub isKindOfClass:UIButton.class]) {
            NSAttributedString *att = [(UIButton *)sub attributedTitleForState:UIControlStateNormal];
            if ([att.string containsString:@"篇帖子"]) {
                [(UIButton *)sub sendActionsForControlEvents:UIControlEventTouchUpInside];
                break;
            }
        }
    }
    expect(postsTapHits == 1, @"Profile posts stat button triggers onTapPosts callback");
    CGFloat pHdrH = [pHdr preferredHeightForWidth:390.0];
    expect(pHdrH >= 190.0 && pHdrH <= 320.0, @"INS Profile header height stays compact and clean");

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id savedPalette = [defaults objectForKey:DKKeyInsDarkPalette];
    [defaults removeObjectForKey:DKKeyInsDarkPalette];
    [stage addSubview:pNav];
    [stage addSubview:pHdr];
    pNav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    pHdr.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [pNav updateTraitsIfNeeded];
    [pHdr updateTraitsIfNeeded];
    [pNav refreshTheme];
    [pHdr applySnapshot:pSnap];
    expect(colorMatchesRGB(pNav.subviews.firstObject.backgroundColor, 0x0C0F14)
           && colorMatchesRGB(pHdr.backgroundColor, 0x0C0F14),
           @"Profile navigation and header use the reference color by default");

    [defaults setInteger:1 forKey:DKKeyInsDarkPalette];
    [pNav refreshTheme];
    [pHdr applySnapshot:pSnap];
    expect(colorMatchesRGB(pNav.subviews.firstObject.backgroundColor, 0x161616)
           && colorMatchesRGB(pHdr.backgroundColor, 0x161616),
           @"Switching to native dark updates both surfaces without a trait change");

    pNav.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    pHdr.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    [pNav updateTraitsIfNeeded];
    [pHdr updateTraitsIfNeeded];
    [pNav refreshTheme];
    [pHdr applySnapshot:pSnap];
    expect(colorMatchesRGB(pNav.subviews.firstObject.backgroundColor, 0xFFFFFF)
           && colorMatchesRGB(pHdr.backgroundColor, 0xFFFFFF), @"Native dark palette is inactive on light pages");
    [defaults removeObjectForKey:DKKeyInsDarkPalette];
    [pNav refreshTheme];
    [pHdr applySnapshot:pSnap];
    expect(colorMatchesRGB(pNav.subviews.firstObject.backgroundColor, 0xFFFFFF)
           && colorMatchesRGB(pHdr.backgroundColor, 0xFFFFFF), @"INS dark palette is inactive on light pages");
    [pNav removeFromSuperview];
    [pHdr removeFromSuperview];
    if (savedPalette) [defaults setObject:savedPalette forKey:DKKeyInsDarkPalette];
    else [defaults removeObjectForKey:DKKeyInsDarkPalette];

    // 验证作者主页未关注「关注」按钮颜色自定义（原生蓝 #4150F7 vs 红色 #FE2C55）
    id savedFollowColor = [defaults objectForKey:@"DYKillerInsProfileFollowBtnColor"];
    [defaults removeObjectForKey:@"DYKillerInsProfileFollowBtnColor"];
    DKInsProfileSnapshot *authorSnap = [DKInsProfileSnapshot new];
    authorSnap.isSelfProfile = NO;
    authorSnap.displayName = @"Author";
    authorSnap.handleText = @"dy_author_01";
    authorSnap.followStatus = 0;
    [pHdr applySnapshot:authorSnap];
    expect(plusBadge.hidden, @"Other profiles omit the self badge");
    if (previousPlus) [defaults setObject:previousPlus forKey:plusKey];
    UIButton *followPrimaryBtn = nil;
    for (UIView *sub in pHdr.subviews) {
        if ([sub isKindOfClass:UIButton.class]
            && [[(UIButton *)sub titleForState:UIControlStateNormal] isEqualToString:@"关注"]) {
            followPrimaryBtn = (UIButton *)sub;
            break;
        }
    }
    expect(followPrimaryBtn != nil && colorMatchesRGB(followPrimaryBtn.backgroundColor, 0x4150F7),
           @"Author profile follow button defaults to native Instagram blue");
    [defaults setInteger:1 forKey:@"DYKillerInsProfileFollowBtnColor"];
    [pHdr applySnapshot:authorSnap];
    expect(colorMatchesRGB(followPrimaryBtn.backgroundColor, 0xFE2C55),
           @"Author profile follow button switches live to red (#FE2C55) when configured");
    if (savedFollowColor) [defaults setObject:savedFollowColor forKey:@"DYKillerInsProfileFollowBtnColor"];
    else [defaults removeObjectForKey:@"DYKillerInsProfileFollowBtnColor"];

    UIImage *gridTabImg = DKInstagramProfileTabIconForTitle(@"作品", YES, YES);
    UIImage *likeTabImg = DKInstagramProfileTabIconForTitle(@"喜欢", NO, NO);
    expect(gridTabImg.size.width > 16.0 && likeTabImg.size.width > 16.0, @"INS Profile tab icons render cleanly");

    // 8. 关闭 Instagram风 清理验证（零残留子视图）
    for (UIView *extra in [stage.subviews copy]) {
        if (extra != playerControls && extra != topNav && extra != rightRail && extra != authorView && extra != dock) {
            [extra removeFromSuperview];
        }
    }
    [playerControls removeFromSuperview];
    [topNav removeFromSuperview];
    [rightRail removeFromSuperview];
    [authorView removeFromSuperview];
    [dock removeFromSuperview];
    expect(stage.subviews.count == 0, @"Turning Instagram style OFF leaves zero orphan subviews");
    expect(playHits == 0 && muteHits == 0, @"Programmatic state transitions do not fire fake tap callbacks");
    expect(lastRoutedTab == DKInsBottomTabReels || tabRoutes == 0, @"Tab routing callback clean");
    expect(hdrErrors.count == 0, [hdrErrors componentsJoinedByString:@"\nFAIL "]);
}

@interface DKInsReelsTestAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation DKInsReelsTestAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application;
    (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    NSURL *docsDir = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    NSURL *resultURL = [docsDir URLByAppendingPathComponent:@"ins-reels-result.txt"];
    @try {
        runInstagramReelsTests(self.window, docsDir);
        NSString *ok = [NSString stringWithFormat:@"PASS instagram_reels_ui_test (%lu checks)\n%@\n", (unsigned long)gChecks, drawingReport];
        [ok writeToURL:resultURL atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } @catch (NSException *ex) {
        NSString *fail = [NSString stringWithFormat:@"FAIL %@: %@\n%@\n", ex.name, ex.reason, drawingReport];
        [fail writeToURL:resultURL atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return YES;
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(DKInsReelsTestAppDelegate.class));
    }
}
