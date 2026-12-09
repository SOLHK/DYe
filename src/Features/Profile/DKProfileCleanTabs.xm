//
//  DKProfileCleanTabs.xm
//  DYKiller
//
//  个人主页精简 —— 移除作品、日常、收藏、喜欢、足迹分页。
//
//  实现：
//   - AWEUserProfileTabHelper.tabArray 懒构建：按服务端顺序逐个类型生成分页模型，存进 _tabArray 并写 _numOfTab，
//     之后直接返回缓存；分页标题 tabTitles 由 tabArray 生成。
//     自己主页上，getter 在 %orig 之后按 profileTabType 去掉开启移除的分页，并把结果写回这两个 ivar，
//     其余读取（标题、下标与类型互查、分页数量）都看到同一份数组。全部分页都被移除时保留原数组。
//   - 设置改动：走抖音自己的刷新路径。updateUser:shouldRefreshTab:YES 把当前数组存为旧数组并清空缓存，
//     p_updateTabView 比较新旧数组，变化时按 landingTabType 定位默认分页并重载分页栏与页面。
//

#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKProfileClean.h"
#import "DKInstagramStyle.h"
#import <objc/message.h>
#import "DKProfileSettingsEntry.h"
#import "DKUtils.h"
#import <objc/runtime.h>

// 弱表（分页编排组件），只在主线程读写。
static NSHashTable *gDKProfileTabComponents;
static NSString *gDKProfileTabLastFilter;

static NSString *DKProfileTabKey(NSInteger type) {
    switch (type) {
        case 0: return DKKeyProfileRemovePostTab;
        case 38: return DKKeyProfileRemoveDailyTab;
        case 16: return DKKeyProfileRemoveFavoriteTab;
        case 2: return DKKeyProfileRemoveLikeTab;
        case 46: return DKKeyProfileRemoveFootprintTab;
        default: return nil;
    }
}

static BOOL DKProfileTabRemoved(id tab) {
    if (![tab respondsToSelector:@selector(profileTabType)]) return NO;
    NSString *key = DKProfileTabKey([(AWEUserProfileTabModel *)tab profileTabType]);
    return key && DKPrefBool(key);
}

static BOOL DKProfileTabHelperMine(AWEUserProfileTabHelper *helper) {
    return [helper respondsToSelector:@selector(p_isCurrentUser)] && [helper p_isCurrentUser];
}

static NSString *DKProfileTabTypes(NSArray *tabs) {
    NSMutableArray<NSString *> *types = [NSMutableArray arrayWithCapacity:tabs.count];
    for (id tab in tabs) {
        [types addObject:[tab respondsToSelector:@selector(profileTabType)]
            ? [NSString stringWithFormat:@"%ld", (long)[(AWEUserProfileTabModel *)tab profileTabType]] : @"?"];
    }
    return [types componentsJoinedByString:@","];
}

// 把过滤后的数组写回 _tabArray，分页数量写回 _numOfTab；ivar 不存在或类型不符时不写。
static void DKProfileTabStore(AWEUserProfileTabHelper *helper, NSArray *tabs) {
    Class cls = object_getClass(helper);
    Ivar array = class_getInstanceVariable(cls, "_tabArray");
    Ivar count = class_getInstanceVariable(cls, "_numOfTab");
    if (!array || !count) return;
    const char *arrayType = ivar_getTypeEncoding(array), *countType = ivar_getTypeEncoding(count);
    if (!arrayType || arrayType[0] != '@' || !countType || strcmp(countType, @encode(NSInteger)) != 0) return;
    object_setIvarWithStrongDefault(helper, array, tabs);
    *(NSInteger *)((uint8_t *)(__bridge void *)helper + ivar_getOffset(count)) = (NSInteger)tabs.count;
}

static NSString *DKProfileTabModelTitle(id tab) {
    for (NSString *key in @[ @"tabShowName", @"title", @"tabName", @"name" ]) {
        SEL sel = NSSelectorFromString(key);
        Method getter = class_getInstanceMethod(object_getClass(tab), sel);
        if (!getter || method_getNumberOfArguments(getter) != 2) continue;
        char resultType[8];
        method_getReturnType(getter, resultType, sizeof(resultType));
        if (resultType[0] == '@') {
            id val = ((id (*)(id, SEL))objc_msgSend)(tab, sel);
            if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) {
                return (NSString *)val;
            }
        }
    }
    return @"";
}

static BOOL DKProfileTabIsWorks(id tab) {
    if ([tab respondsToSelector:@selector(profileTabType)]
        && [(AWEUserProfileTabModel *)tab profileTabType] == 0) {
        return YES;
    }
    NSString *title = DKProfileTabModelTitle(tab);
    return [title hasPrefix:@"作品"];
}

static BOOL DKProfileTabIsGridPostsOrStory(id tab) {
    if ([tab respondsToSelector:@selector(profileTabType)]) {
        NSInteger t = [(AWEUserProfileTabModel *)tab profileTabType];
        // 38 = 日常, 101 = 推荐/动态, 14/25 = 动态/图文帖子（排除收藏16/喜欢2,100/足迹46/私密）
        if (t == 38 || t == 101) return YES;
        if (t == 0 || t == 2 || t == 16 || t == 46 || t == 100) return NO;
    }
    NSString *title = DKProfileTabModelTitle(tab);
    return ([title containsString:@"日常"] || [title containsString:@"动态"]
            || [title containsString:@"图文"] || [title containsString:@"帖子"]
            || [title containsString:@"推荐"]);
}

static NSArray *DKProfileTabFilter(AWEUserProfileTabHelper *helper, NSArray *tabs) {
    BOOL isMine = DKProfileTabHelperMine(helper);
    BOOL insProfile = DKInstagramProfileUIActive();
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:tabs.count];
    for (id tab in tabs) {
        if (isMine && DKProfileTabRemoved(tab)) continue;
        [kept addObject:tab];
    }
    if (!kept.count) {
        [kept addObjectsFromArray:tabs];
    }

    BOOL reordered = NO;
    if (insProfile && kept.count >= 2) {
        NSUInteger worksIdx = NSNotFound;
        NSUInteger gridIdx = NSNotFound;
        for (NSUInteger i = 0; i < kept.count; i++) {
            id tab = kept[i];
            if (worksIdx == NSNotFound && DKProfileTabIsWorks(tab)) {
                worksIdx = i;
            } else if (gridIdx == NSNotFound && DKProfileTabIsGridPostsOrStory(tab)) {
                gridIdx = i;
            }
        }
        // 图五/图六及所有他人个人主页统一修正：
        // 当「作品(视频)」排在「日常/动态/图文/推荐」前面时，将九宫格页 [▦] 置于第 1 栏、作品视频页 [▶] 置于第 2 栏，
        // 使图六的视频精确落在图五的 Reels [▶] 栏下（自己主页与他人主页一致生效）。
        if (worksIdx != NSNotFound && gridIdx != NSNotFound && worksIdx < gridIdx) {
            id gridTab = kept[gridIdx];
            [kept removeObjectAtIndex:gridIdx];
            [kept insertObject:gridTab atIndex:worksIdx];
            reordered = YES;
        }
    }

    if (kept.count == tabs.count && !reordered) return tabs;
    if (NSThread.isMainThread) {
        gDKProfileTabLastFilter = [NSString stringWithFormat:@"[%@] → [%@]%@", DKProfileTabTypes(tabs), DKProfileTabTypes(kept),
                                   isMine ? @"" : @" (author)"];
    }
    NSArray *filtered = [kept copy];
    DKProfileTabStore(helper, filtered);
    return filtered;
}

void DKProfileCleanTabsRefresh(void) {
    for (AWEUIOrchestrationHomeComponent *component in gDKProfileTabComponents.allObjects) {
        AWEUserProfileTabHelper *helper = [component respondsToSelector:@selector(tabHelper)] ? [component tabHelper] : nil;
        if (!helper || ![helper respondsToSelector:@selector(user)] ||
            ![helper respondsToSelector:@selector(updateUser:shouldRefreshTab:)]) continue;
        id user = [helper user];
        if (!user) continue;
        [helper updateUser:user shouldRefreshTab:YES];
        if ([component respondsToSelector:@selector(p_updateTabView)]) {
            [component p_updateTabView];
        } else if ([component respondsToSelector:NSSelectorFromString(@"refreshTabView")]) {
            ((void (*)(id, SEL))objc_msgSend)(component, NSSelectorFromString(@"refreshTabView"));
        }
    }
}

NSString *DKProfileCleanTabsStatus(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"已见分页编排=%lu 最近一次过滤：%@\n", (unsigned long)gDKProfileTabComponents.allObjects.count,
        gDKProfileTabLastFilter ?: @"未过滤"];
    for (AWEUIOrchestrationHomeComponent *component in gDKProfileTabComponents.allObjects) {
        AWEUserProfileTabHelper *helper = [component respondsToSelector:@selector(tabHelper)] ? [component tabHelper] : nil;
        NSArray *tabs = [helper respondsToSelector:@selector(tabArray)] ? [helper tabArray] : nil;
        [out appendFormat:@"  当前分页类型=[%@]\n", DKProfileTabTypes(tabs)];
    }
    return out;
}

%hook AWEUserProfileTabHelper

- (NSArray *)tabArray {
    NSArray *tabs = %orig;
    if (![tabs isKindOfClass:NSArray.class] || !tabs.count) return tabs;
    if (!DKProfileTabHelperMine(self) && !DKInstagramProfileUIActive()) return tabs;
    return DKProfileTabFilter(self, tabs);
}

%end

%hook AWEUIOrchestrationHomeComponent

- (void)viewDidAppear {
    %orig;
    AWEUserProfileTabHelper *helper = [self respondsToSelector:@selector(tabHelper)] ? [self tabHelper] : nil;
    if (!helper) return;
    if (DKProfileTabHelperMine(helper)) {
        DKProfileComposeEntryRefresh();
    }
    if (!gDKProfileTabComponents) gDKProfileTabComponents = [NSHashTable weakObjectsHashTable];
    [gDKProfileTabComponents addObject:self];
}

%end

%group DKProfileDetailTabComponentHooks
%hook DKAuthorTabComponent

- (void)viewDidAppear {
    %orig;
    if (![self respondsToSelector:@selector(tabHelper)]) return;
    AWEUserProfileTabHelper *helper = [(AWEUIOrchestrationHomeComponent *)self tabHelper];
    if (!helper) return;
    if (!gDKProfileTabComponents) gDKProfileTabComponents = [NSHashTable weakObjectsHashTable];
    [gDKProfileTabComponents addObject:(AWEUIOrchestrationHomeComponent *)self];
}

%end
%end

%ctor {
    %init;
    for (NSString *clsName in @[ @"AWEUIOrchestrationDetailComponent", @"AWEUserDetailTabComponent", @"AWEProfileTabListComponent" ]) {
        Class cls = NSClassFromString(clsName);
        if (cls && [cls instancesRespondToSelector:@selector(tabHelper)]
            && [cls instancesRespondToSelector:@selector(viewDidAppear)]) {
            %init(DKProfileDetailTabComponentHooks, DKAuthorTabComponent = cls);
            break;
        }
    }
}
