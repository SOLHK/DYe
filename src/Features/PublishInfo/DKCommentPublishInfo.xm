#import "DKCommentRegionPolicy.h"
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
#if DK_ENABLE_DIAGNOSTICS
static char kDKCommentDecodeState;
#endif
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

// 只映射评论自身公开的 IP 属地及同省城市码；不伪造城市、不跨省替换。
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
            @"ip_city_code": [@[@"ipCityCode", @"ip_city_code"] mutableCopy],
            @"city_code": [@[@"cityCode", @"city_code"] mutableCopy],
            @"city": [@[@"city"] mutableCopy],
            @"region": [@[@"region"] mutableCopy]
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
    if ([value isKindOfClass:NSDictionary.class] && [field hasPrefix:@"ip_"]) {
        NSString *province = DKCommentPlaceText(value[@"province"] ?: value[@"province_name"]);
        NSString *city = DKCommentPlaceText(value[@"city_name"] ?: value[@"city"]);
        NSString *code = DKCommentCityCode(value[@"city_code"] ?: value[@"cityCode"] ?: value[@"city"]);
        if (province) fields[@"province"] = province;
        if (city) fields[@"city"] = city;
        if (code) fields[@"code"] = code;
        value = value[@"label"] ?: value[@"text"];
    }
    if ([field isEqual:@"region"]) {
        if ([value isKindOfClass:NSString.class] && ((NSString *)value).length > 0) {
            fields[@"region"] = value;
        }
        return;
    }
    if ([field isEqual:@"ip_city_code"] || [field isEqual:@"ip_city"]) {
        NSString *code = DKCommentCityCode(value);
        if (code) { fields[@"code"] = code; return; }
        if ([field isEqual:@"ip_city_code"]) return;
    }
    if ([field isEqual:@"city_code"] || [field isEqual:@"city"]) {
        NSString *code = DKCommentCityCode(value);
        if (code) {
            if (!fields[@"candidate_code"]) fields[@"candidate_code"] = code;
            return;
        }
        if ([field isEqual:@"city_code"]) return;
        NSString *candCity = DKCommentPlaceText(value);
        if (candCity && !fields[@"candidate_city"]) fields[@"candidate_city"] = candCity;
        return;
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
    if (place.length >= 2) {
        NSString *first = [place substringToIndex:2];
        if (DKCommentMunicipality(first.UTF8String)) return first;
    }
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
    for (NSString *field in @[@"ip_label", @"ip_attribution", @"ip_location", @"ip_province", @"ip_city", @"ip_city_code", @"city_code", @"city", @"region"]) {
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
    if (matchedKey) *matchedKey = fields[@"code"] ? @"ip_city_code" : fields[@"city"] ? @"ip_city"
        : fields[@"label"] ? @"ip_label" : fields[@"province"] ? @"ip_province" : nil;
    if (prefix.length && [label hasPrefix:[prefix stringByAppendingString:@" "]]) return label;


    // A bare city/region (or the author's profile) is not evidence of comment origin.
    BOOL corroborated = prefix.length || [fields[@"province"] length];
    if (!corroborated) [fields removeObjectForKey:@"candidate_city"];
    NSString *city = DKCommentShortRegion(fields[@"city"] ?: fields[@"candidate_city"]);
    NSString *province = DKCommentShortRegion(fields[@"province"]);

    // 优先使用评论自身 ip_city_code，其次使用与评论省份严格一致的 city_code/city，统一复用 DKPublishRegion 模块解析省市。
    for (NSString *codeKey in @[@"code", @"candidate_code"]) {
        NSString *code = fields[codeKey];
        if (!DKCommentMayUseCode([codeKey isEqual:@"code"], corroborated, code.UTF8String)) continue;
        NSString *resolved = DKPublishRegionChinaName(code);
        if (!resolved.length || [resolved isEqualToString:@"中国"]) continue;
        NSArray *parts = [resolved componentsSeparatedByString:@" "];
        if (province.length && ![province isEqual:parts.firstObject]) continue;
        if (city.length && parts.count > 1 && ![city isEqual:parts.lastObject]) continue;
        // 若已有原生省份，仅允许同省补全城市，绝不跨省替换或降级
        if (!DKCommentRegionMatches(prefix.UTF8String, [parts.firstObject UTF8String], [parts.lastObject UTF8String])) continue;
        if (parts.count > 1 || (!place.length && !city.length)) {
            if (matchedKey) *matchedKey = [codeKey isEqual:@"code"] ? @"ip_city_code" : @"city_code";
            return resolved;
        }
        if (!province.length) province = parts.firstObject;
    }

    if (province.length && [prefix isEqual:city]) prefix = province;
    if (!province.length) province = prefix;
    if (prefix.length && ![prefix isEqual:province]) return place;
    if (city.length && province.length && ![city isEqual:province] && place.length <= province.length + 1) {
        NSString *combined = DKCommentNormalizePlace([NSString stringWithFormat:@"%@ %@", province, city]);
        if (fields[@"city"] && combined.length) return combined;
        // Generic city names require a matching public province and a known pair.
        for (NSString *key in DKPublishRegionPrefectures()) {
            if ([DKPublishRegionPrefectures()[key] isEqual:city] &&
                [DKPublishRegionProvinces()[[key substringToIndex:2]] isEqual:province]) return combined;
        }
    }
    if (place.length) return native.length ? native : DKCommentShortRegion(place);
    return city;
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
    NSString *resolved = DKPrefBool(DKKeyPublishLocationEnabled) ? DKCommentRegion(comment, place) : nil;
    NSString *region = resolved.length && ![resolved isEqual:place] ? DKCommentNormalizePlace(resolved) : place;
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
    for (NSString *key in @[@"commentModel", @"comment", @"model", @"data", @"commentData"]) {
        id value = DKCommentObject(item, key);
        if ([value isKindOfClass:cls]) return value;
    }
    return nil;
}

static id DKCommentLookupInController(UIViewController *vc, UICollectionView *list, NSIndexPath *path) {
    if (!vc || !list || !path) return nil;
    id vm = DKCommentObject(vc, @"viewModel");
    NSArray *sections = DKCommentObject(vc, @"sectionViewModels")
        ?: DKCommentObject(vm, @"sectionViewModelsArray")
        ?: DKCommentObject(vm, @"sectionViewModels")
        ?: DKCommentObject(list.dataSource, @"sectionViewModels");
    if ([sections isKindOfClass:NSArray.class] && (NSUInteger)path.section < sections.count) {
        id section = sections[path.section];
        NSArray *items = DKCommentObject(section, @"modelsArray")
            ?: DKCommentObject(section, @"itemViewModels")
            ?: DKCommentObject(section, @"models");
        if ([items isKindOfClass:NSArray.class] && (NSUInteger)path.item < items.count) {
            id found = DKCommentFromItem(items[path.item]);
            if (found) return found;
        }
        if ([list numberOfItemsInSection:path.section] == 1) {
            id found = DKCommentFromItem(section);
            if (found) return found;
        }
    }
    id dataCtrl = DKCommentObject(vc, @"dataController") ?: DKCommentObject(vm, @"dataController");
    NSArray *ds = DKCommentObject(dataCtrl, @"dataSource");
    if (list.numberOfSections == 1 && [ds isKindOfClass:NSArray.class] && (NSUInteger)path.item < ds.count) {
        id found = DKCommentFromItem(ds[path.item]);
        if (found) return found;
    }
    return nil;
}

static id DKBoundComment(UICollectionViewCell *cell) {
    // 以行本身为准；覆盖一级评论、二级回复、图文页、好友页、关注页与个人主页作品详情等全部评论入口。
    id direct = DKCommentFromItem(cell) ?: DKCommentFromItem(DKCommentObject(cell, @"viewModel"));
    if (direct) return direct;
    UIViewController *full = DKMediaControllerForResponder(cell, @"AWEKnowledgeRichContentImpl.FullPageFeedListViewController");
    UIView *parent = cell.superview;
    while (parent && ![parent isKindOfClass:UICollectionView.class]) parent = parent.superview;
    UICollectionView *list = (UICollectionView *)parent;
    NSIndexPath *path = [list indexPathForCell:cell];
    if (full) {
        id item = DKCommentLookupInController(full, list, path);
        if (item) return item;
    }
    id std = DKCommentForCell(cell);
    if (std) return std;
    if (!path) return nil;
    id bound = DKCommentLookupInController((id)list.dataSource, list, path);
    if (bound) return bound;
    for (UIResponder *r = cell.nextResponder; r; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        NSString *cls = NSStringFromClass(r.class);
        if ([cls containsString:@"Comment"] || [cls containsString:@"Familiar"]) {
            id found = DKCommentLookupInController((UIViewController *)r, list, path);
            if (found) return found;
        }
    }
    return nil;
}

static void DKCommentFindRowViews(UIView *root, UIView *coordSpace, NSUInteger depth,
                                  UILabel **timeOut, UIView **replyOut, CGFloat *rightOut) {
    if (!root || depth > 4) return;
    for (UIView *v in root.subviews) {
        NSString *key = v.accessibilityIdentifier;
        if ([v isKindOfClass:UICollectionViewCell.class]) continue;
        if (key.length) {
            if (!*timeOut && [v isKindOfClass:UILabel.class]
                && ([key isEqualToString:@"CommentNewCellTimeView"]
                    || [key isEqualToString:@"CommentSubCellTimeView"]
                    || [key isEqualToString:@"CommentCellTimeView"]
                    || ([key containsString:@"Comment"] && ([key containsString:@"TimeView"] || [key containsString:@"TimeLabel"])))) {
                *timeOut = (UILabel *)v;
                continue;
            }
            if (!*replyOut
                && ([key isEqualToString:@"CommentNewCellReplyLabel"]
                    || [key isEqualToString:@"CommentSubCellReplyLabel"]
                    || ([key containsString:@"Comment"] && [key containsString:@"ReplyLabel"]))) {
                *replyOut = v;
                continue;
            }
            if (!v.hidden && ([key isEqualToString:@"CommentCellLikeButton"]
                              || [key isEqualToString:@"CommentNewCellDislikeButton"]
                              || [key containsString:@"LikeButton"]
                              || [key containsString:@"DislikeButton"])) {
                CGRect r = [v convertRect:v.bounds toView:coordSpace];
                *rightOut = MIN(*rightOut, CGRectGetMinX(r) - 8);
                continue;
            }
        }
        if (depth < 4 && v.subviews.count > 0 && ![v isKindOfClass:UILabel.class]) {
            DKCommentFindRowViews(v, coordSpace, depth + 1, timeOut, replyOut, rightOut);
        }
    }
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
    DKCommentFindRowViews(cell, cell, 0, &time, &reply, &right);
    if (line && (line.timeLabel != time || line.reply != reply || ![time.text isEqualToString:line.displayed])) {
        DKCommentRestoreLine(cell);
        line = nil;
    }
    if (!time || time.hidden || CGRectIsEmpty(time.bounds)) { DKCommentRestoreLine(cell); return; }
    right = [cell convertPoint:CGPointMake(right, 0) toView:time.superview].x;
    if (reply.superview != time.superview) reply = nil;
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
        for (UIView *v in time.superview.subviews) {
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
    if (needed > available) {
        if (available > CGRectGetWidth(tf) + 12.0) {
            needed = available;
            time.lineBreakMode = NSLineBreakByTruncatingTail;
        } else {
            DKCommentRestoreLine(cell);
            return;
        }
    }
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
static void DKVisibleCommentCells(UIView *view, NSMutableSet *cells) {
    if (view.hidden || view.alpha <= .01) return;
    if ([view isKindOfClass:UICollectionViewCell.class] &&
        [NSStringFromClass(view.class) containsString:@"Comment"]) {
        UILabel *time = nil;
        UIView *reply = nil;
        CGFloat right = view.bounds.size.width;
        DKCommentFindRowViews(view, view, 0, &time, &reply, &right);
        if (time) { [cells addObject:view]; return; }
    }
    for (UIView *sub in view.subviews) DKVisibleCommentCells(sub, cells);
}

static NSString *DKCommentSource(UICollectionViewCell *cell) {
    if (DKMediaControllerForResponder(cell, @"AWEKnowledgeRichContentImpl.FullPageFeedListViewController")) return @"photo";
    if (DKCommentOpenedFromFriends(cell)) return @"friends";
    id panel = DKMediaControllerForResponder(cell, @"AWECommentContainerViewController");
    id page = DKCommentObject(panel, @"interactionViewController");
    return DKSmartFeedSceneID([page isKindOfClass:UIViewController.class] ?
        DKFeedPagingSceneForController(page, nil) : DKFeedPagingCurrentScene()) ?: @"unknown";
}

NSArray *DKCommentVisibleRowDiagnostics(UIWindow *window, NSDictionary *responseRows) {
    NSMutableArray *rows = [NSMutableArray array];
    BOOL enabled = DKPrefBool(DKKeyPublishLocationEnabled);
    NSMutableSet *visible = [NSMutableSet setWithArray:gCommentCells.allObjects];
    DKVisibleCommentCells(window, visible);
    for (UICollectionViewCell *cell in visible) {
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
        UIView *reply = nil;
        CGFloat right = CGRectGetWidth(cell.contentView.bounds) - 12;
        DKCommentFindRowViews(cell, cell, 0, &time, &reply, &right);
        NSString *key = nil;
        BOOL friends = DKCommentOpenedFromFriends(cell);
        NSString *region = comment && enabled ? DKCommentRegion(comment, nil, &key) : nil;
        BOOL shown = time && !time.hidden && time.alpha > 0.01 && !CGRectIsEmpty(time.bounds);
        BOOL inLine = region.length && [time.text containsString:region];
        BOOL clipped = shown && [time sizeThatFits:CGSizeMake(CGFLOAT_MAX, time.bounds.size.height)].width > time.bounds.size.width + 1;
        NSString *result = !shown ? @"time_view_missing" : inLine ? (clipped ? @"clipped" : @"displayed")
            : !enabled ? @"location_disabled" : !comment ? @"model_missing"
            : !region.length ? @"model_region_missing" : @"region_not_in_line";
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        NSDictionary *keys = DKCommentIPKeys();
        for (NSString *field in keys) {
            for (NSString *name in keys[field]) {
                id value = DKCommentObject(comment, name);
                if (value) { values[field] = value; break; }
            }
        }
        NSString *level = @"unknown";
        for (UIView *sub in time.superview.subviews) {
            if ([sub.accessibilityIdentifier isEqual:@"CommentNewCellAvatarView"]) {
                level = sub.frame.origin.x >= 40 || (sub.bounds.size.width > 1 && sub.bounds.size.width <= 26) ? @"reply" : @"top";
                break;
            }
        }
        if (!time && ![NSStringFromClass(cell.class) hasSuffix:@"CommentNewCell"]) continue;
        [rows addObject:@{@"top": @(round(CGRectGetMinY(frame))), @"friends": @(friends),
                          @"entry": DKCommentSource(cell), @"level_hint": level,
                          @"cell_class": NSStringFromClass(cell.class), @"model_class": comment ? NSStringFromClass([comment class]) : @"",
                          @"model_fields": DKCommentFieldStates(values) ?: @{},
                          @"decode_fields": objc_getAssociatedObject(comment, &kDKCommentDecodeState) ?: (id)NSNull.null,
                          @"city_resolved": @([region containsString:@" "]), @"render_hit": @(shown && inLine && !clipped),
                          @"location_enabled": @(enabled), @"response_row": match ?: (id)NSNull.null,
                          @"model_found": @(comment != nil), @"model_region": @(region.length > 0),
                          @"model_key": key ?: @"", @"time_view": @(shown), @"result": result}];
    }
    [rows sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"top" ascending:YES]]];
    return rows;
}
#endif

static BOOL DKIsUnifiedCommentCell(UICollectionViewCell *cell) {
    if (!cell) return NO;
    static CFMutableSetRef sPositiveClasses;
    static CFMutableSetRef sNegativeClasses;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sPositiveClasses = CFSetCreateMutable(kCFAllocatorDefault, 16, NULL);
        sNegativeClasses = CFSetCreateMutable(kCFAllocatorDefault, 64, NULL);
    });
    Class cls = cell.class;
    if (CFSetContainsValue(sPositiveClasses, (__bridge const void *)cls)) return YES;
    if (CFSetContainsValue(sNegativeClasses, (__bridge const void *)cls)) return NO;
    NSString *name = NSStringFromClass(cls);
    BOOL match = ([name containsString:@"Comment"] && [name containsString:@"Cell"]
                  && ![name containsString:@"LongPress"]
                  && ![name containsString:@"MediaFeed"]
                  && ![name containsString:@"Emoticon"]
                  && ![name containsString:@"Sticker"]
                  && ![name containsString:@"Survey"]);
    CFSetAddValue(match ? sPositiveClasses : sNegativeClasses, (__bridge const void *)cls);
    return match;
}

// Swift completes binding after the base cell's layout and may skip super
// on attachment. Refresh the concrete row after its own layout finishes.
@interface DKPublishSwiftRow : UICollectionViewCell @end
%group DKPublishSwiftRows
%hook DKPublishSwiftRow
- (void)layoutSubviews {
    %orig;
    UICollectionViewCell *cell = (id)self;
    if (cell.window) {
        [gCommentCells addObject:cell];
        DKCommentLayoutLine(cell);
    }
}
- (void)didMoveToWindow {
    %orig;
    UICollectionViewCell *cell = (id)self;
    if (cell.window) {
        [gCommentCells addObject:cell];
        [cell setNeedsLayout];
    } else {
        [gCommentCells removeObject:cell];
        DKCommentRestoreLine(cell);
    }
}
%end
%end

%group DKUnifiedCommentCells
%hook UICollectionViewCell
- (void)layoutSubviews {
    %orig;
    if (!DKIsUnifiedCommentCell(self)) return;
    if (![NSStringFromClass(self.class) hasSuffix:@".CommentNewCell"]) DKCommentLayoutLine(self);
    DKCommentGlassSyncInk(self);
    DKNoteSyncCommentRow(self);
}
- (void)didMoveToWindow {
    %orig;
    if (!DKIsUnifiedCommentCell(self)) return;
    if (self.window) [gCommentCells addObject:self];
    else [gCommentCells removeObject:self];
    if (self.window && (DKPrefBool(DKKeyPublishLocationEnabled) || DKCommentOpenedFromFriends(self))) [self setNeedsLayout];
    else DKCommentRestoreLine(self);
}
- (void)prepareForReuse {
    if (DKIsUnifiedCommentCell(self)) DKCommentRestoreLine(self);
    %orig;
}
%end
%end

static void DKCommentCaptureRawLocation(id comment, NSDictionary *raw) {
    if (!comment || ![raw isKindOfClass:NSDictionary.class]) return;
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    NSMutableDictionary *observed = [NSMutableDictionary dictionary];
    NSDictionary *mapping = DKCommentIPKeys();
    for (NSString *name in @[@"ip_label", @"ip_attribution", @"ip_location", @"ip_province", @"ip_city", @"ip_city_code", @"city_code", @"city", @"region"]) {
        id value = raw[name];
        if (!value) for (NSString *alias in mapping[name]) {
            if (raw[alias]) { value = raw[alias]; break; }
        }
        if (!value) continue;
        observed[name] = value;
        DKCommentIPField(fields, name, value);
    }
#if DK_ENABLE_DIAGNOSTICS
    objc_setAssociatedObject(comment, &kDKCommentDecodeState, DKCommentFieldStates(observed), OBJC_ASSOCIATION_COPY_NONATOMIC);
#endif
    objc_setAssociatedObject(comment, &kDKCommentLocationKey, fields.count ? fields : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

// Mantle passes transformed property dictionaries to initWithDictionary:.
// Capture original JSON only for the concrete comment class before fields are dropped.
%group DKCommentJSONAdapter
%hook MTLJSONAdapter
+ (id)modelOfClass:(Class)modelClass fromJSONDictionary:(NSDictionary *)json error:(NSError **)error {
    id result = %orig;
    if (result && modelClass == NSClassFromString(@"AWECommentModel") && [result isKindOfClass:modelClass])
        DKCommentCaptureRawLocation(result, json);
    return result;
}
%end
%end

// 有些版本在建模时不保留结构化属地。始终随模型保存轻量属地字段，显示时再按开关判定。
%group DKCommentLocationModel
%hook AWECommentModel
- (id)initWithDictionary:(id)raw error:(NSError **)error {
    id comment = %orig;
    DKCommentCaptureRawLocation(comment, raw);
    return comment;
}
%end
%end

@interface DKCommentYYModelTarget : NSObject
- (BOOL)yy_modelSetWithDictionary:(NSDictionary *)dic;
@end

%group DKCommentYYLocationModel
%hook DKCommentYYModelTarget
- (BOOL)yy_modelSetWithDictionary:(NSDictionary *)dic {
    BOOL ok = %orig;
    if (ok) DKCommentCaptureRawLocation(self, dic);
    return ok;
}
%end
%end

%ctor {
    gCommentCells = [NSHashTable weakObjectsHashTable];
    Class modelCls = NSClassFromString(@"AWECommentModel");
    Class adapter = NSClassFromString(@"MTLJSONAdapter");
    if (modelCls && DKMediaMethod(object_getClass(adapter), @selector(modelOfClass:fromJSONDictionary:error:), "@#@^")) {
        %init(DKCommentJSONAdapter);
    }
    if (DKMediaMethod(modelCls, @selector(initWithDictionary:error:), "@@^")) {
        %init(DKCommentLocationModel);
    }
    if (DKMediaMethod(modelCls, @selector(yy_modelSetWithDictionary:), "B@")) {
        %init(DKCommentYYLocationModel, DKCommentYYModelTarget = modelCls);
    }
    %init(DKUnifiedCommentCells);
    Class row = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell");
    if ([row isSubclassOfClass:UICollectionViewCell.class] && DKMediaMethod(row, @selector(layoutSubviews), "v")) {
        %init(DKPublishSwiftRows, DKPublishSwiftRow = row);
    }
}
