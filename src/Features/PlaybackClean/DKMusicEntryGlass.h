#ifndef DKMusicEntryGlass_h
#define DKMusicEntryGlass_h
#import <UIKit/UIKit.h>
#ifdef __cplusplus
extern "C" {
#endif
UIView *DKMusicEntryTarget(UIView *row);
void DKMusicEntryGlassSync(UIView *row, UIView *target, CGRect frame);
void DKMusicEntryGlassPrepareRow(UIView *row);
void DKMusicEntryGlassRestoreContent(UIView *content);
UIView *DKMusicEntryGlassHitTest(UIView *row, CGPoint point, UIEvent *event);
#ifdef __cplusplus
}
#endif
#endif
