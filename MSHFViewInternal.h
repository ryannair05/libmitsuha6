#import "public/MSHFView.h"
#import "MSHFAudioHub.h"
#import "MSHFProtocol.h"

NS_ASSUME_NONNULL_BEGIN

/// The shapes a renderer can draw: now, and 250 and 500 ms ago.
typedef NS_ENUM(NSUInteger, MSHFTrail) {
    MSHFTrailNow = 0,
    MSHFTrailRecent,
    MSHFTrailOld,
};

/// Every fixed array is declared with these, and so is every loop over one.
enum {
    MSHFTrailCount = MSHFTrailOld + 1,
    MSHFMinimumPoints = 4,
    MSHFMaximumPoints = 32,
};

@interface MSHFView ()

@property(nonatomic, readonly) CGPoint *points;
@property(nonatomic, readonly, getter=isMSHFRunning) BOOL mshfRunning;
/// Whether it moves to a made-up signal, which it makes itself.
@property(nonatomic, readonly) BOOL mshf_isPreviewing;
/// How far down the waves reach, on a pixel's edge. A renderer keeps everything
/// below it still, so that frames don't redraw it, or the glass on top of it.
@property(nonatomic, readonly) CGFloat mshf_reach;

/// `preferredFramesPerSecond`, raised to a rate that every display shows evenly.
- (float)mshf_framesPerSecond;
/// Takes new audio, which arrived at `arrival`, as the points' next targets. The
/// frame is borrowed for this call.
- (void)mshf_receiveFrame:(const MSHFFeatureFrame *)frame
                     time:(CFTimeInterval)arrival;
/// Takes the made-up signal for `time` instead.
- (void)mshf_receivePreviewAtTime:(CFTimeInterval)time;
/// Draws the waves where they are at `time`, when the display shows them. Call it in
/// a transaction without actions. Returns NO if they rest, so that nothing changes
/// until there is new audio.
- (BOOL)mshf_drawAtTime:(CFTimeInterval)time;
/// Fades the waves out.
- (void)mshf_audioDidStop;
/// Adjusts `points` after a frame, such as pinning the ends to the baseline.
- (void)mshf_finalizePoints;
/// The next edge between two of the screen's pixels, if the view itself is scaled,
/// too. Translucent layers that meet anywhere else show a line there.
- (CGFloat)mshf_pixelBelow:(CGFloat)y;
/// How closely the waves follow the audio: a spring's angular frequency. They lag
/// by about 2 / stiffness seconds. Less also makes them lower, because a point
/// gets less far before the audio wants it elsewhere.
- (CGFloat)mshf_stiffness;

/// Returns this renderer's path, autoreleased, for `numberOfPoints` points.
- (CGPathRef)mshf_pathForPoints:(const CGPoint *)points CF_RETURNS_NOT_RETAINED;
/// Makes this `redraw` update every trail, including those that barely moved.
- (void)mshf_redrawAllTrails;
/// Where a trail's points are now, or NULL if none moved enough to draw it again.
/// Valid until the next call for the same trail.
- (nullable const CGFloat *)mshf_movedHeightsOfTrail:(MSHFTrail)trail;
/// Gives a layer the newest shape of its trail. Call from `redraw`, with one layer
/// for each trail.
- (void)mshf_updateLayer:(CAShapeLayer *)layer
                   trail:(MSHFTrail)trail NS_SWIFT_NAME(mshf_update(_:trail:));

- (void)initializeWaveLayers;
- (void)resetWaveLayers;
- (void)redraw;

@end

NS_ASSUME_NONNULL_END
