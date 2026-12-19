#import <Foundation/Foundation.h>
#import "DKVideoQualityRuntime.h"
#import "DKOriginalVideoService.h"
#include <assert.h>

// These mocks deliberately expose only the runtime fields verified before publishing a bundle.
@interface DKTestPlaybackURL : NSObject
@property (nonatomic, copy) NSArray *originURLList;
@property (nonatomic, copy) NSString *URLKey;
@property (nonatomic, copy) NSString *URI;
@property (nonatomic) NSInteger imageWidth;
@property (nonatomic) NSInteger imageHeight;
@property (nonatomic) long long sizeByte;
@property (nonatomic, copy) NSString *fileCs;
@end
@implementation DKTestPlaybackURL
@end

@interface DKTestPlaybackGear : NSObject
@property (nonatomic, strong) DKTestPlaybackURL *playAddr;
@property (nonatomic, copy) NSString *gearName;
@property (nonatomic) long long bitrate;
@property (nonatomic) NSInteger isH265;
@property (nonatomic) NSInteger qualityType;
@property (nonatomic) double FPS;
@property (nonatomic) NSInteger HDRType;
@property (nonatomic) NSInteger HDRBit;
@property (nonatomic, copy) NSString *format;
@end
@implementation DKTestPlaybackGear
@end

@interface DKTestIntegralGear : NSObject
@property (nonatomic, strong) DKTestPlaybackURL *playAddr;
@property (nonatomic, copy) NSString *gearName;
@property (nonatomic) long long bitrate;
@property (nonatomic) NSInteger isH265;
@property (nonatomic) NSInteger qualityType;
@property (nonatomic) NSInteger FPS;
@end
@implementation DKTestIntegralGear
@end

@interface DKTestBrokenURL : DKTestPlaybackURL
@end
@implementation DKTestBrokenURL
- (void)setOriginURLList:(NSArray *)urls { (void)urls; /* Unsupported host setter must fail closed. */ }
@end

@interface DKTestAwemeIdentity : NSObject
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, copy) NSString *shareURL;
@property (nonatomic, strong) NSDictionary *shareInfo;
@end
@implementation DKTestAwemeIdentity
@end

@interface DKTestAwemeWithHostHash : NSObject
@property (nonatomic) NSUInteger hashCalls;
@property (nonatomic) NSUInteger equalityCalls;
@end

@implementation DKTestAwemeWithHostHash
- (NSUInteger)hash {
    self.hashCalls++;
    return 17;
}
- (BOOL)isEqual:(id)object {
    self.equalityCalls++;
    return [object isKindOfClass:DKTestAwemeWithHostHash.class];
}
@end

static void TestDeferredAwemeIdentity(void) {
    NSHashTable *deferred = DKVideoQualityCreateDeferredAwemeTable();
    __weak DKTestAwemeWithHostHash *expired;
    @autoreleasepool {
        DKTestAwemeWithHostHash *first = [DKTestAwemeWithHostHash new];
        DKTestAwemeWithHostHash *second = [DKTestAwemeWithHostHash new];
        expired = first;
        [deferred addObject:first];
        [deferred addObject:first];
        [deferred addObject:second];
        assert(deferred.allObjects.count == 2);
        assert([deferred containsObject:first] && [deferred containsObject:second]);
        assert(first.hashCalls == 0 && second.hashCalls == 0);
        assert(first.equalityCalls == 0 && second.equalityCalls == 0);
    }
    assert(expired == nil && deferred.allObjects.count == 0);
}

static DKOriginalVideoCandidate *Candidate(void) {
    DKOriginalVideoCandidate *candidate = [DKOriginalVideoCandidate new];
    candidate.urls = @[@"https://v.example.invalid/content.mp4?signature=SECRET"];
    candidate.source = @"third_party";
    candidate.videoID = @"v0300abcdef12345";
    candidate.profile.measured = YES;
    candidate.profile.width = 1920;
    candidate.profile.height = 1080;
    candidate.profile.fps = 59.94;
    candidate.profile.bitrate = 10000000;
    candidate.profile.duration = 8.0;
    candidate.profile.bytes = 11000000;
    candidate.profile.codec = 0;
    candidate.profile.hdr = 0;
    candidate.profile.hasVideo = 1;
    candidate.profile.hasAudio = 1;
    return candidate;
}

static DKTestPlaybackGear *NativeGear(Class URLClass) {
    DKTestPlaybackGear *native = [DKTestPlaybackGear new];
    native.gearName = @"native_1080_0";
    native.bitrate = 5000000;
    native.playAddr = [[URLClass alloc] init];
    native.playAddr.originURLList = @[@"https://native.example.invalid/stream"];
    native.playAddr.URLKey = @"native-cache-identity";
    native.playAddr.URI = @"v0300abcdef12345";
    native.playAddr.fileCs = @"native-checksum";
    native.playAddr.imageWidth = 1280;
    native.playAddr.imageHeight = 720;
    return native;
}

int main(void) {
    @autoreleasepool {
        TestDeferredAwemeIdentity();
        DKOriginalVideoCandidate *candidate = Candidate();
        DKTestPlaybackGear *native = NativeGear(DKTestPlaybackURL.class);
        NSString *reason = nil;
        NSDictionary *bundle = DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", &reason);
        assert(bundle && !reason);
        DKTestPlaybackGear *gear = bundle[@"gear"];
        DKTestPlaybackURL *addr = bundle[@"addr"];
        assert(gear != native && addr != native.playAddr);
        assert([addr.originURLList isEqual:candidate.urls]);
        assert(![addr.URLKey isEqualToString:native.playAddr.URLKey]);
        assert(![addr.URLKey containsString:@"SECRET"] && !addr.fileCs.length);
        assert([addr.URI isEqualToString:candidate.videoID]);
        assert(addr.imageWidth == 1920 && addr.imageHeight == 1080);
        assert(gear.bitrate == 10000000 && fabs(gear.FPS - 59.94) < .001);
        assert(gear.qualityType != 10000); // A measured stream is not proof of author-original provenance.
        assert([native.playAddr.fileCs isEqualToString:@"native-checksum"]);
        assert(native.playAddr.imageWidth == 1280 && native.bitrate == 5000000);
        NSDictionary *raw = bundle[@"raw"];
        assert([raw[@"play_addr"][@"url_key"] isEqual:addr.URLKey]);
        assert([raw[@"play_addr"][@"url_list"] isEqual:addr.originURLList]);
        assert([raw[@"play_addr"][@"uri"] isEqualToString:addr.URI]);
        assert([raw[@"bit_rate"] longLongValue] == gear.bitrate);
        assert([raw[@"FPS"] doubleValue] == gear.FPS);
        assert([raw[@"HDR_type"] integerValue] == 0 && gear.HDRType == 0);
        assert(raw[@"HDR_bit"] == nil && gear.HDRBit == 0); // SDR does not prove eight-bit storage.

        DKOriginalVideoCandidate *HDRCandidate = [candidate copy];
        HDRCandidate.profile.hdr = 1;
        DKTestPlaybackGear *nativeHDR = NativeGear(DKTestPlaybackURL.class);
        nativeHDR.HDRType = 7; // A private enum need not be a boolean.
        nativeHDR.HDRBit = 12;
        assert(!DKVideoQualityCreatePlaybackBundle(HDRCandidate, nativeHDR, @"7420000000000000001", &reason));
        assert([reason isEqualToString:@"playback_hdr_mapping_unverified"]);
        assert(nativeHDR.HDRType == 7 && nativeHDR.HDRBit == 12);
        assert([nativeHDR.playAddr.fileCs isEqualToString:@"native-checksum"]);

        DKTestIntegralGear *integralNative = [DKTestIntegralGear new];
        integralNative.playAddr = native.playAddr;
        NSDictionary *integralBundle = DKVideoQualityCreatePlaybackBundle(candidate, integralNative, @"7420000000000000001", NULL);
        assert(integralBundle);
        DKTestIntegralGear *integralGear = integralBundle[@"gear"];
        assert(integralGear.FPS == 60);
        assert(fabs([integralBundle[@"raw"][@"FPS"] doubleValue] - 59.94) < .001);

        // Repeated/concurrent builds have stable stream identity, independent instances and no native mutation.
        dispatch_apply(40, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
            @autoreleasepool {
                (void)index;
                NSDictionary *parallel = DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", NULL);
                assert(parallel && [parallel[@"key"] isEqual:bundle[@"key"]]);
                assert(parallel[@"addr"] != addr && parallel[@"gear"] != gear);
            }
        });
        assert([native.playAddr.fileCs isEqualToString:@"native-checksum"]);
        assert(!DKVideoQualityCreatePlaybackBundle(candidate, NativeGear(DKTestBrokenURL.class), @"7420000000000000001", &reason));
        assert([reason isEqualToString:@"playback_model_roundtrip_failed"]);
        candidate.profile.hasAudio = 0;
        assert(!DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", NULL));
        candidate.profile.hasAudio = 1;
        candidate.profile.codec = 2;
        assert(!DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", NULL));
        candidate.profile.codec = 0;
        candidate.profile.measured = NO;
        assert(!DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", NULL));
        candidate.profile.measured = YES;
        candidate.profile.fps = NAN;
        assert(!DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", NULL));
        candidate.profile.fps = 59.94;
        candidate.videoID = @"wrong/media/id";
        assert(!DKVideoQualityCreatePlaybackBundle(candidate, native, @"7420000000000000001", NULL));

        DKTestAwemeIdentity *aweme = [DKTestAwemeIdentity new];
        aweme.itemID = @"7420000000000000001";
        assert(!DKVideoQualityPublicShareURL(aweme)); // Never fabricate a share link from an ID alone.
        aweme.shareURL = @"https://www.douyin.com/video/7420000000000000001?sec_uid=PRIVATE&token=SECRET#fragment";
        assert([DKVideoQualityPublicShareURL(aweme) isEqualToString:@"https://www.douyin.com/video/7420000000000000001"]);
        aweme.shareURL = @"https://www.douyin.com/video/7420000000000000002";
        assert(!DKVideoQualityPublicShareURL(aweme));
        aweme.shareURL = nil;
        aweme.shareInfo = @{@"share_url": @"https://www.iesdouyin.com/share/video/7420000000000000001/?share_token=SECRET"};
        assert(DKVideoQualityPublicShareURL(aweme).length > 0);
        assert(![DKVideoQualityPublicShareURL(aweme) containsString:@"SECRET"]);
        aweme.itemID = @"７４２０００００００００００００００１";
        assert(!DKVideoQualityAwemeID(aweme));
        printf("PASS original playback identity, fresh model/raw consistency, fail-closed metadata and concurrent construction\n");
    }
    return 0;
}
