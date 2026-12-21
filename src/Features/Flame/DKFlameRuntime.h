#pragma once
#import <UIKit/UIKit.h>

@interface DKFlameRuntime : NSObject
+ (instancetype)shared;
- (NSString *)account;
- (NSArray<NSDictionary *> *)friendsFor:(NSString *)account;
- (NSDictionary *)settingsFor:(NSString *)account;
- (BOOL)save:(NSDictionary *)settings account:(NSString *)account;
- (NSDictionary *)todayRecordsFor:(NSString *)account;
- (void)start:(NSArray<NSString *> *)peers account:(NSString *)account text:(NSString *)text manual:(BOOL)manual;
- (void)schedule;
- (NSString *)createControlLinkFor:(NSString *)account;
- (BOOL)revokeControlFor:(NSString *)account;
- (BOOL)handleControlURL:(NSURL *)url;
@property(nonatomic, readonly) BOOL busy;
@property(nonatomic, copy, readonly) NSString *notice;
@end
