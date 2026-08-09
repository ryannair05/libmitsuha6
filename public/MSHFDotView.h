#import "MSHFView.h"

NS_ASSUME_NONNULL_BEGIN

/// Renders all dots in one shape layer per active color.
@interface MSHFDotView : MSHFView {
    CAShapeLayer * _Nullable redDots;
    CAShapeLayer * _Nullable greenDots;
    CAShapeLayer * _Nullable blueDots;
}

/**
 Creates a batched dot renderer.

 - Parameters:
   - frame: View-local rendering rectangle in points.
   - barSpacing: Horizontal edge/adjacent-dot gap in points.
 */
- (instancetype)initWithFrame:(CGRect)frame barSpacing:(CGFloat)barSpacing;

/// Horizontal gap in points. Recreate the view after change.
@property(nonatomic, assign) CGFloat barSpacing;

@end

NS_ASSUME_NONNULL_END
