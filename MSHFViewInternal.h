#import "public/MSHFView.h"
#import "MSHFAudioHub.h"
#import "MSHFProtocol.h"

NS_ASSUME_NONNULL_BEGIN

@interface MSHFView ()

@property(nonatomic, readonly) CGPoint *points;
@property(nonatomic, readonly) const CGPoint *mshfPoints250;
@property(nonatomic, readonly) const CGPoint *mshfPoints500;
@property(nonatomic, readonly, getter=isMSHFRunning) BOOL mshfRunning;

- (void)mshf_applyFeatureFrame:(const MSHFFeatureFrame *)frame;
- (void)mshf_resetAudioState;
- (BOOL)mshf_renderIfNeededAtTimestamp:(CFTimeInterval)timestamp;
- (const CGPoint *)mshf_pointsAtHistoryAge:(CFTimeInterval)age;
- (void)mshf_finalizePoints;
- (void)mshf_markDirty;
- (CFTimeInterval)mshf_motionDuration;
- (void)mshf_setPath:(CGPathRef)path
             forLayer:(CAShapeLayer *)layer
         animationKey:(NSString *)animationKey;

- (void)initializeWaveLayers;
- (void)resetWaveLayers;
- (void)redraw;

@end

NS_ASSUME_NONNULL_END
