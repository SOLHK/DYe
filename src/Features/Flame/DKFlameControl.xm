#import "DKFlameRuntime.h"
#import "DKMediaSaveRuntime.h"
#import <objc/runtime.h>

// A Shortcuts “Open URLs” control works with the existing signed app and
// does not require a new widget extension. Only consume the DYe route.
static NSSet *DKRemainingContexts(NSSet<UIOpenURLContext *> *contexts) {
    NSMutableSet *remaining = nil;
    for (UIOpenURLContext *context in contexts) {
        if (![DKFlameRuntime.shared handleControlURL:context.URL]) continue;
        if (!remaining) remaining = [contexts mutableCopy];
        [remaining removeObject:context];
    }
    return remaining ?: contexts;
}

static void DKInstallControlHandler(Class cls, BOOL scene) {
    static char appKey, sceneKey;
    void *key = scene ? &sceneKey : &appKey;
    SEL sel = scene ? @selector(scene:openURLContexts:) : @selector(application:openURL:options:);
    if (!cls || objc_getAssociatedObject(cls, key) || !DKMediaMethod(cls, sel, scene ? "v@@" : "B@@@")) return;
    Method method = class_getInstanceMethod(cls, sel);
    IMP original = method_getImplementation(method);
    IMP handler;
    if (scene) {
        handler = imp_implementationWithBlock(^(id delegate, UIScene *source, NSSet *contexts) {
            NSSet *forward = DKRemainingContexts(contexts);
            if (forward.count || forward == contexts)
                ((void (*)(id, SEL, id, id))original)(delegate, sel, source, forward);
        });
    } else {
        handler = imp_implementationWithBlock(^BOOL(id delegate, UIApplication *app, NSURL *url, NSDictionary *options) {
            if ([DKFlameRuntime.shared handleControlURL:url]) return YES;
            return ((BOOL (*)(id, SEL, id, id, id))original)(delegate, sel, app, url, options);
        });
    }
    // Replace only on the concrete delegate, never on a shared superclass.
    class_replaceMethod(cls, sel, handler, method_getTypeEncoding(method));
    objc_setAssociatedObject(cls, key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%hook UIScene
- (instancetype)initWithSession:(UISceneSession *)session connectionOptions:(UISceneConnectionOptions *)options {
    id scene = %orig;
    if (scene && options.URLContexts.count) DKRemainingContexts(options.URLContexts);
    return scene;
}
%end

%ctor {
    %init(_ungrouped);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) {
            DKInstallControlHandler([UIApplication.sharedApplication.delegate class], NO);
            NSURL *url = note.userInfo[UIApplicationLaunchOptionsURLKey];
            if (url) [DKFlameRuntime.shared handleControlURL:url];
        }];
    [center addObserverForName:UISceneDidActivateNotification object:nil queue:NSOperationQueue.mainQueue
        usingBlock:^(NSNotification *note) {
            UIScene *scene = note.object;
            DKInstallControlHandler([scene.delegate class], YES);
        }];
}
