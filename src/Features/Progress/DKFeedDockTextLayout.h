#import <UIKit/UIKit.h>

// In the view's own coordinate system. Empty or unsupported views return CGRectNull.
CGRect DKFeedDockTextDrawingRect(UIView *view);

@interface DKFeedDockTextLayout : NSObject
@property (nonatomic, readonly) CGFloat contentBottom;
// The manual appearance offsets remain independent of the automatic 12pt placement.
- (CGFloat)contentBottomBeforeLeftLift:(CGFloat)left rightLift:(CGFloat)right relatedLift:(CGFloat)related;
- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related;
- (void)applyWithLift:(CGFloat)lift;
- (void)restore;
- (NSString *)geometryDescription;
- (NSString *(^)(void))geometryDescriptionSnapshot;
@end
