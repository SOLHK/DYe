#pragma once
#import <UIKit/UIKit.h>

@class AWEFeedTableViewController, AWEPlayInteractionViewController;

// 仅供播放页生命周期使用。模块仍拥有各自的视图和缓存，入口只负责调用次序。
void DKSmartFeedResetPresentation(UIViewController *page);
void DKSmartFeedEvaluatePresentation(UIViewController *page, BOOL allowAutoSkip);
void DKInsPrepareAuthorForBinding(AWEPlayInteractionViewController *page, id model);
void DKInsSyncAuthorOverlay(AWEPlayInteractionViewController *page, BOOL reloadData);
void DKInsLayoutBoundAuthor(AWEPlayInteractionViewController *page);
void DKInsPrepareRightRail(AWEPlayInteractionViewController *page, BOOL entering);
void DKInsSyncScrimForInteraction(AWEPlayInteractionViewController *page);
void DKInsScheduleAvatarPrewarm(AWEFeedTableViewController *owner);
void DKProgressOffsetHandlePageContentBind(AWEPlayInteractionViewController *page, BOOL forceRemeasure);
void DKProgressOffsetLayoutPage(AWEPlayInteractionViewController *page);
BOOL DKProgressDeferClippedAuthor(AWEPlayInteractionViewController *page);
void DKProgressOffsetFeedDidScroll(UITableView *table, BOOL settled);
BOOL DKPinFeedHUDView(UIView *view, BOOL countFallback);
