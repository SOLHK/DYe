#import "DKPlaybackButtonContent.h"
#import "DKGlassFlexView.h"
#import <math.h>

@implementation DKPlaybackButtonContent {
    UIImageView *_icon;
    UIImageView *_arrow;
}
- (instancetype)initWithSymbol:(NSString *)symbol {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.tintColor = [symbol isEqualToString:@"flame.fill"] ? UIColor.systemYellowColor : UIColor.whiteColor;
        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        _titleLabel.textColor = _icon.tintColor;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.numberOfLines = 1;
        _arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
        _arrow.contentMode = UIViewContentModeScaleAspectFit;
        _arrow.tintColor = [_icon.tintColor colorWithAlphaComponent:0.7];
        [self addSubview:_icon];
        [self addSubview:_titleLabel];
        [self addSubview:_arrow];
    }
    return self;
}
- (void)setTitle:(NSString *)title {
    if (![_titleLabel.text isEqualToString:title]) _titleLabel.text = title;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
    BOOL circle = fabs(width - height) < 0.5;
    _titleLabel.hidden = _arrow.hidden = circle;
    _icon.frame = CGRectMake(circle ? (width - 18) / 2 : 10, (height - 18) / 2, 18, 18);
    _titleLabel.frame = CGRectMake(34, 0, MAX(0, width - 58), height);
    _arrow.frame = CGRectMake(width - 20, (height - 12) / 2, 10, 12);
}
@end

static void DKPlaybackCollectTitles(UIView *view, NSMutableArray<NSString *> *parts) {
    if (view.hidden || view.alpha <= 0.01 || CGRectIsEmpty(view.bounds)
        || [view isKindOfClass:DKPlaybackButtonContent.class] || [view isKindOfClass:DKGlassFlexView.class]) return;
    NSString *text = nil;
    if ([view isKindOfClass:UIButton.class]) text = ((UIButton *)view).currentTitle;
    else if ([view respondsToSelector:@selector(text)]) text = [(id)view text];
    if ([text isKindOfClass:NSString.class] && text.length) {
        [parts addObject:[text stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""]];
        return;
    }
    NSArray<UIView *> *children = [view.subviews sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat x = CGRectGetMinX(a.frame), y = CGRectGetMinX(b.frame);
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    for (UIView *child in children) DKPlaybackCollectTitles(child, parts);
}

NSString *DKPlaybackButtonTitle(UIView *row) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    DKPlaybackCollectTitles(row, parts);
    return [parts componentsJoinedByString:@" · "];
}
