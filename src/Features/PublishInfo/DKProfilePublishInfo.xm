#import "DKProfilePublishInfo.h"
#import "DKProfilePublishPrivate.h"
#import "DKInstagramPalette.h"
#import "DKPublishRegion.h"
#import "DKPublishInfo.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKViewAdjust.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static char kDKProfileRows, kDKProfileBottomState, kDKProfileBottomHeight;
static char kDKProfileCoverFallbackIV, kDKProfileCoverBoundID, kDKProfileCoverLoading, kDKProfileCoverPostTrackPending;
static NSHashTable<AWEUserWorkCellViewModel *> *gDKProfileModels;
static NSHashTable<UICollectionView *> *gDKProfileLists;
static NSHashTable<UICollectionView *> *gDKAllWorkLists;

static BOOL DKProfilePublishWanted(void) {
    return DKPrefBool(DKKeyProfilePublishTime) || DKPrefBool(DKKeyProfilePublishLocation);
}

static NSString *DKProfileTime(AWEAwemeModel *model) {
    double seconds = model.createTime.doubleValue;
    if (!isfinite(seconds) || seconds <= 0) return nil;
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    });
    formatter.timeZone = NSTimeZone.localTimeZone;
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:seconds]];
}

static NSString *DKProfileLocation(AWEAwemeModel *model) {
    if (!DKPrefBool(DKKeyProfilePublishLocation)) return nil;
    NSString *username = [NSUserDefaults.standardUserDefaults stringForKey:DKKeyGeoNamesUsername];
    // 解析完成后重新读取各个作品当前绑定的数据，不保留旧 Cell 的写入回调。
    return DKPublishRegionName(model.cityCode, model.region, model.ipAttribution, username, ^(NSString *identifier) {
        DKPublishInfoRefresh();
        DKProfilePublishInfoRefresh();
    });
}

NSString *DKProfileLatestVisibleWorkLocation(UIView *profileView) {
    if (!profileView.window) return nil;
    NSString *location = nil;
    double latest = 0.0;
    Class workCell = NSClassFromString(@"AWEUserWorkCollectionViewComponentCell");
    for (UICollectionView *list in gDKProfileLists.allObjects) {
        if (list.hidden || list.alpha <= 0.01 || ![list isDescendantOfView:profileView]) continue;
        for (UICollectionViewCell *visible in list.visibleCells) {
            if (![visible isKindOfClass:workCell]) continue;
            AWEUserWorkCellViewModel *vm = [(AWEUserWorkCollectionViewComponentCell *)visible viewModel];
            if (vm.cellContext.componentConfig.profileTabType != 0) continue;
            AWEAwemeModel *work = vm.cellContext.data ?: vm.rootComponent.data;
            double createdAt = work.createTime.doubleValue;
            if (!isfinite(createdAt) || createdAt <= latest) continue;
            if (!work.cityCode.length) continue;
            NSString *resolved = DKPublishRegionName(work.cityCode, work.region, work.ipAttribution, nil, nil);
            if (resolved.length) {
                location = resolved;
                latest = createdAt;
            }
        }
    }
    return location;
}

static UIFont *DKProfileFont(void) {
    return [UIFont systemFontOfSize:10 weight:UIFontWeightRegular];
}

static CGFloat DKProfileTextHeight(NSString *text, CGFloat width, UIFont *font) {
    if (!text.length || width <= 0) return 0;
    return ceil([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:font} context:nil].size.height);
}

// 测量与绘制共用文字宽度；留白、图标和行距均随参考字体变化。
static CGFloat DKProfileRowHeight(void) {
    return ceil(DKProfileFont().lineHeight);
}

static CGFloat DKProfileRowGap(void) {
    return round(DKProfileFont().pointSize * 0.2);
}

// 双列卡片底部：时间与地区各占一行组成一块。时间开启时两行复用原生日期行的高度，
// 仅补少量余量；只开地区时地区行排在原生日期下方，需要一整行。
static CGFloat DKProfileBottomExtra(void) {
    if (!DKPrefBool(DKKeyProfilePublishLocation)) return 0;
    if (DKPrefBool(DKKeyProfilePublishTime)) return DKProfileRowGap() * 2;
    return DKProfileRowHeight() + DKProfileRowGap();
}

@interface DKProfilePublishRow : UIView
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIImageView *icon;
- (instancetype)initWithSymbol:(NSString *)symbol;
- (void)arrangeWithIconColumnWidth:(CGFloat)iconColumnWidth textInset:(CGFloat)inset;
- (void)arrangeWithTextInset:(CGFloat)inset;
@end

@implementation DKProfilePublishRow
- (instancetype)initWithSymbol:(NSString *)symbol {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.userInteractionEnabled = NO;
        _label = [UILabel new];
        _label.font = DKProfileFont();
        _label.numberOfLines = 0;
        _label.lineBreakMode = NSLineBreakByWordWrapping;
        _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:_label.font.pointSize
                weight:UIImageSymbolWeightRegular]]];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_label];
        [self addSubview:_icon];
    }
    return self;
}
- (void)arrangeWithIconColumnWidth:(CGFloat)iconColumnWidth textInset:(CGFloat)inset {
    // 固定按基准字号确定图标尺寸（避免长日期缩字后时钟图标变小），并将图标中轴与下方原生爱心图标严格对齐。
    CGFloat baseLineH = DKProfileRowHeight();
    CGFloat rowH = CGRectGetHeight(self.bounds);
    CGFloat firstLineH = (rowH > 0.0) ? MIN(rowH, baseLineH) : baseLineH;
    CGFloat edge = round(DKProfileFont().pointSize * 1.15);
    if (iconColumnWidth > 0.0) {
        edge = MIN(MAX(edge, 11.0), MAX(11.0, iconColumnWidth));
    }
    CGFloat colW = (iconColumnWidth > 0.0) ? iconColumnWidth : edge;
    CGFloat iconX = round((colW - edge) * 0.5);
    CGFloat iconY = round((firstLineH - edge) * 0.5);
    CGFloat safeInset = MAX(colW + 2.0, inset);
    self.icon.frame = CGRectMake(iconX, iconY, edge, edge);
    self.label.frame = CGRectMake(safeInset, 0.0, MAX(0.0, CGRectGetWidth(self.bounds) - safeInset), rowH);
}
- (void)arrangeWithTextInset:(CGFloat)inset {
    [self arrangeWithIconColumnWidth:0.0 textInset:inset];
}
@end

@interface DKProfileCoverRows : UIView
@property (nonatomic, strong) DKProfilePublishRow *time;
@property (nonatomic, strong) DKProfilePublishRow *location;
@end

@implementation DKProfileCoverRows
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _time = [[DKProfilePublishRow alloc] initWithSymbol:@"clock"];
        _location = [[DKProfilePublishRow alloc] initWithSymbol:@"mappin.and.ellipse"];
        for (DKProfilePublishRow *row in @[_time, _location]) {
            row.label.textColor = UIColor.whiteColor;
            row.icon.tintColor = UIColor.whiteColor;
            row.layer.shadowColor = UIColor.blackColor.CGColor;
            row.layer.shadowOpacity = 0.8;
            row.layer.shadowRadius = DKProfileFont().pointSize * 0.15;
            row.layer.shadowOffset = CGSizeMake(0, DKProfileFont().pointSize * 0.1);
            [self addSubview:row];
        }
    }
    return self;
}
@end

static id DKProfileComponent(NSArray *components, NSString *name) {
    for (id component in components) if ([NSStringFromClass([component class]) isEqualToString:name]) return component;
    return nil;
}

static void DKProfileCoverApply(AWEUserWorkCollectionViewComponentCell *cell) {
    DKProfileCoverRows *rows = objc_getAssociatedObject(cell, &kDKProfileRows);
    AWEUserWorkCellViewModel *vm = cell.viewModel;
    if (!DKProfilePublishWanted() || vm.cellContext.componentConfig.profileTabType != 0 || ![vm.rootComponent isKindOfClass:NSClassFromString(@"AWEUserWorkCellNormalRootComponent_NEWAPI")]) {
        [rows removeFromSuperview];
        objc_setAssociatedObject(cell, &kDKProfileRows, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    AWEUserWorkCellNormalRootComponent_NEWAPI *root = (id)vm.rootComponent;
    AWEUserWorkCellCoverContainerComponent_NEWAPI *coverComponent = DKProfileComponent(root.subComponents,
        @"AWEUserWorkCellCoverContainerComponent_NEWAPI");
    AWEUserWorkCellLeftBottomContainerComponent_NEWAPI *corner = DKProfileComponent(coverComponent.subComponents,
        @"AWEUserWorkCellLeftBottomContainerComponent_NEWAPI");
    AWEUserWorkCellIconLabelStarAtlasTagLabelComponent_NEWAPI *like = corner.componentDict[@"AWEUserWorkCellIconLabelStarAtlasTagLabelComponent_NEWAPI"];
    UIView *icon = like.iconViewVirtualView.renderedView;
    UILabel *label = (id)like.countLabelVirtualView.renderedView;
    UIView *cover = cell.coverContainerView;
    if (!icon.superview || !label.superview || !cover || ![label isKindOfClass:UILabel.class]) {
        [rows removeFromSuperview];
        return;
    }
    if (!rows) {
        rows = [DKProfileCoverRows new];
        objc_setAssociatedObject(cell, &kDKProfileRows, rows, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (rows.superview != cover) [cover addSubview:rows];
    CGRect iconRect = [icon convertRect:icon.bounds toView:cover];
    CGRect labelRect = [label convertRect:label.bounds toView:cover];
    CGFloat width = cover.bounds.size.width - iconRect.origin.x * 2;
    CGFloat inset = labelRect.origin.x - iconRect.origin.x;
    CGFloat textWidth = width - inset;
    if (textWidth <= 0) { rows.hidden = YES; return; }
    rows.hidden = NO;
    AWEAwemeModel *model = vm.cellContext.data;
    NSString *time = DKPrefBool(DKKeyProfilePublishTime) ? DKProfileTime(model) : nil;
    NSString *location = DKProfileLocation(model);
    UIFont *font = DKProfileFont();
    CGFloat gap = font.lineHeight * 0.25;
    UIFont *timeFont = font;
    if ([time sizeWithAttributes:@{NSFontAttributeName:font}].width > textWidth) {
        CGFloat low = 1, high = font.pointSize;
        for (NSUInteger i = 0; i < 10; i++) {
            CGFloat size = (low + high) / 2;
            UIFont *candidate = [font fontWithSize:size];
            if ([time sizeWithAttributes:@{NSFontAttributeName:candidate}].width <= textWidth) low = size;
            else high = size;
        }
        timeFont = [font fontWithSize:low];
    }
    rows.time.label.font = timeFont;
    rows.time.label.text = time;
    rows.time.label.numberOfLines = 1;
    rows.location.label.text = location;
    rows.location.label.font = font;
    CGFloat timeHeight = time.length ? ceil(font.lineHeight) : 0;
    CGFloat available = MAX(0, CGRectGetMinY(iconRect) - gap * 2 - timeHeight);
    CGFloat locationHeight = DKProfileTextHeight(location, textWidth, font);
    // 极长地区仍完整展示，按封面剩余高度寻找可容纳的字号。
    if (locationHeight > available && available > 0) {
        CGFloat low = 1, high = font.pointSize;
        for (NSUInteger i = 0; i < 10; i++) {
            CGFloat size = (low + high) / 2;
            if (DKProfileTextHeight(location, textWidth, [font fontWithSize:size]) <= available) low = size;
            else high = size;
        }
        rows.location.label.font = [font fontWithSize:low];
        locationHeight = DKProfileTextHeight(location, textWidth, rows.location.label.font);
    }
    CGFloat between = timeHeight && locationHeight ? gap : 0;
    CGFloat height = timeHeight + locationHeight + between;
    CGFloat iconColW = CGRectGetWidth(iconRect);
    rows.frame = CGRectMake(iconRect.origin.x, CGRectGetMinY(iconRect) - gap - height, width, height);
    rows.location.frame = CGRectMake(0, 0, width, locationHeight);
    rows.time.frame = CGRectMake(0, locationHeight + between, width, timeHeight);
    [rows.location arrangeWithIconColumnWidth:iconColW textInset:inset];
    [rows.time arrangeWithIconColumnWidth:iconColW textInset:inset];
    rows.location.hidden = !location.length;
    rows.time.hidden = !time.length;
}

@interface DKProfileBottomState : NSObject
@property (nonatomic, weak) AWEUserWorkCellWaterFallBottomContainerComponent_NEWAPI *component;
@property (nonatomic, strong) DKProfilePublishRow *time;
@property (nonatomic, strong) DKProfilePublishRow *location;
@property (nonatomic, strong) UIFont *dateFont;
@property (nonatomic, copy) NSString *nativeDate;
@property (nonatomic) BOOL nativeAdjustsFont;
@property (nonatomic) CGFloat nativeMinimumScale;
@property (nonatomic) BOOL hiddenByUs;
@end
@implementation DKProfileBottomState
@end

static void DKProfileBottomApply(AWEUserWorkWaterFallBottomView *view) {
    DKProfileBottomState *state = objc_getAssociatedObject(view, &kDKProfileBottomState);
    if (!state) return;
    BOOL own = state.component.context.componentConfig.profileTabType == 0;
    NSString *time = own && DKPrefBool(DKKeyProfilePublishTime) ? DKProfileTime(state.component.data) : nil;
    NSString *location = own ? DKProfileLocation(state.component.data) : nil;
    UIFont *font = DKProfileFont();
    CGFloat rowHeight = DKProfileRowHeight();
    CGFloat gap = DKProfileRowGap();

    // 时间由自绘行展示时隐藏原生日期行；关闭时恢复原生相对时间。
    if (time.length) {
        view.dateLabel.hidden = YES;
        state.hiddenByUs = YES;
    } else {
        if (state.hiddenByUs) view.dateLabel.hidden = NO;
        state.hiddenByUs = NO;
        view.dateLabel.font = state.dateFont;
        view.dateLabel.adjustsFontSizeToFitWidth = state.nativeAdjustsFont;
        view.dateLabel.minimumScaleFactor = state.nativeMinimumScale;
        if (![view.dateLabel.text isEqualToString:state.nativeDate]) view.dateLabel.text = state.nativeDate;
    }

    if (!state.time) {
        state.time = [[DKProfilePublishRow alloc] initWithSymbol:@"clock"];
        [view addSubview:state.time];
    }
    if (!state.location) {
        state.location = [[DKProfilePublishRow alloc] initWithSymbol:@"mappin.and.ellipse"];
        [view addSubview:state.location];
    }
    UIColor *color = view.dateLabel.textColor;
    for (DKProfilePublishRow *row in @[state.time, state.location]) {
        row.label.font = font;
        row.label.numberOfLines = 1;
        row.label.adjustsFontSizeToFitWidth = YES;
        row.label.minimumScaleFactor = 0.5;
        row.label.textColor = color;
        row.icon.tintColor = color;
    }
    state.time.label.text = time;
    state.location.label.text = location;

    BOOL showTime = time.length > 0;
    BOOL showLocation = location.length > 0;
    CGFloat left = CGRectGetMinX(view.dateLabel.frame);
    CGFloat right = view.iconImageView ? CGRectGetMinX(view.iconImageView.frame) : CGRectGetMaxX(view.bounds) - left;
    CGFloat width = MAX(0, right - left - gap * 2);
    if (width <= 0) width = MAX(0, CGRectGetWidth(view.bounds) - left * 2);
    CGFloat inset = rowHeight + gap;
    CGFloat blockHeight = (showTime ? rowHeight : 0) + (showLocation ? rowHeight : 0)
        + (showTime && showLocation ? gap : 0);
    // 时间与地区两行的中点落在爱心图标中线上，与爱心加数字同一行。
    CGRect anchor = view.iconImageView ? view.iconImageView.frame : CGRectZero;
    if (CGRectGetHeight(anchor) <= 0) anchor = view.dateLabel.frame;
    CGFloat top = showTime ? CGRectGetMidY(anchor) - blockHeight / 2
                           : CGRectGetMaxY(view.dateLabel.frame) + gap;
    top = MAX(0, top);
    CGFloat y = top;
    if (showTime) {
        state.time.hidden = NO;
        state.time.frame = CGRectMake(left, y, width, rowHeight);
        [state.time arrangeWithTextInset:inset];
        y += rowHeight + gap;
    } else {
        state.time.hidden = YES;
    }
    if (showLocation) {
        state.location.hidden = NO;
        state.location.frame = CGRectMake(left, y, width, rowHeight);
        [state.location arrangeWithTextInset:inset];
    } else {
        state.location.hidden = YES;
    }
}

void DKProfilePublishInfoRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKProfilePublishInfoRefresh(); });
        return;
    }
    static BOOL queued;
    if (queued) return;
    queued = YES;
    // 合并同一轮解析回调，等当前绑定、布局结束后刷新列表。
    dispatch_async(dispatch_get_main_queue(), ^{
        queued = NO;
        for (AWEUserWorkCellViewModel *vm in gDKProfileModels.allObjects) {
            [vm refreshWithWidth:vm.width indexPath:vm.indexPath];
            [vm.rootComponent setNeedsUpdate];
        }
        for (UICollectionView *list in gDKProfileLists.allObjects) {
            [list.collectionViewLayout invalidateLayout];
            [list reloadData];
        }
    });
}

%hook AWEProfileWaterfallHelper
- (CGFloat)calculateCellHeight:(NSInteger)style model:(AWEAwemeModel *)model cellWidth:(CGFloat)width
                       isMine:(BOOL)mine interactionTopPadding:(CGFloat)padding
       forceHiddenInteraction:(BOOL)hidden profileTabType:(NSInteger)tabType {
    CGFloat height = %orig;
    if (tabType != 0 || hidden) return height;
    return height + DKProfileBottomExtra();
}
%end

%hook AWEUserWorkCellWaterFallBottomContainerComponent_NEWAPI
- (id)buildVirtualView:(id)data {
    CGFloat extra = self.context.componentConfig.profileTabType == 0 ? DKProfileBottomExtra() : 0;
    CGFloat previous = [objc_getAssociatedObject(self, &kDKProfileBottomHeight) doubleValue];
    if (fabs(extra - previous) > 0.5) {
        // 原生容器按宽度缓存尺寸；底部行数变化时让原生重新建立信息区。
        self.containerVirtualView = nil;
        objc_setAssociatedObject(self, &kDKProfileBottomHeight, @(extra), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return %orig;
}
- (void)configBottomView:(AWEUserWorkWaterFallBottomView *)view {
    %orig;
    DKProfileBottomState *state = objc_getAssociatedObject(view, &kDKProfileBottomState);
    if (!state && !DKProfilePublishWanted()) return;
    if (!state) {
        state = [DKProfileBottomState new];
        state.dateFont = view.dateLabel.font;
        state.nativeDate = view.dateLabel.text;
        state.nativeAdjustsFont = view.dateLabel.adjustsFontSizeToFitWidth;
        state.nativeMinimumScale = view.dateLabel.minimumScaleFactor;
        objc_setAssociatedObject(view, &kDKProfileBottomState, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.component = self;
    DKProfileBottomApply(view);
    [view setNeedsLayout];
}
%end

%hook AWEUserWorkWaterFallBottomView
- (void)setDateStringWith:(NSString *)date {
    %orig;
    DKProfileBottomState *state = objc_getAssociatedObject(self, &kDKProfileBottomState);
    state.nativeDate = self.dateLabel.text;
}
- (void)layoutSubviews {
    %orig;
    DKProfileBottomApply(self);
}
%end

static void DKProfileTrackCell(AWEUserWorkCollectionViewComponentCell *cell) {
    UIView *ancestor = cell.superview;
    while (ancestor && ![ancestor isKindOfClass:UICollectionView.class]) ancestor = ancestor.superview;
    if (ancestor) {
        if (!gDKAllWorkLists) gDKAllWorkLists = [NSHashTable weakObjectsHashTable];
        [gDKAllWorkLists addObject:(UICollectionView *)ancestor];
    }
    AWEUserWorkCellViewModel *vm = cell.viewModel;
    if (!vm || vm.cellContext.componentConfig.profileTabType != 0) return;
    if (!gDKProfileModels) gDKProfileModels = [NSHashTable weakObjectsHashTable];
    [gDKProfileModels addObject:vm];
    if (ancestor) {
        if (!gDKProfileLists) gDKProfileLists = [NSHashTable weakObjectsHashTable];
        [gDKProfileLists addObject:(id)ancestor];
    }
}

#pragma mark - 左滑进入他人主页封面即时加载（消除 UITrackingRunLoopMode / 转场延迟造成的空白白块）

static id DKWorkCoverSafeVal(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSCache<NSString *, UIImage *> *DKWorkCoverMemoryCache(void) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 120;
        cache.totalCostLimit = 48 * 1024 * 1024;
    });
    return cache;
}

static NSURLSession *DKWorkCoverURLSession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad;
        cfg.timeoutIntervalForRequest = 8.0;
        cfg.timeoutIntervalForResource = 12.0;
        cfg.HTTPMaximumConnectionsPerHost = 6;
        NSOperationQueue *bgQueue = [[NSOperationQueue alloc] init];
        bgQueue.name = @"com.hierarch.dye.workcover";
        bgQueue.maxConcurrentOperationCount = 6;
        bgQueue.qualityOfService = NSQualityOfServiceUserInitiated;
        session = [NSURLSession sessionWithConfiguration:cfg delegate:nil delegateQueue:bgQueue];
    });
    return session;
}

static NSString *DKWorkCoverIdentifierForAweme(id aweme) {
    if (!aweme) return nil;
    for (NSString *key in @[ @"awemeID", @"itemID" ]) {
        id val = DKWorkCoverSafeVal(aweme, key);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) {
            return (NSString *)val;
        }
        if ([val isKindOfClass:NSNumber.class]) {
            NSString *s = [(NSNumber *)val stringValue];
            if (s.length > 0) return s;
        }
    }
    return [NSString stringWithFormat:@"ptr:%p", aweme];
}

static void DKWorkCoverCollectURLsFromModel(id urlModel, NSMutableOrderedSet<NSString *> *outSet) {
    if (!urlModel || !outSet) return;
    if ([urlModel isKindOfClass:NSArray.class]) {
        for (id item in (NSArray *)urlModel) {
            if ([item isKindOfClass:NSString.class] && [(NSString *)item hasPrefix:@"http"]) {
                [outSet addObject:(NSString *)item];
            }
        }
        return;
    }
    for (NSString *key in @[ @"originURLList", @"URLList", @"urlList" ]) {
        id arr = DKWorkCoverSafeVal(urlModel, key);
        if (![arr isKindOfClass:NSArray.class]) continue;
        for (id item in (NSArray *)arr) {
            if ([item isKindOfClass:NSString.class] && [(NSString *)item hasPrefix:@"http"]) {
                [outSet addObject:(NSString *)item];
            }
        }
    }
}

static NSArray<NSString *> *DKWorkCoverExtractURLs(id aweme, NSString **outImageIODecodableURL) {
    if (outImageIODecodableURL) *outImageIODecodableURL = nil;
    if (!aweme) return @[];
    NSMutableOrderedSet<NSString *> *all = [NSMutableOrderedSet orderedSet];
    id video = DKWorkCoverSafeVal(aweme, @"video");
    if (video) {
        for (NSString *k in @[ @"cover", @"coverURL", @"originCover", @"resetCover", @"dynamicCover" ]) {
            DKWorkCoverCollectURLsFromModel(DKWorkCoverSafeVal(video, k), all);
        }
    }
    id albumImages = DKWorkCoverSafeVal(aweme, @"albumImages");
    if ([albumImages isKindOfClass:NSArray.class] && [(NSArray *)albumImages count] > 0) {
        id first = [(NSArray *)albumImages firstObject];
        DKWorkCoverCollectURLsFromModel(DKWorkCoverSafeVal(first, @"urlList"), all);
        DKWorkCoverCollectURLsFromModel(DKWorkCoverSafeVal(first, @"watermarkFreeUrlList"), all);
        id clip = DKWorkCoverSafeVal(first, @"clipVideo");
        if (clip) {
            DKWorkCoverCollectURLsFromModel(DKWorkCoverSafeVal(clip, @"cover"), all);
            DKWorkCoverCollectURLsFromModel(DKWorkCoverSafeVal(clip, @"coverURL"), all);
        }
    }
    id images = DKWorkCoverSafeVal(aweme, @"images");
    if ([images isKindOfClass:NSArray.class] && [(NSArray *)images count] > 0) {
        DKWorkCoverCollectURLsFromModel([(NSArray *)images firstObject], all);
    }

    if (outImageIODecodableURL && all.count > 0) {
        NSString *preferred = nil;
        NSString *secondary = nil;
        for (NSString *u in all) {
            NSString *low = u.lowercaseString;
            if ([low containsString:@".jpeg"] || [low containsString:@".jpg"] || [low containsString:@".png"]) {
                preferred = u;
                break;
            }
            if (!secondary && ![low containsString:@".avis"] && ![low containsString:@".awebp"]) {
                secondary = u;
            }
        }
        *outImageIODecodableURL = preferred ?: (secondary ?: all.firstObject);
    }
    return all.array;
}

static void DKWorkCoverCancelHostLoad(UIImageView *iv) {
    if (!iv) return;
    for (NSString *selName in @[ @"bd_cancelImageLoad", @"ts_cancelCurrentImageLoad" ]) {
        SEL sel = NSSelectorFromString(selName);
        if ([iv respondsToSelector:sel]) {
            @try { ((void (*)(id, SEL))objc_msgSend)(iv, sel); } @catch (__unused NSException *e) {}
        }
    }
}

static BOOL DKWorkCoverInspectRecursive(UIView *node,
                                        UIView *coverContainer,
                                        UIImageView *skipIV,
                                        CGSize refSize,
                                        int depth,
                                        UIImageView **outEmptyNativeIV) {
    if (!node || depth > 4 || node == skipIV || [node isKindOfClass:DKProfileCoverRows.class]) return NO;
    if (node.isHidden || node.alpha <= 0.02) return NO;

    CGSize bsz = node.bounds.size;
    BOOL isCoverSized = (node == coverContainer)
        || (bsz.width >= refSize.width * 0.55 && bsz.height >= refSize.height * 0.55);

    if ([node isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)node;
        if (isCoverSized) {
            if (iv.image != nil || iv.layer.contents != nil) {
                return YES;
            }
            if (outEmptyNativeIV && !*outEmptyNativeIV) {
                *outEmptyNativeIV = iv;
            }
        }
    } else if (isCoverSized && node.layer.contents != nil) {
        return YES;
    }

    for (UIView *sub in node.subviews) {
        if (DKWorkCoverInspectRecursive(sub, coverContainer, skipIV, refSize, depth + 1, outEmptyNativeIV)) {
            return YES;
        }
    }
    return NO;
}

static BOOL DKWorkCellInspectNativeCover(AWEUserWorkCollectionViewComponentCell *cell,
                                         UIImageView *skipIV,
                                         UIImageView **outEmptyNativeIV) {
    if (outEmptyNativeIV) *outEmptyNativeIV = nil;
    if (!cell) return NO;
    CGSize refSize = cell.bounds.size;
    if (refSize.width < 20.0 || refSize.height < 20.0) refSize = CGSizeMake(120.0, 160.0);
    UIView *cover = cell.coverContainerView;
    UIView *root = cell.contentView ?: cell;
    if (DKWorkCoverInspectRecursive(root, cover, skipIV, refSize, 0, outEmptyNativeIV)) {
        return YES;
    }
    if (cover && ![cover isDescendantOfView:root]) {
        if (DKWorkCoverInspectRecursive(cover, cover, skipIV, refSize, 0, outEmptyNativeIV)) {
            return YES;
        }
    }
    return NO;
}

static UIImage *DKWorkCoverDecodeThumbnail(NSData *data) {
    if (data.length < 32) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return nil;
    NSDictionary *opts = @{
        (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge id)kCGImageSourceShouldCacheImmediately: @YES,
        (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @540,
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    if (!cg) {
        cg = CGImageSourceCreateImageAtIndex(src, 0, (__bridge CFDictionaryRef)@{
            (__bridge id)kCGImageSourceShouldCacheImmediately: @YES,
        });
    }
    CFRelease(src);
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg scale:2.0 orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return img;
}

static void DKWorkCoverStoreCache(UIImage *img, NSString *workKey, NSString *urlKey) {
    if (!img) return;
    NSUInteger cost = (NSUInteger)(MAX(1.0, img.size.width * img.scale) * MAX(1.0, img.size.height * img.scale) * 4.0);
    if (workKey.length) [DKWorkCoverMemoryCache() setObject:img forKey:workKey cost:cost];
    if (urlKey.length) [DKWorkCoverMemoryCache() setObject:img forKey:urlKey cost:cost];
}

static BOOL DKWorkCoverStartHostWebImage(UIImageView *targetView,
                                         NSArray<NSString *> *urlStrings,
                                         void (^onImage)(UIImage *img)) {
    if (!targetView || urlStrings.count == 0) return NO;
    NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithCapacity:urlStrings.count];
    for (NSString *s in urlStrings) {
        NSURL *u = [NSURL URLWithString:s];
        if (u) [urls addObject:u];
    }
    if (urls.count == 0) return NO;

    SEL tsArrayCompSel = NSSelectorFromString(@"ts_setImageWithURLArray:placeholder:completion:");
    if ([targetView respondsToSelector:tsArrayCompSel]) {
        void (^comp)(UIImage *, NSURL *, NSError *) = ^(UIImage *img, __unused NSURL *fromURL, __unused NSError *err) {
            UIImage *resolved = img ?: targetView.image;
            if (resolved && onImage) onImage(resolved);
        };
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(targetView, tsArrayCompSel, urls, targetView.image, comp);
        }];
        [targetView.layer removeAnimationForKey:@"contents"];
        [CATransaction commit];
        if (targetView.image && onImage) onImage(targetView.image);
        return YES;
    }

    SEL bdCompSel = NSSelectorFromString(@"bd_setImageWithURL:placeholder:options:completion:");
    if ([targetView respondsToSelector:bdCompSel]) {
        void (^comp)(UIImage *, NSURL *, long long, long long, NSError *) =
            ^(UIImage *img, __unused NSURL *u, __unused long long from, __unused long long stage, __unused NSError *e) {
            UIImage *resolved = img ?: targetView.image;
            if (resolved && onImage) onImage(resolved);
        };
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            ((id (*)(id, SEL, id, id, long long, id))objc_msgSend)(targetView, bdCompSel, urls.firstObject, targetView.image, 0, comp);
        }];
        [targetView.layer removeAnimationForKey:@"contents"];
        [CATransaction commit];
        if (targetView.image && onImage) onImage(targetView.image);
        return YES;
    }
    return NO;
}

static void DKWorkCoverFetchTrackingSafe(NSString *urlString,
                                         NSString *workKey,
                                         AWEUserWorkCollectionViewComponentCell *cell) {
    if (!urlString.length || !workKey.length || !cell) return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;

    static NSMutableDictionary<NSString *, NSMutableArray<void (^)(UIImage *)> *> *sInFlight;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sInFlight = [NSMutableDictionary dictionary];
    });

    __weak AWEUserWorkCollectionViewComponentCell *weakCell = cell;
    void (^deliver)(UIImage *) = ^(UIImage *decoded) {
        AWEUserWorkCollectionViewComponentCell *strongCell = weakCell;
        if (!strongCell) return;
        NSString *curBound = objc_getAssociatedObject(strongCell, &kDKProfileCoverBoundID);
        if (![curBound isEqualToString:workKey]) return;
        objc_setAssociatedObject(strongCell, &kDKProfileCoverLoading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIImageView *fb = objc_getAssociatedObject(strongCell, &kDKProfileCoverFallbackIV);
        if (!fb) return;
        if (DKWorkCellInspectNativeCover(strongCell, fb, NULL)) {
            fb.hidden = YES;
            return;
        }
        if (decoded && !fb.image) {
            DKWorkCoverCancelHostLoad(fb);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            fb.image = decoded;
            fb.hidden = NO;
            [fb.layer removeAnimationForKey:@"contents"];
            [CATransaction commit];
        }
    };

    BOOL shouldStartRequest = NO;
    @synchronized (sInFlight) {
        NSMutableArray<void (^)(UIImage *)> *waiters = sInFlight[urlString];
        if (waiters) {
            [waiters addObject:[deliver copy]];
        } else {
            sInFlight[urlString] = [NSMutableArray arrayWithObject:[deliver copy]];
            shouldStartRequest = YES;
        }
    }
    if (!shouldStartRequest) return;

    NSURLSessionDataTask *task = [DKWorkCoverURLSession() dataTaskWithURL:url
                                                        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        UIImage *decoded = nil;
        NSInteger status = [resp isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)resp statusCode] : 200;
        if (!err && status >= 200 && status < 400 && data.length > 32) {
            decoded = DKWorkCoverDecodeThumbnail(data);
            if (decoded) {
                DKWorkCoverStoreCache(decoded, workKey, urlString);
            }
        }
        NSArray<void (^)(UIImage *)> *callbacks = nil;
        @synchronized (sInFlight) {
            callbacks = [sInFlight[urlString] copy];
            [sInFlight removeObjectForKey:urlString];
        }
        if (callbacks.count > 0) {
            // dispatch_get_main_queue 在 kCFRunLoopCommonModes 下排空，左滑按住不放（UITrackingRunLoopMode）时亦立即上屏！
            dispatch_async(dispatch_get_main_queue(), ^{
                for (void (^cb)(UIImage *) in callbacks) {
                    cb(decoded);
                }
            });
        }
    }];
    [task resume];
}

static void DKProfileMountCoverFallbackView(AWEUserWorkCollectionViewComponentCell *cell,
                                            UIImageView *fallbackIV,
                                            UIImageView *emptyNativeIV) {
    UIView *coverContainer = cell.coverContainerView;
    if (emptyNativeIV && emptyNativeIV.superview && emptyNativeIV != (id)coverContainer && emptyNativeIV.subviews.count == 0) {
        UIView *host = emptyNativeIV.superview;
        if (fallbackIV.superview != host) {
            [host insertSubview:fallbackIV aboveSubview:emptyNativeIV];
        }
        if (!CGRectEqualToRect(fallbackIV.frame, emptyNativeIV.frame)) {
            fallbackIV.frame = emptyNativeIV.frame;
        }
        return;
    }
    UIView *host = coverContainer ?: (cell.contentView ?: cell);
    if (fallbackIV.superview != host) {
        [host insertSubview:fallbackIV atIndex:0];
    } else if (host.subviews.firstObject != fallbackIV) {
        [host sendSubviewToBack:fallbackIV];
    }
    if (!CGRectEqualToRect(fallbackIV.frame, host.bounds)) {
        fallbackIV.frame = host.bounds;
    }
}

static void DKProfileEnsureWorkCellCoverLoaded(AWEUserWorkCollectionViewComponentCell *cell) {
    if (!cell || !NSThread.isMainThread) return;
    UIImageView *fallbackIV = objc_getAssociatedObject(cell, &kDKProfileCoverFallbackIV);
    AWEUserWorkCellViewModel *vm = cell.viewModel;
    AWEAwemeModel *aweme = vm.cellContext.data ?: vm.rootComponent.data;
    if (!aweme) {
        if (fallbackIV) {
            fallbackIV.hidden = YES;
            fallbackIV.image = nil;
        }
        return;
    }

    UIImageView *emptyNativeIV = nil;
    if (DKWorkCellInspectNativeCover(cell, fallbackIV, &emptyNativeIV)) {
        if (fallbackIV && !fallbackIV.isHidden) {
            fallbackIV.hidden = YES;
        }
        return;
    }

    if (!fallbackIV) {
        fallbackIV = [[UIImageView alloc] initWithFrame:CGRectZero];
        fallbackIV.userInteractionEnabled = NO;
        fallbackIV.contentMode = UIViewContentModeScaleAspectFill;
        fallbackIV.clipsToBounds = YES;
        objc_setAssociatedObject(cell, &kDKProfileCoverFallbackIV, fallbackIV, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    DKProfileMountCoverFallbackView(cell, fallbackIV, emptyNativeIV);
    BOOL dark = (DKInsResolvedViewInterfaceStyle(cell) == UIUserInterfaceStyleDark);
    UIColor *skeleton = dark
        ? [UIColor colorWithRed:0.11 green:0.12 blue:0.145 alpha:1.0]
        : [UIColor colorWithRed:0.935 green:0.94 blue:0.95 alpha:1.0];
    if (![fallbackIV.backgroundColor isEqual:skeleton]) {
        fallbackIV.backgroundColor = skeleton;
    }
    fallbackIV.hidden = NO;

    // 手指松开退出 UITrackingRunLoopMode 后复核一次，若原生封面已补齐则自动退让隐藏。
    if (![objc_getAssociatedObject(cell, &kDKProfileCoverPostTrackPending) boolValue]) {
        objc_setAssociatedObject(cell, &kDKProfileCoverPostTrackPending, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak AWEUserWorkCollectionViewComponentCell *weakCell = cell;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{
            AWEUserWorkCollectionViewComponentCell *strongCell = weakCell;
            if (!strongCell) return;
            objc_setAssociatedObject(strongCell, &kDKProfileCoverPostTrackPending, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIImageView *fb = objc_getAssociatedObject(strongCell, &kDKProfileCoverFallbackIV);
            if (fb && DKWorkCellInspectNativeCover(strongCell, fb, NULL)) {
                fb.hidden = YES;
            }
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }

    NSString *workKey = DKWorkCoverIdentifierForAweme(aweme);
    if (!workKey.length) return;
    NSString *boundKey = objc_getAssociatedObject(cell, &kDKProfileCoverBoundID);
    BOOL loading = [objc_getAssociatedObject(cell, &kDKProfileCoverLoading) boolValue];
    if ([boundKey isEqualToString:workKey] && (fallbackIV.image != nil || loading)) {
        return;
    }

    DKWorkCoverCancelHostLoad(fallbackIV);
    fallbackIV.image = nil;
    objc_setAssociatedObject(cell, &kDKProfileCoverBoundID, workKey, OBJC_ASSOCIATION_COPY_NONATOMIC);

    UIImage *cachedByWork = [DKWorkCoverMemoryCache() objectForKey:workKey];
    if (cachedByWork) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        fallbackIV.image = cachedByWork;
        [CATransaction commit];
        objc_setAssociatedObject(cell, &kDKProfileCoverLoading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    NSString *decodableURL = nil;
    NSArray<NSString *> *allURLs = DKWorkCoverExtractURLs(aweme, &decodableURL);
    if (allURLs.count == 0) return;

    NSString *cacheURLKey = decodableURL ?: allURLs.firstObject;
    UIImage *cachedByURL = cacheURLKey.length ? [DKWorkCoverMemoryCache() objectForKey:cacheURLKey] : nil;
    if (cachedByURL) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        fallbackIV.image = cachedByURL;
        [CATransaction commit];
        DKWorkCoverStoreCache(cachedByURL, workKey, cacheURLKey);
        objc_setAssociatedObject(cell, &kDKProfileCoverLoading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    objc_setAssociatedObject(cell, &kDKProfileCoverLoading, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak AWEUserWorkCollectionViewComponentCell *weakCell = cell;
    DKWorkCoverStartHostWebImage(fallbackIV, allURLs, ^(UIImage *img) {
        if (img) DKWorkCoverStoreCache(img, workKey, cacheURLKey);
        AWEUserWorkCollectionViewComponentCell *strongCell = weakCell;
        if (!strongCell) return;
        NSString *curBound = objc_getAssociatedObject(strongCell, &kDKProfileCoverBoundID);
        if (![curBound isEqualToString:workKey]) return;
        objc_setAssociatedObject(strongCell, &kDKProfileCoverLoading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIImageView *fb = objc_getAssociatedObject(strongCell, &kDKProfileCoverFallbackIV);
        if (fb && DKWorkCellInspectNativeCover(strongCell, fb, NULL)) {
            fb.hidden = YES;
        }
    });

    if (fallbackIV.image) {
        DKWorkCoverStoreCache(fallbackIV.image, workKey, cacheURLKey);
        objc_setAssociatedObject(cell, &kDKProfileCoverLoading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // 若宿主 BDWebImage 未同步命中内存缓存（左滑手势 UITrackingRunLoopMode 期间常被宿主挂起），立即启动后台解码直通上屏！
    if (cacheURLKey.length) {
        DKWorkCoverFetchTrackingSafe(cacheURLKey, workKey, cell);
    }
}

void DKProfileEnsureVisibleWorkCoversInView(UIView *profileView) {
    if (!NSThread.isMainThread || !profileView) return;
    Class workCellCls = NSClassFromString(@"AWEUserWorkCollectionViewComponentCell");
    if (!workCellCls) return;
    for (UICollectionView *list in gDKAllWorkLists.allObjects) {
        if (!list || list.isHidden || ![list isDescendantOfView:profileView]) continue;
        for (UICollectionViewCell *cell in list.visibleCells) {
            if ([cell isKindOfClass:workCellCls]) {
                DKProfileEnsureWorkCellCoverLoaded((AWEUserWorkCollectionViewComponentCell *)cell);
            }
        }
    }
}

// 41.6 的相对时间角标与置顶、刚刚看过共用封面，不能隐藏整个封面或所有诊断标签。
static NSHashTable<UIView *> *gRelativeTimeBadges;

static void DKProfileSyncRelativeTime(UIView *badge) {
    NSString *title = nil;
    for (UIView *child in badge.subviews) {
        if ([child isKindOfClass:UILabel.class]) { title = ((UILabel *)child).text; break; }
    }
    BOOL relative = [title hasSuffix:@"小时前"] || [title hasSuffix:@"分钟前"]
        || [title hasSuffix:@"秒前"] || [title hasSuffix:@"天前"] || [title isEqualToString:@"刚刚"];
    DKAdjustPresentationAlphaForOwner(badge, @"profile.relativeTime",
        relative && DKPrefBool(DKKeyProfileHideRelativeTime) ? 0 : 1);
}

%group DKProfileTimeBadge
%hook AWEUserWorkCellDiagnoseView
- (void)didMoveToWindow {
    %orig;
    UIView *badge = (UIView *)self;
    if (badge.window) [gRelativeTimeBadges addObject:badge];
    else [gRelativeTimeBadges removeObject:badge];
    DKProfileSyncRelativeTime(badge);
}
- (void)layoutSubviews {
    %orig;
    DKProfileSyncRelativeTime((UIView *)self);
}
%end
%end

%hook AWEUserWorkCollectionViewComponentCell
- (void)configWithViewModel:(AWEUserWorkCellViewModel *)vm {
    %orig;
    DKProfileTrackCell(self);
    DKProfileCoverApply(self);
    DKProfileEnsureWorkCellCoverLoaded(self);
}
- (void)layoutSubviews {
    %orig;
    DKProfileTrackCell(self);
    DKProfileCoverApply(self);
    DKProfileEnsureWorkCellCoverLoaded(self);
}
- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        DKProfileTrackCell(self);
        DKProfileEnsureWorkCellCoverLoaded(self);
    }
}
- (void)prepareForReuse {
    DKProfileCoverRows *rows = objc_getAssociatedObject(self, &kDKProfileRows);
    [rows removeFromSuperview];
    objc_setAssociatedObject(self, &kDKProfileRows, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIImageView *fallbackIV = objc_getAssociatedObject(self, &kDKProfileCoverFallbackIV);
    if (fallbackIV) {
        DKWorkCoverCancelHostLoad(fallbackIV);
        fallbackIV.image = nil;
        fallbackIV.hidden = YES;
    }
    objc_setAssociatedObject(self, &kDKProfileCoverBoundID, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kDKProfileCoverLoading, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}
%end

%ctor {
    %init;
    if (NSClassFromString(@"AWEUserWorkCellDiagnoseView")) {
        gRelativeTimeBadges = [NSHashTable weakObjectsHashTable];
        %init(DKProfileTimeBadge);
    }
    DKSettingsRegister(DKKeyProfileHideRelativeTime, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyProfileHideRelativeTime, @"隐藏作品封面相对时间",
            @"关闭封面左上角的「几小时前」等提示，保留置顶和下方的完整发布时间。"), ^{
            for (UIView *badge in gRelativeTimeBadges.allObjects) DKProfileSyncRelativeTime(badge);
        });
    });
    DKSettingsRegister(DKKeyProfilePublishTime, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyProfilePublishTime, @"显示作品发布时间",
            @"主页三列封面在点赞上方显示完整年月日与时分秒；双列卡片替换原生日期。按设备时区显示。"),
            ^{ DKProfilePublishInfoRefresh(); });
    });
    DKSettingsRegister(DKKeyProfilePublishLocation, ^AWESettingItemModel *{
        return DKSettingsOnChange(DKMakeSwitch(DKKeyProfilePublishLocation, @"显示作品发布地区",
            @"主页三列封面在时间与点赞上方显示地区；双列卡片在日期下方显示地区。长地区自动换行，无地区数据时不显示。国外解析共用「视频 → 发布时间与地区」中的 GeoNames 账号。"),
            ^{ DKProfilePublishInfoRefresh(); });
    });
}
