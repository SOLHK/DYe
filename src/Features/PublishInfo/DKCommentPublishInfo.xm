// 在原生时间行补充评论公开属地。朋友分栏可另行显示具体时间。
#import "DKPublishInfo.h"
#import "DKFeedPagingBridge.h"
#import "DKCommentResponseProbe.h"
#import "DKCommentGlass.h"
#import "DKNoteDetailGlassShared.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveRuntime.h"
#import "DKPublishRegion.h"
#import "DKUtils.h"
#import <objc/message.h>
#import <objc/runtime.h>

static char kDKCommentLineKey, kDKCommentLocationKey;
static NSHashTable<UICollectionViewCell *> *gCommentCells;

void DKCommentPublishInfoRefresh(void) {
    for (UICollectionViewCell *cell in gCommentCells.allObjects) [cell setNeedsLayout];
}

@interface DKCommentLine : NSObject
@property (nonatomic, weak) UILabel *timeLabel;
@property (nonatomic, weak) id comment;
@property (nonatomic, weak) UIView *reply;
@property (nonatomic, copy) NSAttributedString *original;
@property (nonatomic, copy) NSString *displayed;
@property (nonatomic) CGRect originalTime, originalReply, placedTime, placedReply;
@end

@implementation DKCommentLine
- (void)restore {
    if ([_timeLabel.text isEqualToString:_displayed]) _timeLabel.attributedText = _original;
    if (CGRectEqualToRect(_timeLabel.frame, _placedTime)) _timeLabel.frame = _originalTime;
    if (CGRectEqualToRect(_reply.frame, _placedReply)) _reply.frame = _originalReply;
}
@end

static NSString *DKCommentClock(id comment) {
    id value = DKMediaValue(comment, @"createTime");
    double seconds = [value isKindOfClass:NSDate.class] ? [value timeIntervalSince1970]
        : ([value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0);
    if (!isfinite(seconds) || seconds <= 0) return nil;
    if (seconds > 1e11) seconds /= 1000;
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:seconds];
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDateComponents *c = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth
        | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute fromDate:date];
    NSString *day;
    if ([calendar isDateInToday:date]) day = @"今天";
    else if ([calendar isDateInYesterday:date]) day = @"昨天";
    else if ([calendar component:NSCalendarUnitYear fromDate:NSDate.date] == c.year)
        day = [NSString stringWithFormat:@"%02ld-%02ld", (long)c.month, (long)c.day];
    else day = [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)c.year, (long)c.month, (long)c.day];
    return [NSString stringWithFormat:@"%@ %02ld:%02ld", day, (long)c.hour, (long)c.minute];
}

// 顶部「朋友」和推荐页共用 AWEFeedTableViewController。面板挂在外层，
// 用它绑定的播放控制器判断归属，不让预加载页的全局场景覆盖当前来源。
static BOOL DKCommentOpenedFromFriends(UICollectionViewCell *cell) {
    UIViewController *panel = DKMediaControllerForResponder(cell, @"AWECommentContainerViewController");
    UIViewController *page = DKMediaValue(panel, @"interactionViewController");
    if ([page isKindOfClass:UIViewController.class]) {
        for (UIViewController *vc = page; vc; vc = vc.parentViewController) {
            if ([vc isKindOfClass:NSClassFromString(@"AFDFamiliarViewController")]) return YES;
        }
    }
    NSString *refer = DKMediaValue(panel, @"referString");
    if ([refer isEqual:@"homepage_familiar"]) return YES;
    if ([page isKindOfClass:UIViewController.class]) {
        return DKFeedPagingSceneForController(page, nil) == DKSmartFeedSceneFriends;
    }
    return DKFeedPagingCurrentScene() == DKSmartFeedSceneFriends;
}

// 只映射评论自身公开的 IP 属地。普通 city、POI、用户主页和作品均不构成证据。
static NSDictionary *DKCommentIPKeys(void) {
    static NSDictionary *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *fields = [@{
            @"ip_label": [@[@"ipLabel", @"IPLabel", @"ip_label"] mutableCopy],
            @"ip_attribution": [@[@"ipAttribution", @"ip_attribution"] mutableCopy],
            @"ip_location": [@[@"ipLocation", @"ip_location"] mutableCopy],
            @"ip_province": [@[@"ipProvince", @"ip_province"] mutableCopy],
            @"ip_city": [@[@"ipCity", @"ip_city"] mutableCopy],
            @"ip_city_code": [@[@"ipCityCode", @"ip_city_code"] mutableCopy]
        } mutableCopy];
        Class cls = NSClassFromString(@"AWECommentModel");
        SEL mapper = NSSelectorFromString(@"JSONKeyPathsByPropertyKey");
        if (DKMediaMethod(object_getClass(cls), mapper, "@")) {
            NSDictionary *map = ((id (*)(id, SEL))objc_msgSend)(cls, mapper);
            if ([map isKindOfClass:NSDictionary.class]) {
                for (NSString *name in map) {
                    id raw = map[name];
                    if ([raw isKindOfClass:NSString.class] && fields[raw] && ![fields[raw] containsObject:name])
                        [fields[raw] addObject:name];
                }
            }
        }
        keys = [fields copy];
    });
    return keys;
}

static NSString *DKCommentPlaceText(id value) {
    if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *text = DKPublishRegionName(nil, nil, value, nil, nil);
    if (!text.length || text.length > 40 || [text rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound
        || [text containsString:@":"] || [text containsString:@"："] || [text containsString:@"\n"]) return nil;
    return text;
}

static NSString *DKCommentCityCode(id value) {
    if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
    if (![value isKindOfClass:NSString.class]) return nil;
    if ([value length] == 4 && DKPublishRegionPrefectures()[value]) return [value stringByAppendingString:@"00"];
    return [value length] == 6 && DKPublishRegionChinaName(value) ? value : nil;
}

static void DKCommentIPField(NSMutableDictionary *fields, NSString *field, id value) {
    if ([value isKindOfClass:NSDictionary.class]) {
        NSString *province = DKCommentPlaceText(value[@"province"] ?: value[@"province_name"]);
        NSString *city = DKCommentPlaceText(value[@"city_name"] ?: value[@"city"]);
        NSString *code = DKCommentCityCode(value[@"city_code"] ?: value[@"cityCode"] ?: value[@"city"]);
        if (province) fields[@"province"] = province;
        if (city) fields[@"city"] = city;
        if (code) fields[@"code"] = code;
        value = value[@"label"] ?: value[@"text"];
    }
    if ([field isEqual:@"ip_city_code"] || [field isEqual:@"ip_city"]) {
        NSString *code = DKCommentCityCode(value);
        if (code) { fields[@"code"] = code; return; }
        if ([field isEqual:@"ip_city_code"]) return;
    }
    NSString *text = DKCommentPlaceText(value);
    if (!text) return;
    if ([field isEqual:@"ip_province"]) fields[@"province"] = text;
    else if ([field isEqual:@"ip_city"]) fields[@"city"] = text;
    else {
        NSString *old = fields[@"label"];
        if (!old || [text hasPrefix:old]) fields[@"label"] = text;
    }
}

static NSString *DKCommentShortRegion(NSString *name) {
    if (name.length > 2 && ([name hasSuffix:@"省"] || [name hasSuffix:@"市"]))
        return [name substringToIndex:name.length - 1];
    return name;
}

// 若公开文字已含省市，仅规范分隔符。未知地名、简称和境外文本保持原样。
static NSString *DKCommentNormalizePlace(NSString *place) {
    if (place.length < 4) return place;
    static NSDictionary<NSString *, NSSet *> *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *pairs = [NSMutableDictionary dictionary];
        for (NSDictionary *map in @[DKPublishRegionPrefectures(), DKPublishRegionCounties()]) {
            for (NSString *code in map) {
                NSString *province = DKPublishRegionProvinces()[[code substringToIndex:2]];
                if (!province) continue;
                if (!pairs[province]) pairs[province] = [NSMutableSet set];
                [pairs[province] addObject:map[code]];
            }
        }
        known = [pairs copy];
    });
    for (NSUInteger n = 2; n <= 3 && n < place.length; n++) {
        NSString *province = [place substringToIndex:n];
        if (!known[province]) continue;
        NSString *rest = [place substringFromIndex:n];
        if ([rest hasPrefix:@"省"]) rest = [rest substringFromIndex:1];
        NSString *city = DKCommentShortRegion([rest stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
        if ([known[province] containsObject:city])
            return [NSString stringWithFormat:@"%@ %@", province, city];
    }
    return place;
}

static NSString *DKCommentRegion(id comment, NSString *native, NSString **matchedKey = nullptr) {
    NSDictionary *raw = objc_getAssociatedObject(comment, &kDKCommentLocationKey);
    NSMutableDictionary *fields = raw.mutableCopy ?: [NSMutableDictionary dictionary];
    NSDictionary *keys = DKCommentIPKeys();
    for (NSString *field in @[@"ip_label", @"ip_attribution", @"ip_location", @"ip_province", @"ip_city", @"ip_city_code"]) {
        for (NSString *key in keys[field]) {
            if (![comment respondsToSelector:NSSelectorFromString(key)]) continue;
            id value = DKMediaValue(comment, key);
            if (!value) continue;
            DKCommentIPField(fields, field, value);
            break;
        }
    }
    NSString *label = DKCommentNormalizePlace(fields[@"label"]);
    NSString *place = native.length ? native : (label ?: fields[@"province"]);
    NSString *prefix = DKCommentShortRegion(place);
    if (matchedKey && fields.count) *matchedKey = fields[@"code"] ? @"ip_city_code" : @"ip_label";
    if (prefix.length && [label hasPrefix:[prefix stringByAppendingString:@" "]]) return label;
    NSString *code = fields[@"code"];
    NSString *city = DKCommentShortRegion(fields[@"city"]);
    NSString *province = DKCommentShortRegion(fields[@"province"]);
    if (code.length) {
        NSString *resolved = DKPublishRegionChinaName(code);
        NSArray *parts = [resolved componentsSeparatedByString:@" "];
        if (province.length && ![province isEqual:parts.firstObject]) return place;
        if (city.length && parts.count > 1 && ![city isEqual:parts.lastObject]) return place;
        if (prefix.length && ![prefix isEqual:parts.firstObject] && ![prefix isEqual:parts.lastObject]) return place;
        if (parts.count > 1 || (!place.length && !city.length)) return resolved;
        province = parts.firstObject;
    }
    if (province.length && [prefix isEqual:city]) prefix = province;
    if (!province.length) province = prefix;
    if (prefix.length && ![prefix isEqual:province]) return place;
    if (city.length && province.length && ![city isEqual:province] && place.length <= province.length + 1)
        return [NSString stringWithFormat:@"%@ %@", province, city];
    return place ?: city;
}

static NSString *DKCommentLineText(id comment, NSString *native, BOOL friends) {
    NSRange dot = [native rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"·•"]];
    NSString *time = dot.location == NSNotFound ? native : [native substringToIndex:dot.location];
    NSString *place = dot.location == NSNotFound ? nil : [native substringFromIndex:NSMaxRange(dot)];
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    place = [place stringByTrimmingCharactersInSet:spaces];
    NSString *oldTime = time;
    if (friends && DKPrefBool(DKKeyPublishTimeEnabled) && ![time containsString:@":"])
        time = DKCommentClock(comment) ?: time;
    NSString *region = DKPrefBool(DKKeyPublishLocationEnabled) ? DKCommentNormalizePlace(DKCommentRegion(comment, place)) : place;
    if ([time isEqualToString:oldTime] && (place == region || [place isEqualToString:region])) return native;
    time = [time stringByTrimmingCharactersInSet:spaces];
    if (!region.length || [time containsString:region]) return time;
    NSString *province = [region componentsSeparatedByString:@" "].firstObject;
    if (!place.length && province.length && [time hasSuffix:province]) {
        time = [[time substringToIndex:time.length - province.length] stringByTrimmingCharactersInSet:spaces];
    }
    return time.length ? [NSString stringWithFormat:@"%@ · %@", time, region] : region;
}

static void DKCommentRestoreLine(UICollectionViewCell *cell) {
    DKCommentLine *line = objc_getAssociatedObject(cell, &kDKCommentLineKey);
    if (!line) return;
    [line restore];
    objc_setAssociatedObject(cell, &kDKCommentLineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static id DKCommentObject(id source, NSString *key) {
    return [source respondsToSelector:NSSelectorFromString(key)] ? DKMediaValue(source, key) : nil;
}

static id DKCommentFromItem(id item) {
    if (!item) return nil;
    Class cls = NSClassFromString(@"AWECommentModel");
    if ([item isKindOfClass:cls]) return item;
    for (NSString *key in @[@"commentModel", @"comment", @"model"]) {
        id value = DKCommentObject(item, key);
        if ([value isKindOfClass:cls]) return value;
    }
    return nil;
}

static id DKBoundComment(UICollectionViewCell *cell) {
    // 以行本身为准。图文整页的 section 包含头部和分隔项，不能借用其他评论面板的下标。
    id direct = DKCommentFromItem(cell) ?: DKCommentFromItem(DKCommentObject(cell, @"viewModel"));
    if (direct) return direct;
    UIViewController *full = DKMediaControllerForResponder(cell, @"AWEKnowledgeRichContentImpl.FullPageFeedListViewController");
    if (!full) return DKCommentForCell(cell);
    UIView *parent = cell.superview;
    while (parent && ![parent isKindOfClass:UICollectionView.class]) parent = parent.superview;
    UICollectionView *list = (UICollectionView *)parent;
    NSIndexPath *path = [list indexPathForCell:cell];
    if (!path) return nil;
    id vm = DKCommentObject(full, @"viewModel");
    NSArray *sections = DKCommentObject(full, @"sectionViewModels") ?: DKCommentObject(vm, @"sectionViewModelsArray")
        ?: DKCommentObject(list.dataSource, @"sectionViewModels");
    if (![sections isKindOfClass:NSArray.class] || sections.count != list.numberOfSections || path.section >= sections.count) return nil;
    id section = sections[path.section];
    NSArray *items = DKCommentObject(section, @"modelsArray") ?: DKCommentObject(section, @"itemViewModels");
    if ([items isKindOfClass:NSArray.class] && items.count == [list numberOfItemsInSection:path.section] && path.item < items.count)
        return DKCommentFromItem(items[path.item]);
    return [list numberOfItemsInSection:path.section] == 1 ? DKCommentFromItem(section) : nil;
}

static void DKCommentLayoutLine(UICollectionViewCell *cell) {
    DKCommentLine *line = objc_getAssociatedObject(cell, &kDKCommentLineKey);
    BOOL location = DKPrefBool(DKKeyPublishLocationEnabled);
    BOOL friends = cell.window && (location || DKPrefBool(DKKeyPublishTimeEnabled)) && DKCommentOpenedFromFriends(cell);
    if (!cell.window || !(location || friends)) {
        if (line) DKCommentRestoreLine(cell);
        return;
    }
    UILabel *time = nil;
    UIView *reply = nil;
    CGFloat right = CGRectGetWidth(cell.contentView.bounds) - 12;
    for (UIView *v in cell.contentView.subviews) {
        NSString *key = v.accessibilityIdentifier;
        if ([key isEqualToString:@"CommentNewCellTimeView"] && [v isKindOfClass:UILabel.class]) time = (UILabel *)v;
        else if ([key isEqualToString:@"CommentNewCellReplyLabel"]) reply = v;
        else if (!v.hidden && ([key isEqualToString:@"CommentCellLikeButton"] || [key isEqualToString:@"CommentNewCellDislikeButton"]))
            right = MIN(right, CGRectGetMinX(v.frame) - 8);
    }
    if (line && (line.timeLabel != time || line.reply != reply || ![time.text isEqualToString:line.displayed])) {
        DKCommentRestoreLine(cell);
        line = nil;
    }
    if (!time || time.hidden || CGRectIsEmpty(time.bounds)) { DKCommentRestoreLine(cell); return; }
    id comment = DKBoundComment(cell);
    if (line && (!comment || line.comment != comment)) {
        DKCommentRestoreLine(cell);
        line = nil;
    }
    NSAttributedString *original = line.original ?: time.attributedText;
    if (!original && time.text.length) original = [[NSAttributedString alloc] initWithString:time.text];
    NSString *text = comment ? DKCommentLineText(comment, original.string ?: @"", friends) : nil;
    if (!text.length || [original.string isEqualToString:text]) {
        if (line) DKCommentRestoreLine(cell);
        return;
    }
    if (!line) {
        line = [DKCommentLine new];
        line.comment = comment;
        line.timeLabel = time;
        line.reply = reply;
        line.original = original;
        objc_setAssociatedObject(cell, &kDKCommentLineKey, line, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(time.frame, line.placedTime)) line.originalTime = time.frame;
    if (!CGRectEqualToRect(reply.frame, line.placedReply)) line.originalReply = reply.frame;
    CGRect tf = line.originalTime, rf = line.originalReply;
    BOOL hasReply = reply && !reply.hidden && !CGRectIsEmpty(rf);
    CGFloat gap = hasReply ? MAX(8, CGRectGetMinX(rf) - CGRectGetMaxX(tf)) : 0;
    // 自己的图片评论还会出现「分享」等行内操作，不能将「回复」推到它们上面。
    if (hasReply) {
        for (UIView *v in cell.contentView.subviews) {
            if (v == time || v == reply || v.hidden || v.alpha <= 0.01 || CGRectIsEmpty(v.frame)) continue;
            if (CGRectGetMinX(v.frame) >= CGRectGetMaxX(tf) && CGRectGetMinY(v.frame) < CGRectGetMaxY(tf)
                && CGRectGetMaxY(v.frame) > CGRectGetMinY(tf)) right = MIN(right, CGRectGetMinX(v.frame) - 6);
        }
    }
    CGFloat available = right - CGRectGetMinX(tf) - (hasReply ? CGRectGetWidth(rf) + gap : 0);
    if (available < CGRectGetWidth(tf)) {
        DKCommentRestoreLine(cell);
        return;
    }
    // 先测量再改 UILabel。窄行若需缩短，避免每次布局来回写入两种文字。
    NSDictionary *attributes = original.length ? [original attributesAtIndex:0 effectiveRange:NULL] : nil;
    if (!attributes[NSFontAttributeName]) {
        NSMutableDictionary *withFont = [attributes mutableCopy] ?: [NSMutableDictionary dictionary];
        withFont[NSFontAttributeName] = time.font;
        attributes = withFont;
    }
    CGFloat needed = ceil([text sizeWithAttributes:attributes].width);
    if (needed > available && friends && DKPrefBool(DKKeyPublishTimeEnabled)) {
        NSRange start = [text rangeOfString:@" · "];
        if (start.location != NSNotFound) {
            NSString *nativeTime = [original.string componentsSeparatedByString:@"·"].firstObject;
            NSString *shorter = [nativeTime stringByAppendingString:[text substringFromIndex:start.location]];
            if (shorter.length < text.length) {
                text = shorter;
                needed = ceil([text sizeWithAttributes:attributes].width);
            }
        }
    }
    if (needed > available) { DKCommentRestoreLine(cell); return; }
    if (![time.text isEqualToString:text]) {
        time.attributedText = [[NSAttributedString alloc] initWithString:text attributes:attributes];
    }
    line.displayed = text;
    tf.size.width = MAX(CGRectGetWidth(tf), needed);
    if (hasReply) rf.origin.x = CGRectGetMaxX(tf) + gap;
    if (!CGRectEqualToRect(time.frame, tf)) time.frame = tf;
    if (hasReply && !CGRectEqualToRect(reply.frame, rf)) reply.frame = rf;
    line.placedTime = time.frame;
    line.placedReply = reply.frame;
}

#if DK_ENABLE_DIAGNOSTICS

// 只在整页导出时读取当前窗口内的评论。网络批次、模型与实际时间行分别取证。
NSArray *DKCommentVisibleRowDiagnostics(UIWindow *window, NSDictionary *responseRows) {
    NSMutableArray *rows = [NSMutableArray array];
    BOOL enabled = DKPrefBool(DKKeyPublishLocationEnabled);
    for (UICollectionViewCell *cell in gCommentCells.allObjects) {
        if (!window || cell.window != window || cell.hidden || cell.alpha <= 0.01) continue;
        CGRect frame = [cell convertRect:cell.bounds toView:window];
        if (!CGRectIntersectsRect(frame, window.bounds)) continue;
        id comment = DKBoundComment(cell);
        NSDictionary *match = nil;
        for (NSString *key in @[@"commentID", @"commentId", @"cid"]) {
            if (![comment respondsToSelector:NSSelectorFromString(key)]) continue;
            id cid = DKMediaValue(comment, key);
            if ([cid isKindOfClass:NSNumber.class]) cid = [cid stringValue];
            if ([cid isKindOfClass:NSString.class]) match = responseRows[cid];
            if (match) break;
        }
        UILabel *time = nil;
        for (UIView *v in cell.contentView.subviews) {
            if ([v.accessibilityIdentifier isEqualToString:@"CommentNewCellTimeView"] && [v isKindOfClass:UILabel.class]) {
                time = (UILabel *)v;
                break;
            }
        }
        NSString *key = nil;
        BOOL friends = DKCommentOpenedFromFriends(cell);
        NSString *region = comment && enabled ? DKCommentRegion(comment, nil, &key) : nil;
        BOOL shown = time && !time.hidden && time.alpha > 0.01 && !CGRectIsEmpty(time.bounds);
        BOOL inLine = region.length && [time.text containsString:region];
        BOOL clipped = shown && [time sizeThatFits:CGSizeMake(CGFLOAT_MAX, time.bounds.size.height)].width > time.bounds.size.width + 1;
        NSString *result = !shown ? @"time_view_missing" : inLine ? (clipped ? @"clipped" : @"displayed")
            : !enabled ? @"location_disabled" : !comment ? @"model_missing"
            : !region.length ? @"model_region_missing" : @"region_not_in_line";
        [rows addObject:@{@"top": @(round(CGRectGetMinY(frame))), @"friends": @(friends),
                          @"location_enabled": @(enabled), @"response_row": match ?: (id)NSNull.null,
                          @"model_found": @(comment != nil), @"model_region": @(region.length > 0),
                          @"model_key": key ?: @"", @"time_view": @(shown), @"result": result}];
    }
    [rows sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"top" ascending:YES]]];
    return rows;
}
#endif

@interface DKFriendCommentCell : UICollectionViewCell @end
%group DKFriendCommentRows
%hook DKFriendCommentCell
- (void)layoutSubviews {
    %orig;
    DKCommentLayoutLine(self);
    DKCommentGlassSyncInk(self);
    DKNoteSyncCommentRow(self);
}
- (void)didMoveToWindow {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (cell.window) [gCommentCells addObject:cell];
    else [gCommentCells removeObject:cell];
    if (cell.window && (DKPrefBool(DKKeyPublishLocationEnabled) || DKCommentOpenedFromFriends(cell))) [cell setNeedsLayout];
    else DKCommentRestoreLine(cell);
}
- (void)prepareForReuse {
    DKCommentRestoreLine(self);
    %orig;
}
%end
%end

// 有些版本在建模时不保留结构化属地。只随模型保存属地字段，不保存响应或用户标识。
%group DKCommentLocationModel
%hook AWECommentModel
- (id)initWithDictionary:(id)raw error:(NSError **)error {
    id comment = %orig;
    if (!comment || ![raw isKindOfClass:NSDictionary.class] || !DKPrefBool(DKKeyPublishLocationEnabled)) return comment;
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"ip_label", @"ip_attribution", @"ip_location", @"ip_province", @"ip_city", @"ip_city_code"]) {
        if (raw[name]) DKCommentIPField(fields, name, raw[name]);
    }
    if (fields.count) objc_setAssociatedObject(comment, &kDKCommentLocationKey, fields, OBJC_ASSOCIATION_COPY_NONATOMIC);
    return comment;
}
%end
%end

%ctor {
    gCommentCells = [NSHashTable weakObjectsHashTable];
    if (DKMediaMethod(NSClassFromString(@"AWECommentModel"), @selector(initWithDictionary:error:), "@@^")) {
        %init(DKCommentLocationModel);
    }
    Class cell = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell");
    if ([cell isSubclassOfClass:UICollectionViewCell.class]) {
        %init(DKFriendCommentRows, DKFriendCommentCell = cell);
    }
}
