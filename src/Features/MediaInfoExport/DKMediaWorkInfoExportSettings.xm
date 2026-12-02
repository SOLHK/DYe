//
//  DKMediaWorkInfoExportSettings.xm
//  复制视频信息与复制作品数据设置页（整合入「功能增强」子页，支持 DYe 备份与恢复）。
//

#import "DKMediaWorkInfoExport.h"
#import "DKSettings.h"
#import "DKUtils.h"

static NSString *DKExportSummary(NSInteger fmt, BOOL v, BOOL w, BOOL f) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (v) [parts addObject:@"视频信息"];
    if (w) [parts addObject:@"作品数据"];
    if (f) [parts addObject:@"完整信息"];
    if (!parts.count) return @"关闭";
    return [NSString stringWithFormat:@"%@ · %@",
            fmt == DKMediaWorkInfoFormatJSON ? @"JSON" : @"纯文本",
            [parts componentsJoinedByString:@"/"]];
}

static void DKExportOpenMain(UIViewController *presenter, AWESettingItemModel *entry) {
    __weak AWESettingItemModel *weakEntry = entry;
    dispatch_block_t syncEntry = ^{
        weakEntry.detail = DKExportSummary(DKPrefInteger(DKMediaInfoExportFormatKey),
                                           DKPrefBool(DKMediaInfoExportVideoEntryKey),
                                           DKPrefBool(DKMediaInfoExportWorkEntryKey),
                                           DKPrefBool(DKMediaInfoExportFullEntryKey));
        DKSettingsReloadCurrentPage();
    };

    AWESettingItemModel *format = DKSettingsOnChange(
        DKMakeChoice(DKMediaInfoExportFormatKey, @"复制输出格式", @[@"纯文本", @"JSON (schema v1)"]),
        syncEntry);
    DKSettingsWithInfo(format, @"支持可读纯文本与合法 JSON 两种格式；作品 ID 强制使用字符串，未知字段输出 null，严禁输出 Cookie/Token/签名直链/沙盒路径。");

    AWESettingItemModel *videoEntry = DKSettingsOnChange(
        DKMakeSwitch(DKMediaInfoExportVideoEntryKey, @"长按面板：复制视频信息",
                     @"仅复制当前作品的媒体技术参数（分辨率、FPS、编码、码率、HDR、色彩空间、音频参数、容器及真实探测层级），绝不触发额外下载。"),
        syncEntry);
    AWESettingItemModel *workEntry = DKSettingsOnChange(
        DKMakeSwitch(DKMediaInfoExportWorkEntryKey, @"长按面板：复制作品数据",
                     @"仅复制当前作品的公开元数据与统计（aweme_id、规范化分享链接、描述、发布时间、作者昵称/UID、互动统计、话题、音乐与合集）。"),
        syncEntry);
    AWESettingItemModel *fullEntry = DKSettingsOnChange(
        DKMakeSwitch(DKMediaInfoExportFullEntryKey, @"长按面板：复制完整信息",
                     @"可选第三入口：合并复制作品数据与视频媒体技术信息。"),
        syncEntry);

    DKSettingsPushNotedSections(presenter, @"复制视频信息与作品数据",
        @"入口直接整合在作品长按面板（自动支持宫格排列与液态玻璃，需关闭「长按不弹出长按面板」）。仅复用已有模型与实测缓存，绝不为复制信息重复下载视频或发起网络请求。",
        @[
            DKSettingsMakeSection(@"输出格式", nil, @[format]),
            DKSettingsMakeSection(@"作品长按面板入口", nil, @[videoEntry, workEntry, fullEntry]),
        ]);
}

%ctor {
    DKSettingsRegister(DKMediaInfoExportSettingsKey, ^AWESettingItemModel *{
        NSString *detail = DKExportSummary(DKPrefInteger(DKMediaInfoExportFormatKey),
                                           DKPrefBool(DKMediaInfoExportVideoEntryKey),
                                           DKPrefBool(DKMediaInfoExportWorkEntryKey),
                                           DKPrefBool(DKMediaInfoExportFullEntryKey));
        AWESettingItemModel *item = DKMakeAction(DKMediaInfoExportSettingsKey, @"复制视频信息与作品数据", detail,
            ^(AWESettingItemModel *row, UIViewController *presenter) { DKExportOpenMain(presenter, row); });
        DKSettingsWithValues(item, DKMediaInfoExportBackupValues(), ^NSString *(NSArray *values, __unused BOOL brief) {
            NSInteger fmt = (values.count > 1 && [values[1] isKindOfClass:NSNumber.class]) ? [values[1] integerValue] : 0;
            BOOL v = values.count > 2 && [values[2] isKindOfClass:NSNumber.class] && [values[2] boolValue];
            BOOL w = values.count > 3 && [values[3] isKindOfClass:NSNumber.class] && [values[3] boolValue];
            BOOL f = values.count > 4 && [values[4] isKindOfClass:NSNumber.class] && [values[4] boolValue];
            return DKExportSummary(fmt, v, w, f);
        });
        return item;
    });
}
