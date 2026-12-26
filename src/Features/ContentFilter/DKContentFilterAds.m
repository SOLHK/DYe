// 广告判据只读取明确标志与具名载荷。
#import "DKContentFilter.h"

static BOOL DKFilterAdFlag(id value) {
    if ([value isKindOfClass:NSNumber.class]) {
        double number = [value doubleValue];
        return number == 1.0;
    }
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *text = [[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    return [text isEqualToString:@"1"] || [text isEqualToString:@"true"] || [text isEqualToString:@"yes"];
}

static BOOL DKFilterMeaningfulPayload(id value) {
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
        return text.length && ![@[@"{}", @"[]", @"null"] containsObject:text];
    }
    if ([value isKindOfClass:NSDictionary.class] || [value isKindOfClass:NSArray.class]) return [value count] > 0;
    if ([value isKindOfClass:NSData.class]) return [value length] > 0;
    return DKFilterAdFlag(value);
}

static char kDKFilterAdFields;

static DKFilterAdReason DKFilterAdFields(id raw) {
    if (![raw isKindOfClass:NSDictionary.class]) return DKFilterAdNone;
    NSDictionary *dictionary = raw;
    DKFilterAdReason reason = DKFilterAdNone;
    for (NSString *key in @[@"is_ads", @"is_ad"]) {
        if (DKFilterAdFlag(dictionary[key])) reason |= DKFilterAdRawFlag;
    }
    for (NSString *key in @[@"aweme_raw_ad", @"raw_ad_data"]) {
        if (DKFilterMeaningfulPayload(dictionary[key])) reason |= DKFilterAdPayload;
    }
    return reason;
}

void DKFilterRememberAdFields(id model, id raw) {
    if (![raw isKindOfClass:NSDictionary.class]) return;
    // 只记所属条目的判据，不保存原始数据。子作品的广告字段不代表整张动态卡片。
    DKFilterAdReason reason = DKFilterAdFields(raw) | DKFilterAdFields(raw[@"common_dynamic_patch_model"]);
    if (reason) objc_setAssociatedObject(model, &kDKFilterAdFields, @(reason), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static DKFilterAdReason DKFilterAwemeAd(id model) {
    if (!DKFilterIsClass(model, @"AWEAwemeModel")) return DKFilterAdNone;
    for (NSString *name in @[@"checkIsAd", @"isHardAdModel", @"isHardAd", @"isAds"]) {
        if (DKFilterBool(model, NSSelectorFromString(name))) return DKFilterAdModelFlag;
    }
    return DKFilterAdNone;
}

DKFilterAdReason DKFilterAdModel(id model) {
    DKFilterAdReason reason = [objc_getAssociatedObject(model, &kDKFilterAdFields) unsignedIntegerValue];
    reason |= DKFilterAwemeAd(model);
    if (reason || !DKFilterIsClass(model, @"AWEGeneralSearchModel")) return reason;
    id patch = DKFilterObject(model, @selector(commonDynamicPatchModel));
    if (patch) return DKFilterBool(patch, NSSelectorFromString(@"is_ad")) ? DKFilterAdRawFlag : DKFilterAdNone;
    for (NSString *name in @[@"aweme", @"awemeInVideoFeed"]) {
        if (DKFilterAwemeAd(DKFilterObject(model, NSSelectorFromString(name)))) reason |= DKFilterAdEmbedded;
    }
    return reason;
}
