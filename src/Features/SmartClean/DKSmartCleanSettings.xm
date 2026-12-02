#import "DKSettings.h"
#import "DKSmartCleanPolicy.h"

static NSArray<NSString *> *DKSmartCleanModes(void) {
    return @[@"原生", @"轻量", @"沉浸", @"自定义"];
}

static NSArray<NSString *> *DKSmartCleanVisibilityNames(void) {
    return @[@"跟随", @"显示", @"隐藏"];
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

static void DKSmartCleanShowEffective(UIViewController *presenter) {
    DKSmartCleanScene scene = DKSmartCleanCurrentScene();
    NSString *title = [NSString stringWithFormat:@"%@的生效配置", DKSmartCleanSceneTitle(scene)];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *component in DKSmartCleanComponentsForScene(scene)) {
        DKSmartCleanRule rule = DKSmartCleanResolve(scene, component);
        if (rule.visibility == DKSmartCleanVisibilityInherit && rule.opacity == 1) continue;
        NSString *status = DKSmartCleanVisibilityNames()[(NSUInteger)rule.visibility];
        if (rule.opacity < 1 && rule.visibility != DKSmartCleanVisibilityHide) {
            status = [NSString stringWithFormat:@"%@ · %.0f%%", status, rule.opacity * 100];
        }
        [lines addObject:[NSString stringWithFormat:@"%@ · %@", DKSmartCleanComponentTitle(component), status]];
    }
    NSString *message = lines.count
        ? [lines componentsJoinedByString:@"\n"]
        : @"此场景没有智能纯净覆盖。原有的独立设置照常生效。";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleDefault handler:nil]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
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
    [sections addObject:DKSettingsMakeSection(@"组件显示", nil, visibilityRows)];
    if (opacityRows.count) [sections addObject:DKSettingsMakeSection(@"装饰透明度", nil, opacityRows)];
    [sections addObject:DKSettingsMakeSection(@"恢复", nil, @[reset])];
    DKSettingsPushNotedSections(presenter, title,
        @"「跟随」由当前模式和独立设置决定。「显示」尊重宿主布局与显隐。「隐藏」让该组件的点击交给下面的视图。",
        sections);
}

static void DKSmartCleanOpen(UIViewController *presenter, AWESettingItemModel *entry) {
    NSArray<NSString *> *selection = @[@"自动识别", @"手动限定"];
    NSMutableArray<NSString *> *manualOptions = [NSMutableArray arrayWithObject:@"未选择"];
    for (NSNumber *scene in DKSmartCleanSupportedScenes()) {
        [manualOptions addObject:DKSmartCleanSceneTitle((DKSmartCleanScene)scene.integerValue)];
    }

    AWESettingItemModel *enabled = DKMakeSwitch(DKSmartCleanEnabledKey, @"智能纯净模式",
        @"开关关闭时撤销智能纯净模式的效果，保留各项独立设置。");
    AWESettingItemModel *mode = DKMakeChoice(DKSmartCleanModeKey, @"当前模式", DKSmartCleanModes());
    DKSettingsWithInfo(mode, @"轻量精简相关搜索、已识别的推广和非必要入口。沉浸进一步收起部分辅助信息。自定义只应用各场景的选择。");
    AWESettingItemModel *automatic = DKMakeChoice(DKSmartCleanSelectionKey, @"场景识别", selection);
    AWESettingItemModel *manual = DKMakeChoice(DKSmartCleanManualSceneKey, @"手动限定场景", manualOptions);
    DKSettingsWithInfo(manual, @"仅在手动限定时生效。须确认当前实际页面属于所选场景，才会应用相应配置。");

    AWESettingItemModel *page = DKMakeAction(@"DYKillerSmartCleanObservedScene", @"当前页面",
        DKSmartCleanSceneTitle(DKSmartCleanCurrentScene()),
        ^(AWESettingItemModel *item, UIViewController *current) {
            item.detail = DKSmartCleanSceneTitle(DKSmartCleanCurrentScene());
            DKSettingsReloadCurrentPage();
            DKSmartCleanShowEffective(current);
        });
    AWESettingItemModel *summary = DKMakeAction(@"DYKillerSmartCleanEffectiveRules", @"当前生效配置", nil,
        ^(__unused AWESettingItemModel *item, UIViewController *current) { DKSmartCleanShowEffective(current); });
    __weak AWESettingItemModel *weakEntry = entry;
    __weak AWESettingItemModel *weakPage = page;
    dispatch_block_t syncSummary = ^{
        weakEntry.detail = DKSmartCleanEnabled() ? DKSmartCleanModes()[(NSUInteger)DKSmartCleanCurrentMode()] : @"关闭";
        weakPage.detail = DKSmartCleanSceneTitle(DKSmartCleanCurrentScene());
        if (weakPage) DKSettingsReloadCurrentPage();
    };
    for (AWESettingItemModel *item in @[enabled, mode, automatic, manual]) {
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
            [NSUserDefaults.standardUserDefaults setInteger:DKSmartCleanModeNative forKey:DKSmartCleanModeKey];
            mode.detail = DKSmartCleanModes().firstObject;
            DKSmartCleanSettingsChanged();
            syncSummary();
        });
    AWESettingItemModel *reset = DKSettingsMarkDestructive(DKMakeAction(
        @"DYKillerSmartCleanResetAll", @"恢复全部纯净设置", nil,
        ^(__unused AWESettingItemModel *item, UIViewController *current) {
            DKSmartCleanConfirm(current, @"恢复全部纯净设置？", @"将关闭智能纯净模式，清除各场景的自定义。保留 DYe 的独立设置。", ^{
                DKSmartCleanPolicyResetAll();
                DKSmartCleanConfigurationDidChange();
                enabled.isSwitchOn = NO;
                mode.detail = DKSmartCleanModes().firstObject;
                automatic.detail = selection.firstObject;
                manual.detail = manualOptions.firstObject;
                syncSummary();
            });
        }));

    DKSettingsPushSections(presenter, @"智能纯净模式", @[
        DKSettingsMakeSection(@"模式", nil, @[enabled, mode, automatic, manual]),
        DKSettingsMakeSection(@"当前配置", nil, @[page, summary]),
        DKSettingsMakeSection(@"按页面自定义", @"关注流与未确认归属的页面沿用原有规则。", sceneRows),
        DKSettingsMakeSection(@"恢复", nil, @[native, reset]),
    ]);
}

%ctor {
    DKSettingsRegister(DKSmartCleanSettingsKey, ^{
        AWESettingItemModel *item = DKMakeAction(DKSmartCleanSettingsKey, @"智能纯净模式",
            DKSmartCleanEnabled() ? DKSmartCleanModes()[(NSUInteger)DKSmartCleanCurrentMode()] : @"关闭",
            ^(AWESettingItemModel *row, UIViewController *presenter) { DKSmartCleanOpen(presenter, row); });
        DKSettingsWithValues(item, DKSmartCleanBackupValues(), ^NSString *(NSArray *values, __unused BOOL brief) {
            BOOL on = [values.firstObject isKindOfClass:NSNumber.class] && [values.firstObject boolValue];
            NSInteger mode = [values[1] isKindOfClass:NSNumber.class] ? [values[1] integerValue] : DKSmartCleanModeNative;
            return on ? DKSmartCleanModes()[(NSUInteger)mode] : @"关闭";
        });
        return DKSettingsOnChange(item, ^{ DKSmartCleanConfigurationDidChange(); });
    });
}
