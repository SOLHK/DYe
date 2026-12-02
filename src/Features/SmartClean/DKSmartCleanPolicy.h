#ifndef DKSmartCleanPolicy_h
#define DKSmartCleanPolicy_h

#import "DKSmartClean.h"
#import "DKSettingsValue.h"

#ifdef __cplusplus
extern "C" {
#endif

extern NSString *const DKSmartCleanSettingsKey;
extern NSString *const DKSmartCleanEnabledKey;
extern NSString *const DKSmartCleanModeKey;
extern NSString *const DKSmartCleanSelectionKey;
extern NSString *const DKSmartCleanManualSceneKey;

DKSmartCleanMode DKSmartCleanCurrentMode(void);
NSArray<NSNumber *> *DKSmartCleanSupportedScenes(void);
NSString *DKSmartCleanSceneTitle(DKSmartCleanScene scene);
NSArray<NSString *> *DKSmartCleanComponentsForScene(DKSmartCleanScene scene);
NSString *DKSmartCleanComponentTitle(NSString *component);
BOOL DKSmartCleanComponentAllowsOpacity(NSString *component);
NSString *DKSmartCleanVisibilityKey(DKSmartCleanScene scene, NSString *component);
NSString *DKSmartCleanOpacityKey(DKSmartCleanScene scene, NSString *component);
NSArray<DKSettingsValue *> *DKSmartCleanBackupValues(void);

void DKSmartCleanPolicyInvalidate(void);
void DKSmartCleanPolicyEnsureSchema(void);
void DKSmartCleanPolicyResetScene(DKSmartCleanScene scene);
void DKSmartCleanPolicyResetAll(void);

/// Resolves against an injected settings store, with the same validation as the live policy.
DKSmartCleanRule DKSmartCleanResolveWithStore(id<DKSettingsStore> store, DKSmartCleanScene scene, NSString *component);

#ifdef __cplusplus
}
#endif

#endif
