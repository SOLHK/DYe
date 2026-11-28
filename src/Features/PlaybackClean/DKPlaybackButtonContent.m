#import "DKPlaybackButtonContent.h"
#import "DKGlassFlexView.h"
#import "DKVideoStyleSurface.h"
#import <math.h>

@implementation DKPlaybackButtonContent {
    UIImageView *_icon;
    UIImageView *_arrow;
    BOOL _isFlame;
}
- (instancetype)initWithSymbol:(NSString *)symbol {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _isFlame = [symbol isEqualToString:@"flame.fill"];
        _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.numberOfLines = 1;
        _arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
        _arrow.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_icon];
        [self addSubview:_titleLabel];
        [self addSubview:_arrow];
        [self dk_applyInk];
    }
    return self;
}
- (void)dk_applyInk {
    UIColor *primary = nil;
    if (_darkInk) {
        primary = _isFlame
            ? [UIColor colorWithRed:224.0 / 255.0 green:82.0 / 255.0 blue:50.0 / 255.0 alpha:1.0]
            : DKVideoMatteInkColor(YES);
    } else {
        primary = _isFlame ? UIColor.systemYellowColor : UIColor.whiteColor;
    }
    _icon.tintColor = primary;
    _titleLabel.textColor = primary;
    _arrow.tintColor = [primary colorWithAlphaComponent:0.65];
}
- (void)setDarkInk:(BOOL)darkInk {
    if (_darkInk == darkInk) return;
    _darkInk = darkInk;
    [self dk_applyInk];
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
