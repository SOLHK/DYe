// 作品开始展示时同步目录：晚到的行由既有元素栈布局入口补登。
// 滑回已构建的作品时可能只重写栏目底色，重新同步相关栏目背景。
#import "DKPlaybackCatalog.h"
#import "DKRelatedBarBackground.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>

static char kDKPlaybackCatalogPendingLayoutKey;

// 预加载作品可能在减速结束前完成全部布局。等原生滚动标志落定后补一次，
// 让进度条和相关栏目取得稳定的底栏坐标；只刷新收到回调的这一页。
static void DKPlaybackCatalogLayoutAfterScroll(UIViewController *page) {
    if (!page || objc_getAssociatedObject(page, &kDKPlaybackCatalogPendingLayoutKey)) return;
    objc_setAssociatedObject(page, &kDKPlaybackCatalogPendingLayoutKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakPage = page;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *currentPage = weakPage;
        if (!currentPage) return;
        objc_setAssociatedObject(currentPage, &kDKPlaybackCatalogPendingLayoutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!currentPage.viewIfLoaded.window) return;
        DKRelatedBarLayoutController(currentPage);
    });
}

%hook AWEPlayInteractionViewController
- (void)setIsDisplaying:(BOOL)displaying {
    %orig;
    if (!displaying) return;
    DKPlaybackCatalogRecordController(self);
    DKRelatedBarLayoutController(self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    DKRelatedBarLayoutController(self);
}
%end

// 41.1 的类转储确认这三个原生回调。逐项探测，旧版本缺少某个入口时不补造方法。
%group DKPlaybackCatalogScrollDeceleration
%hook AWEPlayInteractionViewController
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    %orig;
    DKPlaybackCatalogLayoutAfterScroll(self);
}
%end
%end

%group DKPlaybackCatalogScrollDragging
%hook AWEPlayInteractionViewController
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    %orig;
    if (!decelerate) DKPlaybackCatalogLayoutAfterScroll(self);
}
%end
%end

%group DKPlaybackCatalogScrollAnimation
%hook AWEPlayInteractionViewController
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    %orig;
    DKPlaybackCatalogLayoutAfterScroll(self);
}
%end
%end

%ctor {
    %init;
    Class interactionClass = NSClassFromString(@"AWEPlayInteractionViewController");
    if ([interactionClass instancesRespondToSelector:@selector(scrollViewDidEndDecelerating:)]) {
        %init(DKPlaybackCatalogScrollDeceleration);
    }
    if ([interactionClass instancesRespondToSelector:@selector(scrollViewDidEndDragging:willDecelerate:)]) {
        %init(DKPlaybackCatalogScrollDragging);
    }
    if ([interactionClass instancesRespondToSelector:@selector(scrollViewDidEndScrollingAnimation:)]) {
        %init(DKPlaybackCatalogScrollAnimation);
    }
}
