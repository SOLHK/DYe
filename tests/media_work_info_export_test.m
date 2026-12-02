//
//  media_work_info_export_test.m
//  复制视频信息（媒体技术参数）与复制作品数据（公开元数据）自动化测试：
//  - 验证两项独立作用域 + 可选完整信息作用域；
//  - 验证纯文本与合法 JSON（schema_version: 1, source: "DYe", 字符串 aweme_id, 缺失字段显式 null）；
//  - 验证四级数据来源严格区分，并基于真实 MP4 样本跑完 AVFoundation 实测提取；
//  - 验证严格脱敏（Cookie/Token/设备 ID/沙盒路径/带签名 CDN URL 零泄露，规范公开分享链接保留）。
//

#import <Foundation/Foundation.h>
#import <math.h>
#import "DKMediaWorkInfoExport.h"
#import "DKOriginalVideoService.h"
#import "DKSettingsValue.h"

BOOL DKVideoQualityWifiOnlyEnabled(void) { return NO; }

@interface DKExportMemoryStore : NSObject <DKSettingsStore>
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *storage;
@end

@implementation DKExportMemoryStore
- (instancetype)init {
    if ((self = [super init])) _storage = [NSMutableDictionary dictionary];
    return self;
}
- (id)objectForKey:(NSString *)key { return _storage[key]; }
- (void)setObject:(id)value forKey:(NSString *)key {
    if (value) _storage[key] = value;
    else [_storage removeObjectForKey:key];
}
- (void)removeObjectForKey:(NSString *)key { [_storage removeObjectForKey:key]; }
- (NSArray<NSString *> *)dk_keysWithPrefix:(NSString *)prefix {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (NSString *k in _storage) if ([k hasPrefix:prefix]) [keys addObject:k];
    return keys;
}
@end

static int gFailures = 0;

static void DKAssert(BOOL condition, NSString *label) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", label.UTF8String);
        gFailures++;
    }
}

static NSDictionary *ParseJSON(NSString *text) {
    if (!text.length) return nil;
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSError *err = nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (err || ![obj isKindOfClass:NSDictionary.class]) return nil;
    return obj;
}

static DKVideoQualityProfile *ProbeRealFixture(void) {
    NSString *b64 = [NSString stringWithContentsOfFile:@"tests/fixtures/original-probe-fixture.mp4.base64"
                                              encoding:NSUTF8StringEncoding error:NULL];
    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
    DKAssert(bytes.length > 0, @"Real MP4 fixture decodes");
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"dye-export-probe-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSURL *fileURL = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"sample.mp4"]];
    [bytes writeToURL:fileURL atomically:YES];

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block DKVideoQualityProfile *result = nil;
    DKOriginalVideoRequest *req = DKOriginalProbeURL(fileURL, YES, ^(DKVideoQualityProfile *profile, __unused NSString *error) {
        result = profile;
        dispatch_semaphore_signal(sem);
    });
    long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
    if (waited) [req cancel];
    [NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
    DKAssert(waited == 0 && result != nil && result.measured && result.complete, @"Real AVFoundation probe succeeds");
    return result;
}

int main(void) {
    @autoreleasepool {
        // 1. 构造含 64 位长 ID、中文/Emoji/引号/换行、缺失字段、以及合集信息的作品记录。
        NSString *longID = @"7489123456789012345";
        DKWorkInfoRecord *work = [DKWorkInfoRecord new];
        work.awemeID = longID;
        work.shareURL = @"https://www.douyin.com/video/7489123456789012345?previous_page=app_code_link&token=SHOULD_STRIP";
        work.descriptionText = @"第一行：测试 \"引号\" & \\反斜杠\\ 🎬\n第二行：超长文案包含 #摄影 #4K";
        work.createTimeUnix = @(1735689600);
        work.workType = @"video";
        work.authorNickname = @"测试创作者✨";
        work.authorUID = @"109876543210";
        work.authorSecUID = @"MS4wLjABAAAA_test_sec";
        work.authorUniqueID = @"creator_demo";
        work.durationMs = @(45200);
        work.playCount = nil; // 模拟未下发播放量，必须输出 null，绝不能输出 0
        work.diggCount = @(12345);
        work.commentCount = @(678);
        work.collectCount = @(910);
        work.shareCount = @(321);
        work.hashtags = @[@"摄影", @"4K"];
        work.musicTitle = @"原声测试";
        work.musicAuthor = @"测试创作者✨";
        work.mixID = @"mix_9988";
        work.mixName = @"摄影教程合集";
        work.mixCurrentEpisode = @(3);
        work.mixTotalEpisode = @(12);

        DKVideoQualityProfile *declared = [DKVideoQualityProfile new];
        declared.width = 1080;
        declared.height = 1920;
        declared.fps = 30.0;
        declared.codec = 1;
        declared.codecName = @"hvc1";
        declared.bitrate = 4200000;
        declared.hdr = 0;
        declared.duration = 45.2;
        declared.measured = NO;
        declared.complete = NO;

        DKMediaInfoRecord *media = [DKMediaInfoRecord new];
        media.awemeID = longID;
        media.videoID = @"v0300fg10000demo";
        media.declaredSourceType = @"native";
        media.declaredGearName = @"normal_1080_0";
        media.declaredContainerFormat = @"mp4";
        media.declaredProfile = declared;
        media.collectedAt = 1735690000.0;

        // 2. 独立作用域检查：仅复制视频信息（不含 work）vs 仅复制作品数据（不含 media）vs 完整信息。
        NSString *videoJSONText = DKMediaWorkInfoRender(work, media, DKMediaWorkInfoScopeVideoInfoOnly, DKMediaWorkInfoFormatJSON);
        NSDictionary *videoJSON = ParseJSON(videoJSONText);
        DKAssert(videoJSON != nil, @"VideoInfoOnly produces valid JSON");
        DKAssert([videoJSON[@"schema_version"] integerValue] == 1 && [videoJSON[@"source"] isEqualToString:@"DYe"],
                 @"JSON contains schema_version=1 and source=DYe");
        DKAssert([videoJSON[@"export_type"] isEqualToString:@"media_info"], @"VideoInfoOnly export_type=media_info");
        DKAssert(videoJSON[@"media"] != nil && videoJSON[@"work"] == nil, @"VideoInfoOnly has media and omits work");
        DKAssert([videoJSON[@"aweme_id"] isKindOfClass:NSString.class] && [videoJSON[@"aweme_id"] isEqualToString:longID],
                 @"VideoInfoOnly preserves 64-bit+ aweme_id as exact string");

        // Tier 1: server_declared only -> real_probed MUST be false, author_original_proven MUST be false.
        NSDictionary *m1 = videoJSON[@"media"][@"measurement"];
        DKAssert([m1[@"evidence_tier"] isEqualToString:@"server_declared"], @"Declared-only tier is server_declared");
        DKAssert([m1[@"real_probed"] boolValue] == NO, @"Declared-only has real_probed=false");
        DKAssert([m1[@"author_original_proven"] boolValue] == NO, @"author_original_proven is always false");
        DKAssert([m1[@"tiers"][@"server_declared"] isKindOfClass:NSDictionary.class], @"server_declared tier populated");
        DKAssert(m1[@"tiers"][@"player_observed"] == NSNull.null, @"player_observed tier is explicit null");
        DKAssert(m1[@"tiers"][@"remote_track_probed"] == NSNull.null, @"remote_track_probed tier is explicit null");
        DKAssert(m1[@"tiers"][@"complete_file_probed"] == NSNull.null, @"complete_file_probed tier is explicit null");

        NSString *workJSONText = DKMediaWorkInfoRender(work, media, DKMediaWorkInfoScopeWorkDataOnly, DKMediaWorkInfoFormatJSON);
        NSDictionary *workJSON = ParseJSON(workJSONText);
        DKAssert(workJSON != nil && [workJSON[@"export_type"] isEqualToString:@"work_info"], @"WorkDataOnly produces valid JSON");
        DKAssert(workJSON[@"work"] != nil && workJSON[@"media"] == nil, @"WorkDataOnly has work and omits media");
        DKAssert([workJSON[@"work"][@"aweme_id"] isKindOfClass:NSString.class] && [workJSON[@"work"][@"aweme_id"] isEqualToString:longID],
                 @"WorkDataOnly preserves exact string aweme_id");
        DKAssert([workJSON[@"work"][@"share_url"] isEqualToString:@"https://www.douyin.com/video/7489123456789012345"],
                 @"Canonical public share_url strips query/token parameters");
        DKAssert(workJSON[@"work"][@"statistics"][@"play_count"] == NSNull.null,
                 @"Missing play_count serialized as explicit JSON null (not 0)");
        DKAssert([workJSON[@"work"][@"description"] isEqualToString:work.descriptionText],
                 @"Special characters (Chinese, emoji, quotes, backslash, newline) round-trip losslessly");

        // 3. Tier 2: player_observed separates engine observation from server_declared.
        media.playerObservation = @{
            @"engine_reported_width": @(1440),
            @"engine_reported_height": @(2560),
            @"engine_reported_fps": @(60.0),
            @"engine_reported_bitrate": @(9600000),
            @"engine_source_matches_selection": @YES,
            @"selected_source": @"native",
            @"selected_gear": @"adapt_1440_60",
            @"observed_at": @(1735690100.0),
        };
        NSDictionary *tier2JSON = ParseJSON(DKMediaWorkInfoRender(work, media, DKMediaWorkInfoScopeVideoInfoOnly, DKMediaWorkInfoFormatJSON));
        DKAssert([tier2JSON[@"media"][@"measurement"][@"evidence_tier"] isEqualToString:@"player_observed"],
                 @"Player observation promotes evidence_tier to player_observed");
        DKAssert([tier2JSON[@"media"][@"measurement"][@"real_probed"] boolValue] == YES,
                 @"player_observed marks real_probed=true");
        DKAssert([tier2JSON[@"media"][@"video"][@"width"] integerValue] == 1440
                 && [tier2JSON[@"media"][@"video"][@"height"] integerValue] == 2560
                 && [tier2JSON[@"media"][@"video"][@"fps"] doubleValue] == 60.0,
                 @"player_observed populates actual observed width/height/fps while preserving server_declared tier");
        DKAssert([tier2JSON[@"media"][@"measurement"][@"tiers"][@"server_declared"][@"width"] integerValue] == 1080,
                 @"server_declared tier remains distinct from player_observed");

        // 4. Tier 4: Real AVFoundation complete_file_probed on real MP4 fixture!
        DKVideoQualityProfile *realProfile = ProbeRealFixture();
        DKAssert(realProfile.audioSampleRate > 0 && realProfile.audioChannels > 0 && realProfile.audioDuration > 0,
                 @"Extended AVFoundation probe extracts audio sampleRate/channels/duration");
        DKAssert([realProfile.containerFormat isEqualToString:@"mp4"], @"Extended probe records container format");

        media.completeFileProbe = @{
            @"profile": realProfile,
            @"source": @"third_party",
            @"gear_name": @"fixture_128x72",
            @"recorded_at": @(1735690200.0),
        };
        NSString *fullJSONText = DKMediaWorkInfoRender(work, media, DKMediaWorkInfoScopeFullInfo, DKMediaWorkInfoFormatJSON);
        NSDictionary *fullJSON = ParseJSON(fullJSONText);
        DKAssert(fullJSON != nil && [fullJSON[@"export_type"] isEqualToString:@"full_info"], @"FullInfo produces valid JSON");
        DKAssert(fullJSON[@"work"] != nil && fullJSON[@"media"] != nil, @"FullInfo includes both work and media");
        DKAssert([fullJSON[@"media"][@"measurement"][@"evidence_tier"] isEqualToString:@"complete_file_probed"],
                 @"Complete file probe has highest evidence_tier");
        DKAssert([fullJSON[@"media"][@"video"][@"width"] integerValue] == 128
                 && [fullJSON[@"media"][@"video"][@"height"] integerValue] == 72,
                 @"Complete file probe resolution flows into media.video");
        DKAssert([fullJSON[@"media"][@"audio"][@"sample_rate_hz"] doubleValue] > 0
                 && [fullJSON[@"media"][@"audio"][@"channels"] integerValue] > 0,
                 @"Complete file probe audio sample rate and channels flow into media.audio");
        DKAssert([fullJSON[@"media"][@"container"][@"format"] isEqualToString:@"mp4"]
                 && [fullJSON[@"media"][@"container"][@"file_size_bytes"] longLongValue] > 0,
                 @"Complete file probe container format and file_size_bytes flow into media.container");

        // 5. 纯文本格式检查（两种独立作用域 + 完整信息，缺失字段显示 未知）。
        NSString *workPlain = DKMediaWorkInfoRender(work, nil, DKMediaWorkInfoScopeWorkDataOnly, DKMediaWorkInfoFormatPlainText);
        DKAssert([workPlain containsString:@"=== 作品数据 (DYe) ==="]
                 && ![workPlain containsString:@"=== 视频媒体技术信息 (DYe) ==="]
                 && [workPlain containsString:@"播放=未知"]
                 && [workPlain containsString:@"https://www.douyin.com/video/7489123456789012345"],
                 @"WorkDataOnly plain text contains work section only, marks missing play_count as 未知, keeps public share_url");
        NSString *videoPlain = DKMediaWorkInfoRender(nil, media, DKMediaWorkInfoScopeVideoInfoOnly, DKMediaWorkInfoFormatPlainText);
        DKAssert([videoPlain containsString:@"=== 视频媒体技术信息 (DYe) ==="]
                 && ![videoPlain containsString:@"=== 作品数据 (DYe) ==="]
                 && [videoPlain containsString:@"complete_file_probed"],
                 @"VideoInfoOnly plain text contains media section only with evidence tier");

        // 6. 严格敏感信息脱敏测试：注入 Cookie/Authorization/Token/IDFA/沙盒路径/签名 CDN URL，确保零泄露！
        DKWorkInfoRecord *dirtyWork = [work copy];
        dirtyWork.descriptionText = @"Cookie: sessionid=deadbeef; Authorization: Bearer secret_jwt_token";
        dirtyWork.musicTitle = @"/var/mobile/Containers/Data/Application/1234/Documents/secret.mp4";
        dirtyWork.musicAuthor = @"https://v26-web.douyinvod.com/abc/video.mp4?x-expires=9999&x-signature=sig123";
        dirtyWork.authorUniqueID = @"idfa=1111-2222&device_id=9999";

        DKMediaInfoRecord *dirtyMedia = [media copy];
        dirtyMedia.playerObservation = @{
            @"engine_reported_width": @(1080),
            @"engine_reported_height": @(1920),
            @"cookie": @"sessionid=evil",
            @"authorization": @"Bearer abc",
            @"local_path": @"/private/var/mobile/file.mp4",
            @"signed_url": @"https://v11-weba.douyinvod.com/x.mp4?signature=secret",
            @"selected_gear": @"normal_1080",
        };
        dirtyMedia.completeFileProbe = nil;

        NSString *sanitizedJSON = DKMediaWorkInfoRender(dirtyWork, dirtyMedia, DKMediaWorkInfoScopeFullInfo, DKMediaWorkInfoFormatJSON);
        NSString *sanitizedPlain = DKMediaWorkInfoRender(dirtyWork, dirtyMedia, DKMediaWorkInfoScopeFullInfo, DKMediaWorkInfoFormatPlainText);
        DKAssert(!DKMediaWorkInfoContainsSensitiveLeak(sanitizedJSON), @"JSON export contains ZERO sensitive leaks");
        DKAssert(!DKMediaWorkInfoContainsSensitiveLeak(sanitizedPlain), @"PlainText export contains ZERO sensitive leaks");
        DKAssert(![sanitizedJSON containsString:@"deadbeef"] && ![sanitizedJSON containsString:@"secret_jwt"]
                 && ![sanitizedJSON containsString:@"/var/mobile/"] && ![sanitizedJSON containsString:@"douyinvod.com"]
                 && ![sanitizedJSON containsString:@"x-signature="] && ![sanitizedJSON containsString:@"device_id="],
                 @"All injected cookies, bearer tokens, sandbox paths, device IDs, and signed CDN URLs stripped");
        DKAssert([sanitizedJSON containsString:@"https://www.douyin.com/video/7489123456789012345"],
                 @"Canonical public share URL remains intact after sanitization");

        // 7. 备份配置规范化测试。
        DKExportMemoryStore *store = [DKExportMemoryStore new];
        [store setObject:@(1) forKey:DKMediaInfoExportFormatKey];
        [store setObject:@YES forKey:DKMediaInfoExportVideoEntryKey];
        [store setObject:@YES forKey:DKMediaInfoExportWorkEntryKey];
        [store setObject:@NO forKey:DKMediaInfoExportFullEntryKey];
        DKAssert(DKMediaInfoExportConfiguredFormat(store) == DKMediaWorkInfoFormatJSON, @"Configured format reads JSON");
        for (DKSettingsValue *val in DKMediaInfoExportBackupValues()) {
            id cur = [val currentValueInStore:store];
            NSString *reason = nil;
            DKAssert([val normalize:cur reason:&reason] != nil,
                     [NSString stringWithFormat:@"Export backup value %@ normalizes cleanly", val.key]);
        }

        if (gFailures > 0) {
            fprintf(stderr, "FAILED media_work_info_export_test with %d error(s)\n", gFailures);
            return 1;
        }
        printf("PASS media_work_info_export_test\n");
        return 0;
    }
}
