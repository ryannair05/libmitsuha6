#import "MSHFView.h"

NS_ASSUME_NONNULL_BEGIN

/// Renders every dot as a plain layer, so that nothing has to be rasterized.
@interface MSHFDotView : MSHFView

/**
 Creates a layer-backed dot renderer.

 - Parameters:
   - frame: View-local rendering rectangle in points.
   - barSpacing: Horizontal edge/adjacent-dot gap in points.
 */
- (instancetype)initWithFrame:(CGRect)frame barSpacing:(CGFloat)barSpacing;

/// Horizontal gap in points. Recreate the view after change.
@property(nonatomic, assign) CGFloat barSpacing;

@end

NS_ASSUME_NONNULL_END
