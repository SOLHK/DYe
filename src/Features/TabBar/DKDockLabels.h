#pragma once
// 0...4 follow DKInsBottomTab. Native friends and mall have distinct identities.
static inline const char *DKDockCaption(long language, long tab) {
    static const char *const titles[6][7] = {
        {"首页","视频","消息","搜索","我","朋友","商城"},
        {"Home","Videos","Messages","Search","Me","Friends","Shop"},
        {"Accueil","Vidéos","Messages","Recherche","Moi","Amis","Boutique"},
        {"Start","Videos","Nachrichten","Suche","Ich","Freunde","Shop"},
        {"Главная","Видео","Сообщения","Поиск","Я","Друзья","Магазин"},
        {"ホーム","動画","メッセージ","検索","マイページ","友達","ショップ"}
    };
    if (language < 0 || language >= 6) language = 0;
    return tab >= 0 && tab < 7 ? titles[language][tab] : "";
}

#ifdef __OBJC__
#import <UIKit/UIKit.h>
static inline NSString *DKNativeDockCaption(NSString *tabID, NSInteger language, NSString *fallback) {
    static NSDictionary *columns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        columns = @{@"homepage_home":@0, @"homepage_familiar":@5, @"homepage_mall":@6,
                    @"homepage_notification":@2, @"homepage_profile":@4};
    });
    NSNumber *index = tabID ? columns[tabID] : nil;
    return index ? [NSString stringWithUTF8String:DKDockCaption(language, index.integerValue)] : fallback;
}

static inline UIFont *DKDockCaptionFont(NSString *text, CGFloat width) {
    CGFloat point = MIN(12., [[UIFontMetrics metricsForTextStyle:UIFontTextStyleCaption2] scaledValueForValue:10.]);
    UIFont *font = [UIFont systemFontOfSize:point weight:UIFontWeightSemibold];
    CGFloat length = [text sizeWithAttributes:@{NSFontAttributeName:font}].width;
    if (length > width && width > 0) font = [UIFont systemFontOfSize:MAX(7., point * width / length) weight:UIFontWeightSemibold];
    return font;
}
#endif
