//
//  DKChangelogData.h
//  设置页「版本信息」卡片使用的内置更新日志（由 tools/gen-changelog-data.py 从 CHANGELOG.md 生成）。
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 按 CHANGELOG.md 顺序（最新在前）返回 @[ 版本号, 正文 ] 数组；正文已去除 Markdown 标记与源码文件清单。
NSArray<NSArray<NSString *> *> *DKChangelogEntries(void);

#ifdef __cplusplus
}
#endif
