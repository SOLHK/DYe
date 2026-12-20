#pragma once
#include <stdbool.h>
#include <stdint.h>

static inline bool DKFlameFriend(bool mutual, int active, long days) {
    return mutual && (active < 0 ? days > 0 : active == 1);
}

// Missing metadata is not a positive streak. Only an individually approved
// mutual contact may use that path. An explicit negative always wins.
static inline bool DKFlameEligible(bool mutual, int active, long days, bool approvedUnknown) {
    return DKFlameFriend(mutual, active, days) ||
           (mutual && active < 0 && days == 0 && approvedUnknown);
}

static inline bool DKFlameMaySend(int64_t expected, int64_t current, int64_t peer, bool chosen,
                                  bool live, bool direct, bool recorded, bool knownIdle) {
    return expected > 0 && current == expected && peer > 0 && peer != current &&
           chosen && live && direct && !recorded && knownIdle;
}

static inline bool DKFlameDue(bool enabled, int schedule, int minute, bool attempted) {
    return enabled && !attempted && schedule >= 0 && schedule < 1440 && minute >= schedule;
}

static inline bool DKFlameConfirmed(bool response, bool error, bool accepted, int64_t serverID,
                                    int64_t account, int64_t sender) {
    return response && !error && accepted && serverID > 0 && account > 0 && sender == account;
}

enum {
    kDKFlameDefaultTextMessageType = 7
};

// On newer Douyin builds (e.g. 41.6+), a cached or locally fetched 1-to-1
// TIMXOConversation often has an unexpanded/empty participantsMap until the
// chat VC opens. When participantsMap is populated, both UIDs must be present;
// when empty/missing, accept only if currentUser is a participant and the 1-to-1
// conversation identifier encodes both account and peer UIDs.
static inline bool DKFlameDirectParticipantsValid(bool hasParticipantsMap, bool hasAccount, bool hasPeer,
                                                  bool isCurrentUserParticipant, bool cidHasAccount, bool cidHasPeer) {
    if (hasParticipantsMap) {
        return hasAccount && hasPeer;
    }
    return isCurrentUserParticipant && cidHasAccount && cidHasPeer;
}
