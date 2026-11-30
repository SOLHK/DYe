#import "DKOriginalVideoInternal.h"
#import "DKVideoQualityRuntime.h"
#import <Network/Network.h>

// Central configuration. The HTTP exception is implemented by a dedicated fixed
// origin Network.framework connection, not by changing the injected app's ATS.
static NSString *const DKOriginalAPIHost = @"111.231.72.74";
static NSString *const DKOriginalAPIPath = @"/douyin-api/public/";
static NSString *const DKOriginalAPIKey = @"AwemeX_";
static const NSUInteger DKOriginalResponseLimit = 1024 * 1024;

// Strict bounded HTTP framing; never follows redirects or accepts compressed bodies.
NSData *DKOriginalHTTPBody(NSData *wire, NSInteger *status, NSString **reason) {
    if (status) *status = 0;
    if (reason) *reason = nil;
    if (![wire isKindOfClass:NSData.class] || !wire.length || wire.length > DKOriginalResponseLimit) {
        if (reason) *reason = @"invalid_http_envelope"; return nil;
    }
    NSData *delimiter = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange split = [wire rangeOfData:delimiter options:0 range:NSMakeRange(0, MIN(wire.length, 16384))];
    if (split.location == NSNotFound || wire.length > DKOriginalResponseLimit) { if (reason) *reason = @"invalid_http_envelope"; return nil; }
    NSString *header = [[NSString alloc] initWithData:[wire subdataWithRange:NSMakeRange(0, split.location)] encoding:NSASCIIStringEncoding];
    if (!header.length) { if (reason) *reason = @"invalid_http_header"; return nil; }
    NSArray<NSString *> *lines = [header componentsSeparatedByString:@"\r\n"];
    if ([lines.firstObject rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
        if (reason) *reason = @"invalid_http_status"; return nil;
    }
    NSArray *first = [lines.firstObject componentsSeparatedByString:@" "];
    if (first.count < 2 || ![@[@"HTTP/1.0", @"HTTP/1.1"] containsObject:first[0]] || [first[1] length] != 3 ||
        [first[1] rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location != NSNotFound) {
        if (reason) *reason = @"invalid_http_status"; return nil;
    }
    NSInteger code = [first[1] integerValue];
    if (code < 200 || code > 599) { if (reason) *reason = @"invalid_http_status"; return nil; }
    if (status) *status = code;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (NSString *line in [lines subarrayWithRange:NSMakeRange(1, lines.count - 1)]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) { if (reason) *reason = @"invalid_http_header"; return nil; }
        NSString *key = [[line substringToIndex:colon.location] lowercaseString];
        NSCharacterSet *nonToken = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789!#$%&'*+-.^_`|~"].invertedSet;
        if (!key.length || [key rangeOfCharacterFromSet:nonToken].location != NSNotFound) {
            if (reason) *reason = @"invalid_http_header"; return nil;
        }
        NSString *value = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSMutableCharacterSet *forbidden = [NSCharacterSet.controlCharacterSet mutableCopy];
        [forbidden removeCharactersInString:@"\t"];
        if ([value rangeOfCharacterFromSet:forbidden].location != NSNotFound) {
            if (reason) *reason = @"invalid_http_header"; return nil;
        }
        if (headers[key] && ([@[@"content-length", @"transfer-encoding", @"content-type", @"content-encoding", @"connection"] containsObject:key])) {
            if (reason) *reason = @"ambiguous_http_framing"; return nil;
        }
        headers[key] = value;
    }
    if (code >= 300 && code < 400) { if (reason) *reason = @"api_redirect_rejected"; return nil; }
    NSString *type = [[[headers[@"content-type"] lowercaseString] componentsSeparatedByString:@";"] firstObject];
    type = [type stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (![type isEqualToString:@"application/json"]) { if (reason) *reason = @"api_non_json"; return nil; }
    NSString *encoding = [headers[@"content-encoding"] lowercaseString];
    if (encoding.length && ![encoding isEqualToString:@"identity"]) { if (reason) *reason = @"unsupported_http_encoding"; return nil; }
    NSUInteger start = split.location + 4;
    NSData *body = [wire subdataWithRange:NSMakeRange(start, wire.length - start)];
    NSString *transfer = [headers[@"transfer-encoding"] lowercaseString];
    NSString *length = headers[@"content-length"];
    if (transfer != nil && length != nil) { if (reason) *reason = @"ambiguous_http_framing"; return nil; }
    if (transfer == nil) {
        if (length != nil) {
            NSCharacterSet *nonDigits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet;
            if (!length.length || length.length > 10 || [length rangeOfCharacterFromSet:nonDigits].location != NSNotFound ||
                length.longLongValue > (long long)DKOriginalResponseLimit || length.longLongValue != (long long)body.length) {
                if (reason) *reason = @"truncated_http_body"; return nil;
            }
        }
        return body;
    }
    if (![transfer isEqualToString:@"chunked"]) { if (reason) *reason = @"unsupported_http_framing"; return nil; }
    NSData *crlf = [@"\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSMutableData *decoded = [NSMutableData data];
    NSUInteger offset = 0;
    while (offset < body.length) {
        NSRange line = [body rangeOfData:crlf options:0 range:NSMakeRange(offset, body.length - offset)];
        if (line.location == NSNotFound || line.location - offset > 64) break;
        NSString *sizeText = [[NSString alloc] initWithData:[body subdataWithRange:NSMakeRange(offset, line.location - offset)] encoding:NSASCIIStringEncoding];
        // No extensions are needed for this API. Rejecting them keeps parsing unambiguous.
        if (!sizeText.length || [sizeText rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet].location != NSNotFound) break;
        unsigned long long chunk = 0;
        NSScanner *scanner = [NSScanner scannerWithString:sizeText];
        if (![scanner scanHexLongLong:&chunk] || !scanner.isAtEnd || chunk > DKOriginalResponseLimit) break;
        offset = line.location + 2;
        if (chunk == 0) {
            if (offset + 2 == body.length && [[body subdataWithRange:NSMakeRange(offset, 2)] isEqualToData:crlf]) return decoded;
            break; // no trailers permitted
        }
        if (offset + chunk + 2 > body.length || decoded.length + chunk > DKOriginalResponseLimit) break;
        [decoded appendData:[body subdataWithRange:NSMakeRange(offset, (NSUInteger)chunk)]];
        offset += (NSUInteger)chunk;
        if (![[body subdataWithRange:NSMakeRange(offset, 2)] isEqualToData:crlf]) break;
        offset += 2;
    }
    if (reason) *reason = @"invalid_chunked_body";
    return nil;
}

@interface DKOriginalHTTPConnection : NSObject
@property (nonatomic, strong) nw_connection_t connection;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, strong) DKOriginalVideoRequest *token;
@property (nonatomic, copy) void (^completion)(NSData *, NSInteger, NSString *);
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL sent;
@end
@implementation DKOriginalHTTPConnection
- (void)finish:(NSString *)reason {
    if (self.finished) return;
    self.finished = YES;
    nw_connection_cancel(self.connection);
    [self.token setCancellationHandler:^{}];
    NSInteger status = 0;
    NSData *body = reason ? nil : DKOriginalHTTPBody(self.buffer, &status, &reason);
    if (![self.token isCancelled]) self.completion(body, status, reason);
    self.completion = nil;
    self.connection = nil;
}
- (void)receive {
    if (self.finished) return;
    nw_connection_receive(self.connection, 1, 32768, ^(dispatch_data_t content, nw_content_context_t context, bool complete, nw_error_t error) {
        (void)context;
        if (self.finished) return;
        if (content) {
            if (self.buffer.length + dispatch_data_get_size(content) > DKOriginalResponseLimit) { [self finish:@"api_response_too_large"]; return; }
            dispatch_data_apply(content, ^bool(dispatch_data_t region, size_t offset, const void *bytes, size_t size) {
                (void)region; (void)offset; [self.buffer appendBytes:bytes length:size]; return true;
            });
        }
        if (error) { [self finish:@"api_network_error"]; return; }
        if (complete) { [self finish:nil]; return; }
        [self receive];
    });
}
@end

DKOriginalVideoRequest *DKOriginalFetchPublicLink(NSString *shareURL, void (^completion)(NSData *, NSInteger, NSString *)) {
    DKOriginalVideoRequest *token = [DKOriginalVideoRequest new];
    DKOriginalHTTPConnection *client = [DKOriginalHTTPConnection new];
    client.queue = dispatch_queue_create("com.dye.original.http", DISPATCH_QUEUE_SERIAL);
    client.buffer = [NSMutableData data]; client.token = token; client.completion = completion;
    // Defence in depth: callers cannot use this transport to upload arbitrary
    // strings or tracking parameters to the otherwise fixed server.
    NSString *workID = [shareURL isKindOfClass:NSString.class] ? [NSURL URLWithString:shareURL].lastPathComponent : nil;
    NSString *canonical = DKOriginalCanonicalShareURL(shareURL, workID);
    if (!canonical || ![canonical isEqualToString:shareURL]) {
        dispatch_async(client.queue, ^{ if (!token.isCancelled) completion(nil, 0, @"invalid_public_share_url"); });
        return token;
    }
    NSURLComponents *requestURL = [NSURLComponents new];
    requestURL.queryItems = @[[NSURLQueryItem queryItemWithName:@"apikey" value:DKOriginalAPIKey], [NSURLQueryItem queryItemWithName:@"url" value:shareURL]];
    NSString *target = [NSString stringWithFormat:@"%@?%@", DKOriginalAPIPath, requestURL.percentEncodedQuery];
    NSString *head = [NSString stringWithFormat:@"GET %@ HTTP/1.1\r\nHost: %@\r\nAccept: application/json\r\nAccept-Encoding: identity\r\nConnection: close\r\nUser-Agent: DYe-OriginalResolver/1\r\n\r\n", target, DKOriginalAPIHost];
    NSData *bytes = [head dataUsingEncoding:NSASCIIStringEncoding];
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    if (DKVideoQualityWifiOnlyEnabled()) {
        nw_parameters_set_required_interface_type(parameters, nw_interface_type_wifi);
        nw_parameters_set_prohibit_expensive(parameters, true);
        nw_parameters_set_prohibit_constrained(parameters, true);
    }
    client.connection = nw_connection_create(nw_endpoint_create_host(DKOriginalAPIHost.UTF8String, "80"), parameters);
    nw_connection_set_queue(client.connection, client.queue);
    [token setCancellationHandler:^{ dispatch_async(client.queue, ^{ [client finish:@"cancelled"]; }); }];
    nw_connection_set_state_changed_handler(client.connection, ^(nw_connection_state_t state, nw_error_t error) {
        (void)error;
        if (client.finished) return;
        if (state == nw_connection_state_ready) {
            if (client.sent) return;
            client.sent = YES;
            dispatch_data_t data = dispatch_data_create(bytes.bytes, bytes.length, client.queue, ^{ (void)bytes; });
            nw_connection_send(client.connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t sendError) {
                if (sendError) [client finish:@"api_send_failed"]; else [client receive];
            });
        } else if (state == nw_connection_state_failed || state == nw_connection_state_cancelled) {
            [client finish:@"api_connection_failed"];
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), client.queue, ^{ [client finish:@"api_timeout"]; });
    nw_connection_start(client.connection);
    return token;
}
