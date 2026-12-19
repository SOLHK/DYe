// 朋友分栏评论使用已有时间行。只读当前评论的发布时间与公开属地。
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

static char kDKCommentLineKey;

@interface DKCommentLine : NSObject
@property (nonatomic, weak) UILabel *timeLabel;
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

static NSString *DKCommentRegion(id comment, NSString **matchedKey = nullptr) {
    // 只取这条评论自身的公开属地，不用视频发布地或账号资料代替。
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSetWithArray:
            @[@"ipLabel", @"IPLabel", @"ipAttribution", @"ip_label", @"ip_attribution"]];
        // 使用模型本身的 JSON 映射，兼容属性名和接口字段名不一致的版本。
        Class cls = NSClassFromString(@"AWECommentModel");
        SEL mapper = NSSelectorFromString(@"JSONKeyPathsByPropertyKey");
        if (DKMediaMethod(object_getClass(cls), mapper, "@")) {
            NSDictionary *map = ((id (*)(id, SEL))objc_msgSend)(cls, mapper);
            if ([map isKindOfClass:NSDictionary.class]) {
                for (NSString *name in map) {
                    if ([map[name] isEqual:@"ip_label"] || [map[name] isEqual:@"ip_attribution"]) [names addObject:name];
                }
            }
        }
        keys = names.array;
    });
    for (NSString *key in keys) {
        if (![comment respondsToSelector:NSSelectorFromString(key)]) continue;
        id value = DKMediaValue(comment, key);
        if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
        NSString *name = DKPublishRegionName(nil, nil, value, nil, nil);
        if (name.length) {
            if (matchedKey) *matchedKey = key;
            return name;
        }
    }
    return nil;
}

static NSString *DKCommentLineText(id comment, NSString *native) {
    NSRange dot = [native rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"·•"]];
    NSString *time = dot.location == NSNotFound ? native : [native substringToIndex:dot.location];
    NSString *place = dot.location == NSNotFound ? nil : [native substringFromIndex:NSMaxRange(dot)];
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    place = [place stringByTrimmingCharactersInSet:spaces];
    if (place.length && ([time containsString:@":"] || !DKPrefBool(DKKeyPublishTimeEnabled))) return native;
    if (DKPrefBool(DKKeyPublishTimeEnabled) && ![time containsString:@":"]) {
        time = DKCommentClock(comment) ?: time;
    }
    time = [time stringByTrimmingCharactersInSet:spaces];
    if (!place.length && DKPrefBool(DKKeyPublishLocationEnabled)) {
        place = DKCommentRegion(comment);
    }
    if (!place.length || [time containsString:place]) return time;
    return time.length ? [NSString stringWithFormat:@"%@ · %@", time, place] : place;
}

static void DKCommentRestoreLine(UICollectionViewCell *cell) {
    DKCommentLine *line = objc_getAssociatedObject(cell, &kDKCommentLineKey);
    if (!line) return;
    [line restore];
    objc_setAssociatedObject(cell, &kDKCommentLineKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static id DKBoundComment(UICollectionViewCell *cell) {
    id comment = DKCommentForCell(cell);
    if (comment) return comment;
    // 首次布局时列表可能还没有为 cell 分配 indexPath，读取当前行已绑定的模型。
    for (NSString *key in @[@"commentModel", @"comment", @"model"]) {
        if (![cell respondsToSelector:NSSelectorFromString(key)]) continue;
        id candidate = DKMediaValue(cell, key);
        if ([candidate isKindOfClass:NSClassFromString(@"AWECommentModel")]) return candidate;
    }
    return nil;
}

static void DKCommentLayoutLine(UICollectionViewCell *cell) {
    DKCommentLine *line = objc_getAssociatedObject(cell, &kDKCommentLineKey);
    if (!cell.window || !(DKPrefBool(DKKeyPublishTimeEnabled) || DKPrefBool(DKKeyPublishLocationEnabled))
        || !DKCommentOpenedFromFriends(cell)) {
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
    if (!time || time.hidden || CGRectIsEmpty(time.bounds)) return;
    id comment = DKBoundComment(cell);
    NSAttributedString *original = line.original ?: time.attributedText;
    if (!original && time.text.length) original = [[NSAttributedString alloc] initWithString:time.text];
    NSString *text = comment ? DKCommentLineText(comment, original.string ?: @"") : nil;
    if (!text.length || [original.string isEqualToString:text]) {
        if (line) DKCommentRestoreLine(cell);
        return;
    }
    if (!line) {
        line = [DKCommentLine new];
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
    CGFloat available = right - CGRectGetMinX(tf) - (hasReply ? CGRectGetWidth(rf) + gap : 0);
    if (available < CGRectGetWidth(tf)) {
        DKCommentRestoreLine(cell);
        return;
    }
    if (![time.text isEqualToString:text]) {
        NSDictionary *attributes = original.length ? [original attributesAtIndex:0 effectiveRange:NULL] : nil;
        time.attributedText = [[NSAttributedString alloc] initWithString:text attributes:attributes];
        line.displayed = text;
    }
    tf.size.width = MIN(available, MAX(CGRectGetWidth(tf), ceil([time sizeThatFits:CGSizeMake(CGFLOAT_MAX, tf.size.height)].width)));
    if (hasReply) rf.origin.x = CGRectGetMaxX(tf) + gap;
    if (!CGRectEqualToRect(time.frame, tf)) time.frame = tf;
    if (hasReply && !CGRectEqualToRect(reply.frame, rf)) reply.frame = rf;
    line.placedTime = time.frame;
    line.placedReply = reply.frame;
}

#if DK_ENABLE_DIAGNOSTICS
static NSHashTable<UICollectionViewCell *> *gCommentCells;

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
        NSString *region = comment ? DKCommentRegion(comment, &key) : nil;
        BOOL friends = DKCommentOpenedFromFriends(cell);
        BOOL shown = time && !time.hidden && time.alpha > 0.01 && !CGRectIsEmpty(time.bounds);
        BOOL inLine = region.length && [time.text containsString:region];
        BOOL clipped = shown && [time sizeThatFits:CGSizeMake(CGFLOAT_MAX, time.bounds.size.height)].width > time.bounds.size.width + 1;
        NSString *result = !shown ? @"time_view_missing" : inLine ? (clipped ? @"clipped" : @"displayed")
            : !enabled ? @"location_disabled" : !friends ? @"not_friends" : !comment ? @"model_missing"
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
#if DK_ENABLE_DIAGNOSTICS
    if (cell.window) [gCommentCells addObject:cell];
    else [gCommentCells removeObject:cell];
#endif
    if (cell.window && DKCommentOpenedFromFriends(cell)) [cell setNeedsLayout];
    else DKCommentRestoreLine(cell);
}
- (void)prepareForReuse {
    DKCommentRestoreLine(self);
    %orig;
}
%end
%end

%ctor {
#if DK_ENABLE_DIAGNOSTICS
    gCommentCells = [NSHashTable weakObjectsHashTable];
#endif
    Class cell = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell");
    if ([cell isSubclassOfClass:UICollectionViewCell.class]) {
        %init(DKFriendCommentRows, DKFriendCommentCell = cell);
    }
}
