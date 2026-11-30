#import "DKOriginalVideoService.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKOriginalVideoRequest (Internal)
- (void)setCancellationHandler:(dispatch_block_t)handler;
- (BOOL)isCancelled;
@end

// Only this fixed-origin transport may send HTTP. It never modifies host ATS policy.
DKOriginalVideoRequest *DKOriginalFetchPublicLink(NSString *shareURL,
    void (^completion)(NSData * _Nullable body, NSInteger status, NSString * _Nullable reason));

NS_ASSUME_NONNULL_END
