//
//  DKMediaWorkInfoExportHooks.xm
//  扩展现有作品长按面板（零重复菜单、零重复 Hook）：
//  提供「复制视频信息」「复制作品数据」两个独立入口及可选「复制完整信息」入口；
//  用户主动触发，异步收起面板后校验当前作品 ID 防止切页串作品，成功写入剪贴板并轻提示。
//

#import "DKMediaWorkInfoExport.h"
#import "DKMediaWorkInfoExportCollector.h"
#import "DKFeedPagingBridge.h"
#import "DKLongPressMenu.h"
#import "DKPrompt.h"
#import "DKUtils.h"
#import "DKVideoQualityRuntime.h"
#import "DouyinHeaders.h"

static const unsigned long long kDKExportVideoInfoAction = 7721;
static const unsigned long long kDKExportWorkDataAction  = 7722;
static const unsigned long long kDKExportFullInfoAction  = 7723;

static NSString *const kDKExportPromptOwner = @"media_work_info_export";

static void DKExportShowPrompt(UIWindowScene *scene, BOOL success, NSString *title, NSString *subtitle) {
    DKPromptContent *content = [DKPromptContent new];
    content.icon = [UIImage systemImageNamed:(success ? @"doc.on.doc" : @"exclamationmark.triangle") withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold]];
    content.title = title;
    content.subtitle = subtitle;
    content.tone = success ? DKPromptToneSuccess : DKPromptToneWarning;
    DKPromptDismissOwner(kDKExportPromptOwner, scene);
    DKPromptPostResult(content, scene, kDKExportPromptOwner);
}

static void DKExportDismissAndCopy(id aweme, DKMediaWorkInfoScope scope, UIWindowScene *scene) {
    NSString *targetID = DKVideoQualityAwemeID(aweme);
    NSString *initialActiveID = DKFeedPagingCurrentAwemeID();
    BOOL boundToActiveFeed = initialActiveID.length > 0 && targetID.length > 0 && [initialActiveID isEqualToString:targetID];

    BOOL (^didSwitchWork)(void) = ^BOOL{
        if (!boundToActiveFeed) return NO;
        NSString *liveID = DKFeedPagingCurrentAwemeID();
        if (!liveID.length || [liveID isEqualToString:targetID]) return NO;
        DKExportShowPrompt(scene, NO, @"已取消复制", @"当前页面已切换到其他作品");
        return YES;
    };
    __block BOOL executed = NO;
    dispatch_block_t run = ^{
        if (executed) return;
        executed = YES;
        // 异步确认当前作品 ID：若从活跃视频流打开后用户在面板收起期间快速切页，取消复制避免串作品。
        if (didSwitchWork()) return;
        DKWorkInfoRecord *work = (scope == DKMediaWorkInfoScopeVideoInfoOnly) ? nil : DKMediaWorkInfoCollectWork(aweme);
        DKMediaInfoRecord *media = (scope == DKMediaWorkInfoScopeWorkDataOnly) ? nil : DKMediaWorkInfoCollectMedia(aweme);
        DKMediaWorkInfoFormat format = DKMediaInfoExportConfiguredFormat(nil);
        // 只把已收集的记录交给串行队列，避免脱敏和序列化占用面板退场动画。
        static dispatch_queue_t renderQueue;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            renderQueue = dispatch_queue_create("com.dykiller.media.export", DISPATCH_QUEUE_SERIAL);
        });
        dispatch_async(renderQueue, ^{
            NSString *text = DKMediaWorkInfoRender(work, media, scope, format);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (didSwitchWork()) return;
                if (!text.length) {
                    DKExportShowPrompt(scene, NO, @"复制失败", @"当前作品缺少可导出的数据");
                    return;
                }
                UIPasteboard.generalPasteboard.string = text;
                [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
                NSString *title = (scope == DKMediaWorkInfoScopeVideoInfoOnly) ? @"已复制视频信息"
                    : (scope == DKMediaWorkInfoScopeWorkDataOnly ? @"已复制作品数据" : @"已复制完整信息");
                NSString *fmtLabel = (format == DKMediaWorkInfoFormatJSON) ? @"JSON 格式" : @"纯文本格式";
                NSString *sub = targetID.length ? [NSString stringWithFormat:@"%@ · 作品 %@", fmtLabel, targetID] : fmtLabel;
                DKExportShowPrompt(scene, YES, title, sub);
            });
        });
    };

    Class mgrCls = NSClassFromString(@"AWELongPressPanelManager");
    AWELongPressPanelManager *mgr = [mgrCls respondsToSelector:@selector(shareInstance)] ? [mgrCls shareInstance] : nil;
    if ([mgr respondsToSelector:@selector(dismissWithAnimation:completion:)]) {
        [mgr dismissWithAnimation:YES completion:^{ dispatch_async(dispatch_get_main_queue(), run); }];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), run);
}

static NSArray *DKExportLongPressItems(id aweme, id panel, NSString **signatureOut) {
    BOOL showVideo = DKPrefBool(DKMediaInfoExportVideoEntryKey);
    BOOL showWork = DKPrefBool(DKMediaInfoExportWorkEntryKey);
    BOOL showFull = DKPrefBool(DKMediaInfoExportFullEntryKey);
    if (!showVideo && !showWork && !showFull) {
        if (signatureOut) *signatureOut = @"exp0";
        return @[];
    }
    DKMediaWorkInfoFormat fmt = DKMediaInfoExportConfiguredFormat(nil);
    if (signatureOut) {
        *signatureOut = [NSString stringWithFormat:@"exp1|%d|%d|%d|%ld", showVideo, showWork, showFull, (long)fmt];
    }
    Class vmCls = NSClassFromString(@"AWELongPressPanelBaseViewModel");
    if (!vmCls) return @[];

    UIWindowScene *scene = [panel isKindOfClass:UIResponder.class] ? DKPromptSceneForResponder((UIResponder *)panel) : nil;
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:3];

    void (^addItem)(NSString *, NSString *, unsigned long long, DKMediaWorkInfoScope) =
    ^(NSString *title, NSString *icon, unsigned long long actionType, DKMediaWorkInfoScope scope) {
        AWELongPressPanelBaseViewModel *vm = [vmCls new];
        vm.awemeModel = aweme;
        vm.actionType = actionType;
        vm.duxIconName = icon;
        vm.describeString = title;
        vm.action = ^{ DKExportDismissAndCopy(aweme, scope, scene); };
        [items addObject:vm];
    };

    if (showVideo) addItem(@"复制视频信息", @"ic_video_outlined_20", kDKExportVideoInfoAction, DKMediaWorkInfoScopeVideoInfoOnly);
    if (showWork)  addItem(@"复制作品数据", @"ic_text_outlined_20", kDKExportWorkDataAction, DKMediaWorkInfoScopeWorkDataOnly);
    if (showFull)  addItem(@"复制完整信息", @"ic_module_outlined_20", kDKExportFullInfoAction, DKMediaWorkInfoScopeFullInfo);
    return items;
}

%ctor {
    DKLongPressMenuRegisterFeedProvider(@"media_work_info_export", ^NSArray *(id aweme, id panel, NSString **signatureOut) {
        return DKExportLongPressItems(aweme, panel, signatureOut);
    });
}
