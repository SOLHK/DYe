#import "DKIMServiceProbe.h"
// Native service names and message model contract checked against Rxsume/DYxs.
// Independent adapter. MIT acknowledgement and terms in THIRD_PARTY_NOTICES.md.
#import "DKFlameRuntime.h"
#import "DKFlamePolicy.h"
#import "DKPrompt.h"
#import "DKMediaSaveRuntime.h"
#import "DKMediaResolver.h"
#import <objc/message.h>
#import <objc/runtime.h>

@interface NSObject (DKFlameInitializer)
- (instancetype)initWithConversationId:(NSString *)cid;
@end

static __weak id gManager, gSender, gContacts;
static NSMapTable *gManagersByRoot;
static NSHashTable *gSenders;
static BOOL gReceiptInstalled;
static NSString *const kChange = @"DYeFlameStatusChanged";

#if DK_ENABLE_DIAGNOSTICS
// Only compile-time event keys and numeric counters cross into debug export.
// Never enqueue a request, conversation, contact, body or error object.
@interface DKFlameRuntime (Probe)
- (BOOL)hasTextFormat:(NSString *)account;
@end
static NSMutableDictionary<NSString *, NSNumber *> *gIMCounters;
void DKIMProbeSetEnabled(BOOL enabled) {
    @synchronized (DKFlameRuntime.class) {
        if (!enabled) gIMCounters = nil;
        else if (!gIMCounters) gIMCounters = [NSMutableDictionary dictionary];
    }
}
static void DKIMCount(NSString *key) {
    @synchronized (DKFlameRuntime.class) {
        if (gIMCounters) gIMCounters[key] = @([gIMCounters[key] unsignedIntegerValue] + 1);
    }
}
#else
#define DKIMCount(key) ((void)0)
#endif

static id DKRead(id obj, NSString *key) {
    if ([obj isKindOfClass:NSDictionary.class]) return obj[key] == NSNull.null ? nil : obj[key];
    return [obj respondsToSelector:NSSelectorFromString(key)] ? DKMediaValue(obj, key) : nil;
}

static id DKFirst(id obj, NSArray *keys) {
    for (NSString *key in keys) {
        id value = DKRead(obj, key);
        if (value && (![value isKindOfClass:NSString.class] || [value length])) return value;
    }
    return nil;
}

static NSString *DKString(id obj) {
    return [obj isKindOfClass:NSString.class] ? obj : nil;
}

static NSString *DKUID(id value) {
    NSString *uid = [value isKindOfClass:NSNumber.class] ? [value stringValue] : DKString(value);
    return uid.longLongValue > 0 && [@(uid.longLongValue).stringValue isEqual:uid] ? uid : nil;
}

static id DKSingleton(NSString *name, NSString *method) {
    Class cls = NSClassFromString(name);
    SEL sel = NSSelectorFromString(method);
    return DKMediaMethod(object_getClass(cls), sel, "@") ? ((id (*)(id, SEL))objc_msgSend)(cls, sel) : nil;
}

static id DKContacts(void) {
    id center = DKSingleton(@"HTSServiceCenter", @"defaultCenter");
    Class db = NSClassFromString(@"AWEIMUserDBManager");
    SEL get = NSSelectorFromString(@"getService:");
    id service = nil;
    if (db && (DKMediaMethod([center class], get, "@#") || DKMediaMethod([center class], get, "@@")))
        service = ((id (*)(id, SEL, Class))objc_msgSend)(center, get, db);
    return service ?: DKRead(DKSingleton(@"AWEIMContactDataManager", @"sharedInstance"), @"userManager") ?: gContacts;
}

static NSString *DKAccountForDB(id db) {
    NSString *uid = DKUID(DKRead(db, @"currentDataBaseUid"));
    if (!uid) return nil;
    id service = DKSingleton(@"AWEUserService", @"sharedService");
    id login = DKFirst(DKRead(service, @"serviceImp") ?: service, @[@"currentLoginUser", @"currentUser"]);
    NSString *active = DKUID(DKFirst(login, @[@"userID", @"uid", @"userId"]));
    if (service && ![active isEqual:uid]) {
        DKIMCount(active ? @"login_db_mismatch" : @"login_user_unavailable");
        return nil;
    }
    return uid;
}

// There can be multiple native IM roots in one process. Pair by the
// initializer's actual root, never by which manager happened to start last.
static id DKManagerForSender(id sender, NSString *account) {
    id root = DKMediaValue(sender, @"sdkRoot");
    if (!root) return nil;
    NSString *uid = DKUID(DKRead(DKRead(root, @"config"), @"uid"));
    if (uid && ![uid isEqual:account]) return nil;
    id manager = [gManagersByRoot objectForKey:root];
    id current = DKMediaValue(manager, @"r");
    return current && current != root ? nil : manager;
}

static id DKSenderForAccount(NSString *account) {
    if (!account) return nil;
    if (DKManagerForSender(gSender, account)) return gSender;
    for (id candidate in gSenders) {
        if (DKManagerForSender(candidate, account)) return candidate;
    }
    return nil;
}

#if DK_ENABLE_DIAGNOSTICS
NSDictionary *DKIMServiceSnapshot(void) {
    NSDictionary *events;
    @synchronized (DKFlameRuntime.class) { events = [gIMCounters copy]; }
    if (!events) return @{@"enabled":@NO};
    Class sc = NSClassFromString(@"IESIMMessageSender");
    Class cm = NSClassFromString(@"TIMXOConversationManager");
    Class model = NSClassFromString(@"IESIMSendMessageModel");
    Class contact = NSClassFromString(@"AWEIMUserDBManager");
    BOOL ready = NO, login = NO, sameRoot = NO, failed = NO, typeKnown = NO;
    @try {
        id db = DKContacts();
        ready = db != nil;
        if (db) contact = [db class];
        NSString *account = DKAccountForDB(db);
        login = account.length > 0;
        typeKnown = account && [DKFlameRuntime.shared hasTextFormat:account];
        sameRoot = DKSenderForAccount(account) != nil;
    } @catch (__unused NSException *exception) { failed = YES; }
    return @{@"schema":@"dye.im-service.v1", @"version":DK_VERSION, @"enabled":@YES,
        @"services":@{@"contacts":@(ready), @"account_valid":@(login), @"conversation_manager":@(gManager != nil || sameRoot),
                      @"sender":@(gSender != nil || sameRoot), @"same_root":@(sameRoot), @"probe_error":@(failed),
                      @"text_format_known":@(typeKnown), @"receipt_hook":@(gReceiptInstalled)},
        @"signatures":@{
            @"contacts_mutual":@(DKMediaMethod(contact, @selector(fetchFriendUsersWithLimits:readScene:), "@qq")),
            @"contacts_local":@(DKMediaMethod(contact, @selector(localContactListWithReadScene:), "@q")),
            @"conversation_id":@(DKMediaMethod(cm, @selector(conversationIDFor1to1ChatWithOtherUserID:inbox:), "@qi")),
            @"existing_chat":@(DKMediaMethod(cm, @selector(conversationExitsInDB:), "B@")),
            @"peer_check":@(DKMediaMethod(cm, @selector(otherUserIDFor1to1ChatWithConversationID:), "q@")),
            @"chat_cache":@(DKMediaMethod(object_getClass(NSClassFromString(@"TIMXOConversation")), @selector(cachedInstanceWithRootObject:identifier:), "@@@")),
            @"chat_list":@(DKMediaMethod(cm, @selector(fetchConversationsWithIdentifiers:), "@@")),
            @"text_model":@(DKMediaMethod(model, @selector(initWithConversationId:), "@@") &&
                            DKMediaMethod(model, @selector(setMessageType:), "vq") &&
                            DKMediaMethod(model, @selector(setMessageContentDict:), "v@") &&
                            DKMediaMethod(model, @selector(setPreferMessageId:), "v@")),
            @"send":@(DKMediaMethod(sc, @selector(sendMessage:), "@@")),
            @"async_send":@(DKMediaMethod(sc, @selector(asyncSendMessage:completion:), "v@@")),
            @"response":@(DKMediaMethod(sc, @selector(message:inConversation:didReceiveResponse:error:), "v@@@@")),
            @"async_response":@(DKMediaMethod(sc, @selector(message:inConversation:didReceiveAsyncResponse:error:), "v@@@@"))
        }, @"events":events};
}
#endif

static NSString *DKDay(void) {
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:NSDate.date];
    return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)c.year, (long)c.month, (long)c.day];
}

static NSURL *DKStoreURL(NSString *account) {
    if (!DKUID(account)) return nil;
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[base URLByAppendingPathComponent:@"DYeLocalFlame" isDirectory:YES]
            URLByAppendingPathComponent:[account stringByAppendingPathExtension:@"plist"]];
}

static NSMutableDictionary *DKLoad(NSString *account) {
    NSURL *url = DKStoreURL(account);
    if (!url) return nil;
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path])
        return [@{@"account":account, @"enabled":@NO, @"peers":@[], @"text":@"🔥", @"minute":@1200} mutableCopy];
    NSMutableDictionary *state = [NSMutableDictionary dictionaryWithContentsOfURL:url];
    if (![state[@"account"] isEqual:account] || ![state[@"peers"] isKindOfClass:NSArray.class] ||
        !DKString(state[@"text"]) || ![state[@"minute"] isKindOfClass:NSNumber.class] ||
        (state[@"approvedUnknown"] && ![state[@"approvedUnknown"] isKindOfClass:NSArray.class]) ||
        (state[@"records"] && ![state[@"records"] isKindOfClass:NSDictionary.class])) return nil;
    return state;
}

static BOOL DKStore(NSDictionary *state) {
    NSURL *file = DKStoreURL(state[@"account"]);
    NSURL *dir = file.URLByDeletingLastPathComponent;
    if (!file || ![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil] ||
        ![dir setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]) return NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    return [data writeToURL:file options:NSDataWritingAtomic | NSDataWritingFileProtectionComplete error:nil];
}

static NSString *DKRecord(NSDictionary *state, NSString *day, NSString *uid) {
    return state[@"records"][[NSString stringWithFormat:@"%@/%@", day, uid]];
}

static BOOL DKMark(NSString *account, NSString *day, NSString *uid, NSString *status) {
    NSMutableDictionary *state = DKLoad(account);
    NSMutableDictionary *history = [state[@"records"] mutableCopy] ?: [NSMutableDictionary dictionary];
    history[[NSString stringWithFormat:@"%@/%@", day, uid]] = status;
    state[@"records"] = history;
    return state && DKStore(state);
}

static NSArray *DKContactRows(id rows, NSString *account, BOOL mutualOnly, NSString *onlyPeer, BOOL *identified) {
    if ([rows isKindOfClass:NSDictionary.class]) rows = DKFirst(rows, @[@"friends", @"users", @"userList", @"data"]);
    if (![rows isKindOfClass:NSArray.class]) { DKIMCount(@"contacts_unreadable"); return nil; }
    DKIMCount(mutualOnly ? @"mutual_list" : @"local_list");
    if (![rows count]) DKIMCount(@"contacts_empty");
    NSArray *uidKeys = @[@"userID", @"uid", @"userId", @"user_id"];
    NSArray *names = @[@"nickname", @"nickName", @"displayName", @"name", @"display_name"];
    NSArray *notes = @[@"alias", @"remarkName", @"remark", @"remark_name"];
    NSArray *dayKeys = @[@"flameDays", @"streakDays", @"streakCount"];
    NSArray *activeKeys = @[@"hasFlame", @"isFlameFriend"];
    BOOL detected = NO;
    BOOL hasFlag = NO, hasDays = NO, hasInfo = NO;
    NSMutableArray *result = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id row in rows) {
        id user = DKFirst(row, @[@"user", @"userModel", @"imUser", @"userInfo"]) ?: row;
        NSString *uid = DKUID(DKFirst(user, uidKeys)) ?: DKUID(DKFirst(row, uidKeys)) ?: DKUID(row);
        if (!uid || [uid isEqual:account] || [seen containsObject:uid]) continue;
        *identified = YES;
        if (onlyPeer && ![uid isEqual:onlyPeer]) continue;
        id friendFlag = DKFirst(user, @[@"isMutualFollow", @"isFriend"]);
        id follow = DKFirst(user, @[@"followStatus", @"follow_status"]);
        id follower = DKFirst(user, @[@"followerStatus", @"follower_status"]);
        BOOL mutual = [friendFlag boolValue] || [follow integerValue] == 2 ||
            ([follow integerValue] == 1 && [follower integerValue] == 1) || (mutualOnly && !friendFlag && !follow);
        if (!mutual) continue;
        id info = DKFirst(row, @[@"streakInfo", @"flameInfo"]) ?: DKFirst(user, @[@"streakInfo", @"flameInfo"]);
        NSInteger days = [DKFirst(row, dayKeys) ?: DKFirst(user, dayKeys) ?: DKFirst(info, @[@"days", @"streakDays", @"streakCount"]) integerValue];
        id flag = DKFirst(row, activeKeys) ?: DKFirst(user, activeKeys) ?: DKFirst(info, activeKeys);
        hasFlag |= flag != nil;
        hasDays |= days > 0;
        hasInfo |= info != nil;
        int active = flag ? (int)[flag boolValue] : -1;
        BOOL confirmed = DKFlameFriend(mutual, active, days);
        if (!confirmed && (active >= 0 || days < 0)) continue;
        detected |= confirmed;
        [seen addObject:uid];
        NSString *name = DKString(DKFirst(user, names)) ?: DKString(DKFirst(row, names));
        NSString *remark = DKString(DKFirst(user, notes)) ?: DKString(DKFirst(row, notes));
        id picture = DKFirst(user, @[@"avatarThumb", @"avatarSmall", @"avatarURL", @"avatarMedium"]);
        id urls = DKFirst(picture, @[@"originURLList", @"urlList", @"url_list"]) ?: picture;
        NSString *url = DKString([urls isKindOfClass:NSArray.class] ? [urls firstObject] : urls);
        [result addObject:@{@"id":uid, @"name":name ?: (remark.length ? @"" : uid), @"remark":remark ?: @"",
                            @"days":@(MAX(days,0)), @"confirmed":@(confirmed),
                            @"avatar":[url hasPrefix:@"https://"] ? url : @""}];
        if (onlyPeer) break;
    }
    if (hasFlag) DKIMCount(@"flame_flag_seen");
    if (hasDays) DKIMCount(@"positive_days_seen");
    if (hasInfo) DKIMCount(@"streak_info_seen");
    DKIMCount(detected ? @"flame_filter_matched" : result.count ? @"mutual_without_streak" : @"flame_filter_empty");
    return result;
}

static NSArray *DKFriends(NSString *account, NSString *onlyPeer) {
    DKIMCount(@"friends_read");
    id db = DKContacts();
    if (![DKAccountForDB(db) isEqual:account]) return nil;
    SEL fetch = NSSelectorFromString(@"fetchFriendUsersWithLimits:readScene:");
    SEL local = NSSelectorFromString(@"localContactListWithReadScene:");
    NSArray *result = nil;
    BOOL identified = NO;
    if (DKMediaMethod([db class], fetch, "@qq")) {
        id rows = ((id (*)(id, SEL, long long, long long))objc_msgSend)(db, fetch, 10000, 0);
        result = DKContactRows(rows, account, YES, onlyPeer, &identified);
    }
    // A negative relationship or streak from the mutual feed must not be
    // overwritten with stale/unknown data from the broader local list.
    if (!identified && DKMediaMethod([db class], local, "@q")) {
        id rows = ((id (*)(id, SEL, long long))objc_msgSend)(db, local, 0);
        result = DKContactRows(rows, account, NO, onlyPeer, &identified);
    }
    return [DKAccountForDB(db) isEqual:account] ? result : nil;
}

// Require a real local one-to-one conversation on the same IM root as the
// sender. This lookup cannot create a conversation or mark messages as read.
static id DKDirectChat(id manager, id sender, NSString *account, NSString *peer) {
    id root = DKMediaValue(sender, @"sdkRoot");
    if (!root || !manager || manager != DKManagerForSender(sender, account)) { DKIMCount(@"root_not_ready"); return nil; }
    SEL getID = NSSelectorFromString(@"conversationIDFor1to1ChatWithOtherUserID:inbox:");
    SEL exists = NSSelectorFromString(@"conversationExitsInDB:");
    SEL other = NSSelectorFromString(@"otherUserIDFor1to1ChatWithConversationID:");
    Class cls = [manager class];
    if (!DKMediaMethod(cls, getID, "@qi") || !DKMediaMethod(cls, exists, "B@") || !DKMediaMethod(cls, other, "q@")) return nil;
    NSString *cid = DKString(((id (*)(id, SEL, long long, int))objc_msgSend)(manager, getID, peer.longLongValue, 0));
    if (!cid.length || !((BOOL (*)(id, SEL, id))objc_msgSend)(manager, exists, cid) ||
        ((long long (*)(id, SEL, id))objc_msgSend)(manager, other, cid) != peer.longLongValue) return nil;
    DKIMCount(@"existing_peer_verified");
    Class conversation = NSClassFromString(@"TIMXOConversation");
    SEL cached = NSSelectorFromString(@"cachedInstanceWithRootObject:identifier:");
    id chat = nil;
    if (DKMediaMethod(object_getClass(conversation), cached, "@@@"))
        chat = ((id (*)(id, SEL, id, id))objc_msgSend)(conversation, cached, root, cid);
    SEL fetch = NSSelectorFromString(@"fetchConversationsWithIdentifiers:");
    if (!chat && DKMediaMethod(cls, fetch, "@@")) {
        id rows = ((id (*)(id, SEL, id))objc_msgSend)(manager, fetch, @[cid]);
        if ([rows isKindOfClass:NSArray.class]) chat = [rows firstObject];
        if ([rows isKindOfClass:NSDictionary.class]) chat = rows[cid];
    }
    SEL inst = NSSelectorFromString(@"instanceWithRootObject:identifier:");
    if (!chat && DKMediaMethod(object_getClass(conversation), inst, "@@@")) {
        chat = ((id (*)(id, SEL, id, id))objc_msgSend)(conversation, inst, root, cid);
    }
    if (![chat isKindOfClass:conversation] || ![DKRead(chat, @"identifier") isEqual:cid] ||
        ![DKRead(chat, @"is1to1Chat") boolValue] || [DKRead(chat, @"isGroupChat") boolValue] ||
        ![DKRead(chat, @"isCurrentUserAParticipant") boolValue]) return nil;
    NSDictionary *map = DKRead(chat, @"participantsMap");
    BOOL hasMap = [map isKindOfClass:NSDictionary.class] && map.count > 0;
    BOOL hasAccount = hasMap && (map[account] || map[@(account.longLongValue)]);
    BOOL hasPeer = hasMap && (map[peer] || map[@(peer.longLongValue)]);
    NSArray<NSString *> *cidParts = [cid componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet];
    BOOL cidHasAccount = [cidParts containsObject:account];
    BOOL cidHasPeer = [cidParts containsObject:peer];
    if (!DKFlameDirectParticipantsValid(hasMap, hasAccount, hasPeer, YES, cidHasAccount, cidHasPeer)) return nil;
    if (!hasMap) DKIMCount(@"direct_chat_cid_fallback");
    DKIMCount(@"direct_chat_verified");
    return chat;
}

static NSString *DKControlPrefix(void) {
    // Re-signing may remove the registered scheme. Never link to another app.
    for (NSDictionary *entry in [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleURLTypes"]) {
        for (NSString *scheme in entry[@"CFBundleURLSchemes"]) {
            if ([scheme isEqual:@"snssdk1128"] || [scheme isEqual:@"douyin"])
                return [scheme stringByAppendingString:@"://dye-flame/run#"];
        }
    }
    return nil;
}

static void DKControlNotice(NSString *message) {
    DKPromptContent *content = [DKPromptContent new];
    content.title = @"续火花";
    content.subtitle = message;
    content.tone = DKPromptToneInformation;
    DKPromptPostResult(content, nil, @"DYeFlameControl");
}

@interface DKFlameRuntime ()
@property(nonatomic, copy) NSString *pendingControl;
- (void)runPendingControl;
@property(nonatomic, copy, readwrite) NSString *notice;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) NSMutableArray *queue;
@property(nonatomic, copy) NSString *owner, *day, *text, *request, *cid, *peer;
@property(nonatomic) BOOL manual, fromControl;
@property(nonatomic) NSUInteger skipped, sent;
@property(nonatomic, copy) NSString *skipReason;
@property(nonatomic, weak) id pendingSender;
@property(nonatomic, strong) NSMutableDictionary *formats;
@end

@implementation DKFlameRuntime
+ (instancetype)shared {
    static DKFlameRuntime *runtime;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        runtime = [DKFlameRuntime new];
        runtime.formats = [NSMutableDictionary dictionary];
    });
    return runtime;
}

#if DK_ENABLE_DIAGNOSTICS
- (BOOL)hasTextFormat:(NSString *)account {
    return self.formats[account] != nil || [DKLoad(account)[@"textType"] longLongValue] > 0;
}
#endif

- (void)learnTextTypeFromObject:(id)obj account:(NSString *)account {
    if (!obj || !account.length) return;
    id content = DKRead(obj, @"content") ?: DKRead(obj, @"messageContentDict");
    NSNumber *type = DKRead(obj, @"messageType");
    if ([content isKindOfClass:NSDictionary.class] && DKString(content[@"text"]).length &&
        !content[@"image"] && !content[@"video"] && !content[@"sticker"] && !content[@"aweme"] &&
        [type isKindOfClass:NSNumber.class] && type.longLongValue > 0) {
        self.formats[account] = type;
        NSURL *url = DKStoreURL(account);
        if (url && [NSFileManager.defaultManager fileExistsAtPath:url.path]) {
            NSMutableDictionary *state = DKLoad(account);
            if (state && ![state[@"textType"] isEqual:type]) {
                state[@"textType"] = type;
                DKStore(state);
            }
        }
    }
}

- (void)observeOutgoingModel:(id)model {
    if (!model) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            NSString *account = self.account;
            if (account && !self.formats[account]) {
                [self learnTextTypeFromObject:model account:account];
            }
        } @catch (__unused NSException *exception) {}
    });
}
- (BOOL)busy { return self.queue != nil; }

- (NSString *)account {
    @try { return DKAccountForDB(DKContacts()); }
    @catch (__unused NSException *error) { return nil; }
}

- (NSArray *)friendsFor:(NSString *)account {
    @try { return DKFriends(account, nil); }
    @catch (__unused NSException *error) { return nil; }
}

- (NSDictionary *)settingsFor:(NSString *)account {
    return [account isEqual:self.account] ? DKLoad(account) : nil;
}

- (BOOL)save:(NSDictionary *)settings account:(NSString *)account {
    NSMutableDictionary *state = [[self settingsFor:account] mutableCopy];
    if (!state) return NO;
    if (![state[@"text"] isEqual:settings[@"text"]] ||
        ![[NSSet setWithArray:state[@"peers"]] isEqualToSet:[NSSet setWithArray:settings[@"peers"]]] ||
        ![[NSSet setWithArray:state[@"approvedUnknown"] ?: @[]] isEqualToSet:[NSSet setWithArray:settings[@"approvedUnknown"] ?: @[]]])
        [state removeObjectForKey:@"controlKey"];
    for (NSString *key in @[@"text", @"enabled", @"peers", @"minute", @"approvedUnknown"]) state[key] = settings[key];
    if (self.formats[account]) state[@"textType"] = self.formats[account];
    if (![state[@"enabled"] boolValue]) [state removeObjectForKey:@"attempt"];
    if (!DKStore(state)) return NO;
    if (self.busy && ![state[@"enabled"] boolValue]) [self.queue removeAllObjects];
    dispatch_async(dispatch_get_main_queue(), ^{ [self schedule]; });
    return YES;
}

- (NSString *)createControlLinkFor:(NSString *)account {
    NSString *prefix = DKControlPrefix();
    NSMutableDictionary *state = [[self settingsFor:account] mutableCopy];
    if (!prefix || ![state[@"peers"] count] || ![state[@"text"] length]) return nil;
    if (!state[@"controlKey"]) {
        state[@"controlKey"] = NSUUID.UUID.UUIDString;
        if (!DKStore(state)) return nil;
    }
    return [prefix stringByAppendingString:state[@"controlKey"]];
}

- (BOOL)revokeControlFor:(NSString *)account {
    NSMutableDictionary *state = [[self settingsFor:account] mutableCopy];
    if (!state) return NO;
    [state removeObjectForKey:@"controlKey"];
    return DKStore(state);
}

- (BOOL)handleControlURL:(NSURL *)url {
    if (![url.host isEqualToString:@"dye-flame"]) return NO;
    // An opaque revocable key only. Never accept recipients, text or options
    // from a URL. Compare the entire URL, including its original encoding.
    NSString *prefix = DKControlPrefix();
    NSString *raw = url.absoluteString;
    if (!prefix || ![raw hasPrefix:prefix] || raw.length != prefix.length + 36) return YES;
    NSString *key = [raw substringFromIndex:prefix.length];
    if (![[[NSUUID alloc] initWithUUIDString:key].UUIDString isEqual:key] || self.busy || self.pendingControl) return YES;
    self.pendingControl = key;
    [self runPendingControl];
    if (self.pendingControl) {
        // Cold start waits for the foreground and service creation callbacks.
        // Expire instead of replaying a tap on the next launch or login.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (![self.pendingControl isEqual:key]) return;
            self.pendingControl = nil;
            DKControlNotice(@"私信服务未就绪，请打开消息页后再点控制中心。");
        });
    }
    return YES;
}

- (void)runPendingControl {
    if (!self.pendingControl || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    NSString *account = self.account;
    if (!account) return;
    NSDictionary *state = [self settingsFor:account];
    if (![DKString(state[@"controlKey"]) isEqual:self.pendingControl] || ![state[@"peers"] count] || self.busy) {
        self.pendingControl = nil;
        DKIMCount(@"control_ignored");
        DKControlNotice(@"当前账号的链接已失效或名单为空，请重新配置。");
        return;
    }
    if (!DKSenderForAccount(account)) return;
    self.pendingControl = nil;
    // Fall back to standard Douyin plain-text messageType when not yet observed.
    self.fromControl = YES;
    DKIMCount(@"control_started");
    DKControlNotice(@"正在核对已保存的好友与今日互动。");
    [self start:state[@"peers"] account:account text:state[@"text"] manual:YES];
}

- (NSDictionary *)todayRecordsFor:(NSString *)account {
    NSDictionary *state = [self settingsFor:account];
    NSString *prefix = [DKDay() stringByAppendingString:@"/"];
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *key in state[@"records"]) {
        if ([key hasPrefix:prefix]) result[[key substringFromIndex:prefix.length]] = state[@"records"][key];
    }
    return result;
}

- (void)changed {
    [NSNotificationCenter.defaultCenter postNotificationName:kChange object:self];
}

- (void)stop:(NSString *)message {
    if (self.fromControl || self.manual) {
        DKControlNotice(message);
        self.fromControl = NO;
        self.manual = NO;
    }
    self.notice = message;
    self.request = nil;
    self.queue = nil;
    self.peer = nil;
    self.text = nil;
    self.cid = nil;
    self.owner = nil;
    [self changed];
}

- (void)skipPeer:(NSString *)reason {
    self.skipped++;
    self.skipReason = reason;
    dispatch_async(dispatch_get_main_queue(), ^{ [self next]; });
}

- (void)next {
    if (!self.busy || self.request) return;
    if (!self.queue.count) {
        NSString *result = [NSString stringWithFormat:@"已收到 %lu 人的发送回执。", (unsigned long)self.sent];
        if (self.skipped) result = [result stringByAppendingFormat:@"跳过 %lu 人。%@", (unsigned long)self.skipped, self.skipReason];
        [self stop:result];
        return;
    }
    NSString *peer = self.queue.firstObject;
    [self.queue removeObjectAtIndex:0];
    NSString *owner = self.owner;
    if (![self.day isEqual:DKDay()] || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self stop:@"日期或前台状态发生变化，已停止。"]; return;
    }
    @try {
        NSDictionary *state = [self settingsFor:owner];
        if (!state || ![state[@"text"] isEqual:self.text] || ![state[@"peers"] containsObject:peer] ||
            (!self.manual && ![state[@"enabled"] boolValue])) {
            [self stop:@"账号或设置已变化，已停止。"]; return;
        }
        NSString *existing = DKRecord(state, self.day, peer);
        if (existing && !(self.manual && [existing isEqual:@"失败"])) {
            [self skipPeer:@"已有今日记录，未重复发送。"];
            return;
        }
        NSDictionary *row = DKFriends(owner, peer).firstObject;
        BOOL live = DKFlameEligible([row[@"id"] isEqual:peer], [row[@"confirmed"] boolValue] ? 1 : -1,
                                    [row[@"days"] integerValue], [state[@"approvedUnknown"] containsObject:peer]);
        if (!live) { [self skipPeer:@"好友关系或火花状态已变化，请刷新列表。"]; return; }
        id sender = DKSenderForAccount(owner);
        if (!sender) { DKIMCount(@"root_not_ready"); [self stop:@"私信服务尚未就绪，请先打开一次好友单聊。"]; return; }
        id chat = DKDirectChat(DKManagerForSender(sender, owner), sender, owner, peer);
        if (!chat) { DKIMCount(@"direct_chat_unverified"); [self skipPeer:@"请先打开对应的单聊。"]; return; }
        id last = DKRead(chat, @"lastMessage");
        if (last && !self.formats[owner]) [self learnTextTypeFromObject:last account:owner];
        NSDate *date = DKRead(last, @"serverCreatedAt") ?: DKRead(last, @"createdAt");
        if (![date isKindOfClass:NSDate.class] || date.timeIntervalSince1970 <= 0 || date.timeIntervalSinceNow > 0) {
            DKIMCount(@"interaction_unknown");
            [self skipPeer:@"无法确认今日互动状态。"]; return;
        }
        BOOL idle = [date compare:[NSCalendar.currentCalendar startOfDayForDate:NSDate.date]] == NSOrderedAscending;
        BOOL lastFromOwner = [DKUID(DKFirst(last, @[@"sender", @"senderID", @"senderUid", @"fromUid"])) isEqual:owner];
        BOOL needsSend = DKFlameTodayNeedsSend(YES, idle, lastFromOwner);
        DKIMCount(idle ? @"interaction_idle" : lastFromOwner ? @"interaction_today_owner" : @"interaction_today_peer");
        if (!needsSend) {
            if (!DKMark(owner, self.day, peer, @"今日已互动")) { [self stop:@"记录保存失败，已停止。"]; return; }
            [self changed];
            [self skipPeer:@"今日已互动。"];
            return;
        }
        NSNumber *type = self.formats[owner] ?: state[@"textType"];
        Class cls = NSClassFromString(@"IESIMSendMessageModel");
        SEL init = NSSelectorFromString(@"initWithConversationId:");
        SEL send = NSSelectorFromString(@"sendMessage:");
        SEL setType = NSSelectorFromString(@"setMessageType:");
        SEL setContent = NSSelectorFromString(@"setMessageContentDict:");
        SEL setID = NSSelectorFromString(@"setPreferMessageId:");
        if (!gReceiptInstalled || !DKMediaMethod([sender class], send, "@@") || !DKMediaMethod(cls, init, "@@") ||
            !DKMediaMethod(cls, setType, "vq") || !DKMediaMethod(cls, setContent, "v@") || !DKMediaMethod(cls, setID, "v@")) {
            [self stop:@"当前版本的发送或回执接口不匹配，未发送。"]; return;
        }
        if (type.longLongValue <= 0) {
            type = @(kDKFlameDefaultTextMessageType);
            DKIMCount(@"text_format_default_used");
        }
        NSString *cid = DKRead(chat, @"identifier");
        id model = [[cls alloc] initWithConversationId:cid];
        if (!model) { [self stop:@"无法创建原生文字消息，已停止。"]; return; }
        NSString *request = NSUUID.UUID.UUIDString;
        ((void (*)(id, SEL, long long))objc_msgSend)(model, setType, type.longLongValue);
        ((void (*)(id, SEL, id))objc_msgSend)(model, setContent, @{@"text":self.text});
        ((void (*)(id, SEL, id))objc_msgSend)(model, setID, request);
        NSString *current = self.account;
        if (!DKFlameMaySend(owner.longLongValue, current.longLongValue, peer.longLongValue,
                            [state[@"peers"] containsObject:peer], live, chat != nil,
                            existing != nil && !(self.manual && [existing isEqual:@"失败"]), needsSend)
            || ![self.day isEqual:DKDay()] || !DKMark(owner, self.day, peer, @"待确认")) {
            [self stop:@"账号或记录不符，已停止。"]; return;
        }
        self.pendingSender = sender;
        self.cid = cid;
        self.peer = peer;
        self.request = request;
        id outgoing = ((id (*)(id, SEL, id))objc_msgSend)(sender, send, model);
        NSString *identifier = DKString(DKRead(outgoing, @"identifier"));
        if (identifier.length) self.request = identifier;
        NSString *token = self.request;
        [self changed];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if ([self.request isEqual:token]) { DKIMCount(@"receipt_timeout"); [self stop:@"未收到可确认的回执，今日不再重复发送。"]; }
        });
    } @catch (__unused NSException *error) {
        [self stop:@"原生服务异常，已停止。请在会话中核对结果。"];
    }
}

- (void)start:(NSArray *)peers account:(NSString *)account text:(NSString *)text manual:(BOOL)manual {
    if (self.busy || !peers.count || !text.length || ![account isEqual:self.account]) {
        self.fromControl = NO;
        return;
    }
    if (manual) {
        NSMutableDictionary *state = DKLoad(account);
        if ([state[@"enabled"] boolValue]) {
            // One confirmed manual batch also consumes today's scheduled opportunity.
            state[@"attempt"] = DKDay();
            if (!DKStore(state)) { [self stop:@"本地记录不可写，已停止。"]; return; }
        }
    }
    self.sent = self.skipped = 0;
    self.skipReason = nil;
    self.owner = account;
    self.day = DKDay();
    self.text = text;
    self.manual = manual;
    self.queue = [peers mutableCopy];
    self.notice = @"正在逐一核对今日互动和原生回执";
    [self next];
}

- (void)receipt:(id)message conversation:(id)conversation response:(id)response error:(id)error sender:(id)sender {
    @try {
        NSString *account = self.account;
        NSString *mid = DKString(DKRead(message, @"identifier"));
        NSString *cid = DKString(conversation) ?: DKString(DKRead(conversation, @"identifier"));
        BOOL ours = self.request && [self.request isEqual:mid];
        if (ours && (![self.owner isEqual:account] || ![self.cid isEqual:cid] || sender != self.pendingSender)) {
            DKIMCount(@"receipt_mismatch");
            [self stop:@"回执与账号或会话不匹配，已停止。"]; return;
        }
        if (!account) return;
        if (!ours && self.formats[account]) return;
        id status = DKFirst(response, @[@"statusCode", @"status_code", @"status", @"code"]);
        BOOL hasStatus = status != nil && status != NSNull.null;
        BOOL isNumeric = NO;
        long long statusCode = 0;
        if ([status isKindOfClass:NSNumber.class]) {
            isNumeric = YES;
            statusCode = [status longLongValue];
        } else if ([status isKindOfClass:NSString.class]) {
            NSString *trimmed = [(NSString *)status stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (trimmed.length) {
                NSScanner *scanner = [NSScanner scannerWithString:trimmed];
                isNumeric = [scanner scanLongLong:&statusCode] && scanner.isAtEnd;
            }
        }
        BOOL accepted = DKFlameReceiptStatusAccepted(hasStatus, isNumeric, statusCode);
        long long serverID = [DKFirst(message, @[@"serverMessageID", @"serverMessageId", @"svrMessageId", @"server_message_id"]) longLongValue];
        if (serverID <= 0) {
            serverID = [DKFirst(response, @[@"serverMessageId", @"serverMessageID", @"server_message_id", @"messageId", @"msgId"]) longLongValue];
        }
        long long msgSender = DKUID(DKFirst(message, @[@"sender", @"senderID", @"senderUid", @"fromUid"])).longLongValue;
        id msgStatus = DKFirst(message, @[@"status", @"sendStatus", @"messageStatus"]);
        BOOL statusSent = [msgStatus isKindOfClass:NSNumber.class] && ([msgStatus integerValue] == 2 || [msgStatus integerValue] == 5);
        BOOL confirmed = DKFlameReceiptConfirmed(response && response != NSNull.null, error != nil, accepted,
            serverID, account.longLongValue, msgSender, ours, statusSent);
        if (ours) DKIMCount(error ? @"receipt_failed" : confirmed ? @"receipt_verified" : @"receipt_uncertain");
        if (ours) {
            if (error) {
                DKMark(account, self.day, self.peer, @"失败");
                [self stop:@"抖音未接受消息，已停止。请在原生会话检查提示。"]; return;
            }
            if (!confirmed) {
                // First callback (e.g. didReceiveResponse: before didReceiveAsyncResponse:) may arrive before
                // serverMessageID is populated on the message object. Wait for a follow-up callback or DB sync.
                NSString *token = self.request;
                NSString *pendingOwner = self.owner;
                NSString *pendingPeer = self.peer;
                id pendingSender = self.pendingSender;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    if (![self.request isEqual:token] || ![self.owner isEqual:pendingOwner] || ![self.peer isEqual:pendingPeer]) return;
                    @try {
                        id chatObj = DKDirectChat(DKManagerForSender(pendingSender, pendingOwner), pendingSender, pendingOwner, pendingPeer);
                        id lastMsg = DKRead(chatObj, @"lastMessage");
                        NSString *lastMid = DKString(DKRead(lastMsg, @"identifier"));
                        long long lastSvrID = [DKFirst(lastMsg, @[@"serverMessageID", @"serverMessageId", @"svrMessageId", @"server_message_id"]) longLongValue];
                        BOOL sameMsg = lastMid.length && [lastMid isEqual:token];
                        BOOL byOwner = [DKUID(DKFirst(lastMsg, @[@"sender", @"senderID", @"senderUid", @"fromUid"])) isEqual:pendingOwner];
                        if (sameMsg && (lastSvrID > 0 || byOwner)) {
                            DKIMCount(@"receipt_verified_db");
                            if (!DKMark(pendingOwner, self.day, pendingPeer, @"今日已发送")) { [self stop:@"回执保存失败，已停止。"]; return; }
                            self.sent++;
                            self.request = nil;
                            [self changed];
                            dispatch_async(dispatch_get_main_queue(), ^{ [self next]; });
                        }
                    } @catch (__unused NSException *e) {}
                });
                return;
            }
            if (!DKMark(account, self.day, self.peer, @"今日已发送")) { [self stop:@"回执保存失败，已停止。"]; return; }
            self.sent++;
            self.request = nil;
            [self changed];
            dispatch_async(dispatch_get_main_queue(), ^{ [self next]; });
            return;
        }
        // Learn the type only from an acknowledged native plain-text message.
        // Message bodies and friend names never enter storage or diagnostics.
        if (!confirmed) return;
        [self learnTextTypeFromObject:message account:account];
    } @catch (__unused NSException *exception) {
        if (self.busy) [self stop:@"无法读取发送回执，已停止。"];
    }
}

- (void)schedule {
    [self.timer invalidate];
    self.timer = nil;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    NSString *account = self.account;
    NSMutableDictionary *state = DKLoad(account);
    if (![state[@"enabled"] boolValue] || ![state[@"peers"] count]) return;
    NSInteger minute = [state[@"minute"] integerValue];
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *now = NSDate.date;
    NSDateComponents *c = [cal components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:now];
    NSString *day = DKDay();
    if (DKFlameDue([state[@"enabled"] boolValue], (int)minute, (int)(c.hour * 60 + c.minute), [state[@"attempt"] isEqual:day]) && !self.busy) {
        state[@"attempt"] = day;
        if (!DKStore(state)) { [self stop:@"本地记录不可写，已停止。"]; return; }
        [self start:state[@"peers"] account:account text:state[@"text"] manual:NO];
    }
    NSDate *next = [cal nextDateAfterDate:now matchingHour:minute / 60 minute:minute % 60 second:0 options:NSCalendarMatchNextTime];
    if (next) {
        self.timer = [NSTimer scheduledTimerWithTimeInterval:MAX(1., next.timeIntervalSinceNow) repeats:NO block:^(__unused NSTimer *timer) {
            [[DKFlameRuntime shared] schedule];
        }];
    }
}
@end

static void DKReceipt(id sender, id message, id chat, id response, id error) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gSender = sender;
        [[DKFlameRuntime shared] receipt:message conversation:chat response:response error:error sender:sender];
    });
}

%group DKFlameContactsHook
%hook AWEIMUserDBManager
- (id)init {
    id contacts = %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        gContacts = contacts;
        [DKFlameRuntime.shared runPendingControl];
    });
    return contacts;
}
%end
%end

%group DKFlameManagerHook
%hook TIMXOConversationManager
- (id)initWithRootObject:(id)root {
    id manager = %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!manager || !root) return;
        gManager = manager;
        [gManagersByRoot setObject:manager forKey:root];
        [DKFlameRuntime.shared runPendingControl];
    });
    return manager;
}
%end
%end

%group DKFlameSenderHook
%hook IESIMMessageSender
- (id)init {
    id sender = %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sender) return;
        gSender = sender;
        [gSenders addObject:sender];
        [DKFlameRuntime.shared runPendingControl];
    });
    return sender;
}
%end
%end

%group DKFlameResponseHook
%hook IESIMMessageSender
- (void)message:(id)message inConversation:(id)chat didReceiveResponse:(id)response error:(id)error {
    %orig;
    DKIMCount(error ? @"native_receipt_error" : response ? @"native_receipt_response" : @"native_receipt_empty");
    DKReceipt(self, message, chat, response, error);
}
%end
%end
%group DKFlameAsyncResponseHook
%hook IESIMMessageSender
- (void)message:(id)message inConversation:(id)chat didReceiveAsyncResponse:(id)response error:(id)error {
    %orig;
    DKIMCount(error ? @"native_receipt_error" : response ? @"native_receipt_response" : @"native_receipt_empty");
    DKReceipt(self, message, chat, response, error);
}
%end
%end

%group DKFlameSendObservation
%hook IESIMMessageSender
- (id)sendMessage:(id)model {
    DKIMCount(@"send_called");
    [DKFlameRuntime.shared observeOutgoingModel:model];
    id value = %orig;
    DKIMCount(value ? @"send_returned" : @"send_returned_nil");
    return value;
}
%end
%end

%group DKFlameAsyncObservation
%hook IESIMMessageSender
- (void)asyncSendMessage:(id)model completion:(id)completion {
    DKIMCount(@"async_send_called");
    [DKFlameRuntime.shared observeOutgoingModel:model];
    %orig;
}
%end
%end

%ctor {
    gManagersByRoot = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality
                                           valueOptions:NSPointerFunctionsWeakMemory];
    gSenders = [NSHashTable weakObjectsHashTable];
    Class manager = NSClassFromString(@"TIMXOConversationManager");
    Class sender = NSClassFromString(@"IESIMMessageSender");
    if (DKMediaMethod(sender, @selector(sendMessage:), "@@")) {
        %init(DKFlameSendObservation);
    }
    if (DKMediaMethod(sender, @selector(asyncSendMessage:completion:), "v@@")) {
        %init(DKFlameAsyncObservation);
    }
    if (DKMediaMethod(NSClassFromString(@"AWEIMUserDBManager"), @selector(init), "@")) {
        %init(DKFlameContactsHook);
    }
    if (DKMediaMethod(manager, @selector(initWithRootObject:), "@@")) {
        %init(DKFlameManagerHook);
    }
    if (DKMediaMethod(sender, @selector(init), "@")) {
        %init(DKFlameSenderHook);
    }
    if (DKMediaMethod(sender, @selector(message:inConversation:didReceiveResponse:error:), "v@@@@")) {
        %init(DKFlameResponseHook);
        gReceiptInstalled = YES;
    }
    if (DKMediaMethod(sender, @selector(message:inConversation:didReceiveAsyncResponse:error:), "v@@@@")) {
        %init(DKFlameAsyncResponseHook);
        gReceiptInstalled = YES;
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            DKFlameRuntime *runtime = DKFlameRuntime.shared;
            runtime.pendingControl = nil;
            if (runtime.busy) [runtime.queue removeAllObjects];
        }];
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification, UIApplicationSignificantTimeChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *note) {
                [DKFlameRuntime.shared runPendingControl];
                [DKFlameRuntime.shared schedule];
            }];
    }
}
