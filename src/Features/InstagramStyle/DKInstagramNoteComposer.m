//
//  DKInstagramNoteComposer.m
//  DYKiller / Dye
//

#import "DKInstagramNoteComposer.h"

NSNotificationName const DKInstagramSelfNoteDidChangeNotification = @"DKInstagramSelfNoteDidChangeNotification";
static NSString *const kDKInsSelfNoteDefaultsKey = @"DYKillerInsSelfNoteText";

NSString *DKInstagramReadSelfNote(void) {
    NSString *val = [NSUserDefaults.standardUserDefaults stringForKey:kDKInsSelfNoteDefaultsKey];
    NSString *trimmed = [val stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length > 0 ? trimmed : nil;
}

void DKInstagramSaveSelfNote(NSString *noteText) {
    NSString *trimmed = [noteText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length > 60) {
        trimmed = [trimmed substringToIndex:60];
    }
    if (trimmed.length > 0) {
        [NSUserDefaults.standardUserDefaults setObject:trimmed forKey:kDKInsSelfNoteDefaultsKey];
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kDKInsSelfNoteDefaultsKey];
    }
    [NSUserDefaults.standardUserDefaults synchronize];
    [NSNotificationCenter.defaultCenter postNotificationName:DKInstagramSelfNoteDidChangeNotification object:nil];
}

#pragma mark - 思考云朵便签气泡

@implementation DKInstagramNoteBubbleView {
    UIView *_pillView;
    UILabel *_label;
    UIView *_dotLarge;
    UIView *_dotSmall;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;
        _placeholderText = @"分享想法...";

        _pillView = [[UIView alloc] init];
        _pillView.userInteractionEnabled = NO;
        _pillView.layer.cornerRadius = 15.0;
        if (@available(iOS 13.0, *)) {
            _pillView.layer.cornerCurve = kCACornerCurveContinuous;
        }
        _pillView.layer.shadowColor = UIColor.blackColor.CGColor;
        _pillView.layer.shadowOpacity = 0.11f;
        _pillView.layer.shadowRadius = 8.0;
        _pillView.layer.shadowOffset = CGSizeMake(0.0, 2.0);
        [self addSubview:_pillView];

        _label = [[UILabel alloc] init];
        _label.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        _label.numberOfLines = 2;
        _label.textAlignment = NSTextAlignmentCenter;
        _label.userInteractionEnabled = NO;
        [_pillView addSubview:_label];

        _dotLarge = [[UIView alloc] init];
        _dotLarge.userInteractionEnabled = NO;
        _dotLarge.layer.cornerRadius = 4.0;
        _dotLarge.layer.shadowColor = UIColor.blackColor.CGColor;
        _dotLarge.layer.shadowOpacity = 0.08f;
        _dotLarge.layer.shadowRadius = 2.0;
        _dotLarge.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        [self addSubview:_dotLarge];

        _dotSmall = [[UIView alloc] init];
        _dotSmall.userInteractionEnabled = NO;
        _dotSmall.layer.cornerRadius = 2.25;
        _dotSmall.layer.shadowColor = UIColor.blackColor.CGColor;
        _dotSmall.layer.shadowOpacity = 0.08f;
        _dotSmall.layer.shadowRadius = 1.5;
        _dotSmall.layer.shadowOffset = CGSizeMake(0.0, 0.5);
        [self addSubview:_dotSmall];

        [self refreshAppearance];
    }
    return self;
}

- (void)setNoteText:(NSString *)noteText {
    _noteText = [noteText copy];
    [self refreshAppearance];
    [self setNeedsLayout];
}

- (void)setPlaceholderText:(NSString *)placeholderText {
    _placeholderText = placeholderText.length ? [placeholderText copy] : @"分享想法...";
    [self refreshAppearance];
    [self setNeedsLayout];
}

- (void)setDarkTheme:(BOOL)darkTheme {
    if (_darkTheme == darkTheme) return;
    _darkTheme = darkTheme;
    [self refreshAppearance];
}

- (void)refreshAppearance {
    BOOL hasNote = (_noteText.length > 0);
    _label.text = hasNote ? _noteText : _placeholderText;

    UIColor *bg = _darkTheme
        ? [UIColor colorWithRed:38.0 / 255.0 green:38.0 / 255.0 blue:42.0 / 255.0 alpha:0.98]
        : [UIColor colorWithWhite:1.0 alpha:0.99];
    UIColor *border = _darkTheme
        ? [UIColor colorWithWhite:1.0 alpha:0.10]
        : [UIColor colorWithWhite:0.0 alpha:0.04];
    UIColor *fg = hasNote
        ? (_darkTheme ? UIColor.whiteColor : [UIColor colorWithWhite:0.08 alpha:1.0])
        : (_darkTheme ? [UIColor colorWithWhite:0.62 alpha:1.0] : [UIColor colorWithWhite:0.52 alpha:1.0]);

    _label.font = [UIFont systemFontOfSize:11.0 weight:(hasNote ? UIFontWeightMedium : UIFontWeightRegular)];
    _pillView.backgroundColor = bg;
    _pillView.layer.borderWidth = _darkTheme ? 0.5 : 0.0;
    _pillView.layer.borderColor = border.CGColor;
    _label.textColor = fg;
    _dotLarge.backgroundColor = bg;
    _dotSmall.backgroundColor = bg;
}

- (CGSize)preferredBubbleSizeWithMaxWidth:(CGFloat)maxWidth {
    CGFloat capW = MAX(68.0, maxWidth);
    CGSize textSz = [_label sizeThatFits:CGSizeMake(capW - 20.0, 34.0)];
    CGFloat pillW = MAX(66.0, MIN(capW, ceil(textSz.width) + 20.0));
    CGFloat pillH = MAX(28.0, MIN(42.0, ceil(textSz.height) + 12.0));
    return CGSizeMake(pillW, pillH + 10.0);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w <= 4.0 || h <= 10.0) return;

    CGFloat pillH = MAX(24.0, h - 10.0);
    _pillView.frame = CGRectMake(0.0, 0.0, w, pillH);
    _pillView.layer.cornerRadius = MIN(16.0, pillH * 0.46);
    _label.frame = CGRectInset(_pillView.bounds, 9.0, 4.0);

    _dotLarge.frame = CGRectMake(14.0, pillH - 2.5, 8.0, 8.0);
    _dotSmall.frame = CGRectMake(21.0, pillH + 5.5, 4.5, 4.5);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.14 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.94, 0.94) : CGAffineTransformIdentity;
    } completion:nil];
}

@end

#pragma mark - 便签编辑浮层

@interface DKInsNoteComposerOverlay : UIView <UITextFieldDelegate>
@property (nonatomic, copy, nullable) void (^onSaved)(NSString * _Nullable text);
@end

@implementation DKInsNoteComposerOverlay {
    UIView *_backdrop;
    UIView *_card;
    UITextField *_textField;
    UILabel *_counterLabel;
    BOOL _dismissing;
}

- (instancetype)initWithFrame:(CGRect)frame avatarImage:(UIImage *)avatarImage {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        BOOL dark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);

        _backdrop = [[UIView alloc] initWithFrame:self.bounds];
        _backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.46];
        _backdrop.alpha = 0.0;
        [_backdrop addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCancel)]];
        [self addSubview:_backdrop];

        _card = [[UIView alloc] init];
        _card.backgroundColor = dark
            ? [UIColor colorWithRed:28.0 / 255.0 green:28.0 / 255.0 blue:31.0 / 255.0 alpha:1.0]
            : UIColor.whiteColor;
        _card.layer.cornerRadius = 24.0;
        if (@available(iOS 13.0, *)) {
            _card.layer.cornerCurve = kCACornerCurveContinuous;
        }
        _card.layer.shadowColor = UIColor.blackColor.CGColor;
        _card.layer.shadowOpacity = 0.24f;
        _card.layer.shadowRadius = 20.0;
        _card.layer.shadowOffset = CGSizeMake(0.0, 10.0);
        [self addSubview:_card];

        UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        cancelBtn.tag = 10;
        [cancelBtn setTitle:@"取消" forState:UIControlStateNormal];
        [cancelBtn setTitleColor:(dark ? [UIColor colorWithWhite:0.75 alpha:1.0] : [UIColor colorWithWhite:0.42 alpha:1.0])
                        forState:UIControlStateNormal];
        cancelBtn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        [cancelBtn addTarget:self action:@selector(handleCancel) forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:cancelBtn];

        UILabel *titleLbl = [[UILabel alloc] init];
        titleLbl.tag = 11;
        titleLbl.text = @"新便签";
        titleLbl.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
        titleLbl.textColor = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.10 alpha:1.0];
        titleLbl.textAlignment = NSTextAlignmentCenter;
        [_card addSubview:titleLbl];

        UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        saveBtn.tag = 12;
        [saveBtn setTitle:@"分享" forState:UIControlStateNormal];
        [saveBtn setTitleColor:[UIColor colorWithRed:0.0 green:149.0 / 255.0 blue:246.0 / 255.0 alpha:1.0]
                      forState:UIControlStateNormal];
        saveBtn.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        [saveBtn addTarget:self action:@selector(handleSave) forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:saveBtn];

        UIImageView *av = [[UIImageView alloc] init];
        av.tag = 13;
        av.image = avatarImage;
        av.contentMode = UIViewContentModeScaleAspectFill;
        av.clipsToBounds = YES;
        av.layer.cornerRadius = 30.0;
        av.backgroundColor = dark ? [UIColor colorWithWhite:0.20 alpha:1.0] : [UIColor colorWithWhite:0.92 alpha:1.0];
        [_card addSubview:av];

        _textField = [[UITextField alloc] init];
        _textField.text = DKInstagramReadSelfNote();
        _textField.placeholder = @"分享你的想法...";
        _textField.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        _textField.textColor = dark ? UIColor.whiteColor : [UIColor colorWithWhite:0.10 alpha:1.0];
        _textField.backgroundColor = dark
            ? [UIColor colorWithWhite:1.0 alpha:0.08]
            : [UIColor colorWithWhite:0.0 alpha:0.05];
        _textField.layer.cornerRadius = 14.0;
        _textField.textAlignment = NSTextAlignmentCenter;
        _textField.returnKeyType = UIReturnKeyDone;
        _textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        _textField.delegate = self;
        [_textField addTarget:self action:@selector(handleTextChanged) forControlEvents:UIControlEventEditingChanged];
        [_card addSubview:_textField];

        _counterLabel = [[UILabel alloc] init];
        _counterLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightMedium];
        _counterLabel.textColor = dark ? [UIColor colorWithWhite:0.55 alpha:1.0] : [UIColor colorWithWhite:0.50 alpha:1.0];
        _counterLabel.textAlignment = NSTextAlignmentCenter;
        [_card addSubview:_counterLabel];

        [self updateCounter];
    }
    return self;
}

- (void)updateCounter {
    NSUInteger len = _textField.text.length;
    _counterLabel.text = [NSString stringWithFormat:@"%lu / 60 · 留空分享可清除便签", (unsigned long)len];
}

- (void)handleTextChanged {
    if (_textField.text.length > 60) {
        _textField.text = [_textField.text substringToIndex:60];
    }
    [self updateCounter];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    (void)textField;
    [self handleSave];
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat cardW = MIN(340.0, w - 36.0);
    CGFloat cardH = 230.0;
    CGFloat cardY = MAX(self.safeAreaInsets.top + 38.0, (h - cardH) * 0.34);
    _card.bounds = CGRectMake(0.0, 0.0, cardW, cardH);
    _card.center = CGPointMake(w * 0.5, cardY + cardH * 0.5);

    [_card viewWithTag:10].frame = CGRectMake(12.0, 12.0, 56.0, 32.0);
    [_card viewWithTag:11].frame = CGRectMake(72.0, 12.0, cardW - 144.0, 32.0);
    [_card viewWithTag:12].frame = CGRectMake(cardW - 68.0, 12.0, 56.0, 32.0);
    [_card viewWithTag:13].frame = CGRectMake((cardW - 60.0) * 0.5, 58.0, 60.0, 60.0);
    _textField.frame = CGRectMake(20.0, 134.0, cardW - 40.0, 44.0);
    _counterLabel.frame = CGRectMake(20.0, 186.0, cardW - 40.0, 22.0);
}

- (void)presentAnimated {
    [self layoutIfNeeded];
    _card.alpha = 0.0;
    _card.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.26 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_backdrop.alpha = 1.0;
        self->_card.alpha = 1.0;
        self->_card.transform = CGAffineTransformIdentity;
    } completion:^(__unused BOOL f) {
        [self->_textField becomeFirstResponder];
    }];
}

- (void)dismissAnimatedWithCompletion:(dispatch_block_t)completion {
    if (_dismissing) return;
    _dismissing = YES;
    [_textField resignFirstResponder];
    [UIView animateWithDuration:0.20 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self->_backdrop.alpha = 0.0;
        self->_card.alpha = 0.0;
        self->_card.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(__unused BOOL f) {
        [self removeFromSuperview];
        if (completion) completion();
    }];
}

- (void)handleCancel {
    [self dismissAnimatedWithCompletion:nil];
}

- (void)handleSave {
    NSString *text = _textField.text;
    DKInstagramSaveSelfNote(text);
    void (^cb)(NSString *) = self.onSaved;
    self.onSaved = nil;
    [self dismissAnimatedWithCompletion:^{
        if (cb) cb(DKInstagramReadSelfNote());
    }];
}

@end

void DKInstagramPresentNoteComposer(UIWindow *window,
                                    UIImage *avatarImage,
                                    void (^onSaved)(NSString *text)) {
    if (!window) return;
    DKInsNoteComposerOverlay *overlay = [[DKInsNoteComposerOverlay alloc] initWithFrame:window.bounds
                                                                            avatarImage:avatarImage];
    overlay.onSaved = onSaved;
    [window addSubview:overlay];
    [overlay presentAnimated];
}
