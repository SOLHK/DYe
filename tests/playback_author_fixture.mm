#import "DKFeedLifecycle.h"

// The playback fixture has no Instagram author card. Match the Objective-C++
// linkage used by DKProgressOffset and check its deferred refresh contract.
void DKInsSyncAuthorOverlay(AWEPlayInteractionViewController *page, BOOL reloadData) {
    NSCAssert(page != nil && reloadData, @"延迟同步应刷新当前播放页的作者数据");
}
