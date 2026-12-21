// 仅在测试版调试工具开启时观察 TT 将 HTTP 响应附到结果对象的时刻。
// 不替换请求、回调或返回对象。导出只含允许的状态字段，不保存响应体或 URL。
#import "DKCommentResponseProbe.h"
#if DK_ENABLE_DIAGNOSTICS
#import "DKMediaSaveRuntime.h"
#import "DKMediaResolver.h"
#import "DKKeys.h"
#import <objc/runtime.h>
#import <stdatomic.h>

static atomic_bool sEnabled;
static NSMutableArray<NSDictionary *> *sBatches;
static NSUInteger sNumber, sHooks;
static const NSUInteger kBatchLimit = 8, kRowLimit = 50;

static NSString *DKFieldState(id value) {
    if (!value) return @"missing";
    if (value == NSNull.null) return @"null";
    if ([value isKindOfClass:NSString.class])
        return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ? @"string" : @"empty_string";
    if ([value isKindOfClass:NSNumber.class]) return @"number";
    if ([value isKindOfClass:NSDictionary.class]) return [value count] ? @"dictionary" : @"empty_dictionary";
    if ([value isKindOfClass:NSArray.class]) return [value count] ? @"array" : @"empty_array";
    return @"other";
}

NSDictionary *DKCommentFieldStates(NSDictionary *values) {
    if (!atomic_load(&sEnabled)) return nil;
    NSMutableDictionary *states = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"ip_label", @"ip_attribution", @"ip_location", @"ip_province",
                            @"ip_city", @"ip_city_code", @"city_code", @"city", @"region"]) {
        id value = values[key];
        states[key] = DKFieldState(value);
        if ([value isKindOfClass:NSDictionary.class]) {
            for (NSString *sub in @[@"label", @"text", @"province", @"province_name", @"city", @"city_name", @"city_code", @"cityCode"])
                states[[NSString stringWithFormat:@"%@.%@", key, sub]] = DKFieldState(value[sub]);
        }
    }
    return [states copy];
}

static void DKProbeRows(NSArray *comments, BOOL reply, NSMutableArray *rows, NSMutableDictionary *lookup) {
    for (id entry in comments) {
        if (rows.count >= kRowLimit) break;
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *row = entry;
        NSNumber *index = @(rows.count);
        [rows addObject:@{@"index":index, @"reply":@(reply), @"fields":DKCommentFieldStates(row) ?: @{}}];
        id cid = row[@"cid"];
        if ([cid isKindOfClass:NSNumber.class]) cid = [cid stringValue];
        if ([cid isKindOfClass:NSString.class] && [cid length]) lookup[[cid copy]] = index;
        if (!reply && [row[@"reply_comment"] isKindOfClass:NSArray.class])
            DKProbeRows(row[@"reply_comment"], YES, rows, lookup);
    }
}

static void DKObserveCommentResponse(id body, id response) {
    if (!response || !atomic_load(&sEnabled)) return;
    NSURL *url = [response respondsToSelector:@selector(URL)] ? [response URL] : nil;
    NSString *path = [url isKindOfClass:NSURL.class] ? url.path : nil;
    BOOL list = [path containsString:@"/comment/list"];
    NSDictionary *json = [body isKindOfClass:NSDictionary.class] ? body : nil;
    // 部分 TT 回调只给出已解码字典，没有 URL。仅匹配评论分页结构。
    if (!list && (path.length || ![json[@"comments"] isKindOfClass:NSArray.class] ||
                  !json[@"status_code"] || !json[@"has_more"])) return;
    NSString *bodyType = [body isKindOfClass:NSData.class] ? @"data" : DKFieldState(body);
    if (list && [body isKindOfClass:NSString.class] && [body length] < 4 * 1024 * 1024)
        body = [body dataUsingEncoding:NSUTF8StringEncoding];
    if ([body isKindOfClass:NSData.class] && [body length] <= 4 * 1024 * 1024) {
        id decoded = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        if ([decoded isKindOfClass:NSDictionary.class]) json = decoded;
    }
    NSDictionary *payload = [json[@"data"] isKindOfClass:NSDictionary.class] && !json[@"comments"] ? json[@"data"] : json;
    NSArray *comments = [payload[@"comments"] isKindOfClass:NSArray.class] ? payload[@"comments"] : nil;
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableDictionary *lookup = [NSMutableDictionary dictionary];
    if (!comments && [payload[@"replies"] isKindOfClass:NSArray.class]) comments = payload[@"replies"];
    if (!comments && list && [body isKindOfClass:NSArray.class]) comments = body;
    DKProbeRows(comments, [path containsString:@"reply"], rows, lookup);
    id http = [response respondsToSelector:@selector(statusCode)] ? DKMediaValue(response, @"statusCode") : nil;
    id status = json[@"status_code"];
    NSString *kind = !list ? @"comment_shape" : [path containsString:@"reply"] ? @"replies" : @"list";
    @synchronized (sBatches) {
        if (!atomic_load(&sEnabled)) return;
        NSDictionary *report = @{
            @"batch": @(++sNumber), @"uptime": @(NSProcessInfo.processInfo.systemUptime),
            @"kind": kind, @"http_status": [http isKindOfClass:NSNumber.class] ? @([http integerValue]) : NSNull.null,
            @"status_code": [status isKindOfClass:NSNumber.class] ? @([status integerValue]) : NSNull.null,
            @"body_type": bodyType, @"decoded": @(json != nil || comments != nil), @"comments_array": @(comments != nil),
            @"count": @(comments.count), @"truncated": @(comments.count > kRowLimit || rows.count == kRowLimit), @"rows": [rows copy]
        };
        if (sBatches.count == kBatchLimit) [sBatches removeObjectAtIndex:0];
        [sBatches addObject:@{@"report": report, @"lookup": lookup}];
    }
}

void DKCommentProbeSetEnabled(BOOL enabled) {
    if (enabled) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            sBatches = [NSMutableArray array];
            // 两个方法均来自 41.6 的 NSObject 扩展。只接入一致的 void(id) 签名。
            for (NSString *name in @[@"setTt_httpResponse:", @"setIesll_tt_httpResponse:"]) {
                SEL sel = NSSelectorFromString(name);
                if (!DKMediaMethod(NSObject.class, sel, "v@")) continue;
                Method method = class_getInstanceMethod(NSObject.class, sel);
                void (*original)(id, SEL, id) = (void (*)(id, SEL, id))method_getImplementation(method);
                method_setImplementation(method, imp_implementationWithBlock(^(id object, id response) {
                    original(object, sel, response);
                    DKObserveCommentResponse(object, response);
                }));
                ++sHooks;
            }
        });
    }
    atomic_store(&sEnabled, enabled);
    if (!enabled) @synchronized (sBatches) { [sBatches removeAllObjects]; }
}

NSDictionary *DKCommentProbeSnapshot(UIWindow *window) {
    NSArray *batches;
    @synchronized (sBatches) { batches = [sBatches copy]; }
    NSMutableArray *reports = [NSMutableArray array];
    NSMutableDictionary *rows = [NSMutableDictionary dictionary];
    for (NSDictionary *batch in batches) {
        NSDictionary *report = batch[@"report"];
        [reports addObject:report];
        [batch[@"lookup"] enumerateKeysAndObjectsUsingBlock:^(id key, id index, BOOL *stop) {
            rows[key] = @{@"batch": report[@"batch"], @"index": index};
        }];
    }
    return @{@"schema": @"dye.comment-response.v2", @"version": DK_VERSION,
             @"enabled": @(atomic_load(&sEnabled)), @"response_hooks": @(sHooks),
             @"captured_uptime": @(NSProcessInfo.processInfo.systemUptime),
             @"response_observed": @(reports.count > 0), @"responses": reports,
             @"visible_rows": DKCommentVisibleRowDiagnostics(window, rows)};
}
#endif
