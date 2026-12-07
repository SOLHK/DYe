//
//  DKInstagramRepostHooks.xm
//  DYKiller / Dye
//
//  Instagram 风格真实转发（推荐给朋友 / 转发到日常）自动化接入：
//   - 当用户点击 INS 右侧转发按钮（或首页卡片转发按钮）且直接推荐入口不可用时，
//     在极短时间窗口内静默调起抖音原生分享面板，定位「推荐给朋友 / 取消推荐 / 转发到日常」真实业务单元格并触发；
//   - 触发完成后自动关闭隐藏面板，并监听原生分享任务/发布回调弹出 Instagram 风格「已转发 | 撤销」悬浮提示；
//   - 若在超时前未能匹配到真实转发项，自动还原面板可见让用户手动操作（绝不出现不可见的假死遮罩）；
//   - 仅当开启 Instagram风 且用户主动点击 INS 转发按钮时激活，对原生分享按钮及关闭 Instagram风 零影响。
//

#import "DKInstagramStyle.h"
#import "DKInstagramLikeAnimation.h"
#import "DKInstagramRuntimeBridge.h"
#import "DouyinHeaders.h"

#import <objc/message.h>
#import <objc/runtime.h>

@interface AWEQuickShareInputViewController : UIViewController
@end

typedef void (^DKInsRepostCompletionBlock)(BOOL succeeded, BOOL isNowReposted);

static BOOL gDKInsAutoRepostArmed = NO;
static BOOL gDKInsAutoRepostWantUndo = NO;
static NSString *gDKInsAutoRepostAwemeID = nil;
static CFTimeInterval gDKInsAutoRepostArmedAt = 0.0;
static NSUInteger gDKInsAutoRepostToken = 0;
static __weak UIViewController *gDKInsAutoRepostSourceVC = nil;
static DKInsRepostCompletionBlock gDKInsAutoRepostCompletion = nil;
static NSMutableSet<NSString *> *gDKInsLocalRepostedIDs = nil;
static __weak UIViewController *gDKInsHiddenShareContainer = nil;

static NSMutableSet<NSString *> *DKInsRepostedIDStore(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gDKInsLocalRepostedIDs = [NSMutableSet set];
    });
    return gDKInsLocalRepostedIDs;
}

BOOL DKInstagramIsLocallyReposted(NSString *awemeID) {
    if (!awemeID.length) return NO;
    return [DKInsRepostedIDStore() containsObject:awemeID];
}

void DKInstagramSetLocallyReposted(NSString *awemeID, BOOL reposted) {
    if (!awemeID.length) return;
    if (reposted) {
        [DKInsRepostedIDStore() addObject:awemeID];
    } else {
        [DKInsRepostedIDStore() removeObject:awemeID];
    }
}

static BOOL DKInsAutoRepostIsLive(void) {
    if (!gDKInsAutoRepostArmed || !DKInstagramStyleEnabled()) return NO;
    if (CACurrentMediaTime() - gDKInsAutoRepostArmedAt > 3.2) {
        gDKInsAutoRepostArmed = NO;
        gDKInsAutoRepostCompletion = nil;
        return NO;
    }
    return YES;
}

static void DKInsRestoreHiddenShareContainer(void) {
    UIViewController *container = gDKInsHiddenShareContainer;
    gDKInsHiddenShareContainer = nil;
    if (container && container.isViewLoaded) {
        container.view.alpha = 1.0;
        container.view.userInteractionEnabled = YES;
    }
}

static void DKInsDisarmAutoRepost(BOOL succeeded, BOOL isNowReposted, BOOL restoreContainerIfFailed) {
    BOOL wasArmed = gDKInsAutoRepostArmed;
    NSString *awemeID = [gDKInsAutoRepostAwemeID copy];
    DKInsRepostCompletionBlock cb = gDKInsAutoRepostCompletion;
    gDKInsAutoRepostArmed = NO;
    gDKInsAutoRepostCompletion = nil;
    gDKInsAutoRepostSourceVC = nil;
    gDKInsAutoRepostToken++;

    if (succeeded && awemeID.length) {
        DKInstagramSetLocallyReposted(awemeID, isNowReposted);
    }
    if (!succeeded && restoreContainerIfFailed) {
        DKInsRestoreHiddenShareContainer();
    }
    if (wasArmed && cb) {
        cb(succeeded, isNowReposted);
    }
}

void DKInstagramArmSilentSharePanelRepost(UIViewController *interactionVC,
                                          NSString *awemeID,
                                          BOOL wantUndo,
                                          void (^completion)(BOOL succeeded, BOOL isNowReposted)) {
    if (!DKInstagramStyleEnabled()) {
        if (completion) completion(NO, !wantUndo);
        return;
    }
    gDKInsAutoRepostToken++;
    NSUInteger token = gDKInsAutoRepostToken;
    gDKInsAutoRepostArmed = YES;
    gDKInsAutoRepostWantUndo = wantUndo;
    gDKInsAutoRepostAwemeID = [awemeID copy];
    gDKInsAutoRepostArmedAt = CACurrentMediaTime();
    gDKInsAutoRepostSourceVC = interactionVC;
    gDKInsAutoRepostCompletion = [completion copy];

    // 安全兜底超时：绝不让隐藏容器长期残留
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gDKInsAutoRepostArmed && gDKInsAutoRepostToken == token) {
            DKInsDisarmAutoRepost(NO, !wantUndo, YES);
        }
    });
}

static id DKInsRepostSafeKVC(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static NSString *DKInsCollectCellDescriptorText(UICollectionViewCell *cell) {
    NSMutableString *buf = [NSMutableString string];
    id model = DKInsRepostSafeKVC(cell, @"currentModel") ?: DKInsRepostSafeKVC(cell, @"model");
    for (NSString *k in @[ @"title", @"name", @"shareType", @"type", @"identifier", @"accessibilityLabel" ]) {
        id v = model ? DKInsRepostSafeKVC(model, k) : nil;
        if ([v isKindOfClass:NSString.class] && ((NSString *)v).length) {
            [buf appendFormat:@" %@", v];
        }
    }
    if (cell.accessibilityLabel.length) [buf appendFormat:@" %@", cell.accessibilityLabel];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:cell.contentView];
    while (q.count > 0) {
        UIView *cur = q.firstObject;
        [q removeObjectAtIndex:0];
        if ([cur isKindOfClass:UILabel.class]) {
            NSString *t = ((UILabel *)cur).text;
            if (t.length) [buf appendFormat:@" %@", t];
        }
        if (cur.accessibilityLabel.length) [buf appendFormat:@" %@", cur.accessibilityLabel];
        if (cur.subviews.count > 0) [q addObjectsFromArray:cur.subviews];
    }
    return buf;
}

static NSInteger DKInsScoreRepostCandidateText(NSString *text, BOOL wantUndo) {
    if (!text.length) return 0;
    NSString *lower = text.lowercaseString;
    // 排除纯复制链接 / 下载 / 举报 / 微信 / QQ 等非转发项
    if ([text containsString:@"复制"] || [text containsString:@"保存"] || [text containsString:@"举报"]
        || [text containsString:@"微信"] || [text containsString:@"朋友圈"] || [text containsString:@"QQ"]) {
        return 0;
    }
    if (wantUndo) {
        if ([text containsString:@"取消推荐"] || [text containsString:@"取消转发"]) return 100;
        if ([text containsString:@"推荐给朋友"] || [lower containsString:@"familiar_recommend"]) return 70;
        return 0;
    }
    // 正向转发优先级：1. 推荐给朋友（原位转发） -> 2. 转发到日常（Story Repost） -> 3. 通用转发
    if ([text containsString:@"推荐给朋友"] || [text containsString:@"推荐到"]
        || [lower containsString:@"familiar_recommend"] || [lower containsString:@"recommend_to_friend"]) {
        return 100;
    }
    if ([text containsString:@"转发到日常"] || [text containsString:@"转到日常"] || [text containsString:@"发日常"]
        || [lower containsString:@"share_to_story"] || [lower containsString:@"forward_to_story"]) {
        return 90;
    }
    if ([text containsString:@"转发"] && ![text containsString:@"私信"]) {
        return 60;
    }
    return 0;
}

static void DKInsDismissSharePanelVC(UIViewController *panelVC) {
    if (!panelVC) return;
    SEL dismissSel = NSSelectorFromString(@"dismissAnimated:completion:");
    UIViewController *target = panelVC.parentViewController ?: panelVC;
    for (UIViewController *vc in @[ panelVC, target ]) {
        if ([vc respondsToSelector:dismissSel]) {
            @try {
                ((void (*)(id, SEL, BOOL, id))objc_msgSend)(vc, dismissSel, NO, nil);
                return;
            } @catch (__unused NSException *e) {}
        }
        SEL closeSel = NSSelectorFromString(@"closePanel");
        if ([vc respondsToSelector:closeSel]) {
            @try {
                ((void (*)(id, SEL))objc_msgSend)(vc, closeSel);
                return;
            } @catch (__unused NSException *e) {}
        }
    }
    [target dismissViewControllerAnimated:NO completion:nil];
}

static BOOL DKInsScanAndTriggerRepostInSharePanel(UIViewController *panelVC) {
    if (!panelVC || !panelVC.isViewLoaded) return NO;
    BOOL wantUndo = gDKInsAutoRepostWantUndo;

    NSMutableArray<UICollectionView *> *collections = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:panelVC.view];
    while (queue.count > 0) {
        UIView *cur = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([cur isKindOfClass:UICollectionView.class]) {
            [collections addObject:(UICollectionView *)cur];
        }
        if (cur.subviews.count > 0) [queue addObjectsFromArray:cur.subviews];
    }

    UICollectionView *bestCV = nil;
    NSIndexPath *bestIP = nil;
    UICollectionViewCell *bestCell = nil;
    NSInteger bestScore = 0;

    for (UICollectionView *cv in collections) {
        for (UICollectionViewCell *cell in cv.visibleCells) {
            NSString *desc = DKInsCollectCellDescriptorText(cell);
            NSInteger score = DKInsScoreRepostCandidateText(desc, wantUndo);
            if (score > bestScore) {
                NSIndexPath *ip = [cv indexPathForCell:cell];
                if (ip) {
                    bestScore = score;
                    bestCV = cv;
                    bestIP = ip;
                    bestCell = cell;
                }
            }
        }
    }

    if (!bestCV || !bestIP) return NO;

    BOOL triggered = NO;
    id delegate = bestCV.delegate;
    if (delegate && [delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) {
        @try {
            [delegate collectionView:bestCV didSelectItemAtIndexPath:bestIP];
            triggered = YES;
        } @catch (__unused NSException *e) {}
    }

    if (!triggered && bestCell) {
        id model = DKInsRepostSafeKVC(bestCell, @"currentModel") ?: DKInsRepostSafeKVC(bestCell, @"model");
        SEL clickSel = NSSelectorFromString(@"didSelectCellWithConfiguration:completion:");
        if (model && [model respondsToSelector:clickSel]) {
            @try {
                ((void (*)(id, SEL, id, id))objc_msgSend)(model, clickSel, nil, nil);
                triggered = YES;
            } @catch (__unused NSException *e) {}
        }
    }

    if (triggered) {
        BOOL isNowReposted = !wantUndo;
        // 延迟一帧收起隐藏的分享面板，避免打断刚派发的推荐/转日常命令
        __weak UIViewController *weakPanel = panelVC;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DKInsDismissSharePanelVC(weakPanel);
        });
        // 如果命中的是「转发到日常」(score == 90)，允许接下来 1.4s 内的 AWEQuickShareInputViewController 自动点击确认；
        // 若是「推荐给朋友 / 取消推荐」(score == 100)，立刻完成并通知提示条。
        if (bestScore >= 100 || wantUndo) {
            DKInsDisarmAutoRepost(YES, isNowReposted, NO);
        } else {
            gDKInsAutoRepostArmedAt = CACurrentMediaTime();
            NSUInteger token = gDKInsAutoRepostToken;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (gDKInsAutoRepostArmed && gDKInsAutoRepostToken == token) {
                    DKInsDisarmAutoRepost(YES, isNowReposted, NO);
                }
            });
        }
        return YES;
    }
    return NO;
}

static void DKInsRetryScanSharePanel(UIViewController *panelVC, NSUInteger token, NSInteger attempt) {
    if (!DKInsAutoRepostIsLive() || gDKInsAutoRepostToken != token || !panelVC) return;
    if (DKInsScanAndTriggerRepostInSharePanel(panelVC)) return;
    if (attempt >= 8) {
        // 实在找不到匹配按钮：恢复分享面板可见让用户手动点选，绝不卡死
        DKInsDisarmAutoRepost(NO, !gDKInsAutoRepostWantUndo, YES);
        return;
    }
    __weak UIViewController *weakPanel = panelVC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.09 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DKInsRetryScanSharePanel(weakPanel, token, attempt + 1);
    });
}

#pragma mark - 静默分享面板与快速转日常钩子（严格仅在 INS 转发武装期间触发）

%group DKInsSharePanelContainerHooks
%hook AWESharePanelContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (DKInsAutoRepostIsLive()) {
        gDKInsHiddenShareContainer = self;
        self.view.alpha = 0.0;
        self.view.userInteractionEnabled = NO;
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInsAutoRepostIsLive()) {
        gDKInsHiddenShareContainer = self;
        self.view.alpha = 0.0;
        self.view.userInteractionEnabled = NO;
    }
}

%end
%end

%group DKInsSharePanelVCHooks
%hook AWESharePanelViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInsAutoRepostIsLive()) {
        NSUInteger token = gDKInsAutoRepostToken;
        __weak UIViewController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DKInsRetryScanSharePanel(weakSelf, token, 0);
        });
    }
}

%end
%end

%group DKInsQuickShareInputHooks
%hook AWEQuickShareInputViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (DKInsAutoRepostIsLive()) {
        self.view.alpha = 0.0;
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (DKInsAutoRepostIsLive()) {
        SEL shareSel = NSSelectorFromString(@"didClickShareButton:");
        if ([self respondsToSelector:shareSel]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(self, shareSel, nil);
                DKInsDisarmAutoRepost(YES, YES, NO);
                return;
            } @catch (__unused NSException *e) {}
        }
        // 若无法自动点选则立即恢复界面让用户确认
        self.view.alpha = 1.0;
        DKInsDisarmAutoRepost(NO, NO, YES);
    }
}

%end
%end

%ctor {
    if (NSClassFromString(@"AWESharePanelContainerViewController")) {
        %init(DKInsSharePanelContainerHooks);
    }
    if (NSClassFromString(@"AWESharePanelViewController")) {
        %init(DKInsSharePanelVCHooks);
    }
    if (NSClassFromString(@"AWEQuickShareInputViewController")) {
        %init(DKInsQuickShareInputHooks);
    }
}
