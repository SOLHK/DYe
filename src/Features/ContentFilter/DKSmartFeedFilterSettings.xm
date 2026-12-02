//
//  DKSmartFeedFilterSettings.xm
//  智能内容过滤系统设置页（整合在现有「内容过滤」页顶部）：
//  包含总开关、执行方式、内容类型、作者黑白名单、关键词规则、数据筛选、
//  已观看过滤、场景配置、当前生效规则、过滤统计、可选本地诊断与恢复默认。
//

#import "DKSmartFeedFilter.h"
#import "DKSmartFeedFilterExecution.h"
#import "DKContentFilter.h"
#import "DKSettings.h"

static void DKSFNotifyChanged(void) {
    [[DKSmartFeedFilterEngine shared] invalidateConfiguration];
    DKFilterPreferencesChanged();
    DKSmartFeedFilterRefreshVisibleViews();
}

static void DKSFShowAlert(UIViewController *presenter, NSString *title, NSString *message) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleDefault handler:nil]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKSFConfirmDestructive(UIViewController *presenter, NSString *title, NSString *message,
                                   NSString *confirmTitle, dispatch_block_t action) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirmTitle style:UIAlertActionStyleDestructive
                                           handler:^(__unused UIAlertAction *a) { if (action) action(); }]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static AWESettingItemModel *DKSFSwitch(NSString *key, NSString *title, NSString *info) {
    return DKSettingsOnChange(DKMakeSwitch(key, title, info), ^{ DKSFNotifyChanged(); });
}

static AWESettingItemModel *DKSFNumberRow(NSString *key, NSString *title, NSString *unit, NSString *info, long long maxVal) {
    long long current = [[NSUserDefaults.standardUserDefaults objectForKey:key] longLongValue];
    NSString *(^fmt)(long long) = ^NSString *(long long v) {
        return v > 0 ? [NSString stringWithFormat:@"%lld%@", v, unit ?: @""] : @"不限制";
    };
    AWESettingItemModel *row = DKMakeAction(key, title, fmt(current), ^(AWESettingItemModel *item, UIViewController *presenter) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                       message:@"填 0 或留空表示不限制（未知/缺失字段绝不触发该规则）。"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.keyboardType = UIKeyboardTypeNumberPad;
            long long now = [[NSUserDefaults.standardUserDefaults objectForKey:key] longLongValue];
            field.text = now > 0 ? [NSString stringWithFormat:@"%lld", now] : @"";
            field.placeholder = @"0（不限制）";
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakAlert = alert;
        __weak AWESettingItemModel *weakItem = item;
        [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSString *raw = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            long long val = 0;
            if (raw.length) {
                if (!DKFilterParseInteger(raw, &val) || val > maxVal) {
                    DKSFShowAlert(presenter, @"输入无效", [NSString stringWithFormat:@"请输入 0 至 %lld 的整数。", maxVal]);
                    return;
                }
            }
            if (val > 0) [NSUserDefaults.standardUserDefaults setObject:@(val) forKey:key];
            else [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
            DKSFNotifyChanged();
            weakItem.detail = fmt(val);
            DKSettingsReloadCurrentPage();
        }]];
        DKSettingsApplyAppearance(alert, presenter);
        [presenter presentViewController:alert animated:YES completion:nil];
    });
    return DKSettingsWithInfo(row, info);
}

#pragma mark - 子页：内容类型

static void DKSFOpenContentTypes(UIViewController *presenter) {
    NSArray<AWESettingItemModel *> *coreTypes = @[
        DKSFSwitch(DKSmartFeedFilterVideoKey, @"过滤普通视频", @"过滤常规视频作品；未知类型默认保留。"),
        DKSFSwitch(DKSmartFeedFilterPhotoKey, @"过滤图文作品", @"过滤图文/相册作品（awemeType == 68 / albumImages）。"),
        DKSFSwitch(DKSmartFeedFilterLiveKey, @"过滤直播与直播预览", @"过滤直播间与直播预览卡片（多场景生效，受白名单豁免）。"),
        DKSFSwitch(DKSmartFeedFilterAdKey, @"过滤广告卡片与广告视频", @"基于真实广告标志/载荷过滤广告作品。"),
        DKSFSwitch(DKSmartFeedFilterPromotionVideoKey, @"过滤商业推广视频", @"仅依据明确商业/星图/DOU+/电商推广字段判定；普通商品展示默认保留。"),
        DKSFSwitch(DKSmartFeedFilterEcommerceCardKey, @"过滤商品推广卡片", @"过滤电商动态卡、门店团购卡等商品卡片。"),
    ];
    NSArray<AWESettingItemModel *> *cardTypes = @[
        DKSFSwitch(DKSmartFeedFilterSpecialCardKey, @"过滤特殊卡片", @"过滤热点、创作引导、游戏、社交、兴趣、小程序等整屏特殊卡。"),
        DKSFSwitch(DKSmartFeedFilterMusicCardKey, @"过滤音乐卡片", @"过滤音乐推荐卡片，保留普通配乐作品。"),
        DKSFSwitch(DKSmartFeedFilterArticleKey, @"过滤文章作品", @"过滤带长文模型的文章作品。"),
        DKSFSwitch(DKSmartFeedFilterMerchantNoteKey, @"过滤商家笔记", @"过滤 POI 商家团购笔记卡片。"),
        DKSFSwitch(DKSmartFeedFilterFriendRecommendKey, @"过滤朋友推荐卡片", @"过滤「看看朋友推荐的作品」卡片。"),
    ];
    DKSettingsPushNotedSections(presenter, @"内容类型规则",
        @"所有规则基于抖音真实模型字段判定。未知或新下发未识别的内容类型默认保留，不将普通商品展示误判为商业推广。",
        @[
            DKSettingsMakeSection(@"主要内容类型", nil, coreTypes),
            DKSettingsMakeSection(@"卡片与扩展类型", nil, cardTypes),
        ]);
}

#pragma mark - 子页：作者黑白名单

static void DKSFOpenAuthorList(UIViewController *presenter, BOOL isWhitelist);

static void DKSFPresentAddAuthor(UIViewController *presenter, BOOL isWhitelist) {
    NSString *title = isWhitelist ? @"添加作者白名单" : @"添加作者黑名单";
    NSString *msg = isWhitelist
        ? @"输入作者稳定 UID（或 secUid）；白名单优先于黑名单及所有过滤规则。也可以在作品长按菜单中一键添加。"
        : @"输入作者稳定 UID（或 secUid），不以昵称模糊匹配作为唯一身份依据。也可在作品长按菜单中一键拉黑。";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"稳定 UID / secUid（必填）";
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"备注昵称（可选，仅展示用）";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *uid = weakAlert.textFields.firstObject.text ?: @"";
        NSString *nick = weakAlert.textFields.count > 1 ? weakAlert.textFields[1].text : @"";
        DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
        BOOL ok = isWhitelist ? [engine addWhitelistUID:uid nickname:nick] : [engine addBlacklistUID:uid nickname:nick];
        if (!ok) {
            DKSFShowAlert(presenter, @"UID 无效", @"请输入不含空格或换行的有效 UID / secUid。");
            return;
        }
        DKSFNotifyChanged();
        DKSFShowAlert(presenter, @"已添加", @"名单已保存并即时生效，返回重进该列表即可看到最新条目。");
    }]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKSFOpenAuthorList(UIViewController *presenter, BOOL isWhitelist) {
    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    NSDictionary<NSString *, NSString *> *map = isWhitelist ? [engine whitelistAuthors] : [engine blacklistAuthors];
    NSString *pageTitle = isWhitelist ? @"作者白名单" : @"作者黑名单";

    AWESettingItemModel *addRow = DKMakeAction(
        isWhitelist ? @"DYKillerSFAddWL" : @"DYKillerSFAddBL",
        isWhitelist ? @"添加白名单作者（UID）" : @"添加黑名单作者（UID）",
        nil,
        ^(__unused AWESettingItemModel *item, UIViewController *current) {
            DKSFPresentAddAuthor(current, isWhitelist);
        });

    NSMutableArray<AWESettingItemModel *> *rows = [NSMutableArray array];
    for (NSString *uid in [map.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *nick = map[uid];
        NSString *label = (nick.length && ![nick isEqualToString:uid])
            ? [NSString stringWithFormat:@"%@ (%@)", nick, uid] : uid;
        AWESettingItemModel *row = DKMakeAction(
            [NSString stringWithFormat:@"DYKillerSFAuthor.%@.%@", isWhitelist ? @"wl" : @"bl", uid],
            label, @"移除",
            ^(AWESettingItemModel *item, UIViewController *current) {
                DKSFConfirmDestructive(current, @"移除作者",
                    [NSString stringWithFormat:@"确定将 %@ 从%@移出？", label, pageTitle], @"移除", ^{
                        if (isWhitelist) [engine removeWhitelistUID:uid];
                        else [engine removeBlacklistUID:uid];
                        DKSFNotifyChanged();
                        item.detail = @"已移除";
                        DKSettingsReloadCurrentPage();
                    });
            });
        [rows addObject:row];
    }

    NSMutableArray<AWESettingSectionModel *> *sections = [NSMutableArray array];
    [sections addObject:DKSettingsMakeSection(@"管理", nil, @[addRow])];
    if (rows.count) {
        [sections addObject:DKSettingsMakeSection([NSString stringWithFormat:@"已添加（%lu）", (unsigned long)rows.count], nil, rows)];
    }
    DKSettingsPushNotedSections(presenter, pageTitle,
        isWhitelist ? @"白名单作者永远优先保留，覆盖黑名单、关键词、内容类型及数据筛选规则。"
                    : @"黑名单按稳定 UID 匹配，昵称仅作备注展示；白名单优先级高于黑名单。",
        sections);
}

#pragma mark - 子页：关键词规则

static NSString *DKSFKeywordModeTitle(DKSmartFeedKeywordMatchMode mode) {
    switch (mode) {
        case DKSmartFeedKeywordMatchAny: return @"任意包含";
        case DKSmartFeedKeywordMatchAll: return @"全部包含";
        case DKSmartFeedKeywordMatchExclude: return @"排除豁免";
    }
    return @"任意包含";
}

static NSArray<NSString *> *DKSFSplitKeywords(NSString *raw) {
    if (!raw.length) return @[];
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@",，;；\n"];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *piece in [raw componentsSeparatedByCharactersInSet:sep]) {
        NSString *clean = [piece stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (clean.length && ![out containsObject:clean]) [out addObject:clean];
    }
    return out;
}

static void DKSFPresentKeywordEditor(UIViewController *presenter, DKSmartFeedKeywordRule *existing, DKSmartFeedKeywordMatchMode mode) {
    NSString *title = existing ? @"编辑关键词规则" : [NSString stringWithFormat:@"新增%@规则", DKSFKeywordModeTitle(mode)];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:@"多关键词请用逗号分隔（支持中英文数字、大小写无关匹配，无高开销正则）。第 3 栏可填排除关键词。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"规则名称（如：营销号屏蔽）";
        f.text = existing.name ?: @"";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"关键词（逗号分隔，如：广告,福利,推广）";
        f.text = existing ? [existing.keywords componentsJoinedByString:@","] : @"";
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"排除关键词（可选，命中则本规则不触发）";
        f.text = existing ? [existing.excludeKeywords componentsJoinedByString:@","] : @"";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *name = [weakAlert.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSArray<NSString *> *kws = DKSFSplitKeywords(weakAlert.textFields[1].text ?: @"");
        NSArray<NSString *> *exKws = DKSFSplitKeywords(weakAlert.textFields[2].text ?: @"");
        if (!kws.count) {
            DKSFShowAlert(presenter, @"关键词不能为空", @"请至少填写一个有效关键词。");
            return;
        }
        DKSmartFeedKeywordRule *rule = existing ? [existing copy] : [DKSmartFeedKeywordRule new];
        if (!rule.ruleID.length) {
            rule.ruleID = [NSString stringWithFormat:@"kw_%llu", (unsigned long long)(NSDate.date.timeIntervalSince1970 * 1000.0)];
            rule.enabled = YES;
            rule.matchMode = mode;
            rule.targetMask = DKSmartFeedKeywordTargetAll;
        }
        rule.name = name.length ? name : [kws componentsJoinedByString:@"/"];
        rule.keywords = kws;
        rule.excludeKeywords = exKws;
        [[DKSmartFeedFilterEngine shared] saveKeywordRule:rule];
        DKSFNotifyChanged();
        DKSFShowAlert(presenter, @"规则已保存", @"返回重进关键词列表即可查看最新状态。");
    }]];
    DKSettingsApplyAppearance(alert, presenter);
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKSFOpenKeywordRules(UIViewController *presenter) {
    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    NSArray<DKSmartFeedKeywordRule *> *rules = [engine keywordRules];

    AWESettingItemModel *addAny = DKMakeAction(@"DYKillerSFKWAddAny", @"新增规则（任意包含）", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFPresentKeywordEditor(c, nil, DKSmartFeedKeywordMatchAny); });
    AWESettingItemModel *addAll = DKMakeAction(@"DYKillerSFKWAddAll", @"新增规则（全部包含）", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFPresentKeywordEditor(c, nil, DKSmartFeedKeywordMatchAll); });
    AWESettingItemModel *addExclude = DKMakeAction(@"DYKillerSFKWAddExclude", @"新增规则（排除豁免词）", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFPresentKeywordEditor(c, nil, DKSmartFeedKeywordMatchExclude); });

    NSMutableArray<AWESettingItemModel *> *ruleRows = [NSMutableArray array];
    for (DKSmartFeedKeywordRule *rule in rules) {
        NSString *detail = [NSString stringWithFormat:@"%@ · %@", rule.enabled ? @"开" : @"关", DKSFKeywordModeTitle(rule.matchMode)];
        AWESettingItemModel *row = DKMakeAction(
            [@"DYKillerSFKWItem." stringByAppendingString:rule.ruleID],
            rule.name.length ? rule.name : rule.ruleID, detail,
            ^(AWESettingItemModel *item, UIViewController *current) {
                UIAlertController *sheet = [UIAlertController alertControllerWithTitle:rule.name
                    message:[NSString stringWithFormat:@"ID：%@\n模式：%@\n关键词：%@%@",
                             rule.ruleID, DKSFKeywordModeTitle(rule.matchMode),
                             [rule.keywords componentsJoinedByString:@"、"],
                             rule.excludeKeywords.count ? [NSString stringWithFormat:@"\n排除词：%@", [rule.excludeKeywords componentsJoinedByString:@"、"]] : @""]
                    preferredStyle:UIAlertControllerStyleActionSheet];
                [sheet addAction:[UIAlertAction actionWithTitle:rule.enabled ? @"停用此规则" : @"启用此规则"
                                                          style:UIAlertActionStyleDefault
                                                        handler:^(__unused UIAlertAction *a) {
                    DKSmartFeedKeywordRule *updated = [rule copy];
                    updated.enabled = !rule.enabled;
                    [engine saveKeywordRule:updated];
                    DKSFNotifyChanged();
                    item.detail = [NSString stringWithFormat:@"%@ · %@", updated.enabled ? @"开" : @"关", DKSFKeywordModeTitle(updated.matchMode)];
                    DKSettingsReloadCurrentPage();
                }]];
                [sheet addAction:[UIAlertAction actionWithTitle:@"编辑关键词" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                    DKSFPresentKeywordEditor(current, rule, rule.matchMode);
                }]];
                [sheet addAction:[UIAlertAction actionWithTitle:@"删除此规则" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
                    [engine removeKeywordRuleID:rule.ruleID];
                    DKSFNotifyChanged();
                    item.detail = @"已删除";
                    DKSettingsReloadCurrentPage();
                }]];
                [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                sheet.popoverPresentationController.sourceView = current.view;
                sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(current.view.bounds), CGRectGetMidY(current.view.bounds), 1, 1);
                DKSettingsApplyAppearance(sheet, current);
                [current presentViewController:sheet animated:YES completion:nil];
            });
        [ruleRows addObject:row];
    }

    NSMutableArray<AWESettingSectionModel *> *sections = [NSMutableArray array];
    [sections addObject:DKSettingsMakeSection(@"新增关键词规则", nil, @[addAny, addAll, addExclude])];
    if (ruleRows.count) {
        [sections addObject:DKSettingsMakeSection([NSString stringWithFormat:@"现有规则（%lu）", (unsigned long)ruleRows.count], nil, ruleRows)];
    }
    DKSettingsPushNotedSections(presenter, @"关键词规则",
        @"匹配标题、描述与话题标签；支持中文、英文、数字及大小写无关低成本子串匹配。排除豁免规则优先于包含规则。",
        sections);
}

#pragma mark - 子页：数据筛选 / 已看记录 / 场景配置

static void DKSFOpenDataRules(UIViewController *presenter) {
    NSArray<AWESettingItemModel *> *playRows = @[
        DKSFNumberRow(DKSmartFeedMinPlaysKey, @"最低播放量", @"", @"低于该播放量时过滤；仅在模型具备可信播放量字段时生效，未知不等于零。", LLONG_MAX),
        DKSFNumberRow(DKSmartFeedMaxPlaysKey, @"最高播放量", @"", @"高于该播放量时过滤；未知/缺失字段绝不触发。", LLONG_MAX),
    ];
    NSArray<AWESettingItemModel *> *likeRows = @[
        DKSFNumberRow(DKSmartFeedMinLikesKey, @"最低点赞数", @"", @"低于该点赞数时过滤；缺失字段不触发。", LLONG_MAX),
        DKSFNumberRow(DKSmartFeedMaxLikesKey, @"最高点赞数", @"", @"高于该点赞数时过滤；缺失字段不触发。", LLONG_MAX),
    ];
    NSArray<AWESettingItemModel *> *durRows = @[
        DKSFNumberRow(DKSmartFeedMinDurationSecKey, @"最短视频时长", @" 秒", @"短于该秒数的视频触发过滤；直播与图文不触发。", 86400),
        DKSFNumberRow(DKSmartFeedMaxDurationSecKey, @"最长视频时长", @" 秒", @"长于该秒数的视频触发过滤；直播与图文不触发。", 86400),
    ];
    DKSettingsPushNotedSections(presenter, @"数据筛选规则",
        @"严格遵循「未知不等于零」原则：当抖音未下发播放量、点赞数或时长字段时，不会触发对应数据规则。",
        @[
            DKSettingsMakeSection(@"播放量（需可信字段）", nil, playRows),
            DKSettingsMakeSection(@"点赞数", nil, likeRows),
            DKSettingsMakeSection(@"视频时长", nil, durRows),
        ]);
}

static void DKSFOpenWatchedSettings(UIViewController *presenter) {
    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    AWESettingItemModel *enable = DKSFSwitch(DKSmartFeedWatchedEnabledKey, @"过滤已观看作品",
        @"按本地记录的 aweme_id 过滤已看过的作品，仅记录必要作品 ID 与时间，不上传任何数据。");
    AWESettingItemModel *ratio = DKMakeRangeSlider(DKSmartFeedWatchedRatioPercentKey, @"记入已看的观看比例",
        @"100% 表示完播后记入；低于 100% 表示达到对应观看进度即记入已看。", 10, 100, 100,
        ^(__unused NSInteger value) { DKSFNotifyChanged(); });
    AWESettingItemModel *cap = DKMakeUnitSlider(DKSmartFeedWatchedCapacityKey, @"本地记录容量上限",
        @"超出上限时按最久未看顺序自动淘汰旧记录。", 100, 10000, 2000, @" 条",
        ^(__unused NSInteger value) {
            DKSFNotifyChanged();
            [engine.watchedStore pruneExpiredWithNow:NSDate.date.timeIntervalSince1970];
        });
    AWESettingItemModel *days = DKMakeUnitSlider(DKSmartFeedWatchedRetentionDaysKey, @"过期自动清理天数",
        @"0 天表示不过期；超过设定天数的旧记录将自动清理。", 0, 365, 30, @" 天",
        ^(__unused NSInteger value) {
            DKSFNotifyChanged();
            [engine.watchedStore pruneExpiredWithNow:NSDate.date.timeIntervalSince1970];
        });
    AWESettingItemModel *clear = DKSettingsMarkDestructive(DKMakeAction(@"DYKillerSFWatchedClear", @"清除已观看记录",
        [NSString stringWithFormat:@"当前 %lu 条", (unsigned long)engine.watchedStore.count],
        ^(AWESettingItemModel *item, UIViewController *current) {
            DKSFConfirmDestructive(current, @"清除已观看记录？", @"将清空本地保存的全部已看作品 ID，无法撤销。", @"清除", ^{
                [engine.watchedStore clearAll];
                DKSFNotifyChanged();
                item.detail = @"当前 0 条";
                DKSettingsReloadCurrentPage();
            });
        }));
    DKSettingsPushSections(presenter, @"已观看作品过滤", @[
        DKSettingsMakeSection(@"记录规则", nil, @[enable, ratio, cap, days]),
        DKSettingsMakeSection(@"本地数据", nil, @[clear]),
    ]);
}

static void DKSFOpenScenes(UIViewController *presenter) {
    NSMutableArray<AWESettingItemModel *> *rows = [NSMutableArray array];
    for (NSNumber *num in DKSmartFeedSupportedScenes()) {
        DKSmartFeedScene scene = (DKSmartFeedScene)num.integerValue;
        NSString *key = DKSmartFeedSceneEnabledKey(scene);
        // 推荐流默认开，写回展示时以当前生效状态为准。
        if (![NSUserDefaults.standardUserDefaults objectForKey:key] && scene == DKSmartFeedSceneRecommend) {
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:key];
        }
        [rows addObject:DKSFSwitch(key, DKSmartFeedSceneTitle(scene),
            [NSString stringWithFormat:@"是否在「%@」中启用智能内容过滤规则。", DKSmartFeedSceneTitle(scene)])];
    }
    DKSettingsPushNotedSections(presenter, @"生效场景配置",
        @"仅对已启用的作品流场景执行智能内容过滤；未识别来源或关闭的场景默认保留原生作品。",
        @[DKSettingsMakeSection(@"作品流场景", nil, rows)]);
}

#pragma mark - 主入口页

static void DKSFOpenMain(UIViewController *presenter, AWESettingItemModel *entry) {
    DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
    __weak AWESettingItemModel *weakEntry = entry;
    dispatch_block_t syncEntry = ^{
        weakEntry.detail = engine.isEnabled
            ? (engine.executionMode == DKSmartFeedExecutionModeAutoSkip ? @"自动跳过" : @"隐藏模式")
            : @"关闭";
        DKSettingsReloadCurrentPage();
    };

    AWESettingItemModel *enabled = DKSettingsOnChange(
        DKMakeSwitch(DKSmartFeedEnabledKey, @"启用智能内容过滤",
                     @"总开关关闭时立即撤销隐藏遮罩与自动跳过，恢复原生行为。"),
        ^{ DKSFNotifyChanged(); syncEntry(); });
    AWESettingItemModel *execMode = DKSettingsOnChange(
        DKMakeChoice(DKSmartFeedExecutionModeKey, @"执行方式", @[@"隐藏模式", @"自动跳过模式"]),
        ^{ DKSFNotifyChanged(); syncEntry(); });
    DKSettingsWithInfo(execMode, @"隐藏模式在展示前覆盖可逆遮罩（不删宿主数据数组）；自动跳过模式调用原生翻页并受连续跳过上限保护。");
    AWESettingItemModel *maxSkips = DKMakeUnitSlider(DKSmartFeedMaxConsecutiveSkipsKey, @"最大连续跳过次数",
        @"达到上限后自动暂停跳过并显示提示，防止连续过滤死循环。", 1, 20, 5, @" 次",
        ^(__unused NSInteger value) { DKSFNotifyChanged(); });

    AWESettingItemModel *typesRow = DKMakeAction(@"DYKillerSFSubTypes", @"内容类型规则", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenContentTypes(c); });
    AWESettingItemModel *wlRow = DKMakeAction(@"DYKillerSFSubWL", @"作者白名单（最高优先）",
        [NSString stringWithFormat:@"%lu 人", (unsigned long)engine.whitelistAuthors.count],
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenAuthorList(c, YES); });
    AWESettingItemModel *blRow = DKMakeAction(@"DYKillerSFSubBL", @"作者黑名单（UID）",
        [NSString stringWithFormat:@"%lu 人", (unsigned long)engine.blacklistAuthors.count],
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenAuthorList(c, NO); });
    AWESettingItemModel *kwRow = DKMakeAction(@"DYKillerSFSubKW", @"关键词规则",
        [NSString stringWithFormat:@"%lu 条", (unsigned long)engine.keywordRules.count],
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenKeywordRules(c); });
    AWESettingItemModel *dataRow = DKMakeAction(@"DYKillerSFSubData", @"数据筛选（播放/点赞/时长）", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenDataRules(c); });
    AWESettingItemModel *watchedRow = DKMakeAction(@"DYKillerSFSubWatched", @"已观看作品过滤",
        engine.isWatchedFilterEnabled ? [NSString stringWithFormat:@"开 · %lu 条", (unsigned long)engine.watchedStore.count] : @"关",
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenWatchedSettings(c); });
    AWESettingItemModel *sceneRow = DKMakeAction(@"DYKillerSFSubScenes", @"场景独立配置", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) { DKSFOpenScenes(c); });

    AWESettingItemModel *activeRow = DKMakeAction(@"DYKillerSFActiveRules", @"当前生效规则", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) {
            NSString *msg = [[engine activeRuleDescriptions] componentsJoinedByString:@"\n"];
            DKSFShowAlert(c, @"当前生效规则", msg);
        });
    AWESettingItemModel *statsRow = DKMakeAction(@"DYKillerSFStats", @"过滤统计", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) {
            DKSFShowAlert(c, @"过滤统计", [engine statisticsSummary]);
        });
    AWESettingItemModel *diagSwitch = DKSFSwitch(DKSmartFeedDiagnosticsEnabledKey, @"本地过滤诊断记录",
        @"可选记录命中的作品 ID、规则 ID、原因、时间与场景，仅保存在本地内存，绝不上传。");
    AWESettingItemModel *diagView = DKMakeAction(@"DYKillerSFDiagView", @"查看本地诊断日志", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) {
            DKSFShowAlert(c, @"本地过滤诊断", DKSmartFeedFilterDiagnostics());
        });
    AWESettingItemModel *resetRow = DKSettingsMarkDestructive(DKMakeAction(@"DYKillerSFResetAll", @"恢复智能过滤默认设置", nil,
        ^(__unused AWESettingItemModel *i, UIViewController *c) {
            DKSFConfirmDestructive(c, @"恢复默认设置？", @"将关闭智能内容过滤并清除所有自定义内容类型、黑白名单、关键词、数据阈值与场景配置（保留原有基础开关）。", @"恢复默认", ^{
                [engine resetAllSettings];
                [engine resetStatistics];
                [engine clearDiagnostics];
                DKSFNotifyChanged();
                enabled.isSwitchOn = NO;
                execMode.detail = @"隐藏模式";
                syncEntry();
            });
        }));

    DKSettingsPushNotedSections(presenter, @"智能内容过滤",
        @"优先级：总开关关闭恢复原生 → 作者白名单优先保留 → 场景开关 → 已启用规则（黑名单/内容类型/关键词/数据/已看）→ 未知内容默认保留。",
        @[
            DKSettingsMakeSection(@"总控与执行", nil, @[enabled, execMode, maxSkips]),
            DKSettingsMakeSection(@"过滤规则", nil, @[typesRow, wlRow, blRow, kwRow, dataRow, watchedRow, sceneRow]),
            DKSettingsMakeSection(@"状态与诊断", nil, @[activeRow, statsRow, diagSwitch, diagView]),
            DKSettingsMakeSection(@"恢复", nil, @[resetRow]),
        ]);
}

%ctor {
    DKSettingsRegister(DKSmartFeedSettingsKey, ^AWESettingItemModel *{
        DKSmartFeedFilterEngine *engine = [DKSmartFeedFilterEngine shared];
        NSString *detail = engine.isEnabled
            ? (engine.executionMode == DKSmartFeedExecutionModeAutoSkip ? @"自动跳过" : @"隐藏模式")
            : @"关闭";
        AWESettingItemModel *item = DKMakeAction(DKSmartFeedSettingsKey, @"智能内容过滤", detail,
            ^(AWESettingItemModel *row, UIViewController *presenter) { DKSFOpenMain(presenter, row); });
        DKSettingsWithValues(item, DKSmartFeedBackupValues(), ^NSString *(NSArray *values, __unused BOOL brief) {
            BOOL on = values.count > 1 && [values[1] isKindOfClass:NSNumber.class] && [values[1] boolValue];
            NSInteger mode = (values.count > 2 && [values[2] isKindOfClass:NSNumber.class]) ? [values[2] integerValue] : 0;
            return on ? (mode == DKSmartFeedExecutionModeAutoSkip ? @"自动跳过" : @"隐藏模式") : @"关闭";
        });
        return DKSettingsOnChange(item, ^{ DKSFNotifyChanged(); });
    });
}
