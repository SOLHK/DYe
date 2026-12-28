// 私有 getter 与 Hook 的 ABI 校验。
#import "DKContentFilter.h"
#import <objc/message.h>
#import <stdlib.h>
#import <string.h>

static const char *DKFilterUnqualified(const char *type) {
    while (*type && strchr("rnNoORV", *type)) type++;
    return type;
}

static BOOL DKFilterTypeMatches(const char *actual, const char *expected) {
    actual = DKFilterUnqualified(actual);
    // 对象可带类名或 block 编码；显式指针仍须匹配整个指针类型。
    return !strcmp(expected, "@") ? *actual == '@' : !strcmp(actual, expected);
}

BOOL DKFilterMethod(Class cls, SEL selector, const char *returnType, NSArray<NSString *> *arguments) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : NULL;
    if (!method) return NO;
    NSMethodSignature *signature = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    if (signature.numberOfArguments != arguments.count + 2
        || !DKFilterTypeMatches(signature.methodReturnType, returnType)) return NO;
    for (NSUInteger i = 0; i < arguments.count; i++) {
        if (!DKFilterTypeMatches([signature getArgumentTypeAtIndex:i + 2], arguments[i].UTF8String)) return NO;
    }
    return YES;
}

BOOL DKFilterOwnMethod(Class cls, SEL selector) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) { found = YES; break; }
    }
    free(methods);
    return found;
}

// 高频 getter 只需校验隐含参数个数与返回类型。直接读当前方法，不缓存可被替换的 IMP。
static char DKFilterGetterType(id object, SEL selector) {
    Method method = object ? class_getInstanceMethod(object_getClass(object), selector) : NULL;
    if (!method || method_getNumberOfArguments(method) != 2) return 0;
    return *DKFilterUnqualified(method_getTypeEncoding(method));
}

id DKFilterObject(id object, SEL selector) {
    if (DKFilterGetterType(object, selector) != '@') return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(object, selector); }
    @catch (__unused NSException *exception) { return nil; }
}

BOOL DKFilterBool(id object, SEL selector) {
    char type = DKFilterGetterType(object, selector);
    if (type != 'B' && type != 'c') return NO;
    @try {
        if (type == 'c') return ((signed char (*)(id, SEL))objc_msgSend)(object, selector) != 0;
        return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    }
    @catch (__unused NSException *exception) { return NO; }
}

BOOL DKFilterIsClass(id object, NSString *className) {
    Class cls = NSClassFromString(className);
    return object && cls && [object isKindOfClass:cls];
}
