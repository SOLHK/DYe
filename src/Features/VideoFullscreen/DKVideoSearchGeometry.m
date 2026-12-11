#import "DKVideoFeedTable.h"
#import "DKContentFilter.h"
#import "DouyinHeaders.h"
#import <objc/runtime.h>
#include <string.h>

static BOOL DKVideoIsSearchController(UIViewController *controller) {
    for (Class cls = object_getClass(controller); cls && cls != UIViewController.class;
         cls = class_getSuperclass(cls)) {
        const char *name = class_getName(cls);
        if (strncmp(name, "AWESearch", 9) == 0
            || strcmp(name, "AWEGeneralSearchCachalotViewController") == 0) return YES;
    }
    return NO;
}

static BOOL DKVideoHasSearchOrigin(UIViewController *controller) {
    if (![controller isKindOfClass:NSClassFromString(@"AWEPlayInteractionViewController")]
        && ![controller isKindOfClass:NSClassFromString(@"AWEFeedTableViewController")]
        && ![controller isKindOfClass:NSClassFromString(@"AWEAwemeDetailTableViewController")]) return NO;
    id refer = DKFilterObject(controller, @selector(referString));
    return [refer isKindOfClass:NSString.class]
        && ([refer isEqualToString:@"general_search"] || [refer hasPrefix:@"search_"]);
}

BOOL DKVideoUsesNativeSearchGeometry(UIView *view, UIViewController *owner) {
    if (!NSThread.isMainThread) return NO;
    if (!owner) {
        for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
            if ([responder isKindOfClass:UIViewController.class]) {
                owner = (UIViewController *)responder;
                break;
            }
        }
    }

    // The search result opens a separate feed controller. Its own class can
    // look identical to a profile detail, so also check the route that opened it.
    for (UIViewController *controller = owner; controller; controller = controller.parentViewController) {
        if (DKVideoIsSearchController(controller) || DKVideoHasSearchOrigin(controller)
            || DKVideoIsSearchController(controller.presentingViewController)) return YES;
        UIViewController *parent = controller.parentViewController;
        if (![parent isKindOfClass:UINavigationController.class]) continue;
        NSArray<UIViewController *> *stack = ((UINavigationController *)parent).viewControllers;
        NSUInteger index = [stack indexOfObjectIdenticalTo:controller];
        if (index != NSNotFound && index > 0 && DKVideoIsSearchController(stack[index - 1])) return YES;
    }
    return NO;
}
