//
//  DKDebugExport.m
//  DYKiller
//
//  只处理不可变采集结果的序列化、类元数据导出与 ZIP 打包。
//
//  两条硬规矩：
//  · 收集到的文件数有上限，超了就截断并在 manifest 标记，不把失败留给打包那一步。
//  · 打包失败时保留工作目录并把路径回传，错误信息里带上 underlying —— 唯一能
//    解释失败原因的东西不能跟着失败一起消失。
//

#import "DKDebugExport.h"
#import "DKDebugSession.h"
#import "DKAudioProbe.h"
#import "DKClassDump.h"
#import "DKKeys.h"
#import "DKZipWriter.h"

NSString *const DKDebugExportWorkingDirectoryKey = @"DKDebugExportWorkingDirectory";

static NSString *const DKExportErrorDomain = @"com.dykiller.debug-export";

// 单个导出包的文件数上限。页面导出约 200 个、音频导出约 15 个，
// 这道闸门只用来防止将来某处再写出失控的循环。
static const NSUInteger kDKMaxExportFiles = 8000;

@implementation DKDebugExportResult
@end

#pragma mark - 写入汇集器

// 把「文件清单 + 错误清单 + 关键失败标记 + 截断计数」收在一起，
// 免得每个写入函数都拖着四个 out 参数。
@interface DKExportSink : NSObject
@property (nonatomic, copy) NSString *rootDir;
@property (nonatomic, strong) NSMutableArray<NSString *> *files;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *errors;
@property (nonatomic, assign) BOOL criticalFailed;
@property (nonatomic, assign) NSUInteger droppedFiles;
@end

@implementation DKExportSink

- (instancetype)initWithRootDir:(NSString *)rootDir {
    if ((self = [super init])) {
        _rootDir = [rootDir copy];
        _files = [NSMutableArray array];
        _errors = [NSMutableArray array];
    }
    return self;
}

@end

#pragma mark - 文件工具

static NSError *DKMakeExportError(NSInteger code, NSString *message, NSError *underlying) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message ?: @"导出失败"
                                                                   forKey:NSLocalizedDescriptionKey];
    if (underlying) info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:DKExportErrorDomain code:code userInfo:info];
}

static NSString *DKSafeFileName(NSString *name) {
    if (!name.length) return @"Unknown";
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\?%*|\"<>:"];
    NSString *safe = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    return safe.length ? safe : @"Unknown";
}

static NSString *DKUniqueFileStem(NSString *name) {
    NSString *safe = DKSafeFileName(name);
    if (safe.length > 160) {
        NSRange range = [safe rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 160)];
        safe = [safe substringWithRange:range];
    }
    NSData *utf8 = [(name ?: @"") dataUsingEncoding:NSUTF8StringEncoding] ?: NSData.data;
    uint64_t hash = 1469598103934665603ULL;
    const uint8_t *bytes = utf8.bytes;
    for (NSUInteger i = 0; i < utf8.length; i++) {
        hash ^= bytes[i];
        hash *= 1099511628211ULL;
    }
    return [NSString stringWithFormat:@"%@-%08llx", safe, (unsigned long long)(hash & 0xffffffffULL)];
}

static void DKRecordError(DKExportSink *sink,
                          NSString *relativePath,
                          NSString *stage,
                          NSError *error,
                          BOOL critical) {
    [sink.errors addObject:@{
        @"path": relativePath ?: @"",
        @"stage": stage ?: @"write",
        @"critical": @(critical),
        @"domain": error.domain ?: @"",
        @"code": @(error.code),
        @"message": error.localizedDescription ?: @"unknown error",
    }];
}

static BOOL DKWriteData(DKExportSink *sink, NSString *relativePath, NSData *data, BOOL critical) {
    if (sink.files.count >= kDKMaxExportFiles) {
        sink.droppedFiles++;
        return NO;
    }

    NSString *path = [sink.rootDir stringByAppendingPathComponent:relativePath];
    NSError *writeError = nil;
    NSString *directory = path.stringByDeletingLastPathComponent;
    BOOL sameDirectory = [directory isEqualToString:sink.files.lastObject.stringByDeletingLastPathComponent];
    BOOL ok = data && (sameDirectory || [NSFileManager.defaultManager createDirectoryAtPath:directory
                                              withIntermediateDirectories:YES
                                                               attributes:nil
                                                                    error:&writeError]);
    // 类头文件只在临时目录内顺序写入，写完才会加入 ZIP 清单。
    NSDataWritingOptions options = [relativePath hasPrefix:@"page/classes/"] ? 0 : NSDataWritingAtomic;
    if (ok) ok = [data writeToFile:path options:options error:&writeError];
    if (ok) {
        [sink.files addObject:path];
        return YES;
    }
    if (!writeError) writeError = DKMakeExportError(10, @"没有可写入的数据", nil);
    DKRecordError(sink, relativePath, @"write", writeError, critical);
    if (critical) sink.criticalFailed = YES;
    return NO;
}

static BOOL DKWriteString(DKExportSink *sink, NSString *relativePath, NSString *string, BOOL critical) {
    @autoreleasepool {
        return DKWriteData(sink, relativePath, [(string ?: @"") dataUsingEncoding:NSUTF8StringEncoding], critical);
    }
}

static BOOL DKWriteJSONWithOptions(DKExportSink *sink, NSString *relativePath, id object,
                                   NSJSONWritingOptions options, BOOL critical) {
    @autoreleasepool {
        NSError *jsonError = nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:object ?: @{}
                                                       options:options
                                                         error:&jsonError];
        if (!data) {
            DKRecordError(sink, relativePath, @"json",
                          jsonError ?: DKMakeExportError(11, @"JSON 序列化失败", nil), critical);
            if (critical) sink.criticalFailed = YES;
            return NO;
        }
        return DKWriteData(sink, relativePath, data, critical);
    }
}

static BOOL DKWriteJSON(DKExportSink *sink, NSString *relativePath, id object, BOOL critical) {
    return DKWriteJSONWithOptions(sink, relativePath, object,
                                  NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys, critical);
}

static BOOL DKWriteCompactJSON(DKExportSink *sink, NSString *relativePath, id object, BOOL critical) {
    return DKWriteJSONWithOptions(sink, relativePath, object, NSJSONWritingSortedKeys, critical);
}

static NSData *DKEncodeScreenshotJPEG(UIImage *image, CGFloat quality, CGFloat maxPixelWidth) {
    if (!image) return nil;
    UIImage *source = image;
    CGFloat pixelWidth = image.size.width * image.scale;
    if (maxPixelWidth > 0.0 && pixelWidth > maxPixelWidth && image.size.width > 0.0 && image.size.height > 0.0) {
        CGFloat scale = maxPixelWidth / image.size.width;
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        fmt.opaque = YES;
        fmt.scale = 1.0;
        CGSize dstSize = CGSizeMake(round(image.size.width * scale), round(image.size.height * scale));
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:dstSize format:fmt];
        source = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
            [image drawInRect:CGRectMake(0.0, 0.0, dstSize.width, dstSize.height)];
        }];
    }
    return UIImageJPEGRepresentation(source, quality);
}

static NSString *DKModeName(DKDebugExportMode mode) {
    return mode == DKDebugExportModeAudio ? @"audio" : @"page";
}

#pragma mark - README

static NSString *DKReadme(DKDebugExportContext *context, DKDebugExportMode mode) {
    NSMutableString *text = [NSMutableString string];
    [text appendString:@"Dye Debug Export\n"];
    [text appendFormat:@"Generated: %@\n", context.metadata[@"generatedAt"] ?: @""];
    [text appendFormat:@"Dye: %@\n", DK_VERSION];
    [text appendFormat:@"Bundle: %@\n", context.metadata[@"bundleIdentifier"] ?: @""];
    [text appendFormat:@"App: %@ %@ (%@)\n",
     context.metadata[@"bundleName"] ?: @"", context.metadata[@"appVersion"] ?: @"",
     context.metadata[@"buildVersion"] ?: @""];
    [text appendFormat:@"System: %@ %@\n", context.metadata[@"systemName"] ?: @"",
     context.metadata[@"systemVersion"] ?: @""];
    [text appendFormat:@"Mode: %@\n\n", DKModeName(mode)];
    [text appendString:@"diagnostics/crash-session.json 包含最近会话和系统提供的崩溃报告。前台会话缺少结束回调时只标记为中断，原因需由系统报告确认。\n"];
    [text appendString:@"会话中的 mainThreadStalls 记录前台主线程响应延迟达到 1.5 秒的事件，以及自上次响应以来评论布局、输入栏改写和面板外滑动关闭的次数。recoveryObserved 为 false 时 delayMs 仅为已观测的下限。\n\n"];

    if (mode == DKDebugExportModeAudio) {
        DKAudioProbeCapture *capture = context.audioCapture;
        [text appendString:@"Contents:\n"];
        [text appendString:@"- audio/session.json        采样前后的 AVAudioSession 快照\n"];
        [text appendString:@"- audio/backends.json       输出单元/队列登记表与只读旁路状态\n"];
        [text appendString:@"- audio/timeline.jsonl      实时层与 AVFoundation 事件时间线\n"];
        [text appendString:@"- audio/signal.jsonl        30 Hz 的 RMS/峰值/频谱带时间序列\n"];
        [text appendString:@"- audio/media-snapshots.json 0/2.5/5 秒的播放状态\n"];
        [text appendString:@"- audio/glass-target.json   玻璃底栏几何\n"];
        [text appendString:@"- audio/diagnostics.json    符号覆盖、丢帧与自检结果\n"];
        [text appendString:@"- audio/pcm/                单声道 Float32 WAV 与各自的格式统计\n"];
        [text appendString:@"- probe/tabbar.txt          底栏现场\n- ui/screenshot.jpg\n\n"];
        [text appendFormat:@"采样阶段固定为 %.0f 秒稳定、%.0f 秒 PCM、%.0f 秒收尾。探针不会改变播放状态。\n",
         DKAudioProbeWarmupSeconds, DKAudioProbeRecordSeconds,
         DKAudioProbeTotalSeconds - DKAudioProbeWarmupSeconds - DKAudioProbeRecordSeconds];
        [text appendFormat:@"用户标记: %@\n实际推断: %@\n", capture.declaredState ?: @"unknown",
         capture.actualState ?: @"unknown"];
    } else {
        [text appendString:@"Contents:\n- page/: UI 主线程快照与本页宿主/插件类（已启用 ZIP DEFLATE 压缩与体积优化）\n"];
#if DK_ENABLE_DIAGNOSTICS
        [text appendString:@"- diagnostics/im-service.json 记录私信服务可用状态、接口签名和调试开启期间的汇总计数，不包含消息、账号或好友信息。\n"];
        [text appendString:@"- diagnostics/comment-response.json 记录最近 8 批评论响应与当前可见行。按 batch 和 index 对照，未捕获响应不代表接口未返回。\n"];
#endif
        [text appendString:@"- probe/tabbar.txt: 液态玻璃底栏与 HDR 增强现场\n- ui/screenshot.jpg: 目标窗口截图\n"];
    }
    return text;
}

#pragma mark - 页面内容

static void DKWritePageClasses(DKExportSink *sink, NSDictionary<NSString *, Class> *classes) {
    for (NSString *name in [classes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        @autoreleasepool {
            @try {
                Class cls = classes[name];
                NSString *header = cls ? DKClassDumpHeaderForClass(cls) : nil;
                if (!header.length) continue;
                NSString *relative = [@"page/classes" stringByAppendingPathComponent:
                                      [DKUniqueFileStem(name) stringByAppendingString:@".h"]];
                DKWriteString(sink, relative, header, NO);
            } @catch (NSException *exception) {
                DKRecordError(sink, name, @"page-class",
                              DKMakeExportError(20, exception.reason ?: @"类头文件导出异常", nil), NO);
            }
        }
    }
}

static void DKWritePageFiles(DKExportSink *sink,
                             DKDebugExportContext *context,
                             void (^progress)(NSString *text)) {
    if (progress) progress(@"写入页面结构...");
    DKWriteJSON(sink, @"page/windows.json", context.windowsJSON ?: @[], NO);
    DKWriteString(sink, @"page/view-tree.txt", context.viewTreeText, NO);
    DKWriteCompactJSON(sink, @"page/view-tree.json", context.viewTreeJSON ?: @[], NO);
    DKWriteJSON(sink, @"page/selected-view.json", context.selectedViewJSON ?: @{}, NO);
    DKWriteString(sink, @"page/view-controllers.txt", context.viewControllersText, NO);
    DKWriteCompactJSON(sink, @"page/layers.json", context.layersJSON ?: @[], NO);
#if DK_ENABLE_DIAGNOSTICS
    DKWriteJSON(sink, @"diagnostics/comment-response.json", context.commentResponse ?: @{}, YES);
    DKWriteJSON(sink, @"diagnostics/im-service.json", context.imService ?: @{}, YES);
#endif
    if (progress) progress(@"导出本页类头文件...");
    DKWritePageClasses(sink, context.pageClasses ?: @{});
}

#pragma mark - 音频内容

static void DKWriteAudioFiles(DKExportSink *sink,
                              DKAudioProbeCapture *capture,
                              void (^progress)(NSString *text)) {
    if (progress) progress(@"写入音频采集结果...");
    // 这九项是音频导出的全部意义所在，任何一项写不出去都该让导出失败，
    // 而不是交出一个看起来成功、其实缺内容的包。
    DKWriteString(sink, @"probe/audio-summary.txt", capture.summaryText, YES);
    DKWriteJSON(sink, @"audio/session.json", capture.sessionJSON ?: @{}, YES);
    DKWriteJSON(sink, @"audio/backends.json", capture.backendsJSON ?: @[], YES);
    DKWriteString(sink, @"audio/timeline.jsonl", capture.timelineJSONL, YES);
    DKWriteString(sink, @"audio/signal.jsonl", capture.signalJSONL, YES);
    DKWriteJSON(sink, @"audio/media-snapshots.json", capture.mediaSnapshotsJSON ?: @[], YES);
    DKWriteJSON(sink, @"audio/glass-target.json", capture.glassTargetJSON ?: @{}, YES);
    DKWriteJSON(sink, @"audio/diagnostics.json", capture.diagnosticsJSON ?: @{}, YES);

    for (NSDictionary *pcm in capture.pcmFiles ?: @[]) {
        NSString *fileName = DKSafeFileName([pcm[@"fileName"] description]);
        NSData *data = [pcm[@"data"] isKindOfClass:NSData.class] ? pcm[@"data"] : nil;
        NSDictionary *metadata = [pcm[@"metadata"] isKindOfClass:NSDictionary.class] ? pcm[@"metadata"] : @{};
        DKWriteData(sink, [@"audio/pcm" stringByAppendingPathComponent:fileName], data, NO);
        NSString *jsonName = [[fileName stringByDeletingPathExtension] stringByAppendingPathExtension:@"json"];
        DKWriteJSON(sink, [@"audio/pcm" stringByAppendingPathComponent:jsonName], metadata, NO);
    }
}

static NSDictionary *DKBuildManifest(DKDebugExportContext *context,
                                     DKDebugExportMode mode,
                                     DKExportSink *sink,
                                     NSUInteger fileCount,
                                     BOOL classesOmitted,
                                     BOOL viewTreeJSONOmitted) {
    return @{
        @"schemaVersion": mode == DKDebugExportModeAudio ? @"dykiller.audio-probe.v2" : @"dykiller.debug.v2",
        @"mode": DKModeName(mode),
        @"pluginName": @"Dye",
        @"dykillerVersion": DK_VERSION,
        @"device": context.metadata ?: @{},
        @"declaredState": context.audioCapture.declaredState ?: @"not-applicable",
        @"actualState": context.audioCapture.actualState ?: @"not-applicable",
        @"sampling": mode == DKDebugExportModeAudio ? @{
            @"totalSeconds": @(DKAudioProbeTotalSeconds),
            @"warmupSeconds": @(DKAudioProbeWarmupSeconds),
            @"recordSeconds": @(DKAudioProbeRecordSeconds),
            @"snapshotsAtSeconds": @[ @0, @2.5, @5 ],
        } : @{},
        @"sizeOptimization": @{
            @"zipDeflate": @YES,
            @"screenshotFormat": @"jpeg",
            @"classesOmittedForSizeLimit": @(classesOmitted),
            @"viewTreeJSONOmittedForSizeLimit": @(viewTreeJSONOmitted),
        },
        @"integrity": @{
            @"complete": @(!sink.criticalFailed && sink.droppedFiles == 0),
            @"status": sink.criticalFailed ? @"critical-failure"
                     : (sink.droppedFiles ? @"truncated"
                     : (sink.errors.count ? @"complete-with-recoverable-errors" : @"complete")),
            @"fileCount": @(fileCount),
            @"fileLimit": @(kDKMaxExportFiles),
            @"truncated": @(sink.droppedFiles > 0),
            @"droppedFiles": @(sink.droppedFiles),
            @"errorCount": @(sink.errors.count),
            @"errors": sink.errors,
        },
    };
}

#pragma mark - 导出入口

// 页面导出软体积上限（7.5 MB），确保可直接上传至限制 8 MB 的反馈渠道。
static const unsigned long long kDKPageExportSoftLimitBytes = 7500ULL * 1024ULL;

DKDebugExportResult *DKDebugCreateExport(DKDebugExportContext *context,
                                         DKDebugExportMode mode,
                                         void (^progress)(NSString *text),
                                         NSError **error) {
    if (!context || (mode == DKDebugExportModeAudio && !context.audioCapture)) {
        if (error) *error = DKMakeExportError(1, @"导出上下文不完整", nil);
        return nil;
    }

    NSString *state = mode == DKDebugExportModeAudio ? (context.audioCapture.declaredState ?: @"unknown") : @"";
    NSString *suffix = state.length ? [NSString stringWithFormat:@"-%@", DKSafeFileName(state)] : @"";
    NSString *rootName = [NSString stringWithFormat:@"Dye-Debug-%@%@-%@-%lld",
                          DKModeName(mode), suffix, NSBundle.mainBundle.bundleIdentifier ?: @"Aweme",
                          (long long)NSDate.date.timeIntervalSince1970];
    NSString *temporary = NSTemporaryDirectory();
    NSString *rootDir = [temporary stringByAppendingPathComponent:rootName];
    NSString *zipPath = [temporary stringByAppendingPathComponent:[rootName stringByAppendingString:@".zip"]];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:rootDir error:nil];
    [fm removeItemAtPath:zipPath error:nil];

    NSError *directoryError = nil;
    if (![fm createDirectoryAtPath:rootDir withIntermediateDirectories:YES attributes:nil error:&directoryError]) {
        if (error) *error = DKMakeExportError(2, @"无法创建导出目录", directoryError);
        return nil;
    }

    DKExportSink *sink = [[DKExportSink alloc] initWithRootDir:rootDir];
    DKWriteString(sink, @"README.txt", DKReadme(context, mode), mode == DKDebugExportModeAudio);
    // 主线程仅绘制快照，JPEG 编码与其余文件一起在导出队列完成，体积从数 MB 降至 ~150 KB。
    DKWriteData(sink, @"ui/screenshot.jpg",
                DKEncodeScreenshotJPEG(context.screenshot, 0.72, 960.0), NO);
    DKWriteString(sink, @"probe/tabbar.txt", context.probeText, NO);
    DKWriteJSON(sink, @"diagnostics/crash-session.json", DKDebugSessionSnapshot(), NO);

    if (mode == DKDebugExportModeAudio) {
        DKWriteAudioFiles(sink, context.audioCapture, progress);
    } else {
        DKWritePageFiles(sink, context, progress);
    }

    NSDictionary *manifest = DKBuildManifest(context, mode, sink, sink.files.count, NO, NO);
    DKWriteJSON(sink, @"manifest.json", manifest, mode == DKDebugExportModeAudio);

    if (sink.criticalFailed) {
        if (error) {
            *error = [NSError errorWithDomain:DKExportErrorDomain code:3 userInfo:@{
                NSLocalizedDescriptionKey: @"关键文件写入失败，工作目录已保留",
                DKDebugExportWorkingDirectoryKey: rootDir,
            }];
        }
        return nil;
    }

    if (progress) progress(@"压缩 zip...");
    NSMutableArray<NSString *> *activeFiles = [sink.files mutableCopy];
    NSError *zipError = nil;
    BOOL zipped = activeFiles.count > 0 && [DKZipWriter createZipAtPath:zipPath
                                                                rootDir:rootDir
                                                                  files:activeFiles
                                                               progress:nil
                                                                  error:&zipError];
    NSError *attributeError = nil;
    NSDictionary *attributes = zipped ? [fm attributesOfItemAtPath:zipPath error:&attributeError] : nil;
    NSNumber *zipSize = attributes[NSFileSize];

    // 页面导出兜底体积保护：若压缩后仍超过 7.5 MB，按「降截图质量 -> 省略类头文件 -> 省略冗余 view-tree.json」逐级瘦身重打。
    if (mode == DKDebugExportModePage && zipped && !zipError && zipSize.unsignedLongLongValue > kDKPageExportSoftLimitBytes) {
        NSString *shotPath = [rootDir stringByAppendingPathComponent:@"ui/screenshot.jpg"];
        NSData *smallShot = DKEncodeScreenshotJPEG(context.screenshot, 0.45, 540.0);
        if (smallShot.length) {
            [smallShot writeToFile:shotPath atomically:YES];
            zipped = [DKZipWriter createZipAtPath:zipPath rootDir:rootDir files:activeFiles progress:nil error:&zipError];
            attributes = zipped ? [fm attributesOfItemAtPath:zipPath error:&attributeError] : nil;
            zipSize = attributes[NSFileSize];
        }
        BOOL classesOmitted = NO;
        BOOL viewTreeJSONOmitted = NO;
        if (zipped && !zipError && zipSize.unsignedLongLongValue > kDKPageExportSoftLimitBytes) {
            NSString *classesPrefix = [[rootDir stringByAppendingPathComponent:@"page/classes"] stringByAppendingString:@"/"];
            NSMutableArray<NSString *> *filtered = [NSMutableArray arrayWithCapacity:activeFiles.count];
            for (NSString *path in activeFiles) {
                if (![path hasPrefix:classesPrefix]) [filtered addObject:path];
            }
            if (filtered.count < activeFiles.count) {
                activeFiles = filtered;
                classesOmitted = YES;
                NSDictionary *m2 = DKBuildManifest(context, mode, sink, activeFiles.count, classesOmitted, viewTreeJSONOmitted);
                NSData *mData = [NSJSONSerialization dataWithJSONObject:m2 options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
                if (mData) [mData writeToFile:[rootDir stringByAppendingPathComponent:@"manifest.json"] atomically:YES];
                zipped = [DKZipWriter createZipAtPath:zipPath rootDir:rootDir files:activeFiles progress:nil error:&zipError];
                attributes = zipped ? [fm attributesOfItemAtPath:zipPath error:&attributeError] : nil;
                zipSize = attributes[NSFileSize];
            }
        }
        if (zipped && !zipError && zipSize.unsignedLongLongValue > kDKPageExportSoftLimitBytes) {
            NSString *treeJSONPath = [rootDir stringByAppendingPathComponent:@"page/view-tree.json"];
            NSUInteger idx = [activeFiles indexOfObject:treeJSONPath];
            if (idx != NSNotFound) {
                [activeFiles removeObjectAtIndex:idx];
                viewTreeJSONOmitted = YES;
                NSDictionary *m3 = DKBuildManifest(context, mode, sink, activeFiles.count, classesOmitted, viewTreeJSONOmitted);
                NSData *mData = [NSJSONSerialization dataWithJSONObject:m3 options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
                if (mData) [mData writeToFile:[rootDir stringByAppendingPathComponent:@"manifest.json"] atomically:YES];
                zipped = [DKZipWriter createZipAtPath:zipPath rootDir:rootDir files:activeFiles progress:nil error:&zipError];
                attributes = zipped ? [fm attributesOfItemAtPath:zipPath error:&attributeError] : nil;
                zipSize = attributes[NSFileSize];
            }
        }
    }

    if (!zipped || zipError || attributeError || zipSize.unsignedLongLongValue <= 22) {
        NSError *underlying = zipError ?: attributeError;
        NSString *message = underlying
            ? [NSString stringWithFormat:@"ZIP 生成失败（%lu 个待打包文件）：%@",
               (unsigned long)activeFiles.count, underlying.localizedDescription]
            : [NSString stringWithFormat:@"ZIP 未生成或内容为空（%lu 个待打包文件）",
               (unsigned long)activeFiles.count];
        [fm removeItemAtPath:zipPath error:nil];
        // 工作目录留着：它是唯一能解释这次失败的现场。
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:@{
            NSLocalizedDescriptionKey: message,
            DKDebugExportWorkingDirectoryKey: rootDir,
        }];
        if (underlying) info[NSUnderlyingErrorKey] = underlying;
        if (error) *error = [NSError errorWithDomain:DKExportErrorDomain code:4 userInfo:info];
        return nil;
    }

    DKDebugExportResult *result = [DKDebugExportResult new];
    result.zipURL = [NSURL fileURLWithPath:zipPath];
    result.workingDirectoryURL = [NSURL fileURLWithPath:rootDir isDirectory:YES];
    return result;
}

void DKDebugCleanupExport(DKDebugExportResult *result) {
    if (!result) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (result.workingDirectoryURL.isFileURL) [fm removeItemAtURL:result.workingDirectoryURL error:nil];
    if (result.zipURL.isFileURL) [fm removeItemAtURL:result.zipURL error:nil];
}
