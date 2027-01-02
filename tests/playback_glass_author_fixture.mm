#import "DKFeedLifecycle.h"

// This layout fixture disables the Instagram overlay and Dock motion. A deferred
// author refresh would be a bug here. Match DKProgressOffset.xm's C++ linkage.
void DKInsSyncAuthorOverlay(AWEPlayInteractionViewController *page, BOOL reloadData) {
    [NSException raise:NSInternalInconsistencyException
                format:@"Inactive Instagram author received a deferred refresh (reload=%d)", reloadData];
}

// The isolated runner omits DKFeedLifecycle.xm's unrelated host services.
// Forward the two fixture delegate events to its production paging entry.
extern "C" void DKFixtureFeedScroll(UITableView *table, BOOL settled) {
    DKProgressOffsetFeedDidScroll(table, settled);
}
