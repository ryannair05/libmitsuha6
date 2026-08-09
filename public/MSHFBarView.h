#import "MSHFView.h"

NS_ASSUME_NONNULL_BEGIN

/// Renders all bars in one shape layer per active color.
@interface MSHFBarView : MSHFView {
    CAShapeLayer * _Nullable redBars;
    CAShapeLayer * _Nullable greenBars;
    CAShapeLayer * _Nullable blueBars;
}

/**
 Creates a batched bar renderer.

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
