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

static void check_gear_resolution_parsing(void) {
    assert(DKVideoParseGearResolution("normal_1080_0") == 1080);
    assert(DKVideoParseGearResolution("adapt_lowest_720_1") == 720);
    assert(DKVideoParseGearResolution("lower_540_0") == 540);
    assert(DKVideoParseGearResolution("origin_4k_0") == 2160);
    assert(DKVideoParseGearResolution("ultra_2160_0") == 2160);
    assert(DKVideoParseGearResolution("invalid_gear") == 0);
    assert(DKVideoParseGearResolution(NULL) == 0);
}

static void check_gear_ranking_playback_and_download(void) {
    DKVideoGearMetric h264_1080 = { 1080LL * 1920LL, 4200000LL, 0, 1 };
    DKVideoGearMetric h265_1080 = { 1080LL * 1920LL, 2900000LL, 1, 1 };
    DKVideoGearMetric h265_1080_hi = { 1080LL * 1920LL, 4200000LL, 1, 1 };
    DKVideoGearMetric h264_720  = { 720LL * 1280LL,  5000000LL, 0, 1 };
    DKVideoGearMetric broken_4k = { 2160LL * 3840LL, 9000000LL, 1, 0 };

    // Valid URL always beats invalid URL even if 4K
    assert(DKVideoGearCompareForPlayback(h264_720, broken_4k) < 0);
    // Higher resolution beats higher bitrate at lower resolution
    assert(DKVideoGearCompareForPlayback(h265_1080, h264_720) < 0);
    // Equal resolution: higher bitrate wins
    assert(DKVideoGearCompareForPlayback(h264_1080, h265_1080) < 0);
    // Equal resolution & bitrate: ByteVC1(HEVC) beats H.264
    assert(DKVideoGearCompareForPlayback(h265_1080_hi, h264_1080) < 0);
    // Hardware-decoded ByteVC1/H264 beats software-only ByteVC2 at the same resolution even if ByteVC2 has higher bitrate
    DKVideoGearMetric bvc2_1080 = { 1080LL * 1920LL, 5500000LL, 2, 1 };
    assert(DKVideoGearCompareForPlayback(h265_1080, bvc2_1080) < 0);
    assert(DKVideoGearCompareForPlayback(h264_1080, bvc2_1080) < 0);

    // Download mode Default: highest area -> highest bitrate
    assert(DKVideoGearCompareForDownload(h264_1080, h265_1080, DKDownloadVideoCodecDefault) < 0);
    assert(DKVideoGearCompareForDownload(h265_1080, h264_720, DKDownloadVideoCodecDefault) < 0);
    // Download mode H264: H264 wins even over higher-res H265
    assert(DKVideoGearCompareForDownload(h264_720, h265_1080, DKDownloadVideoCodecH264) < 0);
    assert(DKVideoGearCompareForDownload(h264_1080, h264_720, DKDownloadVideoCodecH264) < 0);
    // Download mode H265: H265 wins over higher-bitrate H264
    assert(DKVideoGearCompareForDownload(h265_1080, h264_1080, DKDownloadVideoCodecH265) < 0);
}

static void check_mp4_header_and_size_validation(void) {
    const unsigned char validMP4[16] = {
        0x00, 0x00, 0x00, 0x18, 'f', 't', 'y', 'p', 'm', 'p', '4', '2', 0x00, 0x00, 0x00, 0x00
    };
    const unsigned char htmlErr[] = "<html>403</html>";
    const unsigned char zeroBox[16] = {
        0x00, 0x00, 0x00, 0x00, 'f', 't', 'y', 'p', 'm', 'p', '4', '2', 0, 0, 0, 0
    };
    assert(DKVideoIsValidMP4Header(validMP4, sizeof(validMP4)) == 1);
    assert(DKVideoIsValidMP4Header(htmlErr, sizeof(htmlErr)) == 0);
    assert(DKVideoIsValidMP4Header(zeroBox, sizeof(zeroBox)) == 0);
    assert(DKVideoIsValidMP4Header(validMP4, 8) == 0);
    assert(DKVideoIsValidMP4Header(NULL, 16) == 0);

    // Reject broken tiny responses (< 32KB) and downgraded streams (< 65% of highest Douyin gear)
    assert(DKVideoOriginalSizeAcceptable(4096, 5000000) == 0);
    assert(DKVideoOriginalSizeAcceptable(2000000, 5000000) == 0);
    assert(DKVideoOriginalSizeAcceptable(4000000, 5000000) == 1);
    assert(DKVideoOriginalSizeAcceptable(11434363, 4200000) == 1);
    assert(DKVideoOriginalSizeAcceptable(0, 4200000) == 1);
}

int main(void) {
    check_effective_quality_resolution();
    check_video_id_validation();
    check_gear_resolution_parsing();
    check_gear_ranking_playback_and_download();
    check_mp4_header_and_size_validation();
    puts("PASS: Video quality policy, unmetered Wi-Fi fallback, MP4 probe guards, and codec ranking");
    return 0;
}
