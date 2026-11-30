#include "../src/Features/VideoQuality/DKVideoQualityLogic.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void check_effective_quality_resolution(void) {
    assert(DKVideoQualityNormalizeMode(0) == DKVideoQualityFollowDouyin);
    assert(DKVideoQualityNormalizeMode(1) == DKVideoQualityDouyinHighest);
    assert(DKVideoQualityNormalizeMode(2) == DKVideoQualityOriginalDirect);
    assert(DKVideoQualityNormalizeMode(99) == DKVideoQualityFollowDouyin);
    assert(DKVideoQualityNormalizeMode(-1) == DKVideoQualityFollowDouyin);

    assert(DKDownloadVideoCodecNormalizeMode(0) == DKDownloadVideoCodecDefault);
    assert(DKDownloadVideoCodecNormalizeMode(1) == DKDownloadVideoCodecH264);
    assert(DKDownloadVideoCodecNormalizeMode(2) == DKDownloadVideoCodecH265);
    assert(DKDownloadVideoCodecNormalizeMode(3) == DKDownloadVideoCodecOriginalDirect);
    assert(DKDownloadVideoCodecNormalizeMode(42) == DKDownloadVideoCodecDefault);

    // FollowDouyin stays FollowDouyin regardless of Wi-Fi
    assert(DKVideoQualityResolveEffective(DKVideoQualityFollowDouyin, 1, 0) == DKVideoQualityFollowDouyin);
    assert(DKVideoQualityResolveEffective(DKVideoQualityFollowDouyin, 1, 1) == DKVideoQualityFollowDouyin);
    // DouyinHighest stays DouyinHighest regardless of Wi-Fi
    assert(DKVideoQualityResolveEffective(DKVideoQualityDouyinHighest, 1, 0) == DKVideoQualityDouyinHighest);
    assert(DKVideoQualityResolveEffective(DKVideoQualityDouyinHighest, 0, 0) == DKVideoQualityDouyinHighest);
    // OriginalDirect with Wi-Fi-only ON: unmetered Wi-Fi keeps OriginalDirect, metered/cellular falls back to DouyinHighest
    assert(DKVideoQualityResolveEffective(DKVideoQualityOriginalDirect, 1, 1) == DKVideoQualityOriginalDirect);
    assert(DKVideoQualityResolveEffective(DKVideoQualityOriginalDirect, 1, 0) == DKVideoQualityDouyinHighest);
    // OriginalDirect with Wi-Fi-only OFF: stays OriginalDirect even on cellular
    assert(DKVideoQualityResolveEffective(DKVideoQualityOriginalDirect, 0, 0) == DKVideoQualityOriginalDirect);
    assert(DKVideoQualityResolveEffective(DKVideoQualityOriginalDirect, 0, 1) == DKVideoQualityOriginalDirect);
}

static void check_video_id_validation(void) {
    const char *good1 = "v0200fg10000cq3r9kvog65p7k0b1234";
    const char *good2 = "v0300f9a0000bjdbgjqr6q7gkvhfleeg";
    const char *badShort = "v0200fg";
    const char *badInject = "v0200fg10000&line=1";
    const char *badSlash = "https://example.com/v0200fg10000";
    const char *badDigitsOnly = "1234567890123456";
    const char *badAlphaOnly = "abcdefghijklmnop";

    assert(DKVideoIDIsValid(good1, strlen(good1)) == 1);
    assert(DKVideoIDIsValid(good2, strlen(good2)) == 1);
    assert(DKVideoIDIsValid(badShort, strlen(badShort)) == 0);
    assert(DKVideoIDIsValid(badInject, strlen(badInject)) == 0);
    assert(DKVideoIDIsValid(badSlash, strlen(badSlash)) == 0);
    assert(DKVideoIDIsValid(badDigitsOnly, strlen(badDigitsOnly)) == 0);
    assert(DKVideoIDIsValid(badAlphaOnly, strlen(badAlphaOnly)) == 0);
    assert(DKVideoIDIsValid(NULL, 0) == 0);
}

static void check_gear_resolution_and_original_parsing(void) {
    assert(DKVideoParseGearResolution("normal_1080_0") == 1080);
    assert(DKVideoParseGearResolution("adapt_lowest_1440_1") == 1440);
    assert(DKVideoParseGearResolution("adapt_lowest_4_1") == 2160);
    assert(DKVideoParseGearResolution("ame_bvc1_adapt_lower_4_1") == 2160);
    assert(DKVideoParseGearResolution("adapt_lowest_720_1") == 720);
    assert(DKVideoParseGearResolution("exp_4_low_540_0") == 540);
    assert(DKVideoParseGearResolution("origin_4k_0") == 2160);
    assert(DKVideoParseGearResolution("ultra_2160_0") == 2160);
    assert(DKVideoParseGearResolution("invalid_gear") == 0);
    assert(DKVideoParseGearResolution(NULL) == 0);

    assert(DKVideoGearIsOriginal("original_1080_0", 0) == 1);
    assert(DKVideoGearIsOriginal("original_2160_1", 10000) == 1);
    assert(DKVideoGearIsOriginal("origin_4k_0", 0) == 1);
    assert(DKVideoGearIsOriginal("normal_1080_0", 10000) == 1);
    assert(DKVideoGearIsOriginal("normal_1080_0", 1) == 0);
    assert(DKVideoGearIsOriginal("adapt_lowest_4_1", 72) == 0);
    assert(DKVideoGearIsOriginal(NULL, 0) == 0);
}

static void check_gear_ranking_playback_and_download(void) {
    // area, bitrate, codec, hasValidURL, fps, isHDR, isOriginal, isDashOnly, isColdCDN
    DKVideoGearMetric h264_1080_30     = { 1080LL * 1920LL, 1477660LL, 0, 1, 30, 0, 0, 0, 0 };
    DKVideoGearMetric h265_1080_30_hi  = { 1080LL * 1920LL,  570733LL, 1, 1, 30, 0, 0, 0, 0 };
    DKVideoGearMetric h265_1080_30_lo  = { 1080LL * 1920LL,  515165LL, 1, 1, 30, 0, 0, 0, 0 };
    DKVideoGearMetric h265_1080_60     = { 1080LL * 1920LL, 1100000LL, 1, 1, 60, 0, 0, 0, 0 };
    DKVideoGearMetric h265_4k_30       = { 2160LL * 3840LL, 3794624LL, 1, 1, 30, 0, 0, 0, 0 };
    DKVideoGearMetric h265_4k_dash     = { 2160LL * 3840LL, 4200000LL, 1, 1, 30, 0, 0, 1, 0 };
    DKVideoGearMetric orig_1080_60     = { 1080LL * 1920LL, 8000000LL, 0, 1, 60, 0, 1, 0, 0 };
    DKVideoGearMetric h264_720_30      = {  720LL * 1280LL, 2500000LL, 0, 1, 30, 0, 0, 0, 0 };
    DKVideoGearMetric broken_4k        = { 2160LL * 3840LL, 9000000LL, 1, 0, 60, 1, 0, 0, 0 };
    DKVideoGearMetric bvc2_1080_30     = { 1080LL * 1920LL, 5500000LL, 2, 1, 30, 0, 0, 0, 0 };
    DKVideoGearMetric cold_1080_30     = { 1080LL * 1920LL, 6000000LL, 0, 1, 30, 0, 0, 0, 1 };

    // 1. Valid URL and complete muxed MP4 win; cold label never overrides real quality
    assert(DKVideoGearCompareForPlayback(h264_720_30, broken_4k) < 0);
    assert(DKVideoGearCompareForPlayback(h265_1080_30_hi, h265_4k_dash) < 0);
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_30_hi, cold_1080_30, DKVideoQualityOriginalDirect) > 0);

    // 2. Higher bitrate wins here; original_* alone proves no original provenance
    assert(DKVideoGearCompareForPlaybackMode(orig_1080_60, h265_1080_60, DKVideoQualityOriginalDirect) < 0);
    assert(DKVideoGearCompareForPlaybackMode(orig_1080_60, h265_1080_60, DKVideoQualityDouyinHighest) < 0);

    // 3. 4K beats 1080p in BOTH DouyinHighest and OriginalDirect
    assert(DKVideoGearCompareForPlaybackMode(h265_4k_30, h264_1080_30, DKVideoQualityDouyinHighest) < 0);
    assert(DKVideoGearCompareForPlaybackMode(h265_4k_30, h264_1080_30, DKVideoQualityOriginalDirect) < 0);

    // 4. 1080p60 HEVC beats 1080p30 H.264 in BOTH DouyinHighest and OriginalDirect (never drop 60fps to 30fps!)
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_60, h264_1080_30, DKVideoQualityDouyinHighest) < 0);
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_60, h264_1080_30, DKVideoQualityOriginalDirect) < 0);

    // 5. At equal 1080p30:
    //    - Highest mode must not assume a lower-bitrate codec has equal visual quality
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_30_hi, h264_1080_30, DKVideoQualityDouyinHighest) > 0);
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_30_hi, h265_1080_30_lo, DKVideoQualityDouyinHighest) < 0);
    //    - OriginalDirect prefers highest-bitrate qs=0 master stream (1477k) over lower-bps 570k
    assert(DKVideoGearCompareForPlaybackMode(h264_1080_30, h265_1080_30_hi, DKVideoQualityOriginalDirect) < 0);

    // 6. Hardware-decoded ByteVC1/H264 beats software-only ByteVC2 in both modes
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_30_hi, bvc2_1080_30, DKVideoQualityDouyinHighest) < 0);
    assert(DKVideoGearCompareForPlaybackMode(h264_1080_30, bvc2_1080_30, DKVideoQualityOriginalDirect) < 0);

    // 7. Minor FPS metadata jitter (29 vs 30) stays in the same FPS tier
    DKVideoGearMetric h265_1080_29 = { 1080LL * 1920LL, 620000LL, 1, 1, 29, 0, 0, 0, 0 };
    assert(DKVideoGearCompareForPlaybackMode(h265_1080_29, h265_1080_30_hi, DKVideoQualityDouyinHighest) < 0);

    // 8. Download mode checks
    assert(DKVideoGearCompareForDownload(h265_4k_30, h264_1080_30, DKDownloadVideoCodecDefault) < 0);
    assert(DKVideoGearCompareForDownload(h265_1080_60, h264_1080_30, DKDownloadVideoCodecDefault) < 0);
    assert(DKVideoGearCompareForDownload(h264_1080_30, h265_1080_30_hi, DKDownloadVideoCodecDefault) < 0);
    assert(DKVideoGearCompareForDownload(h264_720_30, h265_1080_30_hi, DKDownloadVideoCodecH264) < 0);
    assert(DKVideoGearCompareForDownload(h265_1080_30_hi, h264_1080_30, DKDownloadVideoCodecH265) < 0);
}

static void check_actual_evidence(void) {
    DKVideoQualityEvidence n = {3840, 2160, 60.0, 18000000, 1, 1, 10.0, 24000000, 1, 1, 1, 1};
    DKVideoQualityEvidence c = n;
    assert(DKVideoQualityEvaluate(c, n, 1) == DKQualityAccept);
    c.width = 1920; c.height = 1080;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityResolutionLoss);
    c = n; c.fps = 30;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityFrameRateLoss);
    c = n; c.fps = 59.94;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityAccept);
    c = n; c.fps = 50;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityFrameRateLoss);
    c = n; c.hdr = 0;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityHDRLoss);
    c = n; c.bitrate = n.bitrate - 1;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityBitrateLoss);
    c = n; c.bitrate = n.bitrate * 99 / 100;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityBitrateLoss);
    c = n; c.bitrate = n.bitrate;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityAccept);
    c = n; c.bitrate = 9000000;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityBitrateLoss);
    c = n; c.codec = 0; c.bitrate = 9000000;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityBitrateLoss);
    c = n; c.width = 7680; c.height = 4320; c.fps = 30;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityFrameRateLoss);
    c = n; c.duration = 5;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityDurationMismatch);
    c = n; c.hasAudio = 0;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityMissingTracks);
    c = n; c.hasVideo = 0;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityMissingTracks);
    c = n; c.measured = 0;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityUnverified);
    c = n; c.complete = 0;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityAccept);
    assert(DKVideoQualityEvaluate(c, n, 1) == DKQualityIncomplete);
    c = n; c.bytes = 1;
    assert(DKVideoQualityEvaluate(c, n, 1) == DKQualityInvalidFileSize);
    c = n; c.bytes = 0;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityAccept);
    assert(DKVideoQualityEvaluate(c, n, 1) == DKQualityInvalidFileSize);
    c = n; c.codec = 2;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityUnsupportedCodec);
    c = n; c.fps = NAN;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityUnverified);
    c = n; c.duration = INFINITY;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityUnverified);
    c = n; n.hdr = -1;
    assert(DKVideoQualityEvaluate(c, n, 0) == DKQualityUnknownBaseline);
    // Portrait/landscape orientation alone does not change raster quality.
    n = c; c.width = 2160; c.height = 3840;
    assert(DKVideoQualityEvaluate(c, n, 1) == DKQualityAccept);
    // Original/cold marketing labels cannot beat known 4K native resolution.
    DKVideoGearMetric native = {3840LL * 2160, 5000000, 1, 1, 60, 1, 0, 0, 1};
    DKVideoGearMetric label = {1920LL * 1080, 9000000, 0, 1, 30, 0, 1, 0, 0};
    assert(DKVideoGearCompareForPlayback(native, label) < 0);
    assert(DKVideoGearCompareForDownload(native, label, DKDownloadVideoCodecOriginalDirect) < 0);
}

int main(void) {
    check_effective_quality_resolution();
    check_video_id_validation();
    check_gear_resolution_and_original_parsing();
    check_gear_ranking_playback_and_download();
    check_actual_evidence();
    puts("PASS: native ranking, measured quality rejection, 4K/60fps/HDR/bitrate protection, codec modes");
    return 0;
}
