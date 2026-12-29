#import <UIKit/UIKit.h>
#import <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// In the view's own coordinate system. Empty or unsupported views return CGRectNull.
CGRect DKFeedDockTextDrawingRect(UIView *view);

typedef NS_OPTIONS(NSUInteger, DKFeedDockLaneMask) {
    DKFeedDockLaneNone    = 0,
    DKFeedDockLaneRelated = 1 << 0,
    DKFeedDockLaneLeft    = 1 << 1,
    DKFeedDockLaneRight   = 1 << 2,
    DKFeedDockLaneAll     = DKFeedDockLaneRelated | DKFeedDockLaneLeft | DKFeedDockLaneRight,
};

typedef struct {
    uint64_t fullMeasures;
    uint64_t partialLaneMeasures;
    uint64_t conservativeFallbacks;
    uint64_t prewarmMeasures;
    uint64_t prewarmHits;
    uint64_t labelCacheHits;
    uint64_t labelCacheMisses;
    uint64_t textKitExecutions;
    uint64_t totalMeasureUs;
    uint64_t maxMeasureUs;
} DKFeedDockTextLayoutMetrics;

DKFeedDockTextLayoutMetrics DKFeedDockTextLayoutGetMetrics(void);
void DKFeedDockTextLayoutResetMetrics(void);
void DKFeedDockTextLayoutRecordPrewarm(BOOL isHit);
NSString *DKFeedDockTextLayoutMetricsSummary(void);

#ifdef __cplusplus
}
#endif

@interface DKFeedDockTextLayout : NSObject
@property (nonatomic, readonly) CGFloat contentBottom;
@property (nonatomic, readonly) CGFloat leftGapCorrection;
@property (nonatomic, readonly) BOOL isConservative;
// The manual appearance offsets remain independent of the automatic 12pt placement.
- (CGFloat)contentBottomBeforeLeftLift:(CGFloat)left rightLift:(CGFloat)right relatedLift:(CGFloat)related;
- (CGFloat)rightContentBottomBeforeRightLift:(CGFloat)right;
// Visible row edges in root coordinates, with row spacing resolved and
// before applying the common Dock translation.
- (CGRect)drawingBeforeLiftForRow:(UIView *)view;
- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related;
- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related
           dirtyLanes:(DKFeedDockLaneMask)dirtyLanes;
// During a feed drag the native stack's layout callback will supply any missing row frames.
- (void)measureInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related
           dirtyLanes:(DKFeedDockLaneMask)dirtyLanes allowStackLayout:(BOOL)allowStackLayout;
// Zero-TextKit conservative fallback using only this page's own lane/row frames during motion.
- (void)measureConservativeInRoot:(UIView *)root left:(UIView *)left right:(UIView *)right related:(UIView *)related;
- (void)applyWithLift:(CGFloat)lift;
- (void)applyWithLift:(CGFloat)lift rightLift:(CGFloat)rightLift;
- (void)restore;
- (NSString *)geometryDescription;
- (NSString *(^)(void))geometryDescriptionSnapshot;
@end
