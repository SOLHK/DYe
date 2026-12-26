// 搜索卡片会单独构建达人作品和广告载荷。保留完整模型，只在列表写入时过滤整条广告。
#import "DKContentFilter.h"
#import "DouyinHeaders.h"

static id DKFilterListModel(id result, id raw, NSString *entry) {
    if (result && DKFilterCurrentConfig().removeAds) {
        DKFilterEntry(entry, result);
        DKFilterRememberAdFields(result, raw);
    }
    return result;
}

%group DKFilterAwemeModel
%hook AWEAwemeModel
- (id)initWithDictionary:(id)raw error:(NSError **)error {
    id result = %orig;
    return DKFilterListModel(result, raw, @"广告作品构建");
}
%end
%end

%group DKFilterSearchModel
%hook AWEGeneralSearchModel
- (id)initWithDictionary:(id)raw error:(NSError **)error {
    id result = %orig;
    return DKFilterListModel(result, raw, @"搜索广告卡构建");
}
%end
%end

%ctor {
    SEL selector = @selector(initWithDictionary:error:);
    Class cls = NSClassFromString(@"AWEAwemeModel");
    BOOL install = DKFilterMethod(cls, selector, "@", @[@"@", @"^@"]);
    if (install) { %init(DKFilterAwemeModel); }
    DKFilterRegisterHook(@"广告作品构建", install, NO);
    cls = NSClassFromString(@"AWEGeneralSearchModel");
    install = DKFilterMethod(cls, selector, "@", @[@"@", @"^@"]);
    if (install) { %init(DKFilterSearchModel); }
    DKFilterRegisterHook(@"搜索广告卡构建", install, NO);
}
