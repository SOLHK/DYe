#pragma once
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

UIViewController *DKVideoSwitchPagingController(UITableView *table, id delegate);
BOOL DKCustomVideoSwitchSpeedEnabled(void);
NSTimeInterval DKCustomVideoSwitchConfiguredDuration(void);
BOOL DKVideoSwitchSpeedIsAnimatingTable(UIScrollView *scrollView);
BOOL DKVideoSwitchSpeedIsSettlingGesture(UITableView *table);
void DKVideoSwitchSpeedCancelForTable(UIScrollView *scrollView);

// Called by the feed table hooks after native/continuous paging guards.
BOOL DKVideoSwitchSpeedInterceptOffset(UITableView *table, CGPoint offset, BOOL animated);
BOOL DKVideoSwitchSpeedInterceptRow(UITableView *table, NSIndexPath *path);

// Previews the resolved paged destination offset before %orig runs so Douyin can pre-warm the target cell at release.
BOOL DKVideoSwitchSpeedPreviewReleaseTargetY(UITableView *table,
                                             id delegate,
                                             CGFloat offsetVelocityPtsPerSec,
                                             CGFloat proposedTargetY,
                                             CGFloat *outDestY);

// Intercepts end-of-drag paging target after native page-snap & flick recovery resolve *targetContentOffset.
// Returns YES if custom video switch speed took ownership of transitioning table to targetContentOffset->y.
BOOL DKVideoSwitchSpeedInterceptRelease(UITableView *table,
                                        id delegate,
                                        CFTimeInterval releasedAt, CGFloat offsetVelocityPtsPerSec,
                                        CGPoint *targetContentOffset);

#ifdef __cplusplus
}
#endif
