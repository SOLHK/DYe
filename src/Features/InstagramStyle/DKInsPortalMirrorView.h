#pragma once
#import <UIKit/UIKit.h>

@interface DKInsPortalMirrorView : UIView
@property (nonatomic, weak) UIView *sourceView;
@property (nonatomic, readonly) BOOL portalSupported;
- (void)clearPortal;
@end
