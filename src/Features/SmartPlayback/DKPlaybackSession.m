#import "DKPlaybackSession.h"
#import "DKSmartPlayback.h"
#import "DKDiagnosticRecorder.h"
#import "DKSettings.h"
#import "DKGlassGuard.h"
#import "DKUtils.h"
#import "DKContentFilter.h"
#import <objc/message.h>

// Aweme 41.7: TTVideoEngineOwnPlayer.prepareToPlaySetPlayer passes
// enablePlaySpeedExtend to the running TTAVPlayer as integer option 347.
// The property setter on its own only changes the next preparation.
static void DKPBSetExtendedRange(id player, BOOL enabled) {
    ((void (*)(id, SEL, int, int))objc_msgSend)(player, @selector(setIntValue:forKey:), enabled, 347);
}

static void DKPBPresent(UIViewController *vc, UIAlertController *menu) {
    menu.popoverPresentationController.sourceView = vc.view;
    menu.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(vc.view.bounds), CGRectGetMidY(vc.view.bounds), 1, 1);
    DKSettingsApplyAppearance(menu, vc);
    [vc presentViewController:menu animated:YES completion:nil];
}

void DKPBPresentRates(UIViewController *presenter, NSString *title, NSString *note, double current, void (^commit)(double)) {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:note preferredStyle:UIAlertControllerStyleActionSheet];
    BOOL presetSelected = NO;
    for (NSNumber *preset in [DKSmartPlaybackEngine standardSpeedPresets]) {
        double value = preset.doubleValue;
        BOOL selected = fabs(current - value) < 0.005;
        presetSelected |= selected;
        NSString *text = [NSString stringWithFormat:@"%@x%@", DKPBRateText(value), selected ? @" ✓" : @""];
        [sheet addAction:[UIAlertAction actionWithTitle:text style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { commit(value); }]];
    }
    NSString *custom = !presetSelected && isfinite(current) && current > 0
        ? [NSString stringWithFormat:@"自定义 %@x ✓", DKPBRateText(current)] : @"自定义倍速…";
    [sheet addAction:[UIAlertAction actionWithTitle:custom style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *input = [UIAlertController alertControllerWithTitle:@"自定义倍速"
            message:@"0.25 至 10 倍，最多两位小数。例如 1.35、3.25 或 6.8。" preferredStyle:UIAlertControllerStyleAlert];
        [input addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.keyboardType = UIKeyboardTypeDecimalPad;
            if (isfinite(current) && current > 0) field.text = DKPBRateText(current);
        }];
        __weak UIAlertController *weakInput = input;
        [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [input addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            double value = DKPBParseSpeed(weakInput.textFields.firstObject.text);
            if (isfinite(value)) commit(value);
            else DKPBShowPrompt(presenter, @"输入无效", @"请填写 0.25 至 10 的数字，最多两位小数");
        }]];
        DKPBPresent(presenter, input);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    DKPBPresent(presenter, sheet);
}

static NSString *DKPBTimeText(double seconds) {
    if (!isfinite(seconds)) return @"未设";
    long long ms = llround(seconds * 1000);
    return [NSString stringWithFormat:@"%lld:%02lld.%03lld", ms / 60000, (ms / 1000) % 60, ms % 1000];
}

static NSNumber *DKPBNumber(double value) { return isfinite(value) && value > 0 ? @(value) : nil; }

@implementation DKPlaybackSession

- (instancetype)init {
    if ((self = [super init])) {
        _beforeWrite = _accepted = _reported = _measured = _beforePress = NAN;
        segment.a = segment.b = NAN;
    }
    return self;
}

- (void)dealloc {
    DKPBSetExtendedRange(_extendedPlayer, NO);
    if (_enabledController)
        ((void (*)(id, SEL, BOOL))objc_msgSend)(_enabledController, @selector(setPlayerChangePlaybackSpeedEnabled:), NO);
    [_timer invalidate];
    [_marks removeFromSuperview];
    [_cancel removeFromSuperview];
}

// Match the native speed menu on 417015. The proxy also changes the
// prepare configuration, so modify only its active backend and remember
// whether this session actually switched it on.
- (void)enableRateSelectionOn:(id)controller {
    SEL setter = @selector(setPlayerChangePlaybackSpeedEnabled:);
    id previous = _enabledController;
    if (previous && previous != controller) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(previous, setter, NO);
        _enabledController = nil;
    }
    if (!controller) return;
    SEL getter = DKFilterIsClass(controller, @"BDSimUniPlayer") ?
        @selector(uniChangePlaybackSpeedEnabled) : @selector(changePlaybackSpeedEnabled);
    Class cls = object_getClass(controller);
    if (!DKFilterMethod(cls, getter, "B", @[]) || !DKFilterMethod(cls, setter, "v", @[@"B"]) ||
        DKFilterBool(controller, getter)) return;
    _enablingRate = YES;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(controller, setter, YES);
    _enablingRate = NO;
    if (DKFilterBool(controller, getter)) _enabledController = controller;
}

- (BOOL)prepareSpeedRange:(double)input {
    id player = input > 3 ? (DKFilterIsClass(_engineTarget, @"TTVideoEngineOwnPlayer")
        ? _engineTarget : DKFilterObject(_engineTarget, @selector(player))) : nil;
    id previous = _extendedPlayer;
    if (previous && previous != player) {
        DKPBSetExtendedRange(previous, NO);
        _extendedPlayer = nil;
    }
    if (!player || !DKFilterIsClass(player, @"TTVideoEngineOwnPlayer")) return NO;
    Class cls = object_getClass(player);
    if (!DKFilterMethod(cls, @selector(enablePlaySpeedExtend), "B", @[]) ||
        !DKFilterMethod(cls, @selector(setIntValue:forKey:), "v", @[@"i", @"i"])) return NO;
    if (!DKFilterBool(player, @selector(enablePlaySpeedExtend))) {
        DKPBSetExtendedRange(player, YES);
        if (!DKFilterBool(player, @selector(enablePlaySpeedExtend))) return NO;
        _extendedPlayer = player; // Never turn off an option already enabled by the host.
    }
    return YES;
}

- (void)report:(NSString *)event {
    if (!DKDiagnosticRecorderIsEnabled()) return;
    NSMutableDictionary *fields = [@{@"long_press":@(_pressing), @"locked":@(_locked),
        @"selector":_matched ?: @"none", @"reason":_failure ?: @"", @"segment":@(_active)} mutableCopy];
    fields[@"requested"] = DKPBNumber(_requested);
    fields[@"source"] = _rateSource;
    fields[@"gesture"] = _gestureSource;
    fields[@"native_selector"] = _nativeSource;
    fields[@"native_request"] = DKPBNumber(_nativeRate);
    fields[@"override_selector"] = _overrideSource;
    fields[@"override_request"] = DKPBNumber(_overrideRate);
    fields[@"kernel"] = _kernelName;
    fields[@"tt_dasp_speed_flag"] = _dynamicSpeedFlag;
    if (_enabledController) fields[@"enabled_rate_on"] = NSStringFromClass(object_getClass(_enabledController));
    if (_pressRate > 0) fields[@"press_setting"] = @(_pressRate);
    fields[@"accepted_readback"] = DKPBNumber(_accepted);
    fields[@"reported"] = DKPBNumber(_reported);
    fields[@"kernel_reported"] = DKPBNumber(_realSpeed);
    fields[@"callback"] = _callbackSource;
    fields[@"measured"] = DKPBNumber(_measured);
    if (_engineTarget) fields[@"engine"] = NSStringFromClass(object_getClass(_engineTarget));
    if (_requested > 3 && [_engineTarget isKindOfClass:NSClassFromString(@"TTVideoEngine")])
        fields[@"speed_range_extended"] = @(_extended);
    if (_engineTried) fields[@"engine_input"] = DKPBNumber(_engineInput);
    if ([event hasPrefix:@"segment_"] && isfinite(segment.a) && isfinite(segment.b)) {
        fields[@"a"] = @(segment.a);
        fields[@"b"] = @(segment.b);
        double position = DKPBPosition(self);
        if (isfinite(position)) fields[@"position"] = @(position);
    }
    if (samples.count >= 2) {
        fields[@"wall_seconds"] = @(samples.lastWall - samples.wall);
        fields[@"media_seconds"] = @(samples.lastMedia - samples.media);
    }
    DKDiagnosticRecordVideoEvent(event, nil, fields);
}

- (void)cancelLoop {
    _active = NO;
    segment.starting = segment.pending = NO;
    _generation++;
    [self refreshMarks];
    [self report:@"segment_cancel"];
    DKPBWake(self);
}

- (void)clearSegment {
    segment = (DKSegmentClock){.a = NAN, .b = NAN};
    [self cancelLoop];
    [[DKSmartPlaybackEngine shared] saveSegmentFrom:NAN to:NAN work:_workID];
}

- (void)refreshMarks {
    UIView *slider = _slider;
    if ((!isfinite(segment.a) && !isfinite(segment.b)) || !(_duration > 0)) {
        [_marks removeFromSuperview];
        [_cancel removeFromSuperview];
        return;
    }
    if (!_marks) {
        _marks = [UIView new];
        _marks.userInteractionEnabled = NO;
        _marks.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        for (NSString *title in @[@"A", @"B"]) {
            UILabel *mark = [UILabel new];
            mark.text = title;
            mark.font = [UIFont boldSystemFontOfSize:10];
            mark.textColor = UIColor.blackColor;
            mark.textAlignment = NSTextAlignmentCenter;
            mark.backgroundColor = [title isEqual:@"A"] ? UIColor.systemMintColor : UIColor.systemYellowColor;
            mark.layer.cornerRadius = 4;
            mark.clipsToBounds = YES;
            [_marks addSubview:mark];
        }
        _cancel = [UIButton buttonWithType:UIButtonTypeSystem];
        _cancel.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
        _cancel.accessibilityHint = @"点按取消片段循环";
        if (@available(iOS 26.0, *)) {
            if (DKGlassOSAvailable()) _cancel.configuration = UIButtonConfiguration.glassButtonConfiguration;
        }
        if (@available(iOS 15.0, *)) {
            if (!_cancel.configuration) _cancel.configuration = UIButtonConfiguration.tintedButtonConfiguration;
        } else {
            _cancel.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.64];
            _cancel.tintColor = UIColor.whiteColor;
            _cancel.layer.cornerRadius = 18;
        }
        [_cancel addTarget:self action:@selector(cancelLoop) forControlEvents:UIControlEventTouchUpInside];
    }
    // Use the native slider's real bounds, including the insets for inline time labels.
    UIView *container = slider.superview;
    if (_marks.superview != container) { [_marks removeFromSuperview]; [container addSubview:_marks]; }
    _marks.frame = slider.frame;
    for (NSUInteger i = 0; i < 2; i++) {
        UIView *mark = _marks.subviews[i];
        double t = i ? segment.b : segment.a;
        mark.hidden = !isfinite(t);
        if (!mark.hidden) mark.frame = CGRectMake(round(t / _duration * CGRectGetWidth(slider.bounds)) - 7, i ? -16 : -12, 14, i ? 20 : 16);
    }
    if (!_active) { [_cancel removeFromSuperview]; return; }
    // The thin progress container rejects hits outside its bounds. Host the cancel button on the HUD.
    UIView *hud = DKPlayInteractionControllerForView(slider).viewIfLoaded;
    if (!hud) {
        for (UIViewController *candidate in _leaf.parentViewController.parentViewController.childViewControllers) {
            if ([candidate isKindOfClass:NSClassFromString(@"AWEPlayInteractionViewController")]) {
                hud = candidate.viewIfLoaded;
                break;
            }
        }
    }
    if (!hud) return;
    if (_cancel.superview != hud) [hud addSubview:_cancel];
    NSString *title = [NSString stringWithFormat:@"↻ %@ – %@  ×", DKPBTimeText(segment.a), DKPBTimeText(segment.b)];
    if (![_cancel.currentTitle isEqual:title]) [_cancel setTitle:title forState:UIControlStateNormal];
    CGFloat width = MIN(CGRectGetWidth(hud.bounds) - 32, MAX(190, _cancel.intrinsicContentSize.width + 24));
    CGFloat y = slider.window ? CGRectGetMinY([slider convertRect:slider.bounds toView:hud]) :
        CGRectGetHeight(hud.bounds) - hud.safeAreaInsets.bottom - 60;
    _cancel.frame = CGRectMake((CGRectGetWidth(hud.bounds) - width) / 2, MAX(hud.safeAreaInsets.top, y - 70), width, 40);
}

- (void)setPoint:(double)t end:(BOOL)end {
    if (DKPBCurrentSession(_workID, NO) != self || ![DKSmartPlaybackEngine shared].allowsSegments) return;
    double a = end ? segment.a : t, b = end ? t : segment.b;
    if (!(t >= 0 && t <= _duration) || (end ? t == 0 : t == _duration) || (isfinite(a) && isfinite(b) && a >= b)) {
        DKPBShowPrompt(_leaf, @"时间无效", @"请确保 0 ≤ A < B ≤ 视频时长");
        return;
    }
    segment = (DKSegmentClock){.a = a, .b = b};
    _generation++;
    if (DKSegmentValid(a, b, _duration))
        [[DKSmartPlaybackEngine shared] saveSegmentFrom:a to:b work:_workID];
    [self refreshMarks];
    DKPBWake(self);
    [self showMenu];
}

- (void)showMenu {
    if (DKPBCurrentSession(_workID, NO) != self || ![DKSmartPlaybackEngine shared].allowsSegments) return;
    UIViewController *vc = _leaf.viewIfLoaded.window.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    double position = DKPBPosition(self);
    if (!isfinite(position) || !isfinite(_duration) || _duration <= 0 || ![DKSmartPlaybackEngine shared].seekCapabilityVerified) {
        DKPBShowPrompt(_leaf, @"片段循环不可用", @"此作品没有可靠的时长、时间轴或跳转接口");
        return;
    }
    NSString *note = [NSString stringWithFormat:@"A %@  →  B %@\n当前 %@ / %@", DKPBTimeText(segment.a), DKPBTimeText(segment.b),
                      DKPBTimeText(position), DKPBTimeText(_duration)];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"片段循环" message:note preferredStyle:UIAlertControllerStyleActionSheet];
    __weak DKPlaybackSession *weakSession = self;
    for (NSUInteger i = 0; i < 2; i++) {
        BOOL end = i == 1;
        NSString *point = end ? @"终点 B" : @"起点 A";
        [menu addAction:[UIAlertAction actionWithTitle:[@"用当前进度设为" stringByAppendingString:point] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSession setPoint:DKPBPosition(weakSession) end:end];
        }]];
        [menu addAction:[UIAlertAction actionWithTitle:[@"手动输入" stringByAppendingString:point] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            UIAlertController *input = [UIAlertController alertControllerWithTitle:point message:@"输入秒数或分:秒，例如 10.25、1:03.500" preferredStyle:UIAlertControllerStyleAlert];
            [input addTextFieldWithConfigurationHandler:^(UITextField *field) { field.keyboardType = UIKeyboardTypeNumbersAndPunctuation; }];
            __weak UIAlertController *weakInput = input;
            [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [input addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *ok) {
                [weakSession setPoint:DKPBParseTime(weakInput.textFields.firstObject.text) end:end];
            }]];
            DKPBPresent(vc, input);
        }]];
    }
    if (_active) {
        [menu addAction:[UIAlertAction actionWithTitle:@"取消循环" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) { [weakSession cancelLoop]; }]];
    } else if (DKSegmentValid(segment.a, segment.b, _duration)) {
        [menu addAction:[UIAlertAction actionWithTitle:@"开启片段循环" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            DKPBStartSegment(weakSession);
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"清除本条记录" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { [weakSession clearSegment]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleCancel handler:nil]];
    DKPBPresent(vc, menu);
}
@end
