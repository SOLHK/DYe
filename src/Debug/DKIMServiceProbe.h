#pragma once
#import <Foundation/Foundation.h>
#if DK_ENABLE_DIAGNOSTICS
#ifdef __cplusplus
extern "C" {
#endif
void DKIMProbeSetEnabled(BOOL enabled);
NSDictionary *DKIMServiceSnapshot(void);
#ifdef __cplusplus
}
#endif
#endif
