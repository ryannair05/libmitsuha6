#import "MSHFView.h"

NS_ASSUME_NONNULL_BEGIN

/// Renders every bar as a plain layer, so that nothing has to be rasterized.
@interface MSHFBarView : MSHFView

/**
 Creates a layer-backed bar renderer.

 - Parameters:
   - frame: View-local rendering rectangle in points.
   - barSpacing: Horizontal gap in points.
   - barCornerRadius: Corner radius in points.
 */
- (instancetype)initWithFrame:(CGRect)frame barSpacing:(CGFloat)barSpacing barCornerRadius:(CGFloat)barCornerRadius;

/// Radius in points applied to each rectangle. Recreate the view after change.
@property(nonatomic, assign) CGFloat barCornerRadius;
/// Horizontal gap in points. Recreate the view after change.
@property(nonatomic, assign) CGFloat barSpacing;

@end

NS_ASSUME_NONNULL_END
