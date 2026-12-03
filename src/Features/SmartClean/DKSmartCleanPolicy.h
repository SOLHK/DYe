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
extern NSString *const DKSmartCleanLastActiveModeKey;
extern NSString *const DKSmartCleanSelectionKey;
extern NSString *const DKSmartCleanManualSceneKey;

DKSmartCleanMode DKSmartCleanCurrentMode(void);
DKSmartCleanMode DKSmartCleanLastActiveMode(void);
NSArray<NSNumber *> *DKSmartCleanSupportedScenes(void);
NSString *DKSmartCleanSceneTitle(DKSmartCleanScene scene);
NSArray<NSString *> *DKSmartCleanComponentsForScene(DKSmartCleanScene scene);
NSString *DKSmartCleanComponentTitle(NSString *component);
BOOL DKSmartCleanComponentAllowsOpacity(NSString *component);
BOOL DKSmartCleanComponentCollapsesLayout(NSString *component);
BOOL DKSmartCleanIsPersistentFeedBadge(NSString *component);
BOOL DKSmartCleanComponentIsImmersiveCore(DKSmartCleanScene scene, NSString *component);
NSString *DKSmartCleanVisibilityKey(DKSmartCleanScene scene, NSString *component);
NSString *DKSmartCleanOpacityKey(DKSmartCleanScene scene, NSString *component);
NSString *DKSmartCleanLegacyVisibilityKey(DKSmartCleanScene scene, NSString *component);
NSString *DKSmartCleanLegacyOpacityKey(DKSmartCleanScene scene, NSString *component);
NSArray<DKSettingsValue *> *DKSmartCleanBackupValues(void);

/// Mode/master-switch consistency helpers (selecting Light/Immersive/Custom enables SmartClean).
void DKSmartCleanApplyModeSelection(id<DKSettingsStore> store, DKSmartCleanMode mode);
void DKSmartCleanApplyMasterEnabled(id<DKSettingsStore> store, BOOL enabled);

/// Idempotent v1 -> v2 migration (preserves all Show/Hide/Inherit & opacity values in Custom zone).
BOOL DKSmartCleanMigrateStoreIfNeeded(id<DKSettingsStore> store);

/// Maps structured playback catalog identifiers (e.g. "microapp_anchor", "ec_shop") to SmartClean component IDs.
NSString *DKSmartCleanCategoryForCatalogIdentifier(NSString *identifier);

void DKSmartCleanPolicyInvalidate(void);
void DKSmartCleanPolicyEnsureSchema(void);
void DKSmartCleanPolicyResetScene(DKSmartCleanScene scene);
void DKSmartCleanPolicyResetAll(void);

/// Resolves against an injected settings store, with the same validation as the live policy.
DKSmartCleanRule DKSmartCleanResolveWithStore(id<DKSettingsStore> store, DKSmartCleanScene scene, NSString *component);
DKSmartCleanRule DKSmartCleanResolveWithStoreForState(id<DKSettingsStore> store, DKSmartCleanScene scene,
                                                      NSString *component, BOOL immersiveCoreActive);

#ifdef __cplusplus
}
#endif

#endif
