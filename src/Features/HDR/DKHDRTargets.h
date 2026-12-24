#pragma once
#import "DKHDRControls.h"
void DKHDRCollectTargets(UIViewController *page, DKHDRVisitor visit);
void DKHDRUpdateColors(UIViewController *page, unsigned mask, CGFloat exposure);
NSUInteger DKHDRBoundTargetCount(void);
