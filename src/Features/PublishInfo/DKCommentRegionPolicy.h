#pragma once
#include <stdbool.h>
#include <string.h>

static inline bool DKCommentRegionMatches(const char *expected, const char *province, const char *city) {
    if (!province || !*province) return false;
    return !expected || !*expected || !strcmp(expected, province) || (city && !strcmp(expected, city));
}

static inline bool DKCommentMunicipality(const char *name) {
    return name && (!strcmp(name, "北京") || !strcmp(name, "天津") ||
                    !strcmp(name, "上海") || !strcmp(name, "重庆"));
}

static inline bool DKCommentMayUseCode(bool isIPCode, bool hasPublicPlace, const char *code) {
    if (!isIPCode && !hasPublicPlace) return false;
    if (!code || strlen(code) != 6) return false;
    return strspn(code, "0123456789") == 6;
}
