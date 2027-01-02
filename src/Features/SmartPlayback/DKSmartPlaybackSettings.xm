//
//  DKSmartPlaybackSettings.xm
//  智能播放控制与自动化设置页（默认全部不开启新增自动化，零修改动态 Dock）。
//

#import "DKSmartPlayback.h"
#import "DKPlaybackSession.h"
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

static void DKPBOpenSpeedPicker(UIViewController *presenter, AWESettingItemModel *row, BOOL press) {
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    double current = press ? ([store objectForKey:DKPBPressRateKey] ? [store integerForKey:DKPBPressRateKey] / 100.0 : 2)
                           : [DKSmartPlaybackEngine shared].defaultSpeed;
    __weak AWESettingItemModel *weakRow = row;
    DKPBPresentRates(presenter, press ? @"独立长按倍率" : @"默认播放倍速",
        press ? @"「长按播放倍速」选择独立倍率时生效。" : @"普通播放需开启自动应用。长按可单独跟随此设置。高倍速以当前播放器实测为准。",
        current, ^(double speed) {
            [store setInteger:llround(speed * 100) forKey:press ? DKPBPressRateKey : DKSmartPlaybackDefaultSpeedX100Key];
            if (press) DKPBSettingsChanged(); else DKPBSpeedSettingsChanged();
            weakRow.detail = [DKPBRateText(speed) stringByAppendingString:@"x"];
            DKSettingsReloadCurrentPage();
        });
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
            ? [NSString stringWithFormat:@"%@ · %@", engine.automaticallyAppliesSavedSpeed ? [NSString stringWithFormat:@"首选 %.2fx", engine.defaultSpeed] : @"跟随抖音倍速", DKSmartPlaybackEndBehaviorTitle(engine.endBehavior)]
            : (engine.keepsPausedOnReturn ? @"仅返回前台保持暂停" : @"关闭");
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
        [NSString stringWithFormat:@"%.2fx", engine.defaultSpeed],
        ^(AWESettingItemModel *item, UIViewController *current) {
            DKPBOpenSpeedPicker(current, item, NO);
            syncEntry();
        });
    AWESettingItemModel *pressMode = DKSettingsOnChange(
        DKMakeChoice(DKPBPressModeKey, @"长按播放倍速", @[@"跟随自定义倍速", @"独立倍率", @"抖音原生 2 倍速"]),
        ^{ DKPBSettingsChanged(); DKPBRefreshOptions(); });
    DKSettingsWithInfo(pressMode, @"跟随当前快捷选择、倍速记忆或默认值，无自定义设置时沿用原生。长按松手恢复原速，下滑锁定后保持到解锁或切换作品。");
    NSInteger press = [NSUserDefaults.standardUserDefaults integerForKey:DKPBPressRateKey];
    AWESettingItemModel *pressRate = DKMakeAction(@"DYKillerPBPressRate", @"独立长按倍率",
        [DKPBRateText(press > 0 ? press / 100.0 : 2) stringByAppendingString:@"x"],
        ^(AWESettingItemModel *row, UIViewController *current) { DKPBOpenSpeedPicker(current, row, YES); });
    dispatch_block_t options = ^{ DKPBSettingsChanged(); DKPBRefreshOptions(); };
    AWESettingItemModel *keep = DKSettingsOnChange(DKMakeSwitch(DKPBKeepPausedKey, @"返回前台时保持暂停",
        @"独立生效。真正退后台再返回时保持当前作品暂停，轻点播放或切换作品解除。"), options);
    AWESettingItemModel *segments = DKSettingsOnChange(DKMakeSwitch(DKPBSegmentsKey, @"片段循环",
        @"在视频长按菜单标记 A、B 或输入分秒。循环优先于整条循环和自动翻页，点按区间即可取消。"), options);
    AWESettingItemModel *remember = DKSettingsOnChange(DKMakeSwitch(DKPBRememberSegmentsKey, @"按作品记忆循环区间",
        @"下次只恢复 A、B 标记，须手动开启循环。备份中包含已保存的作品编号及区间。"), options);
    AWESettingItemModel *clear = DKSettingsMarkDestructive(DKMakeAction(@"DYKillerPBClearAB", @"清除循环记录", nil,
        ^(AWESettingItemModel *item, UIViewController *current) {
            DKPBConfirmDestructive(current, @"清除所有作品的循环区间？", @"当前循环也将停止。", @"清除", ^{
                [engine clearSegments]; DKPBResetSegments();
            });
        }));
    AWESettingItemModel *speedMem = DKSettingsOnChange(
        DKMakeChoice(DKSmartPlaybackSpeedMemoryModeKey, @"倍速记忆模式", @[@"仅使用默认倍速", @"记忆上次倍速", @"按作品记忆倍速"]),
        ^{ DKPBSpeedSettingsChanged(); });
    DKSettingsWithInfo(speedMem, @"开启自动应用后生效。仅 DYe 快捷倍速中的主动选择会写入记忆。按作品模式的备份包含作品编号和所选倍速。");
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
            DKPBConfirmDestructive(c, @"恢复默认设置？", @"将重置倍速、循环、返回前台、翻页与进度设置，清除已保存的作品倍速和区间。", @"恢复默认", ^{
                [engine resetAllSettings];
                DKPBSpeedSettingsChanged();
                DKNativeAutoPlayPreferencesDidChange();
                DKPBResetSegments();
                keep.isSwitchOn = segments.isSwitchOn = remember.isSwitchOn = quickSpeed.isSwitchOn = NO;
                pressRate.detail = @"2x";
                pressMode.detail = @"跟随自定义倍速";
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
            DKSettingsMakeSection(@"总控", nil, @[enabled, keep]),
            DKSettingsMakeSection(@"倍速控制", nil, @[autoSpeed, defaultSpeed, speedMem, quickSpeed, pressMode, pressRate]),
            DKSettingsMakeSection(@"A-B 片段循环", nil, @[segments, remember, clear]),
            DKSettingsMakeSection(@"循环与自动翻页", nil, @[endBehavior, scenesRow, delayRow, manualPauseRow]),
            DKSettingsMakeSection(@"播放进度记忆", nil, @[progEnable, progCap, progClear]),
            DKSettingsMakeSection(@"状态与恢复", nil, @[statusRow, resetRow]),
        ]);
}

%ctor {
    DKSettingsRegister(DKSmartPlaybackSettingsKey, ^AWESettingItemModel *{
        DKSmartPlaybackEngine *engine = [DKSmartPlaybackEngine shared];
        NSString *detail = engine.isEnabled
            ? [NSString stringWithFormat:@"%@ · %@", engine.automaticallyAppliesSavedSpeed ? [NSString stringWithFormat:@"首选 %.2fx", engine.defaultSpeed] : @"跟随抖音倍速", DKSmartPlaybackEndBehaviorTitle(engine.endBehavior)]
            : (engine.keepsPausedOnReturn ? @"仅返回前台保持暂停" : @"关闭");
        AWESettingItemModel *item = DKMakeAction(DKSmartPlaybackSettingsKey, @"智能播放控制", detail,
            ^(AWESettingItemModel *row, UIViewController *presenter) { DKPBOpenMain(presenter, row); });
        DKSettingsWithInfo(item, @"默认播放倍速、长按播放倍速、独立倍率、10倍速、快捷倍速、倍速记忆、A-B 片段循环、按作品记忆循环区间、返回前台时保持暂停、自动翻页与播放进度记忆。");
        DKSettingsWithValues(item, DKSmartPlaybackBackupValues(), ^NSString *(NSArray *values, __unused BOOL brief) {
            BOOL on = values.count > 1 && [values[1] isKindOfClass:NSNumber.class] && [values[1] boolValue];
            if (!on) return values.count > 14 && [values[14] isEqual:@YES] ? @"仅返回前台保持暂停" : @"关闭";
            long long sp = (values.count > 2 && [values[2] isKindOfClass:NSNumber.class]) ? [values[2] longLongValue] : 100;
            NSInteger endB = (values.count > 6 && [values[6] isKindOfClass:NSNumber.class]) ? [values[6] integerValue] : 0;
            BOOL automatic = values.count > 11 && [values[11] isKindOfClass:NSNumber.class] && [values[11] boolValue];
            NSString *speed = automatic ? [NSString stringWithFormat:@"首选 %.2fx", (double)sp / 100.0] : @"跟随抖音倍速";
            return [NSString stringWithFormat:@"%@ · %@", speed, DKSmartPlaybackEndBehaviorTitle((DKSmartPlaybackEndBehavior)endB)];
        });
        return DKSettingsOnChange(item, ^{
            DKPBResetSegments();
            DKPBSpeedSettingsChanged();
            DKNativeAutoPlayPreferencesDidChange();
        });
    });
}
