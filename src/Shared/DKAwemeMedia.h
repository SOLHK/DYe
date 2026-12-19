#pragma once

// 图文也可携带 video 字段（配乐、图集容器），不能仅凭它启动视频选档。
static inline int DKAwemeIsAlbum(long long type, unsigned long imageCount) {
    return type == 68 || imageCount > 0;
}

#ifdef __OBJC__
#import "DouyinHeaders.h"

@interface AWEAwemeModel (DKAwemeMedia)
@property (nonatomic, readonly) NSArray *albumImages;
@end

static inline BOOL DKAwemeIsPhotoPost(AWEAwemeModel *model) {
    if (![model respondsToSelector:@selector(awemeType)]) return NO;
    long long type = model.awemeType;
    if (type == 68) return YES;
    NSArray *images = [model respondsToSelector:@selector(albumImages)] ? model.albumImages : nil;
    return DKAwemeIsAlbum(type, [images isKindOfClass:NSArray.class] ? images.count : 0);
}
#endif
