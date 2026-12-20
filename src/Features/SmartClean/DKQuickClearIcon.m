#import "DKQuickClearIcon.h"
#import "DKKeys.h"
#import "DKSettings.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

static UIImage *sIcon;
static BOOL sLoaded;
static NSUInteger sLoadGeneration;
static UIImage *sImported;

static DKSettingsValue *DKClearIconFile(void) {
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    return [DKSettingsValue imageWithName:@"DYKillerClearButtonImage"
        path:[support stringByAppendingPathComponent:@"DYKiller/ClearButton.asset"]
        types:@[UTTypePNG.identifier, UTTypeJPEG.identifier, UTTypeGIF.identifier]
        maxBytes:4 * 1024 * 1024 minSide:1 maxSide:1024 square:NO];
}

// 最多 100 张 180px 缩略图，避免在播放界面常驻整套原尺寸 GIF 帧。
static UIImage *DKClearDecodeIcon(NSData *data) {
    if (!data.length) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    size_t count = CGImageSourceGetCount(source);
    NSMutableArray<UIImage *> *frames = [NSMutableArray array];
    NSTimeInterval duration = 0;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                              (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
                              (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @180};
    for (size_t i = 0; count <= 100 && i < count; i++) {
        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, i, (__bridge CFDictionaryRef)options);
        if (!image) break;
        [frames addObject:[UIImage imageWithCGImage:image scale:3 orientation:UIImageOrientationUp]];
        CGImageRelease(image);
        if (count > 1) {
            NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, i, NULL));
            NSDictionary *gif = props[(__bridge NSString *)kCGImagePropertyGIFDictionary];
            double interval = [gif[(__bridge NSString *)kCGImagePropertyGIFDelayTime] doubleValue];
            duration += interval > 0 ? interval : 0.1;
        }
    }
    CFRelease(source);
    if (!count || frames.count != count) return nil;
    return count == 1 ? frames.firstObject : [UIImage animatedImageWithImages:frames duration:duration];
}

UIImage *DKQuickClearCustomIcon(dispatch_block_t ready) {
    if (!sLoaded) {
        sLoaded = YES;
        NSUInteger generation = ++sLoadGeneration;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            DKSettingsValue *file = DKClearIconFile();
            id data = [file currentValueInStore:NSUserDefaults.standardUserDefaults];
            UIImage *image = [data isKindOfClass:NSData.class] ? DKClearDecodeIcon([file normalize:data reason:NULL]) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != sLoadGeneration) return;
                sIcon = image;
                if (image && ready) ready();
            });
        });
    }
    return sIcon;
}

@interface DKClearIconPicker : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, copy) dispatch_block_t commit;
@end

@implementation DKClearIconPicker
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        DKSettingsValue *file = DKClearIconFile();
        NSNumber *length = nil;
        [url getResourceValue:&length forKey:NSURLFileSizeKey error:NULL];
        NSData *data = length && length.unsignedLongLongValue <= file.maxBytes ? [NSData dataWithContentsOfURL:url] : nil;
        NSString *reason = nil;
        UIImage *icon = data && [file normalize:data reason:&reason] ? DKClearDecodeIcon(data) : nil;
        NSError *error = nil;
        BOOL saved = icon && [NSFileManager.defaultManager createDirectoryAtPath:file.path.stringByDeletingLastPathComponent
                             withIntermediateDirectories:YES attributes:nil error:&error]
                          && [data writeToFile:file.path options:NSDataWritingAtomic error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (saved) {
                sImported = icon;
                self.commit();
                sImported = nil;
            } else {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法导入清屏图标"
                    message:reason ?: error.localizedDescription ?: @"请选用不超过 4 MB、最长边 1024 像素、最多 100 帧的 PNG、JPEG 或 GIF。"
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [self.presenter presentViewController:alert animated:YES completion:nil];
            }
        });
    });
}
@end

AWESettingItemModel *DKQuickClearIconSetting(dispatch_block_t refresh) {
    NSArray *styles = @[@"显示 / 隐藏文字", @"眼睛", @"方框", @"自定义图片"];
    AWESettingItemModel *item = DKMakeChoiceConfirm(DKKeyPlaybackClearButtonIcon, @"清屏按钮图标", styles,
        ^(NSInteger index, UIViewController *presenter, dispatch_block_t commit) {
            if (index != 3) { commit(); return; }
            dispatch_block_t choose = ^{
                UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
                    initForOpeningContentTypes:@[UTTypePNG, UTTypeJPEG, UTTypeGIF] asCopy:YES];
                DKClearIconPicker *delegate = [DKClearIconPicker new];
                delegate.presenter = presenter;
                delegate.commit = commit;
                picker.delegate = delegate;
                objc_setAssociatedObject(picker, @selector(documentPicker:didPickDocumentsAtURLs:), delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DKSettingsApplyAppearance(picker, presenter);
                [presenter presentViewController:picker animated:YES completion:nil];
            };
            if (presenter.presentedViewController) [presenter.presentedViewController dismissViewControllerAnimated:YES completion:choose];
            else choose();
        });
    DKSettingsWithValues(item, @[[DKSettingsValue integerWithKey:DKKeyPlaybackClearButtonIcon minimum:0 maximum:3],
                                 DKClearIconFile()], ^NSString *(NSArray *values, BOOL brief) {
        return styles[values.firstObject == NSNull.null ? 0 : [values.firstObject integerValue]];
    });
    DKSettingsOnChange(item, ^{
        ++sLoadGeneration;
        sIcon = sImported;
        sLoaded = sIcon != nil;
        refresh();
    });
    return DKSettingsWithInfo(item, @"选「自定义图片」从文件导入 PNG、JPEG 或 GIF。最长边 1024 像素，最多 100 帧、4 MB。");
}
