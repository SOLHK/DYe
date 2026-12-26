//
//  DKDebugInspector.h
//  DYKiller
//

#ifndef DKDebugInspector_h
#define DKDebugInspector_h

#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

void DKDebugInspectorRefreshOverlay(void);
void DKDebugInspectorUpdateWrench(void);
void DKDebugInspectorPresentExportMenu(UIViewController *presenter, UIView *sourceView);

#ifdef __cplusplus
}
#endif

#endif /* DKDebugInspector_h */
