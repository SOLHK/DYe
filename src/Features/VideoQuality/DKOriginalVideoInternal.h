#import "DKOriginalVideoService.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKOriginalVideoRequest (Internal)
- (void)setCancellationHandler:(dispatch_block_t)handler;
- (BOOL)isCancelled;
@end

// Fixed-origin HTTPS transport to https://parse.lxin.us.ci/?url=... (default quality=origin).
DKOriginalVideoRequest *DKOriginalFetchPublicLink(NSString *shareURL,
    void (^completion)(NSData * _Nullable body, NSInteger status, NSString * _Nullable reason));

// Same fixed-origin HTTPS transport with explicit quality tier (nil/"" for regular, or origin/1080p/720p/540p/480p).
DKOriginalVideoRequest *DKOriginalFetchPublicLinkWithQuality(NSString *shareURL, NSString * _Nullable quality,
    void (^completion)(NSData * _Nullable body, NSInteger status, NSString * _Nullable reason));

NS_ASSUME_NONNULL_END
