//
//  DKSmartPlaybackSettings.xm
//  智能播放控制与自动化设置页（默认全部不开启新增自动化，零修改动态 Dock）。
//

#import "DKSmartPlayback.h"
#import "DKFeedPagingBridge.h"
#import "DKSettings.h"
#import <math.h>

static void DKPBSettingsChanged(void) {
    [[DKSmartPlaybackEngine shared] invalidateConfiguration];
}

static void DKPBSpeedSettingsChanged(void) {
    DKPBSettingsChanged();
    DKSmartPlaybackRefreshCurrentPlayer();
}

static void DKPBShowAlert(UIViewController *presenter, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleDefault handler:nil]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKPBConfirmDestructive(UIViewController *presenter, NSString *title, NSString *message,
                                   NSString *confirmTitle, dispatch_block_t action) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirmTitle style:UIAlertActionStyleDestructive
                                           handler:^(__unused UIAlertAction *a) { if (action) action(); }]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKPBOpenSpeedPicker(UIViewController *presenter, AWESettingItemModel *row) {
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    double current = engine.defaultSpeed;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"默认播放倍速"
        message:@"此处保存首选值。开启「自动应用保存的倍速」后，进入作品时才会使用。要只调整当前作品，可用长按菜单的快捷倍速。"
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak AWESettingItemModel *weakRow = row;
    void (^commit)(double) = ^(double speed) {
        double clamped = [engine clampSpeed:speed];
        [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)llround(clamped * 100.0) forKey:DKSmartPlaybackDefaultSpeedX100Key];
        DKPBSpeedSettingsChanged();
        weakRow.detail = [NSString stringWithFormat:@"%.2gx", clamped];
        DKSettingsReloadCurrentPage();
    };
    for (NSNumber *preset in [DKSmartPlaybackEngine standardSpeedPresets]) {
        double val = preset.doubleValue;
        NSString *title = fabs(val - current) < 0.01 ? [NSString stringWithFormat:@"%.2gx ✓", val] : [NSString stringWithFormat:@"%.2gx", val];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { commit(val); }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"自定义倍速…" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        UIAlertController *input = [UIAlertController alertControllerWithTitle:@"自定义默认倍速"
            message:[NSString stringWithFormat:@"请输入 %.2g – %.2g 之间的倍率（例如 1.35 或 2.5）。", engine.minSupportedSpeed, engine.maxSupportedSpeed]
            preferredStyle:UIAlertControllerStyleAlert];
        [input addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.keyboardType = UIKeyboardTypeDecimalPad;
            f.text = [NSString stringWithFormat:@"%.2g", current];
        }];
        [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakInput = input;
        [input addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            double v = [weakInput.textFields.firstObject.text doubleValue];
            if (!isfinite(v) || v < 0.25 || v > 4.0) {
                DKPBShowAlert(presenter, @"输入无效", @"请输入 0.25 至 4.0 之间的有效倍速。");
                return;
            }
            commit(v);
        }]];
        DKSettingsApplyAppearance(input, presenter);
        [presenter presentViewController:input animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = presenter.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
    DKSettingsApplyAppearance(sheet, presenter);
    [presenter presentViewController:sheet animated:YES completion:nil];
}

static void DKPBOpenAutoScrollScenes(UIViewController *presenter) {
    NSMutableArray<AWESettingItemModel *> *rows = [NSMutableArray array];
    for (NSNumber *num in DKSmartFeedSupportedScenes()) {
        DKSmartFeedScene scene = (DKSmartFeedScene)num.integerValue;
        NSString *key = DKSmartPlaybackSceneKey(scene);
        [rows addObject:DKSettingsOnChange(
            DKMakeSwitch(key, DKSmartFeedSceneTitle(scene),
                         [NSString stringWithFormat:@"播完行为设为「自动下一条」时，在「%@」启用自动翻页。", DKSmartFeedSceneTitle(scene)]),
            ^{ DKPBSettingsChanged(); })];
    }
    DKSettingsPushNotedSections(presenter, @"自动翻页场景",
        @"所有场景默认关闭。仅当总开关开启且播完行为选择「自动下一条」时按所选场景生效；直播、图文、评论展开、弹窗、拖动与退后台均自动暂停。",
        @[DKSettingsMakeSection(@"分场景启停", nil, rows)]);
}

static void DKPBOpenMain(UIViewController *presenter, AWESettingItemModel *entry) {
    DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
    __weak AWESettingItemModel *weakEntry = entry;
    dispatch_block_t syncEntry = ^{
        weakEntry.detail = engine.isEnabled
            ? [NSString stringWithFormat:@"%@ · %@", engine.automaticallyAppliesSavedSpeed ? [NSString stringWithFormat:@"首选 %.2gx", engine.defaultSpeed] : @"跟随抖音倍速", DKSmartPlaybackEndBehaviorTitle(engine.endBehavior)]
            : @"关闭";
        DKSettingsReloadCurrentPage();
    };

    AWESettingItemModel *enabled = DKSettingsOnChange(
        DKMakeSwitch(DKSmartPlaybackEnabledKey, @"启用智能播放控制",
                     @"启用播放进度和翻页等设置。倍速默认跟随抖音，自动应用须单独开启。"),
        ^{ DKPBSpeedSettingsChanged(); DKNativeAutoPlayPreferencesDidChange(); syncEntry(); });
    AWESettingItemModel *autoSpeed = DKSettingsOnChange(
        DKMakeSwitch(DKSmartPlaybackAutoApplySpeedKey, @"自动应用保存的倍速",
                     @"默认跟随抖音。开启后，进入视频时按下方默认值或记忆模式应用一次。快捷倍速始终可单独调整当前作品。"),
        ^{ DKPBSpeedSettingsChanged(); syncEntry(); });

    AWESettingItemModel *defaultSpeed = DKMakeAction(@"DYKillerPBDefaultSpeed", @"默认播放倍速",
        [NSString stringWithFormat:@"%.2gx", engine.defaultSpeed],
        ^(AWESettingItemModel *item, UIViewController *current) {
            DKPBOpenSpeedPicker(current, item);
            syncEntry();
        });
    AWESettingItemModel *speedMem = DKSettingsOnChange(
        DKMakeChoice(DKSmartPlaybackSpeedMemoryModeKey, @"倍速记忆模式", @[@"仅使用默认倍速", @"记忆上次倍速", @"按作品记忆倍速"]),
        ^{ DKPBSpeedSettingsChanged(); });
    DKSettingsWithInfo(speedMem, @"开启自动应用后生效。仅 DYe 快捷倍速中的主动选择会写入记忆。");
    AWESettingItemModel *quickSpeed = DKSettingsOnChange(
        DKMakeSwitch(DKSmartPlaybackQuickSpeedMenuKey, @"长按菜单快捷倍速",
                     @"在作品长按面板添加快捷倍速入口，不修改现有动态 Dock。"),
        ^{ DKPBSettingsChanged(); });

    AWESettingItemModel *endBehavior = DKSettingsOnChange(
        DKMakeChoice(DKSmartPlaybackEndBehaviorKey, @"循环与播完行为", @[@"跟随原生", @"单条循环", @"播完停止", @"自动下一条"]),
        ^{ DKPBSettingsChanged(); syncEntry(); });
    DKSettingsWithInfo(endBehavior, @"单条循环、播完停止、自动下一条三态严格互斥；同一作品会话与内容过滤自动跳过共享翻页仲裁，用户操作最高优先。");
    AWESettingItemModel *scenesRow = DKMakeAction(@"DYKillerPBAutoScenes", @"自动翻页场景设置", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKPBOpenAutoScrollScenes(c); });
    AWESettingItemModel *delayRow = DKMakeUnitSlider(DKSmartPlaybackAutoScrollDelayTenthsKey, @"播完翻页延迟（0.1秒）",
        @"单位 0.1 秒（5 = 0.5 秒，10 = 1.0 秒，0 = 立即）。期间发生拖动、评论、弹窗或退后台立即取消。",
        0, 100, 5, @" ×0.1s", ^(__unused NSInteger value) { DKPBSettingsChanged(); });
    AWESettingItemModel *manualPauseRow = DKMakeAction(@"DYKillerPBManualPause", @"本次会话自动翻页状态",
        engine.manualAutoScrollPaused ? @"已暂停（点此继续）" : @"运行中（点此暂停）",
        ^(AWESettingItemModel *item, __unused UIViewController *c) {
            engine.manualAutoScrollPaused = !engine.manualAutoScrollPaused;
            if (engine.manualAutoScrollPaused) {
                [[DKFeedPagingArbiter shared] cancelPendingWithReason:DKFeedPagingStopReasonUserCancelled resetConsecutiveSkips:NO];
            }
            item.detail = engine.manualAutoScrollPaused ? @"已暂停（点此继续）" : @"运行中（点此暂停）";
            DKSettingsReloadCurrentPage();
        });

    AWESettingItemModel *progEnable = DKSettingsOnChange(
        DKMakeSwitch(DKSmartPlaybackProgressEnabledKey, @"播放进度记忆",
                     @"按稳定作品 ID 记录播放位置并在下次进入时恢复，完播自动清除；若当前版本无法验证真实 seek 接口将安全停用。"),
        ^{ DKPBSettingsChanged(); });
    AWESettingItemModel *progCap = DKMakeUnitSlider(DKSmartPlaybackProgressCapacityKey, @"进度记忆容量上限",
        @"超出上限按最久未看自动清理。", 50, 5000, 500, @" 条", ^(__unused NSInteger value) { DKPBSettingsChanged(); });
    AWESettingItemModel *progClear = DKSettingsMarkDestructive(DKMakeAction(@"DYKillerPBProgClear", @"清除播放进度记忆",
        [NSString stringWithFormat:@"已存 %lu 条", (unsigned long)engine.progressStore.count],
        ^(AWESettingItemModel *item, UIViewController *c) {
            DKPBConfirmDestructive(c, @"清除播放进度记忆？", @"将清空本地保存的所有作品播放进度。", @"清除", ^{
                [engine.progressStore clearAll];
                item.detail = @"已存 0 条";
                DKSettingsReloadCurrentPage();
            });
        }));

    AWESettingItemModel *statusRow = DKMakeAction(@"DYKillerPBStatus", @"运行状态与接口探测", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) {
            NSString *msg = [NSString stringWithFormat:@"%@\n-- 翻页仲裁 --\n%@",
                             DKSmartPlaybackDiagnostics(), DKFeedPagingBridgeDiagnostics()];
            DKPBShowAlert(c, @"智能播放诊断", msg);
        });
    AWESettingItemModel *resetRow = DKSettingsMarkDestructive(DKMakeAction(@"DYKillerPBResetAll", @"恢复播放控制默认设置", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) {
            DKPBConfirmDestructive(c, @"恢复默认设置？", @"将关闭智能播放控制并重置倍速、自动翻页与进度记忆配置。", @"恢复默认", ^{
                [engine resetAllSettings];
                DKPBSpeedSettingsChanged();
                DKNativeAutoPlayPreferencesDidChange();
                enabled.isSwitchOn = NO;
                autoSpeed.isSwitchOn = NO;
                defaultSpeed.detail = @"1x";
                endBehavior.detail = @"跟随原生";
                syncEntry();
            });
        }));

    DKSettingsPushNotedSections(presenter, @"智能播放控制",
        @"所有自动化功能默认关闭，不修改现有动态 Dock，不包含后台音频/画中画或任何自动互动行为。",
        @[
            DKSettingsMakeSection(@"总控", nil, @[enabled]),
            DKSettingsMakeSection(@"倍速控制", nil, @[autoSpeed, defaultSpeed, speedMem, quickSpeed]),
            DKSettingsMakeSection(@"循环与自动翻页", nil, @[endBehavior, scenesRow, delayRow, manualPauseRow]),
            DKSettingsMakeSection(@"播放进度记忆", nil, @[progEnable, progCap, progClear]),
            DKSettingsMakeSection(@"状态与恢复", nil, @[statusRow, resetRow]),
        ]);
}

%ctor {
    DKSettingsRegister(DKSmartPlaybackSettingsKey, ^AWESettingItemModel *{
        DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
        NSString *detail = engine.isEnabled
            ? [NSString stringWithFormat:@"%@ · %@", engine.automaticallyAppliesSavedSpeed ? [NSString stringWithFormat:@"首选 %.2gx", engine.defaultSpeed] : @"跟随抖音倍速", DKSmartPlaybackEndBehaviorTitle(engine.endBehavior)]
            : @"关闭";
        AWESettingItemModel *item = DKMakeAction(DKSmartPlaybackSettingsKey, @"智能播放控制", detail,
            ^(AWESettingItemModel *row, UIViewController *presenter) { DKPBOpenMain(presenter, row); });
        DKSettingsWithValues(item, DKSmartPlaybackBackupValues(), ^NSString *(NSArray *values, __unused BOOL brief) {
            BOOL on = values.count > 1 && [values[1] isKindOfClass:NSNumber.class] && [values[1] boolValue];
            if (!on) return @"关闭";
            long long sp = (values.count > 2 && [values[2] isKindOfClass:NSNumber.class]) ? [values[2] longLongValue] : 100;
            NSInteger endB = (values.count > 6 && [values[6] isKindOfClass:NSNumber.class]) ? [values[6] integerValue] : 0;
            BOOL automatic = values.count >= DKSmartPlaybackBackupValues().count && [values.lastObject isKindOfClass:NSNumber.class] && [values.lastObject boolValue];
            NSString *speed = automatic ? [NSString stringWithFormat:@"首选 %.2gx", (double)sp / 100.0] : @"跟随抖音倍速";
            return [NSString stringWithFormat:@"%@ · %@", speed, DKSmartPlaybackEndBehaviorTitle((DKSmartPlaybackEndBehavior)endB)];
        });
        return DKSettingsOnChange(item, ^{
            DKPBSpeedSettingsChanged();
            DKNativeAutoPlayPreferencesDidChange();
        });
    });
}
