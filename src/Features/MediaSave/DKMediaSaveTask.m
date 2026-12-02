#import "DKMediaSaveTask.h"
#import "DKMediaDownloader.h"
#import "DKMediaSelect.h"
#import "DKMediaFormat.h"
#import "DKMediaLibrary.h"
#import "DKMediaLivePhoto.h"
#import "DKMediaSaveDiagnostics.h"
#import "DKMediaSaveHUD.h"
#import "DKPrompt.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import "DKUtils.h"
#import "DKOriginalVideoService.h"
#import "DKVideoQualityRuntime.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

__attribute__((constructor)) static void DKMediaSaveRegisterHaptic(void) {
    DKSettingsRegister(DKKeyMediaSaveHaptic, ^AWESettingItemModel *{
        return DKMakeSwitch(DKKeyMediaSaveHaptic, @"保存完成震动", @"媒体保存成功完成时轻震一下；失败或取消时不震。");
    });
}

static NSString *const DKImageAccept = @"image/heic,image/heif,image/webp,image/jpeg,image/*;q=0.8,*/*;q=0.5";

@interface DKMediaSaveTask : NSObject
@property (nonatomic, copy) NSArray<DKMediaSaveItem *> *items;
@property (nonatomic, copy) NSString *source;
@property (nonatomic, strong) NSURL *directory;
@property (nonatomic, strong) DKMediaDownloader *downloader;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) NSUInteger index, saved, failed;
// 已开始下载的单元下标；下载器的进度只在它等于 index 时属于当前单元。
@property (nonatomic, assign) NSInteger fetchingIndex;
@property (nonatomic, copy) NSString *lastError;
@property (atomic, assign) BOOL cancelled;
@property (atomic, assign) BOOL finished;
@property (nonatomic, assign) NSUInteger exported;
@property (atomic, strong) DKOriginalVideoRequest *originalRequest;
@property (atomic, strong) DKOriginalVideoRequest *validationRequest;
@property (atomic, strong) AVAssetExportSession *remuxSession;
@property (nonatomic, assign) BOOL audioOnly;
@property (nonatomic, assign) DKMediaHUDScene scene;
@property (nonatomic, weak) UIWindowScene *windowScene;
@property (nonatomic, strong) DKMediaSaveHUD *hud;
@end

static DKMediaSaveTask *gDKActiveTask;

static NSString *DKVideoCheck(NSURL *file) {
    DKMediaFileType type = DKMediaSniff(file);
    if (type != DKMediaFileVideo) return [NSString stringWithFormat:@"不是视频（%@）", DKMediaFileTypeName(type)];
    NSString *codec = nil;
    return DKMediaVideoPlayable(file, &codec) ? nil : [NSString stringWithFormat:@"编码 %@ 无法存入相册", codec];
}

static NSString *DKImageCheck(NSURL *file) {
    DKMediaFileType type = DKMediaSniff(file);
    return DKMediaIsImageType(type) ? nil : [NSString stringWithFormat:@"格式 %@ 无法存入相册", DKMediaFileTypeName(type)];
}

// 单项按类型；多项全是图片为多图，否则为混排。
static DKMediaHUDScene DKMediaHUDSceneForItems(NSArray<DKMediaSaveItem *> *items) {
    if (items.count > 1) {
        for (DKMediaSaveItem *item in items) {
            if (item.kind != DKMediaKindImage) return DKMediaHUDSceneMixed;
        }
        return DKMediaHUDSceneAlbum;
    }
    switch (items.firstObject.kind) {
        case DKMediaKindVideo: return DKMediaHUDSceneVideo;
        case DKMediaKindImage: return DKMediaHUDSceneImage;
        case DKMediaKindLivePhoto: return DKMediaHUDSceneLive;
        case DKMediaKindAnimated: return DKMediaHUDSceneSticker;
        case DKMediaKindAudio: return DKMediaHUDSceneMusic;
    }
    return DKMediaHUDSceneVideo;
}

static NSString *DKFileSize(NSURL *file) {
    NSNumber *size = nil;
    [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    return [NSByteCountFormatter stringFromByteCount:size.longLongValue countStyle:NSByteCountFormatterCountStyleFile];
}

@implementation DKMediaSaveTask

- (void)start {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DYKillerMediaSave" stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    self.directory = [NSURL fileURLWithPath:path isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:nil];
    self.downloader = [[DKMediaDownloader alloc] initWithDirectory:self.directory];
    self.fetchingIndex = -1;
    self.audioOnly = YES;
    for (DKMediaSaveItem *item in self.items) self.audioOnly = self.audioOnly && item.kind == DKMediaKindAudio;
    self.scene = DKMediaHUDSceneForItems(self.items);

    __weak typeof(self) weakSelf = self;
    self.hud = [[DKMediaSaveHUD alloc] initWithScene:self.scene windowScene:self.windowScene onCancel:^{ [weakSelf cancel]; }];
    [self.hud showProgress:[self progressTitle] fraction:[self progressFraction]];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        [weakSelf.hud updateProgress:[weakSelf progressTitle] fraction:[weakSelf progressFraction]];
    }];
    if (self.audioOnly) { [self next]; return; }
    DKMediaLibraryAuthorize(^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (granted) [weakSelf next];
            else { weakSelf.lastError = @"需要允许抖音添加照片"; weakSelf.failed = weakSelf.items.count; [weakSelf finish]; }
        });
    });
}

- (NSString *)progressTitle {
    if (self.audioOnly) return @"正在下载";
    NSUInteger total = self.items.count;
    if (total <= 1) return @"正在保存";
    return [NSString stringWithFormat:@"正在保存 %lu/%lu", (unsigned long)MIN(self.index + 1, total), (unsigned long)total];
}

// 整体进度：已完成单元数加当前单元的下载进度，再按单元总数归一。
- (double)progressFraction {
    NSUInteger total = self.items.count;
    if (!total) return 0;
    double current = self.fetchingIndex == (NSInteger)self.index ? self.downloader.fraction : 0;
    return MIN(1.0, (MIN(self.index, total) + current) / total);
}

- (NSString *)successTitle {
    if (self.exported) return self.exported == self.saved ? @"原文件已保留" : @"保存完成（含原文件导出）";
    if (self.saved > 1) return [NSString stringWithFormat:@"已保存 %lu 项", (unsigned long)self.saved];
    switch (self.scene) {
        case DKMediaHUDSceneImage: return @"图片已保存";
        case DKMediaHUDSceneLive: return @"实况已保存到相册";
        case DKMediaHUDSceneSticker: return @"表情包已保存";
        default: return @"已保存到相册";
    }
}

- (void)cancel {
    self.cancelled = YES;
    [self.originalRequest cancel];
    [self.validationRequest cancel];
    [self.remuxSession cancelExport];
    [self.downloader cancel];
    dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
}

- (void)next {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.finished) return;
        if (self.cancelled || self.index >= self.items.count) { [self finish]; return; }
        [self.hud updateProgress:[self progressTitle] fraction:[self progressFraction]];
        DKMediaSaveItem *item = self.items[self.index];
        void (^done)(NSString *, NSString *) = ^(NSString *error, NSString *detail) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.finished) return;
                if (error) { self.failed++; self.lastError = error; }
                else self.saved++;
                DKMediaSaveNote([NSString stringWithFormat:@"[%@] %@ %@ %@", self.source, DKMediaKindName(item.kind),
                                 error ? @"失败" : @"成功", error ?: (detail ?: @"")]);
                self.index++;
                [self next];
            });
        };
        switch (item.kind) {
            case DKMediaKindVideo: [self saveVideo:item done:done]; break;
            case DKMediaKindLivePhoto: [self saveLivePhoto:item done:done]; break;
            case DKMediaKindAudio: [self shareAudio:item done:done]; break;
            case DKMediaKindImage:
            case DKMediaKindAnimated: [self savePhoto:item done:done]; break;
        }
        self.fetchingIndex = item.originalRequested ? -1 : (NSInteger)self.index;
    });
}

- (void)savePhoto:(DKMediaSaveItem *)item done:(void (^)(NSString *, NSString *))done {
    [self downloadPhoto:item preferGIF:item.kind == DKMediaKindAnimated done:done];
}

- (void)downloadPhoto:(DKMediaSaveItem *)item preferGIF:(BOOL)preferGIF done:(void (^)(NSString *, NSString *))done {
    if (self.cancelled) { done(@"已取消", nil); return; }
    [self.downloader fetch:item.primary accept:preferGIF ? @"image/gif" : DKImageAccept validate:^NSString *(NSURL *file) {
        return preferGIF ? (DKMediaGIFValid(file) ? nil : @"响应不是完整 GIF") : DKImageCheck(file);
    }
                completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        if (self.cancelled) { done(@"已取消", nil); return; }
        if (error && preferGIF) {
            DKMediaSaveNote([NSString stringWithFormat:@"[%@] 网络 GIF 未取得，进入本地转换：%@", self.source, error]);
            [self downloadPhoto:item preferGIF:NO done:done];
            return;
        }
        if (error) { done(error, nil); return; }
        DKMediaFileType type = DKMediaSniff(file);
        NSString *uti = nil;
        NSData *data = DKMediaPhotoData(file, type, &uti);
        if (self.cancelled) { done(@"已取消", nil); return; }
        if (!data.length) { done([NSString stringWithFormat:@"本地转换失败（%@ 解码或图片编码失败）", DKMediaFileTypeName(type)], nil); return; }
        NSString *path = type == DKMediaFileGIF ? @"网络 GIF 原样保存"
            : ((type == DKMediaFileWebP || [uti isEqualToString:@"com.compuserve.gif"]) ? @"本地转换" : @"原图写入");
        NSString *detail = [NSString stringWithFormat:@"%@ %@ → %@ %@ 输入%@ 输出%@", path, candidate.tag, DKMediaFileTypeName(type), uti ?: @"", DKFileSize(file),
                            [NSByteCountFormatter stringFromByteCount:data.length countStyle:NSByteCountFormatterCountStyleFile]];
        DKMediaLibrarySavePhotoData(data, uti, ^(NSString *saveError) {
            done(saveError ? [NSString stringWithFormat:@"相册写入失败（%@）：%@", path, saveError] : nil, detail);
        });
    }];
}

- (void)saveVideo:(DKMediaSaveItem *)item done:(void (^)(NSString *, NSString *))done {
    if (item.originalRequested) { [self resolveOriginalVideo:item done:done]; return; }
    [self.downloader fetch:item.primary accept:nil validate:^NSString *(NSURL *file) { return DKVideoCheck(file); }
                completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        if (self.cancelled || self.finished) return;
        if (error) { done(error, nil); return; }
        NSString *detail = [NSString stringWithFormat:@"%@ %@", candidate.tag, DKFileSize(file)];
        if (!item.music.count || DKMediaVideoHasAudio(file)) {
            DKMediaLibrarySaveVideo(file, ^(NSString *saveError) { done(saveError, detail); });
            return;
        }
        [self.downloader fetch:item.music accept:nil validate:nil completion:^(NSURL *audio, DKMediaCandidate *c, NSString *u, NSString *audioError) {
            if (self.cancelled || self.finished) return;
            if (audioError) { DKMediaLibrarySaveVideo(file, ^(NSString *saveError) { done(saveError, [detail stringByAppendingString:@" 无音轨"]); }); return; }
            NSURL *output = [self.directory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mov"]];
            DKMediaComposeAudio(file, audio, output, ^(NSURL *merged, NSString *mergeError) {
                if (self.cancelled || self.finished) return;
                DKMediaLibrarySaveVideo(merged ?: file, ^(NSString *saveError) {
                    done(saveError, [detail stringByAppendingString:merged ? @" 已补音轨" : @" 补音轨失败"]);
                });
            });
        }];
    }];
}

// 原画模式下只有共享解析器完成真实媒体比较后，第三方候选才能进入下载队列。
- (void)resolveOriginalVideo:(DKMediaSaveItem *)item done:(void (^)(NSString *, NSString *))done {
    BOOL wifiAllowed = !DKVideoQualityWifiOnlyEnabled() || DKVideoQualityIsUnmeteredWiFi();
    if (!wifiAllowed || !item.awemeID.length || !item.shareURL.length) {
        NSString *reason = !wifiAllowed ? @"wifi_policy" : @"missing_public_share_link";
        item.originalFallbackReason = reason;
        DKVideoQualityLog(@"download_resolution_fallback", item.awemeID, @{@"source": @"native", @"fallback": @YES, @"reason": reason});
        [self downloadOriginalVideo:item candidates:item.primary baseline:item.nativeCandidates.firstObject done:done];
        return;
    }
    self.originalRequest = [[DKOriginalVideoService shared] resolveAwemeID:item.awemeID shareURL:item.shareURL
        nativeCandidates:item.nativeCandidates purpose:@"download" completion:^(DKOriginalVideoResult *result) {
        self.originalRequest = nil;
        if (self.cancelled || self.finished) return;
        BOOL stillAllowed = !DKVideoQualityWifiOnlyEnabled() || DKVideoQualityIsUnmeteredWiFi();
        NSMutableArray<DKMediaCandidate *> *candidates = [NSMutableArray array];
        NSString *declaredRejection = result.candidate && item.nativeQualityFloor
            ? DKOriginalQualityRejection(result.candidate.profile, [self nativeFloor:item.nativeQualityFloor measured:result.candidate.profile], NO) : nil;
        if (result.candidate && stillAllowed && !declaredRejection) {
            DKMediaCandidate *candidate = [DKMediaCandidate candidateWithURLs:result.candidate.urls tag:@"third_party_verified"];
            candidate.source = @"third_party";
            candidate.awemeID = item.awemeID;
            candidate.qualityProfile = result.candidate.profile;
            [candidates addObject:candidate];
        }
        [candidates addObjectsFromArray:item.primary];
        item.originalFallbackReason = !stillAllowed ? @"wifi_policy_changed" : (declaredRejection ?: result.reason);
        DKVideoQualityLog(@"download_resolution", item.awemeID, @{
            @"source": candidates.firstObject.source ?: @"native",
            @"fallback": @(result.candidate == nil || !stillAllowed || declaredRejection != nil),
            @"reason": !stillAllowed ? @"wifi_policy_changed" : (declaredRejection ?: result.reason ?: @""),
            @"cache_hit": @(result.cacheHit), @"request_elapsed_ms": @(result.elapsed * 1000.0),
            @"native": [result.nativeBaseline.profile diagnosticFields] ?: @{},
            @"third_party": [result.candidate.profile diagnosticFields] ?: @{}
        });
        [self downloadOriginalVideo:item candidates:candidates baseline:result.nativeBaseline ?: item.nativeCandidates.firstObject done:done];
    }];
}

// 接口失效时仍允许原生最高档下载。未下发的原生字段由当前文件实测补齐；
// 已知分辨率/FPS/码率/HDR下限不能因元数据缺失而丢失。该规则仅用于原生回退。
- (DKVideoQualityProfile *)nativeFloor:(DKVideoQualityProfile *)declared measured:(DKVideoQualityProfile *)measured {
    DKVideoQualityProfile *floor = [measured copy];
    if (!declared) return floor;
    if (declared.width > 0 && declared.height > 0) { floor.width = declared.width; floor.height = declared.height; }
    if (declared.fps > 0) floor.fps = declared.fps;
    if (declared.bitrate > 0) floor.bitrate = declared.bitrate;
    if (declared.hdr >= 0) floor.hdr = declared.hdr;
    if (declared.duration > 0) floor.duration = declared.duration;
    if (declared.bytes > 0) floor.bytes = declared.bytes;
    if (declared.codec >= 0) floor.codec = declared.codec;
    return floor;
}

- (void)downloadOriginalVideo:(DKMediaSaveItem *)item candidates:(NSArray<DKMediaCandidate *> *)candidates
                    baseline:(DKOriginalVideoCandidate *)baseline done:(void (^)(NSString *, NSString *))done {
    dispatch_async(dispatch_get_main_queue(), ^{ if (!self.finished) self.fetchingIndex = (NSInteger)self.index; });
    [self.downloader fetch:candidates accept:nil validateCandidate:^(NSURL *file, DKMediaCandidate *candidate, void (^validated)(NSString *)) {
        if (self.cancelled || self.finished) { validated(@"已取消"); return; }
        if (DKMediaSniff(file) != DKMediaFileVideo) { validated(@"响应不是视频容器"); return; }
        DKVideoQualityProfile *expected = candidate.qualityProfile;
        self.validationRequest = DKOriginalProbeURL(file, YES, ^(DKVideoQualityProfile *actual, NSString *probeError) {
            self.validationRequest = nil;
            if (self.cancelled || self.finished) { validated(@"已取消"); return; }
            NSString *rejection = probeError;
            BOOL thirdParty = [candidate.source isEqualToString:@"third_party"];
            if (!actual && !rejection) rejection = @"file_probe_failed";
            if (!rejection) rejection = DKSelectOriginalNativeFloorRejection(actual, item.nativeCandidates);
            if (!rejection) {
                DKVideoQualityProfile *floor = baseline.profile;
                if (!thirdParty && !floor.measured) floor = [self nativeFloor:floor measured:actual];
                rejection = DKOriginalQualityRejection(actual, floor ?: actual, YES);
            }
            // 还要验证真正下载的文件未被 CDN 重定向到与已探测候选不同的档位。
            if (!rejection && expected) {
                DKVideoQualityProfile *expectedFloor = thirdParty || expected.measured ? expected : [self nativeFloor:expected measured:actual];
                rejection = DKOriginalQualityRejection(actual, expectedFloor, YES);
            }
            if (!rejection && expected && expected.codec >= 0 && actual.codec != expected.codec) rejection = @"download_codec_changed";
            DKVideoQualityLog(@"download_file_validation", item.awemeID, @{
                @"source": candidate.source ?: @"native", @"actual": [actual diagnosticFields] ?: @{},
                @"requested": [expected diagnosticFields] ?: @{}, @"native": [baseline.profile diagnosticFields] ?: @{},
                @"accepted": @(!rejection), @"fallback": @(rejection != nil), @"reason": rejection ?: @"verified_complete_file"
            });
            if (rejection && thirdParty && ![rejection isEqualToString:@"native_separate_track_metadata_incomplete"])
                [[DKOriginalVideoService shared] invalidateAwemeID:item.awemeID];
            if (!rejection) {
                candidate.qualityProfile = actual;
                [[DKOriginalVideoService shared] recordCompleteFileProfile:actual
                                                                forAwemeID:item.awemeID
                                                                    source:candidate.source
                                                                  gearName:candidate.tag];
            }
            validated(rejection);
        });
    } completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        if (self.cancelled || self.finished) return;
        if (error) { done([NSString stringWithFormat:@"原画/原生最高画质验证失败：%@", error], nil); return; }
        DKVideoQualityLog(@"download_selected_actual", item.awemeID, @{
            @"source": candidate.source ?: @"native", @"actual": [candidate.qualityProfile diagnosticFields] ?: @{},
            @"fallback": @(![candidate.source isEqualToString:@"third_party"]),
            @"reason": candidate.downloadFallbackReason ?: item.originalFallbackReason ?: @"verified_complete_file",
            @"container_reencoded": @NO
        });
        // 原画文件缺音轨会被完整性校验拒收；不再把背景音乐补进视频来伪装完整原视频。
        [self saveVerifiedOriginal:file candidate:candidate item:item done:done];
    }];
}

- (void)saveVerifiedOriginal:(NSURL *)file candidate:(DKMediaCandidate *)candidate item:(DKMediaSaveItem *)item
                       done:(void (^)(NSString *, NSString *))done {
    NSString *detail = [NSString stringWithFormat:@"%@ %@", candidate.tag, DKFileSize(file)];
    DKMediaLibrarySaveVideo(file, ^(NSString *saveError) {
        if (self.cancelled || self.finished) return;
        if (!saveError) {
            DKVideoQualityLog(@"download_album_saved", item.awemeID, @{@"source": candidate.source ?: @"native", @"actual": [candidate.qualityProfile diagnosticFields] ?: @{}, @"lossless_remux": @NO});
            done(nil, detail); return;
        }
        // 相册拒绝时仅尝试 passthrough 重封装，绝不使用压缩 preset。
        NSURL *output = [self.directory URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mov"]];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:file options:nil];
        AVAssetExportSession *session = [AVAssetExportSession exportSessionWithAsset:asset presetName:AVAssetExportPresetPassthrough];
        if (!session || ![session.supportedFileTypes containsObject:AVFileTypeQuickTimeMovie]) {
            [self exportOriginalFile:file item:item reason:@"album_incompatible" done:done]; return;
        }
        self.remuxSession = session;
        session.outputURL = output;
        session.outputFileType = AVFileTypeQuickTimeMovie;
        [session exportAsynchronouslyWithCompletionHandler:^{
            self.remuxSession = nil;
            if (self.cancelled || self.finished) return;
            if (session.status != AVAssetExportSessionStatusCompleted) {
                [self exportOriginalFile:file item:item reason:@"lossless_remux_failed" done:done]; return;
            }
            self.validationRequest = DKOriginalProbeURL(output, YES, ^(DKVideoQualityProfile *profile, NSString *probeError) {
                self.validationRequest = nil;
                if (self.cancelled || self.finished) return;
                NSString *reason = probeError ?: (profile ? DKOriginalQualityRejection(profile, candidate.qualityProfile, YES) : @"remux_probe_failed");
                if (reason) { [self exportOriginalFile:file item:item reason:@"lossless_remux_verification_failed" done:done]; return; }
                DKMediaLibrarySaveVideo(output, ^(NSString *retryError) {
                    if (self.cancelled || self.finished) return;
                    if (retryError) { [self exportOriginalFile:file item:item reason:@"album_rejected_lossless_remux" done:done]; return; }
                    DKVideoQualityLog(@"download_album_saved", item.awemeID, @{@"source": candidate.source, @"actual": [profile diagnosticFields], @"lossless_remux": @YES});
                    done(nil, [detail stringByAppendingString:@" 无损重封装"]);
                });
            });
        }];
    });
}

- (void)exportOriginalFile:(NSURL *)file item:(DKMediaSaveItem *)item reason:(NSString *)reason
                     done:(void (^)(NSString *, NSString *))done {
    if (self.cancelled || self.finished) return;
    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if (!documents) { done(@"相册不兼容，无法保留原文件；未进行有损压缩", nil); return; }
    NSURL *directory = [documents URLByAppendingPathComponent:@"DYeOriginalExports" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *name = [NSString stringWithFormat:@"DYe-original-%@.%@", NSUUID.UUID.UUIDString, file.pathExtension.length ? file.pathExtension : @"mp4"];
    NSURL *preserved = [directory URLByAppendingPathComponent:name];
    if (![NSFileManager.defaultManager copyItemAtURL:file toURL:preserved error:nil]) {
        done(@"相册不兼容，且原文件保留失败；未进行有损压缩", nil); return;
    }
    DKVideoQualityLog(@"download_original_export", item.awemeID, @{@"reason": reason ?: @"album_incompatible", @"preserved": @YES, @"lossy_transcode": @NO});
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.cancelled || self.finished) return;
        self.exported++;
        [self.timer invalidate];
        self.timer = nil;
        [self.hud showResult:DKMediaHUDStateSuccess title:@"相册不兼容，原文件已保留" subtitle:@"可保存到文件；未降低画质"];
        DKMediaShareFile(preserved, self.windowScene, ^{ done(nil, @"原文件已保留并提供导出，未写入相册"); });
    });
}

- (void)saveLivePhoto:(DKMediaSaveItem *)item done:(void (^)(NSString *, NSString *))done {
    [self.downloader fetch:item.primary accept:DKImageAccept validate:^NSString *(NSURL *file) { return DKImageCheck(file); }
                completion:^(NSURL *image, DKMediaCandidate *imageCandidate, NSString *u1, NSString *imageError) {
        if (self.cancelled || self.finished) return;
        if (imageError) { done(imageError, nil); return; }
        [self.downloader fetch:item.paired accept:nil validate:^NSString *(NSURL *file) { return DKVideoCheck(file); }
                    completion:^(NSURL *video, DKMediaCandidate *videoCandidate, NSString *u2, NSString *videoError) {
            if (self.cancelled || self.finished) return;
            if (videoError) { done(videoError, nil); return; }
            NSString *detail = [NSString stringWithFormat:@"%@ + %@", imageCandidate.tag, videoCandidate.tag];
            DKMediaMakeLivePhoto(image, video, self.directory, ^(NSURL *photo, NSURL *movie, NSString *pairError) {
                if (self.cancelled || self.finished) return;
                if (pairError) { done(pairError, detail); return; }
                DKMediaLibrarySaveLivePhoto(photo, movie, ^(NSString *saveError) { done(saveError, detail); });
            });
        }];
    }];
}

- (void)shareAudio:(DKMediaSaveItem *)item done:(void (^)(NSString *, NSString *))done {
    [self.downloader fetch:item.primary accept:nil validate:nil completion:^(NSURL *file, DKMediaCandidate *candidate, NSString *url, NSString *error) {
        if (self.cancelled || self.finished) return;
        if (error) { done(error, nil); return; }
        NSString *ext = file.pathExtension.length ? file.pathExtension
            : ([url containsString:@"audio_mp4"] || [url containsString:@".m4a"] ? @"m4a" : @"mp3");
        NSURL *named = [self.directory URLByAppendingPathComponent:[@"music" stringByAppendingPathExtension:ext]];
        [NSFileManager.defaultManager moveItemAtURL:file toURL:named error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.timer invalidate];
            self.timer = nil;
            [self.hud showResult:DKMediaHUDStateSuccess title:@"音乐已下载" subtitle:nil];
            DKMediaShareFile(named, self.windowScene, ^{ done(nil, candidate.tag); });
        });
    }];
}

- (void)finish {
    if (self.finished) return;
    self.finished = YES;
    [self.originalRequest cancel];
    [self.validationRequest cancel];
    [self.remuxSession cancelExport];
    [self.timer invalidate];
    self.timer = nil;
    [self.downloader cancel];
    [NSFileManager.defaultManager removeItemAtURL:self.directory error:nil];
    if (self.cancelled) {
        NSString *saved = self.saved ? [NSString stringWithFormat:@"已保存 %lu 项", (unsigned long)self.saved] : nil;
        [self.hud showResult:DKMediaHUDStateCancelled title:self.audioOnly ? @"已取消下载" : @"已取消保存" subtitle:saved];
    } else if (!self.failed) {
        // 音乐在弹出分享面板前已提示「音乐已下载」。
        if (!self.audioOnly) [self.hud showResult:DKMediaHUDStateSuccess title:[self successTitle] subtitle:nil];
        if (self.saved && DKPrefBool(DKKeyMediaSaveHaptic)) {
            UINotificationFeedbackGenerator *haptic = [UINotificationFeedbackGenerator new];
            [haptic notificationOccurred:UINotificationFeedbackTypeSuccess];
        }
    } else if (self.saved) {
        NSString *title = [NSString stringWithFormat:@"已保存 %lu 项，失败 %lu 项", (unsigned long)self.saved, (unsigned long)self.failed];
        [self.hud showResult:DKMediaHUDStateFailure title:title subtitle:self.lastError];
    } else {
        [self.hud showResult:DKMediaHUDStateFailure title:self.audioOnly ? @"下载失败" : @"保存失败" subtitle:self.lastError ?: @"未知原因"];
    }
    gDKActiveTask = nil;
}

@end

void DKMediaSaveRun(NSArray<DKMediaSaveItem *> *items, NSString *source, UIWindowScene *scene) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ DKMediaSaveRun(items, source, scene); });
        return;
    }
    if (gDKActiveTask) { [gDKActiveTask.hud nudge]; return; }
    if (!items.count) {
        DKMediaSaveNote([NSString stringWithFormat:@"[%@] 没有可保存的内容", source ?: @""]);
        DKMediaSaveHUD *hud = [[DKMediaSaveHUD alloc] initWithScene:DKMediaHUDSceneVideo windowScene:scene onCancel:nil];
        [hud showResult:DKMediaHUDStateFailure title:@"保存失败" subtitle:@"没有可保存的内容"];
        return;
    }
    DKMediaSaveTask *task = [DKMediaSaveTask new];
    task.items = items;
    task.source = source ?: @"";
    task.windowScene = scene ?: DKPromptSceneForResponder(nil);
    gDKActiveTask = task;
    [task start];
}
