#import "DKVideoFeedTable.h"
#import "DKContentFilter.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>
#include <string.h>

@interface DKVideoSearchWeakOwner : NSObject
@property (nonatomic, weak) UIViewController *owner;
@end

@implementation DKVideoSearchWeakOwner
@end

@interface DKVideoSearchGeometryCache : NSObject
@property (nonatomic, weak) UIViewController *parentVC;
@property (nonatomic, weak) UIViewController *presentingVC;
@property (nonatomic, weak) UIViewController *prevNavVC;
@property (nonatomic, copy) NSString *referString;
@property (nonatomic, assign) BOOL isSearch;
@end

@implementation DKVideoSearchGeometryCache
@end

static char kDKVideoSearchGeoCacheKey;
static char kDKVideoSearchOwnerCacheKey;

static BOOL DKVideoIsSearchController(UIViewController *controller) {
    if (!controller) return NO;
    for (Class cls = object_getClass(controller); cls && cls != UIViewController.class;
         cls = class_getSuperclass(cls)) {
        const char *name = class_getName(cls);
        if (strncmp(name, "AWESearch", 9) == 0
            || strcmp(name, "AWEGeneralSearchCachalotViewController") == 0) return YES;
    }
    return NO;
}

static BOOL DKVideoControllerSupportsSearchOrigin(UIViewController *controller) {
    static Class interactionCls = Nil;
    static Class feedCls = Nil;
    static Class detailCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
        feedCls = NSClassFromString(@"AWEFeedTableViewController");
        detailCls = NSClassFromString(@"AWEAwemeDetailTableViewController");
    });
    return (interactionCls && [controller isKindOfClass:interactionCls])
        || (feedCls && [controller isKindOfClass:feedCls])
        || (detailCls && [controller isKindOfClass:detailCls]);
}

static NSString *DKVideoControllerReferString(UIViewController *controller) {
    if (!DKVideoControllerSupportsSearchOrigin(controller)) return nil;
    id refer = DKFilterObject(controller, @selector(referString));
    return [refer isKindOfClass:NSString.class] ? (NSString *)refer : nil;
}

static BOOL DKVideoReferStringIsSearch(NSString *refer) {
    return refer.length > 0
        && ([refer isEqualToString:@"general_search"] || [refer hasPrefix:@"search_"]);
}

static UIViewController *DKVideoPrevNavController(UIViewController *controller) {
    UIViewController *parent = controller.parentViewController;
    if (![parent isKindOfClass:UINavigationController.class]) return nil;
    NSArray<UIViewController *> *stack = ((UINavigationController *)parent).viewControllers;
    NSUInteger index = [stack indexOfObjectIdenticalTo:controller];
    return (index != NSNotFound && index > 0) ? stack[index - 1] : nil;
}

BOOL DKVideoUsesNativeSearchGeometry(UIView *view, UIViewController *owner) {
    if (!NSThread.isMainThread) return NO;
    if (!owner && view) {
        DKVideoSearchWeakOwner *ref = objc_getAssociatedObject(view, &kDKVideoSearchOwnerCacheKey);
        UIViewController *cachedOwner = ref.owner;
        if (cachedOwner && cachedOwner.isViewLoaded && [view isDescendantOfView:cachedOwner.view]) {
            owner = cachedOwner;
        } else {
            for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
                if ([responder isKindOfClass:UIViewController.class]) {
                    owner = (UIViewController *)responder;
                    if (!ref) {
                        ref = [DKVideoSearchWeakOwner new];
                        objc_setAssociatedObject(view, &kDKVideoSearchOwnerCacheKey, ref, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    ref.owner = owner;
                    break;
                }
            }
        }
    }
    if (!owner) return NO;

    UIViewController *parent = owner.parentViewController;
    UIViewController *presenting = owner.presentingViewController;
    UIViewController *prevNav = DKVideoPrevNavController(owner);
    NSString *refer = DKVideoControllerReferString(owner);

    // Fast O(1) cache hit when controller hierarchy & referString have not changed.
    DKVideoSearchGeometryCache *cache = objc_getAssociatedObject(owner, &kDKVideoSearchGeoCacheKey);
    if (cache
        && cache.parentVC == parent
        && cache.presentingVC == presenting
        && cache.prevNavVC == prevNav
        && (cache.referString == refer || [cache.referString isEqualToString:refer])) {
        return cache.isSearch;
    }

    // The search result opens a separate feed controller. Its own class can
    // look identical to a profile detail, so also check the route that opened it.
    BOOL isSearch = NO;
    for (UIViewController *controller = owner; controller; controller = controller.parentViewController) {
        NSString *ctrlRefer = (controller == owner) ? refer : DKVideoControllerReferString(controller);
        if (DKVideoIsSearchController(controller)
            || DKVideoReferStringIsSearch(ctrlRefer)
            || DKVideoIsSearchController(controller.presentingViewController)) {
            isSearch = YES;
            break;
        }
        UIViewController *pNav = (controller == owner) ? prevNav : DKVideoPrevNavController(controller);
        if (pNav && DKVideoIsSearchController(pNav)) {
            isSearch = YES;
            break;
        }
    }

    if (parent || presenting || refer.length > 0) {
        if (!cache) {
            cache = [DKVideoSearchGeometryCache new];
            objc_setAssociatedObject(owner, &kDKVideoSearchGeoCacheKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        cache.parentVC = parent;
        cache.presentingVC = presenting;
        cache.prevNavVC = prevNav;
        cache.referString = refer;
        cache.isSearch = isSearch;
    }
    return isSearch;
}
