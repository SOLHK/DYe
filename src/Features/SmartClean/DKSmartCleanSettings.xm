#import "DKSettings.h"
#import "DKSmartCleanPolicy.h"

static NSArray<NSString *> *DKSmartCleanModes(void) {
    return @[@"原生", @"轻量", @"沉浸", @"自定义"];
}

static NSArray<NSString *> *DKSmartCleanVisibilityNames(void) {
    return @[@"跟随", @"显示", @"隐藏"];
}

static NSString *DKSmartCleanModeLabel(DKSmartCleanMode mode) {
    NSArray<NSString *> *modes = DKSmartCleanModes();
    if (mode < 0 || (NSUInteger)mode >= modes.count) return modes.firstObject;
    return modes[(NSUInteger)mode];
}

static NSString *DKSmartCleanEntryDetailText(void) {
    if (DKSmartCleanEnabled()) {
        return DKSmartCleanModeLabel(DKSmartCleanCurrentMode());
    }
    DKSmartCleanMode last = DKSmartCleanLastActiveMode();
    if (last != DKSmartCleanModeNative) {
        return [NSString stringWithFormat:@"未启用（上次：%@）", DKSmartCleanModeLabel(last)];
    }
    return @"关闭";
}

static void DKSmartCleanSettingsChanged(void) {
    DKSmartCleanPolicyEnsureSchema();
    DKSmartCleanConfigurationDidChange();
}

static void DKSmartCleanConfirm(UIViewController *presenter, NSString *title, NSString *message,
                                dispatch_block_t confirm) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"恢复默认" style:UIAlertActionStyleDestructive
                                           handler:^(__unused UIAlertAction *action) { confirm(); }]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKSmartCleanShowAlert(UIViewController *presenter, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleDefault handler:nil]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKSmartCleanShowActualOutcome(UIViewController *presenter) {
    DKSmartCleanScene scene = DKSmartCleanCurrentScene();
    NSString *title = [NSString stringWithFormat:@"%@ · 当前页面实际结果", DKSmartCleanSceneTitle(scene)];
    DKSmartCleanShowAlert(presenter, title, DKSmartCleanActualDetailsForCurrentScene());
}

static void DKSmartCleanShowRulePreview(UIViewController *presenter) {
    DKSmartCleanScene scene = DKSmartCleanCurrentScene();
    DKSmartCleanMode mode = DKSmartCleanCurrentMode();
    NSString *title = [NSString stringWithFormat:@"%@ · 规则策略预览", DKSmartCleanSceneTitle(scene)];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    if (!DKSmartCleanEnabled()) {
        [lines addObject:[NSString stringWithFormat:@"总开关当前关闭（上次：%@），不施加任何智能纯净覆盖。",
                          DKSmartCleanModeLabel(DKSmartCleanLastActiveMode())]];
    } else if (mode == DKSmartCleanModeNative) {
        [lines addObject:@"原生模式：不施加任何智能纯净覆盖，保留 DYe 独立设置与抖音原生行为。"];
    } else {
        [lines addObject:@"以下仅展示策略规则，不等同于本页实际命中或本次新增隐藏数量："];
        for (NSString *component in DKSmartCleanComponentsForScene(scene)) {
            DKSmartCleanRule baseRule = DKSmartCleanResolveForState(scene, component, NO);
            DKSmartCleanRule coreRule = DKSmartCleanResolveForState(scene, component, YES);
            if (baseRule.visibility == DKSmartCleanVisibilityInherit && baseRule.opacity >= 0.999
                && coreRule.visibility == DKSmartCleanVisibilityInherit && coreRule.opacity >= 0.999) {
                continue;
            }
            if (mode == DKSmartCleanModeImmersive
                && baseRule.visibility == DKSmartCleanVisibilityInherit
                && coreRule.visibility == DKSmartCleanVisibilityHide) {
                [lines addObject:[NSString stringWithFormat:@"· %@ → 稳定播放且 2.5 秒无操作后收起，触屏或暂停时恢复",
                                  DKSmartCleanComponentTitle(component)]];
                continue;
            }
            DKSmartCleanRule shown = baseRule;
            NSString *status = DKSmartCleanVisibilityNames()[(NSUInteger)shown.visibility];
            if (shown.opacity < 1.0 && shown.visibility != DKSmartCleanVisibilityHide) {
                status = [NSString stringWithFormat:@"%@ · %.0f%%", status, shown.opacity * 100.0];
            }
            NSString *collapseNote = shown.collapsesLayout ? @" · 收拢占位" : @"";
            [lines addObject:[NSString stringWithFormat:@"· %@ → %@%@",
                              DKSmartCleanComponentTitle(component), status, collapseNote]];
        }
        if (lines.count == 1) {
            [lines addObject:@"此场景在当前模式下无额外覆盖，原有的独立设置照常生效。"];
        }
    }
    DKSmartCleanShowAlert(presenter, title, [lines componentsJoinedByString:@"\n"]);
}

static void DKSmartCleanOpenScene(DKSmartCleanScene scene, UIViewController *presenter) {
    NSString *title = DKSmartCleanSceneTitle(scene);
    NSArray<NSString *> *components = DKSmartCleanComponentsForScene(scene);
    NSMutableArray<AWESettingItemModel *> *visibilityRows = [NSMutableArray array];
    NSMutableArray<AWESettingItemModel *> *opacityRows = [NSMutableArray array];
    for (NSString *component in components) {
        NSString *name = DKSmartCleanComponentTitle(component);
        AWESettingItemModel *visibility = DKMakeChoice(DKSmartCleanVisibilityKey(scene, component), name,
                                                       DKSmartCleanVisibilityNames());
        DKSettingsOnChange(visibility, ^{ DKSmartCleanSettingsChanged(); });
        [visibilityRows addObject:visibility];

        if (DKSmartCleanComponentAllowsOpacity(component)) {
            NSString *owner = scene == DKSmartCleanSceneLivePreview ? @"live.watermark" : @"feed.info";
            AWESettingItemModel *opacity = DKMakeRangeSlider(DKSmartCleanOpacityKey(scene, component),
                [name stringByAppendingString:@"透明度"], @"与宿主和独立外观设置相乘。100% 保留原效果。",
                0, 100, 100, ^(__unused NSInteger value) {
                    DKSmartCleanPolicyEnsureSchema();
                    DKSmartCleanOwnerConfigurationDidChange(owner);
                });
            [opacityRows addObject:opacity];
        }
    }
    AWESettingItemModel *reset = DKSettingsMarkDestructive(DKMakeAction(
        @"DYKillerSmartCleanResetScene", @"恢复此场景默认设置", nil,
        ^(__unused AWESettingItemModel *item, UIViewController *current) {
            DKSmartCleanConfirm(current, [NSString stringWithFormat:@"恢复%@默认设置？", title],
                @"清除此场景的自定义显隐和透明度，保留当前模式与其他场景设置。", ^{
                    DKSmartCleanPolicyResetScene(scene);
                    DKSmartCleanConfigurationDidChange();
                    for (AWESettingItemModel *row in visibilityRows) row.detail = DKSmartCleanVisibilityNames().firstObject;
                    for (AWESettingItemModel *row in opacityRows) row.detail = @"100%";
                    DKSettingsReloadCurrentPage();
                });
        }));
    NSMutableArray<AWESettingSectionModel *> *sections = [NSMutableArray array];
    [sections addObject:DKSettingsMakeSection(@"组件显示（仅「自定义」模式生效）", nil, visibilityRows)];
    if (opacityRows.count) [sections addObject:DKSettingsMakeSection(@"装饰透明度", nil, opacityRows)];
    [sections addObject:DKSettingsMakeSection(@"恢复", nil, @[reset])];
    DKSettingsPushNotedSections(presenter, title,
        @"以下选择独立保存在「自定义」区，仅在当前模式设为「自定义」时生效；切换「轻量 / 沉浸」预设不会读取或覆盖这里的数值。「跟随」保留独立设置，「显示」尊重宿主，「隐藏」交由下层响应点击。",
        sections);
}

static void DKSmartCleanOpen(UIViewController *presenter, AWESettingItemModel *entry) {
    DKSmartCleanPolicyEnsureSchema();
    NSArray<NSString *> *selection = @[@"自动识别", @"手动限定"];
    NSMutableArray<NSString *> *manualOptions = [NSMutableArray arrayWithObject:@"未选择"];
    for (NSNumber *scene in DKSmartCleanSupportedScenes()) {
        [manualOptions addObject:DKSmartCleanSceneTitle((DKSmartCleanScene)scene.integerValue)];
    }

    AWESettingItemModel *enabled = DKMakeSwitch(DKSmartCleanEnabledKey, @"智能纯净模式",
        @"开启后若当前为原生模式，将自动恢复上次使用的模式（默认轻量）；关闭时立即撤销全部智能纯净效果，保留 DYe 独立设置。");
    AWESettingItemModel *mode = DKMakeChoice(DKSmartCleanModeKey, @"当前模式", DKSmartCleanModes());
    DKSettingsWithInfo(mode, @"原生保留播放界面，已开启的独立设置继续生效。轻量收起精选推荐、推荐人数、地点榜单及推广入口，保留顶部导航、视频信息、主要互动、进度条和底栏。沉浸保留这些净化规则，并在视频稳定播放且 2.5 秒无操作后收起导航、互动、全屏入口、进度条和底栏。触屏、暂停或换片会恢复操作界面。自定义沿用下方各页面的设置。");
    AWESettingItemModel *automatic = DKMakeChoice(DKSmartCleanSelectionKey, @"场景识别", selection);
    AWESettingItemModel *manual = DKMakeChoice(DKSmartCleanManualSceneKey, @"手动限定场景", manualOptions);
    DKSettingsWithInfo(manual, @"仅在手动限定时生效。须确认当前实际页面属于所选场景，才会应用相应配置。");

    AWESettingItemModel *page = DKMakeAction(@"DYKillerSmartCleanObservedScene", @"当前页面",
        DKSmartCleanSceneTitle(DKSmartCleanCurrentScene()),
        ^(AWESettingItemModel *item, UIViewController *current) {
            item.detail = DKSmartCleanSceneTitle(DKSmartCleanCurrentScene());
            DKSettingsReloadCurrentPage();
            DKSmartCleanShowActualOutcome(current);
        });
    AWESettingItemModel *actual = DKMakeAction(@"DYKillerSmartCleanActualOutcome", @"当前页面实际结果",
        DKSmartCleanActualSummaryForCurrentScene(),
        ^(AWESettingItemModel *item, UIViewController *current) {
            item.detail = DKSmartCleanActualSummaryForCurrentScene();
            DKSettingsReloadCurrentPage();
            DKSmartCleanShowActualOutcome(current);
        });
    AWESettingItemModel *summary = DKMakeAction(@"DYKillerSmartCleanEffectiveRules", @"规则策略预览",
        DKSmartCleanEntryDetailText(),
        ^(__unused AWESettingItemModel *item, UIViewController *current) { DKSmartCleanShowRulePreview(current); });

    __weak AWESettingItemModel *weakEntry = entry;
    __weak AWESettingItemModel *weakEnabled = enabled;
    __weak AWESettingItemModel *weakMode = mode;
    __weak AWESettingItemModel *weakPage = page;
    __weak AWESettingItemModel *weakActual = actual;
    __weak AWESettingItemModel *weakSummary = summary;
    dispatch_block_t syncSummary = ^{
        weakEnabled.isSwitchOn = DKSmartCleanEnabled();
        weakMode.detail = DKSmartCleanModeLabel(DKSmartCleanCurrentMode());
        weakEntry.detail = DKSmartCleanEntryDetailText();
        weakPage.detail = DKSmartCleanSceneTitle(DKSmartCleanCurrentScene());
        weakActual.detail = DKSmartCleanActualSummaryForCurrentScene();
        weakSummary.detail = DKSmartCleanEntryDetailText();
        if (weakPage) DKSettingsReloadCurrentPage();
    };

    DKSettingsOnChange(enabled, ^{
        DKSmartCleanApplyMasterEnabled((id<DKSettingsStore>)NSUserDefaults.standardUserDefaults, weakEnabled.isSwitchOn);
        DKSmartCleanSettingsChanged();
        syncSummary();
    });
    DKSettingsOnChange(mode, ^{
        NSInteger chosen = [NSUserDefaults.standardUserDefaults integerForKey:DKSmartCleanModeKey];
        DKSmartCleanApplyModeSelection((id<DKSettingsStore>)NSUserDefaults.standardUserDefaults, (DKSmartCleanMode)chosen);
        DKSmartCleanSettingsChanged();
        syncSummary();
    });
    for (AWESettingItemModel *item in @[automatic, manual]) {
        DKSettingsOnChange(item, ^{
            DKSmartCleanSettingsChanged();
            syncSummary();
        });
    }

    NSMutableArray<AWESettingItemModel *> *sceneRows = [NSMutableArray array];
    for (NSNumber *sceneNumber in DKSmartCleanSupportedScenes()) {
        DKSmartCleanScene scene = (DKSmartCleanScene)sceneNumber.integerValue;
        NSString *key = [NSString stringWithFormat:@"DYKillerSmartCleanScene.%ld", (long)scene];
        [sceneRows addObject:DKMakeAction(key, DKSmartCleanSceneTitle(scene), nil,
            ^(__unused AWESettingItemModel *item, UIViewController *current) { DKSmartCleanOpenScene(scene, current); })];
    }

    AWESettingItemModel *native = DKMakeAction(@"DYKillerSmartCleanRestoreNative", @"恢复原生模式", nil,
        ^(__unused AWESettingItemModel *item, __unused UIViewController *current) {
            DKSmartCleanApplyModeSelection((id<DKSettingsStore>)NSUserDefaults.standardUserDefaults, DKSmartCleanModeNative);
            DKSmartCleanSettingsChanged();
            syncSummary();
        });
    AWESettingItemModel *reset = DKSettingsMarkDestructive(DKMakeAction(
        @"DYKillerSmartCleanResetAll", @"恢复全部纯净设置", nil,
        ^(__unused AWESettingItemModel *item, UIViewController *current) {
            DKSmartCleanConfirm(current, @"恢复全部纯净设置？", @"将关闭智能纯净模式，清除各场景的自定义。保留 DYe 的独立设置。", ^{
                DKSmartCleanPolicyResetAll();
                DKSmartCleanConfigurationDidChange();
                automatic.detail = selection.firstObject;
                manual.detail = manualOptions.firstObject;
                syncSummary();
            });
        }));

    DKSettingsPushSections(presenter, @"智能纯净模式", @[
        DKSettingsMakeSection(@"模式", nil, @[enabled, mode, automatic, manual]),
        DKSettingsMakeSection(@"状态与预览", @"「当前页面实际结果」反映本页真实执行统计；「规则策略预览」仅展示当前模式对应的规则表。", @[page, actual, summary]),
        DKSettingsMakeSection(@"按页面自定义（仅自定义模式）", @"以下配置在自定义模式生效。未识别的页面继续使用原有设置。", sceneRows),
        DKSettingsMakeSection(@"恢复", nil, @[native, reset]),
    ]);
}

%ctor {
    DKSmartCleanPolicyEnsureSchema();
    DKSettingsRegister(DKSmartCleanSettingsKey, ^{
        AWESettingItemModel *item = DKMakeAction(DKSmartCleanSettingsKey, @"智能纯净模式",
            DKSmartCleanEntryDetailText(),
            ^(AWESettingItemModel *row, UIViewController *presenter) { DKSmartCleanOpen(presenter, row); });
        DKSettingsWithValues(item, DKSmartCleanBackupValues(), ^NSString *(NSArray *values, __unused BOOL brief) {
            BOOL on = values.count > 0 && [values[0] isKindOfClass:NSNumber.class] && [values[0] boolValue];
            NSInteger mode = values.count > 1 && [values[1] isKindOfClass:NSNumber.class] ? [values[1] integerValue] : DKSmartCleanModeNative;
            return on ? DKSmartCleanModeLabel((DKSmartCleanMode)mode) : @"关闭";
        });
        return DKSettingsOnChange(item, ^{
            DKSmartCleanPolicyEnsureSchema();
            DKSmartCleanConfigurationDidChange();
        });
    });
}
