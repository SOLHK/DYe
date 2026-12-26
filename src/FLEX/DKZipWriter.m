//
//  DKZipWriter.m
//  DYKiller
//
//  调试导出使用的轻量 ZIP 写入器。
//  对文本/JSON/头文件等采用流式标准 DEFLATE（Method 8）压缩，对已压缩图片/媒体自动走 STORE（Method 0），
//  并使用 zlib 计算 CRC32。
//

#import "DKZipWriter.h"
#import <CoreFoundation/CoreFoundation.h>
#import <zlib.h>

static const uint16_t kDKZipMethodStore = 0;
static const uint16_t kDKZipMethodDeflate = 8;

static void DKZipAppendUInt16(NSMutableData *data, uint16_t value) {
    uint16_t v = CFSwapInt16HostToLittle(value);
    [data appendBytes:&v length:sizeof(v)];
}

static void DKZipAppendUInt32(NSMutableData *data, uint32_t value) {
    uint32_t v = CFSwapInt32HostToLittle(value);
    [data appendBytes:&v length:sizeof(v)];
}

static void DKZipAppendUInt64(NSMutableData *data, uint64_t value) {
    uint64_t v = CFSwapInt64HostToLittle(value);
    [data appendBytes:&v length:sizeof(v)];
}

static NSString *DKZipRelativePath(NSString *path, NSString *rootDir) {
    NSString *prefix = [rootDir stringByAppendingString:@"/"];
    if ([path hasPrefix:prefix]) return [path substringFromIndex:prefix.length];
    return path.lastPathComponent ?: @"file";
}

static BOOL DKZipShouldDeflatePath(NSString *relativePath, uint32_t fileSize) {
    if (fileSize < 64) return NO;
    NSString *ext = relativePath.pathExtension.lowercaseString;
    if (!ext.length) return YES;
    static NSSet<NSString *> *incompressible = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        incompressible = [NSSet setWithObjects:
            @"jpg", @"jpeg", @"png", @"webp", @"heic", @"gif",
            @"zip", @"gz", @"bz2", @"xz", @"7z",
            @"mp4", @"mov", @"m4a", @"aac", @"mp3", @"opus", nil];
    });
    return ![incompressible containsObject:ext];
}

static NSError *DKZipError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"DYKiller.Zip" code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"ZIP failed"}];
}

static NSData *DKZipLocalHeader(NSData *nameData, uint16_t method, uint32_t crc,
                                uint32_t compressedSize, uint32_t uncompressedSize) {
    NSMutableData *d = [NSMutableData dataWithCapacity:30 + nameData.length];
    DKZipAppendUInt32(d, 0x04034b50);
    DKZipAppendUInt16(d, 20);
    DKZipAppendUInt16(d, 0x0800);
    DKZipAppendUInt16(d, method);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt32(d, crc);
    DKZipAppendUInt32(d, compressedSize);
    DKZipAppendUInt32(d, uncompressedSize);
    DKZipAppendUInt16(d, (uint16_t)nameData.length);
    DKZipAppendUInt16(d, 0);
    [d appendData:nameData];
    return d;
}

static NSData *DKZipCentralHeader(NSData *nameData, uint16_t method, uint32_t crc,
                                  uint32_t compressedSize, uint32_t uncompressedSize, uint32_t offset) {
    NSMutableData *d = [NSMutableData dataWithCapacity:46 + nameData.length];
    DKZipAppendUInt32(d, 0x02014b50);
    DKZipAppendUInt16(d, 20);
    DKZipAppendUInt16(d, 20);
    DKZipAppendUInt16(d, 0x0800);
    DKZipAppendUInt16(d, method);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt32(d, crc);
    DKZipAppendUInt32(d, compressedSize);
    DKZipAppendUInt32(d, uncompressedSize);
    DKZipAppendUInt16(d, (uint16_t)nameData.length);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt16(d, 0);
    DKZipAppendUInt32(d, 0);
    DKZipAppendUInt32(d, offset);
    [d appendData:nameData];
    return d;
}

static NSData *DKZipEndRecords(uint64_t entryCount, uint64_t centralSize, uint64_t centralOffset) {
    NSMutableData *end = [NSMutableData data];
    BOOL needsZip64 = entryCount >= UINT16_MAX;
    if (needsZip64) {
        uint64_t zip64EndOffset = centralOffset + centralSize;
        DKZipAppendUInt32(end, 0x06064b50);
        DKZipAppendUInt64(end, 44);
        DKZipAppendUInt16(end, 45);
        DKZipAppendUInt16(end, 45);
        DKZipAppendUInt32(end, 0);
        DKZipAppendUInt32(end, 0);
        DKZipAppendUInt64(end, entryCount);
        DKZipAppendUInt64(end, entryCount);
        DKZipAppendUInt64(end, centralSize);
        DKZipAppendUInt64(end, centralOffset);

        DKZipAppendUInt32(end, 0x07064b50);
        DKZipAppendUInt32(end, 0);
        DKZipAppendUInt64(end, zip64EndOffset);
        DKZipAppendUInt32(end, 1);
    }

    uint16_t legacyEntryCount = entryCount >= UINT16_MAX ? UINT16_MAX : (uint16_t)entryCount;
    DKZipAppendUInt32(end, 0x06054b50);
    DKZipAppendUInt16(end, 0);
    DKZipAppendUInt16(end, 0);
    DKZipAppendUInt16(end, legacyEntryCount);
    DKZipAppendUInt16(end, legacyEntryCount);
    DKZipAppendUInt32(end, (uint32_t)centralSize);
    DKZipAppendUInt32(end, (uint32_t)centralOffset);
    DKZipAppendUInt16(end, 0);
    return end;
}

static BOOL DKZipWriteStoreEntry(NSFileHandle *source, NSFileHandle *dest, uint32_t uncompressedSize,
                                 uint32_t *crcOut, uint32_t *writtenSizeOut, NSError **errorOut) {
    uint32_t crc = (uint32_t)crc32(0, Z_NULL, 0);
    uint64_t totalWritten = 0;
    for (NSUInteger remaining = uncompressedSize; remaining > 0;) {
        @autoreleasepool {
            NSData *chunk = [source readDataUpToLength:MIN(remaining, 64U * 1024U) error:errorOut];
            if (!chunk.length) {
                if (errorOut && !*errorOut) *errorOut = DKZipError(-4, @"ZIP source ended early");
                return NO;
            }
            crc = (uint32_t)crc32(crc, chunk.bytes, (uInt)chunk.length);
            if (![dest writeData:chunk error:errorOut]) return NO;
            remaining -= chunk.length;
            totalWritten += chunk.length;
        }
    }
    if (crcOut) *crcOut = crc;
    if (writtenSizeOut) *writtenSizeOut = (uint32_t)totalWritten;
    return YES;
}

static BOOL DKZipWriteDeflateEntry(NSFileHandle *source, NSFileHandle *dest, uint32_t uncompressedSize,
                                   uint32_t *crcOut, uint32_t *compressedSizeOut, NSError **errorOut) {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    // windowBits = -MAX_WBITS 表示原始 raw DEFLATE 流（不含 zlib 头尾），符合 ZIP Method 8 规范。
    if (deflateInit2(&strm, 6, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        if (errorOut) *errorOut = DKZipError(-10, @"zlib deflateInit2 failed");
        return NO;
    }

    const size_t outBufSize = 64U * 1024U;
    uint8_t *outBuf = (uint8_t *)malloc(outBufSize);
    if (!outBuf) {
        deflateEnd(&strm);
        if (errorOut) *errorOut = DKZipError(-11, @"ZIP deflate buffer allocation failed");
        return NO;
    }

    uint32_t crc = (uint32_t)crc32(0, Z_NULL, 0);
    uint64_t totalOut = 0;
    BOOL ok = YES;
    NSUInteger remaining = uncompressedSize;

    while (ok) {
        @autoreleasepool {
            int flush = Z_NO_FLUSH;
            NSData *chunk = nil;
            if (remaining > 0) {
                chunk = [source readDataUpToLength:MIN(remaining, 64U * 1024U) error:errorOut];
                if (!chunk.length) {
                    if (errorOut && !*errorOut) *errorOut = DKZipError(-4, @"ZIP source ended early");
                    ok = NO;
                    break;
                }
                crc = (uint32_t)crc32(crc, chunk.bytes, (uInt)chunk.length);
                remaining -= chunk.length;
                strm.next_in = (Bytef *)chunk.bytes;
                strm.avail_in = (uInt)chunk.length;
                flush = (remaining == 0) ? Z_FINISH : Z_NO_FLUSH;
            } else {
                strm.next_in = Z_NULL;
                strm.avail_in = 0;
                flush = Z_FINISH;
            }

            int ret = Z_OK;
            do {
                strm.next_out = outBuf;
                strm.avail_out = (uInt)outBufSize;
                ret = deflate(&strm, flush);
                if (ret == Z_STREAM_ERROR) {
                    if (errorOut) *errorOut = DKZipError(-12, @"zlib deflate stream error");
                    ok = NO;
                    break;
                }
                size_t have = outBufSize - strm.avail_out;
                if (have > 0) {
                    if (totalOut + have > UINT32_MAX) {
                        if (errorOut) *errorOut = DKZipError(-8, @"ZIP32 compressed size overflow");
                        ok = NO;
                        break;
                    }
                    NSData *outData = [NSData dataWithBytesNoCopy:outBuf length:have freeWhenDone:NO];
                    if (![dest writeData:outData error:errorOut]) {
                        ok = NO;
                        break;
                    }
                    totalOut += have;
                }
            } while (strm.avail_out == 0 && ret != Z_STREAM_END);

            if (!ok) break;
            if (flush == Z_FINISH) {
                if (ret != Z_STREAM_END) {
                    if (errorOut) *errorOut = DKZipError(-13, @"zlib deflate did not finish cleanly");
                    ok = NO;
                }
                break;
            }
        }
    }

    free(outBuf);
    deflateEnd(&strm);
    if (ok) {
        if (crcOut) *crcOut = crc;
        if (compressedSizeOut) *compressedSizeOut = (uint32_t)totalOut;
    }
    return ok;
}

@implementation DKZipWriter

+ (BOOL)createZipAtPath:(NSString *)zipPath
                rootDir:(NSString *)rootDir
                  files:(NSArray<NSString *> *)files
               progress:(DKZipProgressBlock)progress
                  error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *parent = zipPath.stringByDeletingLastPathComponent;
    if (parent.length) {
        NSError *dirError = nil;
        if (![fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&dirError] && dirError) {
            if (error) *error = dirError;
            return NO;
        }
    }

    [fm removeItemAtPath:zipPath error:nil];
    if (![fm createFileAtPath:zipPath contents:NSData.data attributes:nil]) {
        if (error) {
            *error = [NSError errorWithDomain:@"DYKiller.Zip"
                                         code:-1
                                     userInfo:@{NSLocalizedDescriptionKey: @"ZIP file creation failed"}];
        }
        return NO;
    }

    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:zipPath];
    if (!handle) {
        if (error) {
            *error = [NSError errorWithDomain:@"DYKiller.Zip"
                                         code:-2
                                     userInfo:@{NSLocalizedDescriptionKey: @"ZIP file handle creation failed"}];
        }
        return NO;
    }

    NSMutableData *central = [NSMutableData data];
    NSMutableSet<NSString *> *seenPaths = [NSMutableSet set];
    uint32_t offset = 0;
    uint64_t entryCount = 0;
    NSUInteger total = files.count;
    NSUInteger done = 0;

    for (NSString *file in files) {
        NSError *entryError = nil;
        @autoreleasepool {
            do {
                BOOL isDir = NO;
                if (![fm fileExistsAtPath:file isDirectory:&isDir] || isDir) {
                    entryError = DKZipError(-3, [NSString stringWithFormat:@"ZIP source file missing: %@", file]);
                    break;
                }

                NSString *relative = DKZipRelativePath(file, rootDir);
                if ([seenPaths containsObject:relative]) {   // 同一相对路径只写最终文件内容一次
                    done++;
                    break;
                }
                [seenPaths addObject:relative];
                uint64_t fileSize = [[fm attributesOfItemAtPath:file error:&entryError][NSFileSize] unsignedLongLongValue];
                NSData *nameData = [relative dataUsingEncoding:NSUTF8StringEncoding];
                if (entryError) break;
                if (!nameData.length || nameData.length > UINT16_MAX || fileSize > UINT32_MAX) {
                    entryError = DKZipError(-4, [NSString stringWithFormat:@"ZIP entry unsupported: %@", relative]);
                    break;
                }

                uint32_t uncompressedSize = (uint32_t)fileSize;
                uint16_t method = DKZipShouldDeflatePath(relative, uncompressedSize)
                    ? kDKZipMethodDeflate : kDKZipMethodStore;
                NSData *placeholder = DKZipLocalHeader(nameData, method, 0, 0, uncompressedSize);
                if ((uint64_t)offset + placeholder.length > UINT32_MAX) {
                    entryError = DKZipError(-8, @"ZIP32 header offset overflow");
                    break;
                }

                NSFileHandle *source = [NSFileHandle fileHandleForReadingFromURL:[NSURL fileURLWithPath:file] error:&entryError];
                if (!source) break;

                uint32_t crc = 0;
                uint32_t compressedSize = 0;
                BOOL written = [handle writeData:placeholder error:&entryError];
                if (written) {
                    if (method == kDKZipMethodDeflate) {
                        written = DKZipWriteDeflateEntry(source, handle, uncompressedSize,
                                                         &crc, &compressedSize, &entryError);
                    } else {
                        written = DKZipWriteStoreEntry(source, handle, uncompressedSize,
                                                       &crc, &compressedSize, &entryError);
                    }
                }
                [source closeAndReturnError:NULL];

                uint64_t nextOffset = (uint64_t)offset + placeholder.length + compressedSize;
                if (written && nextOffset > UINT32_MAX) {
                    entryError = DKZipError(-8, @"ZIP32 data offset overflow");
                    written = NO;
                }
                if (written) {
                    NSData *finalLocal = DKZipLocalHeader(nameData, method, crc, compressedSize, uncompressedSize);
                    written = [handle seekToOffset:offset error:&entryError]
                        && [handle writeData:finalLocal error:&entryError]
                        && [handle seekToOffset:nextOffset error:&entryError];
                }
                if (!written) {
                    if (!entryError) entryError = DKZipError(-5, @"ZIP entry write failed");
                    break;
                }
                [central appendData:DKZipCentralHeader(nameData, method, crc, compressedSize, uncompressedSize, offset)];
                offset = (uint32_t)nextOffset;
                entryCount++;
                done++;
                if (progress) progress((CGFloat)done / (CGFloat)MAX(total, 1));
            } while (NO);
        }
        if (entryError) {
            [handle closeFile];
            if (error) *error = entryError;
            return NO;
        }
    }

    if (central.length > UINT32_MAX) {
        [handle closeFile];
        if (error) *error = DKZipError(-9, @"ZIP32 central directory overflow");
        return NO;
    }
    uint64_t centralOffset = offset;
    uint64_t centralSize = central.length;
    @try {
        [handle writeData:central];
    } @catch (NSException *exception) {
        [handle closeFile];
        if (error) *error = DKZipError(-6, exception.reason ?: @"ZIP central directory write failed");
        return NO;
    }
    NSData *end = DKZipEndRecords(entryCount, centralSize, centralOffset);
    @try {
        [handle writeData:end];
    } @catch (NSException *exception) {
        [handle closeFile];
        if (error) *error = DKZipError(-7, exception.reason ?: @"ZIP footer write failed");
        return NO;
    }
    [handle closeFile];
    return YES;
}

@end
