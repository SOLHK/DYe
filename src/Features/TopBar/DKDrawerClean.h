#pragma once
#import "DKKeys.h"

// 第一项是快捷模式。两侧同名入口各用自己的键。
static inline NSArray<NSString *> *DKDrawerTitles(BOOL profile) {
    return profile
        ? @[ @"仅保留设置", @"扫一扫", @"我的订单", @"我的钱包", @"观看历史", @"我的转化记录",
             @"我的评论", @"离线缓存", @"稍后再看", @"抖音创作者中心", @"我的客服", @"我的二维码",
             @"未成年人保护", @"清理缓存", @"切换账号", @"更多功能" ]
        : @[ @"仅保留设置", @"天气和城市", @"扫一扫", @"乘车码", @"我的钱包", @"券包", @"通知消息",
             @"常用小程序", @"常用功能", @"观看历史", @"离线缓存", @"稍后再看", @"我的转化记录",
             @"抖音创作者中心", @"直播广场", @"附近团购", @"放映厅", @"使用管理助手", @"更多功能" ];
}

static inline NSString *DKDrawerKey(BOOL profile, NSString *title) {
    return [(profile ? DKKeyProfileDrawerHidePrefix : DKKeyHomeDrawerHidePrefix) stringByAppendingString:title];
}
