#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, MSHFAudioFeatureMode) {
    /// Signed fixed-position samples suited to line and waveform rendering.
    MSHFAudioFeatureModeWaveform = 0,
    /// Normalized logarithmic frequency bands covering the full feature range.
    MSHFAudioFeatureModeSpectrum = 1,
};

/**
 Base class for a feature-driven Mitsuha renderer.

 The visualization exclusively owns its layer tree. Hosts must not attach
 external sublayers or animations to the backing layer. Configure and control
 instances on the main thread.
 */
@interface MSHFView : UIView

/// Selects the feature array that drives the view. Changes apply live on main.
@property(nonatomic) MSHFAudioFeatureMode audioFeatureMode;
/// How often the wave is redrawn per second, clamped to 5...60 and raised to a
/// rate that every display shows evenly: 5, 6, 7.5, 8.6, 10, 12, 15, 20, 30 or 60.
@property(nonatomic) NSInteger preferredFramesPerSecond;
/**
 Keeps source discovery warm for ten seconds after the last view stops.

 PCM copying, analysis, and delivery remain disabled during the grace period.
 Changes apply to the next subscription update.
 */
@property(nonatomic) BOOL keepsAudioCaptureWarm;

/// Number of visual control points, clamped to 4...32. Changes apply live.
@property(nonatomic) NSInteger numberOfPoints;
/// Finite appearance multiplier applied to normalized server features.
@property(nonatomic) float gain;
/// Absolute point-output clamp; a nonpositive value disables it.
@property(nonatomic) float limiter;
/// Baseline Y coordinate in view-local points. Changes reset motion/history.
@property(nonatomic) CGFloat waveOffset;
/// Multiplies `gain`.
@property(nonatomic) CGFloat sensitivity;
/// Enables 0/250/500 ms three-color trails; changing it recreates layers.
@property(nonatomic) BOOL siriEnabled;

/// Primary renderer color. The view retains the Core Graphics color.
@property(nonatomic, nullable) CGColorRef waveColor;
/// Secondary renderer color. The view retains the Core Graphics color.
@property(nonatomic, nullable) CGColorRef subwaveColor;
/// Tertiary renderer color. The view retains the Core Graphics color.
@property(nonatomic, nullable) CGColorRef subSubwaveColor;

/** Creates a renderer in the supplied view-local rectangle. */
- (instancetype)initWithFrame:(CGRect)frame;

/**
 Starts receiving feature frames while the view is attached to a window.

 Repeated calls have no additional effect. Registration is deferred until the
 view has a window.

 - Important: Call from the main thread.
 - SeeAlso: ``stop``
 */
- (void)start;
/**
 Immediately unregisters and fades the current presentation to hidden.

 Repeated calls have no additional effect.

 - Important: Call from the main thread.
 - SeeAlso: ``start``
 */
- (void)stop;

/**
 Stops receiving frames but leaves the current shape in place.

 For a host that is covered, by a blur for instance, but not gone. ``start`` goes
 on from that shape and ``stop`` fades it out.

 - Important: Call from the main thread.
 */
- (void)pause;

/**
 Draws a made-up signal that resembles music, as for a settings page.

 It needs no audio and no server. It runs while the view is in a window, until
 ``stop``, and starts again by itself when the view returns to one.

 - Important: Call from the main thread.
 */
- (void)startPreview;

/** Updates two colors live without resetting geometry motion. */
- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor;
/** Updates all three history colors live without resetting geometry motion. */
- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor
        subSubwaveColor:(CGColorRef)subSubwaveColor;

@end

NS_ASSUME_NONNULL_END
