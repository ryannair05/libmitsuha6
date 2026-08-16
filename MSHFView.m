#import "MSHFViewInternal.h"

#import <QuartzCore/QuartzCore.h>
#import <float.h>

static const NSInteger MSHFMinimumPoints = 4;
static const NSInteger MSHFMaximumPoints = 32;
static const NSUInteger MSHFHistoryCapacity = 64;
static const NSTimeInterval MSHFAudioVisibilityDuration = 0.5;

typedef struct {
    CFTimeInterval timestamp;
    CGPoint points[32];
    BOOL valid;
} MSHFPointSnapshot;

@interface MSHFViewStorage : NSObject {
@public
    CGPoint points[32];
    MSHFPointSnapshot history[64];
    CGPoint history250[32];
    CGPoint history500[32];
    NSUInteger historyWrite;
    NSUInteger historyCount;
    BOOL hasLastFrame;
}
@end

@implementation MSHFViewStorage
@end

@interface MSHFView ()
@property(nonatomic, strong) MSHFViewStorage *storage;
@property(nonatomic) BOOL wantsAudio;
@property(nonatomic) BOOL registeredWithHub;
@property(nonatomic) BOOL layersInitialized;
@property(nonatomic) BOOL dirty;
@property(nonatomic) BOOL animateAudioRedraw;
@property(nonatomic) BOOL audioHidden;
@property(nonatomic) CFTimeInterval lastRenderTimestamp;
@property(nonatomic) CFTimeInterval lastFeatureTimestamp;
@property(nonatomic) uint64_t lastStreamEpoch;
@property(nonatomic) uint64_t audioVisibilityGeneration;
@property(nonatomic) CGRect lastLaidOutBounds;
- (void)mshf_resetMotionToBaseline;
- (void)mshf_resetHiddenGeometry;
- (void)mshf_setAudioHidden:(BOOL)hidden animated:(BOOL)animated;
@end

static void MSHFRemoveRendererAnimationsRecursively(CALayer *layer) {
    for (CALayer *sublayer in layer.sublayers) {
        [sublayer removeAllAnimations];
        MSHFRemoveRendererAnimationsRecursively(sublayer);
    }
}

static CAMediaTimingFunction *MSHFDefaultMotionTimingFunction(void) {
    static CAMediaTimingFunction *timingFunction;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      timingFunction =
          [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
    });
    return timingFunction;
}

@implementation MSHFView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _storage = [[MSHFViewStorage alloc] init];
        _numberOfPoints = 8;
        _gain = 50;
        _sensitivity = 1;
        _preferredFramesPerSecond = 24;
        _audioFeatureMode = MSHFAudioFeatureModeWaveform;
        _audioHidden = YES;
        _lastLaidOutBounds = CGRectNull;
        self.userInteractionEnabled = NO;
        self.alpha = 0;
        [self mshf_updatePointCoordinates];
    }
    return self;
}

- (void)dealloc {
    if (_registeredWithHub) {
        MSHFAudioHub *hub = [MSHFAudioHub sharedHub];
        dispatch_async(dispatch_get_main_queue(), ^{
          [hub pruneDeallocatedViews];
        });
    }
    if (_waveColor) {
        CGColorRelease(_waveColor);
    }
    if (_subwaveColor) {
        CGColorRelease(_subwaveColor);
    }
    if (_subSubwaveColor) {
        CGColorRelease(_subSubwaveColor);
    }
}

- (CGPoint *)points {
    return self.storage->points;
}

- (BOOL)isMSHFRunning {
    return self.registeredWithHub;
}

- (void)mshf_performOnMain:(dispatch_block_t)block {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

- (void)mshf_ensureLayers {
    NSAssert([NSThread isMainThread], @"Layer setup must run on main");
    if (!self.layersInitialized) {
        self.layersInitialized = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self initializeWaveLayers];
        [CATransaction commit];
    }
}

- (void)mshf_updateRegistration {
    BOOL shouldRegister = self.wantsAudio && self.window != nil;
    if (shouldRegister == self.registeredWithHub) {
        return;
    }
    if (shouldRegister) {
        // The hub reads registration state while computing its aggregate
        // subscription, so publish intent before entering registerView:.
        self.registeredWithHub = YES;
        [self mshf_ensureLayers];
        if (![[MSHFAudioHub sharedHub] registerView:self]) {
            self.registeredWithHub = NO;
        }
    } else {
        self.registeredWithHub = NO;
        [[MSHFAudioHub sharedHub] unregisterView:self];
    }
}

- (void)mshf_resetHiddenGeometry {
    [self mshf_resetMotionToBaseline];
    if (self.layersInitialized) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self resetWaveLayers];
        [CATransaction commit];
    }
    self.dirty = NO;
    self.animateAudioRedraw = NO;
}

- (void)mshf_setAudioHidden:(BOOL)hidden animated:(BOOL)animated {
    NSAssert(NSThread.isMainThread,
             @"Audio visibility must be main-thread confined");
    self.audioHidden = hidden;
    uint64_t generation = ++self.audioVisibilityGeneration;
    CGFloat targetAlpha = hidden ? 0 : 1;

    if (!animated) {
        [self.layer removeAllAnimations];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.alpha = targetAlpha;
        [CATransaction commit];
        if (hidden) {
            [self mshf_resetHiddenGeometry];
        }
        return;
    }

    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:MSHFAudioVisibilityDuration
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction |
                                UIViewAnimationOptionCurveEaseInOut
                     animations:^{
                       weakSelf.alpha = targetAlpha;
                     }
                     completion:^(BOOL finished) {
                       typeof(self) self = weakSelf;
                       if (!self ||
                           self.audioVisibilityGeneration != generation ||
                           self.audioHidden != hidden) {
                           return;
                       }
                       if (hidden) {
                           [self mshf_resetHiddenGeometry];
                       }
                     }];
}

- (void)start {
    __weak typeof(self) weakSelf = self;
    [self mshf_performOnMain:^{
      typeof(self) self = weakSelf;
      if (!self || self.wantsAudio) {
          return;
      }
      self.wantsAudio = YES;
      [self mshf_updateRegistration];
    }];
}

- (void)stop {
    __weak typeof(self) weakSelf = self;
    [self mshf_performOnMain:^{
      typeof(self) self = weakSelf;
      if (!self || !self.wantsAudio) {
          return;
      }
      self.wantsAudio = NO;
      [self mshf_updateRegistration];
      if (self.window && !self.audioHidden) {
          [self mshf_setAudioHidden:YES animated:YES];
      } else if (!self.window) {
          [self mshf_resetAudioState];
      }
    }];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self mshf_updateRegistration];
    if (!self.window) {
        [self mshf_resetAudioState];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL boundsChanged = CGRectIsNull(self.lastLaidOutBounds) ||
                         !CGRectEqualToRect(self.lastLaidOutBounds,
                                            self.bounds);
    [self mshf_ensureLayers];
    if (boundsChanged) {
        self.lastLaidOutBounds = self.bounds;
        [self mshf_updatePointCoordinates];
        [self mshf_resetMotionToBaseline];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self resetWaveLayers];
        [CATransaction commit];
        [self mshf_markDirty];
    }
}

- (void)mshf_clearHistory {
    memset(self.storage->history, 0, sizeof(self.storage->history));
    self.storage->historyCount = 0;
    self.storage->historyWrite = 0;
}

- (void)mshf_resetMotionToBaseline {
    MSHFRemoveRendererAnimationsRecursively(self.layer);
    [self mshf_clearHistory];
    self.storage->hasLastFrame = NO;
    self.animateAudioRedraw = NO;
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        self.storage->points[index].y = self.waveOffset;
    }
    [self mshf_finalizePoints];
}

- (void)setNumberOfPoints:(NSInteger)numberOfPoints {
    numberOfPoints = MIN(MAX(numberOfPoints, MSHFMinimumPoints),
                         MSHFMaximumPoints);
    if (_numberOfPoints == numberOfPoints) {
        return;
    }
    _numberOfPoints = numberOfPoints;
    [self mshf_updatePointCoordinates];
    [self mshf_resetMotionToBaseline];
    if (self.layersInitialized) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self resetWaveLayers];
        [CATransaction commit];
    }
    [self mshf_markDirty];
}

- (void)setWaveOffset:(CGFloat)waveOffset {
    NSAssert([NSThread isMainThread],
             @"waveOffset must be changed on the main thread");
    if (!isfinite(waveOffset)) {
        waveOffset = 0;
    }
    if (_waveOffset == waveOffset) {
        return;
    }
    _waveOffset = waveOffset;
    [self mshf_updatePointCoordinates];
    [self mshf_resetMotionToBaseline];
    if (self.layersInitialized) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self resetWaveLayers];
        [CATransaction commit];
    }
    [self mshf_markDirty];
}

- (void)setPreferredFramesPerSecond:(NSInteger)preferredFramesPerSecond {
    preferredFramesPerSecond = MIN(MAX(preferredFramesPerSecond, 5), 60);
    if (_preferredFramesPerSecond == preferredFramesPerSecond) {
        return;
    }
    _preferredFramesPerSecond = preferredFramesPerSecond;
    self.lastFeatureTimestamp = 0;
    if (self.registeredWithHub) {
        [[MSHFAudioHub sharedHub] viewConfigurationDidChange:self];
    }
}

- (void)setAudioFeatureMode:(MSHFAudioFeatureMode)audioFeatureMode {
    if (audioFeatureMode != MSHFAudioFeatureModeWaveform &&
        audioFeatureMode != MSHFAudioFeatureModeSpectrum) {
        audioFeatureMode = MSHFAudioFeatureModeWaveform;
    }
    if (_audioFeatureMode == audioFeatureMode) {
        return;
    }
    _audioFeatureMode = audioFeatureMode;
    [self mshf_resetMotionToBaseline];
    self.lastFeatureTimestamp = 0;
    [self mshf_markDirty];
    if (self.registeredWithHub) {
        [[MSHFAudioHub sharedHub] viewConfigurationDidChange:self];
    }
}

- (void)setKeepsAudioCaptureWarm:(BOOL)keepsAudioCaptureWarm {
    if (_keepsAudioCaptureWarm == keepsAudioCaptureWarm) {
        return;
    }
    _keepsAudioCaptureWarm = keepsAudioCaptureWarm;
    if (self.registeredWithHub) {
        [[MSHFAudioHub sharedHub] viewConfigurationDidChange:self];
    }
}

- (void)setSiriEnabled:(BOOL)siriEnabled {
    if (_siriEnabled == siriEnabled) {
        return;
    }
    _siriEnabled = siriEnabled;
    [self mshf_resetMotionToBaseline];
    self.layersInitialized = NO;
    self.layer.sublayers = nil;
    [self mshf_ensureLayers];
    [self mshf_markDirty];
}

- (void)setWaveColor:(CGColorRef)waveColor {
    if (_waveColor == waveColor) {
        return;
    }
    CGColorRef retained = waveColor ? CGColorRetain(waveColor) : NULL;
    if (_waveColor) {
        CGColorRelease(_waveColor);
    }
    _waveColor = retained;
}

- (void)setSubwaveColor:(CGColorRef)subwaveColor {
    if (_subwaveColor == subwaveColor) {
        return;
    }
    CGColorRef retained = subwaveColor ? CGColorRetain(subwaveColor) : NULL;
    if (_subwaveColor) {
        CGColorRelease(_subwaveColor);
    }
    _subwaveColor = retained;
}

- (void)setSubSubwaveColor:(CGColorRef)subSubwaveColor {
    if (_subSubwaveColor == subSubwaveColor) {
        return;
    }
    CGColorRef retained =
        subSubwaveColor ? CGColorRetain(subSubwaveColor) : NULL;
    if (_subSubwaveColor) {
        CGColorRelease(_subSubwaveColor);
    }
    _subSubwaveColor = retained;
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor {
    self.waveColor = waveColor;
    self.subwaveColor = subwaveColor;
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor
        subSubwaveColor:(CGColorRef)subSubwaveColor {
    self.waveColor = waveColor;
    self.subwaveColor = subwaveColor;
    self.subSubwaveColor = subSubwaveColor;
}

- (void)mshf_updatePointCoordinates {
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat spacing = self.numberOfPoints > 1
                          ? width / (CGFloat)(self.numberOfPoints - 1)
                          : 0;
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        self.storage->points[index] = CGPointMake(
            MIN(index, self.numberOfPoints - 1) * spacing, self.waveOffset);
    }
}

/// Preserves v1's fixed-stride signed waveform identity. In particular, the
/// final input samples are intentionally not forced onto the final point.
static float MSHFResampleCompatibilityWaveform(const float *values,
                                                NSUInteger valueCount,
                                                NSInteger pointIndex,
                                                NSInteger pointCount) {
    if (!values || valueCount == 0 || pointCount <= 0) {
        return 0;
    }
    float position = (float)pointIndex * (float)valueCount /
                     (float)pointCount;
    NSUInteger lower = MIN((NSUInteger)floorf(position), valueCount - 1);
    NSUInteger upper = MIN(lower + 1, valueCount - 1);
    float fraction = position - floorf(position);
    return values[lower] + (values[upper] - values[lower]) * fraction;
}

/// Maps the complete logarithmic spectrum, including its highest band, onto
/// the configured visual point count.
static float MSHFResampleSpectrum(const float *values, NSUInteger valueCount,
                                  NSInteger pointIndex,
                                  NSInteger pointCount) {
    if (!values || valueCount == 0 || pointCount <= 0) {
        return 0;
    }
    float position = 0;
    if (valueCount > 1 && pointCount > 1) {
        position = (float)pointIndex * (float)(valueCount - 1) /
                   (float)(pointCount - 1);
    }
    NSUInteger lower = MIN((NSUInteger)floorf(position), valueCount - 1);
    NSUInteger upper = MIN(lower + 1, valueCount - 1);
    float fraction = position - (float)lower;
    return values[lower] + (values[upper] - values[lower]) * fraction;
}

/**
 Applies one decoded feature frame to this view's points and history.

 Threading: Main queue only.
 Ownership: The frame is borrowed for this call and copied into fixed view
 storage before returning.
 Discontinuities: Stream, timing, and explicit discontinuities reset motion so
 samples from different epochs never share one renderer history.
 */
- (void)mshf_applyFeatureFrame:(const MSHFFeatureFrame *)frame {
    NSAssert([NSThread isMainThread], @"Feature application must run on main");
    if (!frame || !self.registeredWithHub) {
        return;
    }
    uint32_t requiredMask = self.audioFeatureMode == MSHFAudioFeatureModeSpectrum
                                ? MSHFFeatureMaskSpectrum
                                : MSHFFeatureMaskWaveform;
    if ((frame->presentFeatureMask & requiredMask) == 0) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    BOOL streamChanged = self.lastStreamEpoch != frame->streamEpoch;
    CFTimeInterval gapResetThreshold =
        MAX(0.5, 3.0 / MAX(self.preferredFramesPerSecond, 5));
    BOOL deliveryGap = self.lastFeatureTimestamp > 0 &&
                       now - self.lastFeatureTimestamp >
                           gapResetThreshold;
    BOOL motionDiscontinuity =
        streamChanged || deliveryGap ||
        (frame->status & MSHFFeatureStatusDiscontinuity) != 0;
    if (streamChanged) {
        self.lastStreamEpoch = frame->streamEpoch;
    }
    self.lastFeatureTimestamp = now;

    BOOL shouldHide = (frame->status & MSHFFeatureStatusSilence) != 0;
    if (shouldHide) {
        if (!self.audioHidden) {
            [self mshf_setAudioHidden:YES animated:YES];
        } else if (motionDiscontinuity) {
            // The view is already invisible, so stale geometry can be reset
            // immediately without interrupting a visible transition.
            [self mshf_resetHiddenGeometry];
        }
        return;
    }

    BOOL becomingActive = self.audioHidden;
    if (motionDiscontinuity || becomingActive) {
        [self mshf_resetMotionToBaseline];
    }
    BOOL animateFrame = self.storage->hasLastFrame;
    float gain = isfinite(self.gain) ? self.gain : 0;
    float sensitivity = isfinite(self.sensitivity) ? self.sensitivity : 1;
    float limiter = isfinite(self.limiter) ? fabsf(self.limiter) : 0;
    CGFloat offset = isfinite(self.waveOffset) ? self.waveOffset : 0;

    for (NSInteger index = 0; index < self.numberOfPoints; ++index) {
        float value = self.audioFeatureMode == MSHFAudioFeatureModeSpectrum
                          ? -MSHFResampleSpectrum(
                                frame->spectrum,
                                MSHF_PROTOCOL_MAX_FEATURE_VALUES, index,
                                self.numberOfPoints)
                          : MSHFResampleCompatibilityWaveform(
                                frame->waveform,
                                MSHF_PROTOCOL_MAX_FEATURE_VALUES, index,
                                self.numberOfPoints);
        value *= gain * sensitivity;
        if (limiter > 0) {
            value = MIN(MAX(value, -limiter), limiter);
        }
        self.storage->points[index].y = offset + value;
    }
    [self mshf_finalizePoints];

    MSHFPointSnapshot *snapshot =
        &self.storage->history[self.storage->historyWrite];
    snapshot->timestamp = now;
    snapshot->valid = YES;
    memcpy(snapshot->points, self.storage->points,
           sizeof(CGPoint) * MSHFMaximumPoints);
    self.storage->historyWrite =
        (self.storage->historyWrite + 1) % MSHFHistoryCapacity;
    self.storage->historyCount =
        MIN(self.storage->historyCount + 1, MSHFHistoryCapacity);
    self.storage->hasLastFrame = YES;

    if (becomingActive) {
        [self mshf_setAudioHidden:NO animated:YES];
    }
    self.dirty = YES;
    self.animateAudioRedraw = animateFrame;
    [[MSHFAudioHub sharedHub] setViewsNeedDisplay];
}

- (void)mshf_resetAudioState {
    if (![NSThread isMainThread]) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
          [weakSelf mshf_resetAudioState];
        });
        return;
    }
    self.lastStreamEpoch = 0;
    self.lastFeatureTimestamp = 0;
    self.lastRenderTimestamp = 0;
    [self mshf_setAudioHidden:YES animated:NO];
}

/**
 Returns fixed storage representing the requested timestamped trail age.

 Threading: Main queue only. The pointer remains valid until the next history
 query or renderer reset and must not be retained by a renderer.
 */
- (const CGPoint *)mshf_pointsAtHistoryAge:(CFTimeInterval)age {
    if (age <= 0 || self.storage->historyCount == 0) {
        return self.storage->points;
    }
    CFTimeInterval target = CACurrentMediaTime() - age;
    MSHFPointSnapshot *before = NULL;
    MSHFPointSnapshot *after = NULL;
    // History is chronological around historyWrite. Walking backward lets us
    // stop as soon as the target interval is bracketed.
    for (NSUInteger ageIndex = 0; ageIndex < self.storage->historyCount;
         ++ageIndex) {
        NSUInteger index =
            (self.storage->historyWrite + MSHFHistoryCapacity - 1 - ageIndex) %
            MSHFHistoryCapacity;
        MSHFPointSnapshot *snapshot = &self.storage->history[index];
        if (!snapshot->valid) {
            continue;
        }
        if (snapshot->timestamp >= target) {
            after = snapshot;
            continue;
        }
        before = snapshot;
        break;
    }

    CGPoint *output = age < 0.375 ? self.storage->history250
                                  : self.storage->history500;
    if (!before) {
        for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
            output[index] = CGPointMake(self.storage->points[index].x,
                                        self.waveOffset);
        }
        return output;
    }
    if (!after || after == before || after->timestamp <= before->timestamp) {
        memcpy(output, before->points,
               sizeof(CGPoint) * MSHFMaximumPoints);
        return output;
    }

    CGFloat fraction = (CGFloat)((target - before->timestamp) /
                                 (after->timestamp - before->timestamp));
    fraction = MIN(MAX(fraction, 0), 1);
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        output[index].x = before->points[index].x +
                          (after->points[index].x - before->points[index].x) *
                              fraction;
        output[index].y = before->points[index].y +
                          (after->points[index].y - before->points[index].y) *
                              fraction;
    }
    return output;
}

- (const CGPoint *)mshfPoints250 {
    return [self mshf_pointsAtHistoryAge:0.25];
}

- (const CGPoint *)mshfPoints500 {
    return [self mshf_pointsAtHistoryAge:0.50];
}

- (void)mshf_finalizePoints {
}

- (void)mshf_markDirty {
    self.dirty = YES;
    self.animateAudioRedraw = NO;
    if (self.registeredWithHub) {
        [[MSHFAudioHub sharedHub] setViewsNeedDisplay];
    }
}

- (BOOL)mshf_renderIfNeededAtTimestamp:(CFTimeInterval)timestamp {
    if (!self.dirty) {
        return NO;
    }
    CFTimeInterval interval = 1.0 / MAX(self.preferredFramesPerSecond, 5);
    if (self.lastRenderTimestamp > 0 &&
        timestamp - self.lastRenderTimestamp < interval) {
        return YES;
    }
    self.lastRenderTimestamp = timestamp;
    self.dirty = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self redraw];
    [CATransaction commit];
    self.animateAudioRedraw = NO;
    return self.dirty;
}

- (CFTimeInterval)mshf_motionDuration {
    return 0.15;
}

- (CAMediaTimingFunction *)mshf_motionTimingFunction {
    return MSHFDefaultMotionTimingFunction();
}

- (void)mshf_setPath:(CGPathRef)path
             forLayer:(CAShapeLayer *)layer
         animationKey:(NSString *)animationKey {
    CGPathRef presentationPath =
        self.animateAudioRedraw
            ? ((CAShapeLayer *)layer.presentationLayer).path
            : NULL;
    CGPathRef sourcePath = presentationPath ?: layer.path;
    CGPathRef visiblePath = sourcePath ? CGPathCreateCopy(sourcePath) : NULL;
    layer.path = path;
    if (!self.animateAudioRedraw || !visiblePath || !path) {
        [layer removeAnimationForKey:animationKey];
        if (visiblePath) {
            CGPathRelease(visiblePath);
        }
        return;
    }
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"path"];
    animation.fromValue = (__bridge id)visiblePath;
    animation.toValue = (__bridge id)path;
    animation.duration = [self mshf_motionDuration];
    animation.timingFunction = [self mshf_motionTimingFunction];
    [layer addAnimation:animation forKey:animationKey];
    CGPathRelease(visiblePath);
}

- (void)initializeWaveLayers {
}

- (void)resetWaveLayers {
}

- (void)redraw {
}

@end
