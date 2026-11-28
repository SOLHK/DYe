//
//  DKTabBarIcons.m
//  DYKiller
//

#import "DKTabBarIcons.h"
#import "DKTabBarIconDraw.h"
#import "DKKeys.h"

static BOOL DKTabBarGlyphForTabID(NSString *tabID, DKTabBarGlyph *glyph) {
    static NSDictionary<NSString *, NSNumber *> *glyphs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        glyphs = @{ @"homepage_home": @(DKTabBarGlyphHome), @"homepage_mall": @(DKTabBarGlyphMall),
                    @"homepage_familiar": @(DKTabBarGlyphFriends), @"homepage_notification": @(DKTabBarGlyphMessage),
                    @"homepage_profile": @(DKTabBarGlyphMe) };
    });
    NSNumber *value = tabID ? glyphs[tabID] : nil;
    if (!value) return NO;
    if (glyph) *glyph = (DKTabBarGlyph)value.integerValue;
    return YES;
}

BOOL DKTabBarHasIcon(NSString *tabID) {
    return DKTabBarGlyphForTabID(tabID, NULL);
}

NSArray<NSString *> *DKTabBarIconStyleOptions(NSString *tabID) {
    if (!tabID.length) return nil;
    static NSDictionary<NSString *, NSArray<NSString *> *> *options;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        options = @{
            @"homepage_home": @[ @"默认", @"IG 房屋", @"竖屏播放", @"横屏播放", @"TikTok 房屋" ],
            @"homepage_familiar": @[ @"默认", @"双人剪影", @"TikTok 双人" ],
            @"homepage_notification": @[ @"默认", @"纸飞机", @"TikTok 气泡" ],
            @"homepage_profile": @[ @"默认", @"圆框人像", @"TikTok 人像" ],
        };
    });
    return options[tabID];
}

NSInteger DKTabBarIconStyleForTabID(NSString *tabID) {
    NSArray<NSString *> *options = DKTabBarIconStyleOptions(tabID);
    if (options.count <= 1) return 0;
    NSString *key = [DKKeyTabIconPrefix stringByAppendingString:tabID];
    NSInteger value = [NSUserDefaults.standardUserDefaults integerForKey:key];
    return (value >= 0 && value < (NSInteger)options.count) ? value : 0;
}

static NSCache<NSString *, UIImage *> *DKIconCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [[NSCache alloc] init]; });
    return cache;
}

static UIImage *DKRender(NSString *cacheKey, CGFloat side, UIImageRenderingMode mode,
                         void (^draw)(CGContextRef context, CGRect rect)) {
    if (side <= 0) return nil;
    NSString *key = [NSString stringWithFormat:@"%@|%.2f", cacheKey, side];
    UIImage *cached = [DKIconCache() objectForKey:key];
    if (cached) return cached;

    UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
    format.opaque = NO;
    UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format]
        imageWithActions:^(UIGraphicsImageRendererContext *context) {
            draw(context.CGContext, CGRectMake(0, 0, side, side));
        }];
    image = [image imageWithRenderingMode:mode];
    if (image) [DKIconCache() setObject:image forKey:key];
    return image;
}

UIImage *DKTabBarIconTemplateForVariant(NSString *tabID, NSInteger variant, BOOL selected, CGFloat side) {
    DKTabBarGlyph glyph;
    if (!DKTabBarGlyphForTabID(tabID, &glyph)) return nil;
    NSArray<NSString *> *options = DKTabBarIconStyleOptions(tabID);
    NSInteger safeVariant = (options.count > 0 && variant >= 0 && variant < (NSInteger)options.count) ? variant : 0;
    NSString *key = [NSString stringWithFormat:@"tab|%@|%ld|%d", tabID, (long)safeVariant, selected];
    return DKRender(key, side, UIImageRenderingModeAlwaysTemplate, ^(CGContextRef context, CGRect rect) {
        DKTabBarDrawGlyphVariant(context, glyph, safeVariant, selected, rect, UIColor.blackColor.CGColor);
    });
}

UIImage *DKTabBarIconTemplate(NSString *tabID, BOOL selected, CGFloat side) {
    return DKTabBarIconTemplateForVariant(tabID, DKTabBarIconStyleForTabID(tabID), selected, side);
}

UIImage *DKTabBarCameraTemplate(CGFloat side) {
    return DKRender(@"camera", side, UIImageRenderingModeAlwaysTemplate, ^(CGContextRef context, CGRect rect) {
        DKTabBarDrawCamera(context, rect, UIColor.blackColor.CGColor);
    });
}

UIImage *DKTabBarCameraAccent(CGFloat side) {
    return DKRender(@"camera-accent", side, UIImageRenderingModeAlwaysOriginal, ^(CGContextRef context, CGRect rect) {
        DKTabBarDrawCameraAccent(context, rect);
    });
}
