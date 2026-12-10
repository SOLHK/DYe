#import <Foundation/Foundation.h>
#import "DKOriginalVideoInternal.h"
#include <stdio.h>

extern NSData *DKOriginalHTTPBody(NSData *, NSInteger *, NSString **);
BOOL DKVideoQualityWifiOnlyEnabled(void) { return NO; }

static NSUInteger checks;
static void expect(BOOL condition, NSString *message) {
    checks++;
    if (!condition) @throw [NSException exceptionWithName:@"TransportRegression" reason:message userInfo:nil];
}
static NSData *utf8(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSData *response(NSString *status, NSString *headers, NSData *body) {
    NSMutableData *wire = [utf8([NSString stringWithFormat:@"%@\r\n%@\r\n\r\n", status, headers]) mutableCopy];
    [wire appendData:body]; return wire;
}
static void rejects(NSData *wire, NSString *reason) {
    NSInteger status = -1; NSString *error = @"stale";
    NSData *body = DKOriginalHTTPBody(wire, &status, &error);
    expect(body == nil && error.length > 0 && ![error isEqual:@"stale"], reason);
}
static void testValidFrames(void) {
    NSData *body = utf8(@"{\"code\":200,\"msg\":\"解析成功\"}");
    NSString *headers = [NSString stringWithFormat:@"Content-Type: application/json; charset=utf-8\r\nContent-Length: %lu", (unsigned long)body.length];
    NSInteger status = -1; NSString *reason = @"stale";
    expect([DKOriginalHTTPBody(response(@"HTTP/1.1 200 OK", headers, body), &status, &reason) isEqual:body] && status == 200 && reason == nil, @"Content-Length is byte count, including UTF8");
    expect([DKOriginalHTTPBody(response(@"HTTP/1.0 200 OK", @"content-type: Application/JSON\r\nConnection: close", body), &status, &reason) isEqual:body], @"complete EOF-delimited response supported");
    for (NSNumber *code in @[@400, @502]) {
        expect([DKOriginalHTTPBody(response([NSString stringWithFormat:@"HTTP/1.1 %@ Error", code], headers, body), &status, &reason) isEqual:body] && status == code.integerValue, @"error HTTP statuses survive to protocol fallback classification");
    }
    NSMutableData *chunks = [NSMutableData data];
    for (NSUInteger i = 0; i < body.length;) {
        NSUInteger count = MIN((NSUInteger)3, body.length - i);
        [chunks appendData:utf8([NSString stringWithFormat:@"%lx\r\n", (unsigned long)count])];
        [chunks appendData:[body subdataWithRange:NSMakeRange(i, count)]];
        [chunks appendData:utf8(@"\r\n")]; i += count;
    }
    [chunks appendData:utf8(@"0\r\n\r\n")];
    expect([DKOriginalHTTPBody(response(@"HTTP/1.1 200 OK", @"Content-Type: application/json\r\nTransfer-Encoding: chunked", chunks), &status, &reason) isEqual:body], @"multiple chunks preserve split UTF8 byte sequences");
    expect(DKOriginalHTTPBody(response(@"HTTP/1.1 200 OK", @"Content-Type: application/json\r\nContent-Length: 0", [NSData data]), &status, &reason).length == 0 && reason == nil, @"empty valid frame remains distinct from invalid HTTP");
}
static void testInvalidFrames(void) {
    NSData *body = utf8(@"{}");
    for (NSString *status in @[@"HTTP/1.1 200junk OK", @"HTTP/1.9 200 OK", @"HTTP/1.1 20 OK", @"HTTP/1.1 100 Continue", @"HTTP/1.1 600 Nope", @"HTTP/1.1 200 OK\nInjected: x"]) {
        rejects(response(status, @"Content-Type: application/json", body), @"strict status grammar");
    }
    NSArray *badHeaders = @[
        @"Content-Type: application/jsonp",
        @"Content-Type: text/html",
        @"Content-Type: application/json\r\nContent-Encoding: gzip",
        @"Content-Type: application/json\r\nContent-Encoding: gzip\r\nContent-Encoding: identity",
        @"Content-Type: application/json\r\nContent-Length: 2\r\ncontent-length: 2",
        @"Content-Type: application/json\r\nContent-Length: 2\r\nTransfer-Encoding: chunked",
        @"Content-Type: application/json\r\nContent-Length: 1",
        @"Content-Type: application/json\r\nContent-Length: 3",
        @"Content-Type: application/json\r\nContent-Length: 9999999999999999999999999999999999999",
        @"Content-Type: application/json\r\nContent-Length: -2",
        @"Content-Type: application/json\r\nContent-Length: +2",
        @"Content-Type: application/json\r\nContent-Length:",
        @"Content-Type: application/json\r\nContent-Length : 2",
        @"Content-Type: application/json\r\nTransfer-Encoding:",
        @"Content-Type: application/json\r\nTransfer-Encoding: gzip, chunked",
        @"Content-Type: application/json\r\n bad-folded-header",
        @"Content-Type: application/json\r\nX-Test: ok\nInjected: yes",
        @"Content-Type: application/json\r\n: no-name",
    ];
    for (NSString *headers in badHeaders) rejects(response(@"HTTP/1.1 200 OK", headers, body), @"ambiguous/truncated/unsupported headers rejected");
    for (NSNumber *code in @[@301, @302, @307, @308]) {
        rejects(response([NSString stringWithFormat:@"HTTP/1.1 %@ Redirect", code], @"Location: https://example.invalid/\r\nContent-Type: application/json", body), @"API redirects are never followed");
    }
    NSArray *badChunks = @[
        @"2\r\n{}\r\n", @"2\r\n{\r\n0\r\n\r\n", @"2\r\n{}xx0\r\n\r\n",
        @"2;x=1\r\n{}\r\n0\r\n\r\n", @"2\r\n{}\r\n0\r\nTrailer: x\r\n\r\n",
        @"FFFFFFFFFFFFFFFF\r\n", @"+2\r\n{}\r\n0\r\n\r\n", @"2\n{}\n0\n\n",
        @"2\r\n{}\r\n0\r\n\r\nextra", @"0\r\n", @"\r\n",
    ];
    for (NSString *chunks in badChunks) rejects(response(@"HTTP/1.1 200 OK", @"Content-Type: application/json\r\nTransfer-Encoding: chunked", utf8(chunks)), @"invalid/truncated/extended chunking rejected");
    rejects([NSData data], @"empty wire rejected");
    rejects([NSMutableData dataWithLength:1024 * 1024 + 1], @"total response limit enforced");
    NSString *largeHeader = [@"X-Big: " stringByAppendingString:[@"a" stringByPaddingToLength:17000 withString:@"a" startingAtIndex:0]];
    rejects(response(@"HTTP/1.1 200 OK", largeHeader, body), @"header size limit enforced");
}
static void testRequestGuardAndCancellation(void) {
    for (NSString *URL in @[@"https://127.0.0.1/private", @"https://www.douyin.com/video/7533111941145840931?token=fixture", @"https://v.douyin.com/unknown/"]) {
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block BOOL rejected = NO;
        DKOriginalFetchPublicLink(URL, ^(NSData *body, NSInteger status, NSString *reason) {
            rejected = body == nil && status == 0 && [reason isEqual:@"invalid_public_share_url"];
            dispatch_semaphore_signal(done);
        });
        expect(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0 && rejected, @"noncanonical or private URL rejected before opening a connection");
    }
    DKOriginalVideoRequest *token = [DKOriginalVideoRequest new];
    __block NSUInteger cancellations = 0;
    [token setCancellationHandler:^{ cancellations++; }];
    dispatch_apply(64, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t index) { (void)index; [token cancel]; });
    expect(cancellations == 1 && token.isCancelled, @"concurrent cancellation handler executes once");
    __block BOOL late = NO;
    [token setCancellationHandler:^{ late = YES; }];
    expect(late, @"late-bound underlying work is immediately cancelled");

    NSString *canonical = @"https://www.douyin.com/video/7533111941145840931";
    NSString *originReq = DKOriginalBuildRequestURLString(canonical, @"origin");
    expect([originReq isEqualToString:@"https://parse.lxin.us.ci/?url=https%3A%2F%2Fwww.douyin.com%2Fvideo%2F7533111941145840931&quality=origin"],
           @"origin quality builds exact https://parse.lxin.us.ci/?url=...&quality=origin endpoint");
    NSString *defaultReq = DKOriginalBuildRequestURLString(canonical, nil);
    expect([defaultReq isEqualToString:@"https://parse.lxin.us.ci/?url=https%3A%2F%2Fwww.douyin.com%2Fvideo%2F7533111941145840931"],
           @"nil quality omits quality param for default regular tier");
    for (NSString *tier in @[@"1080p", @"720p", @"540p", @"480p"]) {
        NSString *tierReq = DKOriginalBuildRequestURLString(canonical, tier);
        expect([tierReq hasSuffix:[@"&quality=" stringByAppendingString:tier]], @"explicit quality tier appended");
    }
    expect(DKOriginalBuildRequestURLString(canonical, @"invalid") == nil, @"invalid quality rejected before transport");
    expect(DKOriginalBuildRequestURLString(@"https://www.douyin.com/note/7533111941145840931", @"origin") != nil,
           @"gallery/LivePhoto note URL builds valid parse.lxin.us.ci request");
}
int main(void) {
    @autoreleasepool {
        @try { testValidFrames(); testInvalidFrames(); testRequestGuardAndCancellation(); printf("PASS original-video transport: %lu assertions\n", (unsigned long)checks); return 0; }
        @catch (NSException *exception) { fprintf(stderr, "FAIL original-video transport: %s\n", exception.reason.UTF8String); return 1; }
    }
}
