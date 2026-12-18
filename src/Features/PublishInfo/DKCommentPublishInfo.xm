// 朋友分栏评论使用已有时间行。只读当前评论的发布时间与公开属地。
#import "DKFeedPagingBridge.h"
#import "DKKeys.h"
#import "DKMediaResolver.h"
#import "DKMediaSaveRuntime.h"
#import "DKPublishRegion.h"
#import "DKUtils.h"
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

static NSString *DKCommentLineText(id comment, NSString *native) {
    NSRange dot = [native rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"·•"]];
    NSString *time = dot.location == NSNotFound ? native : [native substringToIndex:dot.location];
    NSString *place = dot.location == NSNotFound ? nil : [native substringFromIndex:NSMaxRange(dot)];
    if (place.length && ([time containsString:@":"] || !DKPrefBool(DKKeyPublishTimeEnabled))) return native;
    if (DKPrefBool(DKKeyPublishTimeEnabled) && ![time containsString:@":"]) {
        time = DKCommentClock(comment) ?: time;
    }
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    time = [time stringByTrimmingCharactersInSet:spaces];
    place = [place stringByTrimmingCharactersInSet:spaces];
    if (!place.length && DKPrefBool(DKKeyPublishLocationEnabled)) {
        for (NSString *key in @[@"ipLabel", @"ipAttribution", @"ip_label"]) {
            if (![comment respondsToSelector:NSSelectorFromString(key)]) continue;
            place = DKPublishRegionName(nil, nil, DKMediaValue(comment, key), nil, nil);
            if (place.length) break;
        }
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

static void DKCommentLayoutLine(UICollectionViewCell *cell) {
    DKCommentLine *line = objc_getAssociatedObject(cell, &kDKCommentLineKey);
    if (!cell.window || DKFeedPagingCurrentScene() != DKSmartFeedSceneFriends
        || !(DKPrefBool(DKKeyPublishTimeEnabled) || DKPrefBool(DKKeyPublishLocationEnabled))) {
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
    id comment = DKCommentForCell(cell);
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

@interface DKFriendCommentCell : UICollectionViewCell @end
%group DKFriendCommentRows
%hook DKFriendCommentCell
- (void)layoutSubviews {
    %orig;
    DKCommentLayoutLine(self);
}
- (void)didMoveToWindow {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    if (cell.window && DKFeedPagingCurrentScene() == DKSmartFeedSceneFriends) [cell setNeedsLayout];
    else DKCommentRestoreLine(cell);
}
- (void)prepareForReuse {
    DKCommentRestoreLine(self);
    %orig;
}
%end
%end

%ctor {
    Class cell = NSClassFromString(@"AWECommentPanelListSwiftImpl.CommentNewCell");
    if ([cell isSubclassOfClass:UICollectionViewCell.class]) {
        %init(DKFriendCommentRows, DKFriendCommentCell = cell);
    }
}
