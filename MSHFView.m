#import "MSHFViewInternal.h"

#import <QuartzCore/QuartzCore.h>

/// More than half a second, the oldest trail's age, at up to 120 frames a second.
enum { MSHFHistoryCapacity = 64 };
static const CFTimeInterval MSHFTrailAges[MSHFTrailCount] = {0, 0.25, 0.5};
static const NSTimeInterval MSHFAudioVisibilityDuration = 0.5;
/// After a longer wait than this, the waves go on from where they were.
static const CFTimeInterval MSHFLongestStep = 0.1;
/// Smaller movements, in points, aren't worth a commit.
static const CGFloat MSHFDeadband = 0.15;
/// How long the reach waits before it rises. Longer than any trail remembers.
static const CFTimeInterval MSHFReachWindow = 2;

/// The points' heights at one moment. Their x never changes between layouts.
typedef struct {
    CFTimeInterval time;
    CGFloat y[MSHFMaximumPoints];
} MSHFHeights;

@interface MSHFView () {
    /// Where the audio wants the points to be.
    CGPoint _points[MSHFMaximumPoints];
    /// Where they are, and how fast they move, in points a second.
    CGFloat _heights[MSHFMaximumPoints];
    CGFloat _velocities[MSHFMaximumPoints];
    /// The moment `_heights` is for.
    CFTimeInterval _heightsTime;
    /// Time in which the waves moved. It stands still while they are paused.
    CFTimeInterval _motionTime;
    CFTimeInterval _lastMovement;
    MSHFHeights _history[MSHFHistoryCapacity];
    NSUInteger _historyWrite;
    NSUInteger _historyCount;
    /// What each trail's layers show.
    CGFloat _drawnHeights[MSHFTrailCount][MSHFMaximumPoints];
    BOOL _hasDrawn[MSHFTrailCount];
    BOOL _ignoresDeadband;
    /// The lowest point of this window and of the one before it.
    CGFloat _lowest[2];
    CFTimeInterval _lowestSince;
    uint64_t _audioVisibilityGeneration;
    CGRect _lastLaidOutBounds;
    BOOL _layersInitialized;
    BOOL _paused;
    BOOL _wantsAudio;
    BOOL _wantsPreview;
    BOOL _registeredWithHub;
    BOOL _audioHidden;
}
@end

@implementation MSHFView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _numberOfPoints = 8;
        _gain = 50;
        _sensitivity = 1;
        _preferredFramesPerSecond = 30;
        _audioFeatureMode = MSHFAudioFeatureModeWaveform;
        _audioHidden = YES;
        _lastLaidOutBounds = self.bounds;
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
    CGColorRelease(_waveColor);
    CGColorRelease(_subwaveColor);
    CGColorRelease(_subSubwaveColor);
}

- (CGPoint *)points {
    return _points;
}

- (BOOL)isMSHFRunning {
    return _registeredWithHub && _wantsAudio;
}

- (BOOL)mshf_isPreviewing {
    return _registeredWithHub && _wantsPreview;
}

#pragma mark - Geometry

- (void)mshf_ensureLayers {
    if (!_layersInitialized) {
        _layersInitialized = YES;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self initializeWaveLayers];
        [CATransaction commit];
    }
}

- (void)mshf_updatePointCoordinates {
    const CGFloat spacing =
        CGRectGetWidth(self.bounds) / (CGFloat)(_numberOfPoints - 1);
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        _points[index] =
            CGPointMake(MIN(index, _numberOfPoints - 1) * spacing, _waveOffset);
    }
}

/// Forgets all motion and redraws the layers on the baseline.
- (void)mshf_resetGeometry {
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        _points[index].y = _waveOffset;
    }
    [self mshf_finalizePoints];
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        _heights[index] = _points[index].y;
        _velocities[index] = 0;
    }
    _historyCount = 0;
    _historyWrite = 0;
    _lowest[0] = _lowest[1] = _waveOffset;
    _lowestSince = _motionTime;
    _mshf_reach = [self mshf_minimumReach];
    memset(_hasDrawn, 0, sizeof(_hasDrawn));
    if (_layersInitialized) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self resetWaveLayers];
        [CATransaction commit];
    }
}

/// Takes on a new size without interrupting the motion. A host that grows with an
/// animation or under a finger resizes this view on every frame.
- (void)mshf_fitGeometry {
    const CGFloat spacing =
        CGRectGetWidth(self.bounds) / (CGFloat)(_numberOfPoints - 1);
    for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
        _points[index].x = MIN(index, _numberOfPoints - 1) * spacing;
    }
    [self mshf_finalizePoints];
    _mshf_reach = MIN(MAX([self mshf_pixelBelow:_mshf_reach], [self mshf_minimumReach]),
                      CGRectGetHeight(self.bounds));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self resetWaveLayers];
    [self mshf_redrawAllTrails];
    [self redraw];
    [CATransaction commit];
    _ignoresDeadband = NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    const CGRect bounds = self.bounds;
    [self mshf_ensureLayers];
    if (CGRectEqualToRect(_lastLaidOutBounds, bounds)) {
        return;
    }
    const BOOL isMoving = !_audioHidden && !CGRectIsEmpty(_lastLaidOutBounds);
    _lastLaidOutBounds = bounds;
    if (isMoving) {
        [self mshf_fitGeometry];
    } else {
        [self mshf_updatePointCoordinates];
        [self mshf_resetGeometry];
    }
}

#pragma mark - Running

- (void)mshf_updateRegistration {
    MSHFAudioHub *hub = [MSHFAudioHub sharedHub];
    const BOOL shouldRegister = (_wantsAudio || _wantsPreview) && self.window != nil;
    if (shouldRegister) {
        [self mshf_ensureLayers];
        // The hub reads this while computing its subscription, so set it first.
        _registeredWithHub = YES;
        _registeredWithHub = [hub registerView:self];
    } else if (_registeredWithHub) {
        _registeredWithHub = NO;
        [hub unregisterView:self];
    }
}

- (void)mshf_setAudioHidden:(BOOL)hidden animated:(BOOL)animated {
    _audioHidden = hidden;
    const uint64_t generation = ++_audioVisibilityGeneration;
    const CGFloat targetAlpha = hidden ? 0 : 1;

    if (!animated) {
        [self.layer removeAllAnimations];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.alpha = targetAlpha;
        [CATransaction commit];
        if (hidden) {
            [self mshf_resetGeometry];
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
                       if (hidden && self &&
                           self->_audioVisibilityGeneration == generation) {
                           [self mshf_resetGeometry];
                       }
                     }];
}

- (void)start {
    if (_wantsAudio) {
        return;
    }
    _paused = NO;
    _wantsPreview = NO;
    _wantsAudio = YES;
    [self mshf_updateRegistration];
}

- (void)pause {
    if (!_wantsAudio) {
        return;
    }
    _wantsAudio = NO;
    _paused = !_audioHidden;
    [self mshf_updateRegistration];
}

- (void)stop {
    if (!_wantsAudio && !_paused && !_wantsPreview) {
        return;
    }
    _wantsAudio = NO;
    _wantsPreview = NO;
    _paused = NO;
    [self mshf_updateRegistration];
    [self mshf_audioDidStop];
}

- (void)startPreview {
    if (_wantsPreview) {
        return;
    }
    _paused = NO;
    _wantsAudio = NO;
    _wantsPreview = YES;
    [self mshf_updateRegistration];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self mshf_updateRegistration];
    if (!self.window) {
        _paused = NO;
        [self mshf_audioDidStop];
    }
}

- (void)mshf_audioDidStop {
    if (!_audioHidden) {
        [self mshf_setAudioHidden:YES animated:self.window != nil];
    }
}

#pragma mark - Settings

- (void)mshf_audioSettingsDidChange {
    if (_registeredWithHub) {
        [[MSHFAudioHub sharedHub] viewConfigurationDidChange];
    }
}

- (void)setNumberOfPoints:(NSInteger)numberOfPoints {
    numberOfPoints = MIN(MAX(numberOfPoints, MSHFMinimumPoints),
                         MSHFMaximumPoints);
    if (_numberOfPoints == numberOfPoints) {
        return;
    }
    _numberOfPoints = numberOfPoints;
    [self mshf_updatePointCoordinates];
    [self mshf_resetGeometry];
}

- (void)setWaveOffset:(CGFloat)waveOffset {
    if (_waveOffset == waveOffset) {
        return;
    }
    _waveOffset = waveOffset;
    [self mshf_updatePointCoordinates];
    [self mshf_resetGeometry];
}

- (void)setPreferredFramesPerSecond:(NSInteger)preferredFramesPerSecond {
    preferredFramesPerSecond = MIN(MAX(preferredFramesPerSecond, 5), 60);
    if (_preferredFramesPerSecond == preferredFramesPerSecond) {
        return;
    }
    _preferredFramesPerSecond = preferredFramesPerSecond;
    [self mshf_audioSettingsDidChange];
}

/// The setting, or the next rate that divides 60: every display shows that evenly.
/// 24 on a 60 Hz one would alternate between two and three refreshes.
- (float)mshf_framesPerSecond {
    return 60.0f / (60 / _preferredFramesPerSecond);
}

- (void)setAudioFeatureMode:(MSHFAudioFeatureMode)audioFeatureMode {
    if (_audioFeatureMode == audioFeatureMode) {
        return;
    }
    _audioFeatureMode = audioFeatureMode;
    [self mshf_resetGeometry];
    [self mshf_audioSettingsDidChange];
}

- (void)setKeepsAudioCaptureWarm:(BOOL)keepsAudioCaptureWarm {
    if (_keepsAudioCaptureWarm == keepsAudioCaptureWarm) {
        return;
    }
    _keepsAudioCaptureWarm = keepsAudioCaptureWarm;
    [self mshf_audioSettingsDidChange];
}

- (void)setSiriEnabled:(BOOL)siriEnabled {
    if (_siriEnabled == siriEnabled) {
        return;
    }
    _siriEnabled = siriEnabled;
    _layersInitialized = NO;
    [self mshf_ensureLayers];
    [self mshf_resetGeometry];
}

static void MSHFSetColor(CGColorRef *color, CGColorRef newColor) {
    CGColorRetain(newColor);
    CGColorRelease(*color);
    *color = newColor;
}

- (void)setWaveColor:(CGColorRef)waveColor {
    MSHFSetColor(&_waveColor, waveColor);
}

- (void)setSubwaveColor:(CGColorRef)subwaveColor {
    MSHFSetColor(&_subwaveColor, subwaveColor);
}

- (void)setSubSubwaveColor:(CGColorRef)subSubwaveColor {
    MSHFSetColor(&_subSubwaveColor, subSubwaveColor);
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

#pragma mark - Frames

/// The value at a fractional position in a frame's feature array.
static float MSHFInterpolate(const float *values, float position) {
    const int lower = (int)position;
    const int upper = MIN(lower + 1, MSHF_PROTOCOL_MAX_FEATURE_VALUES - 1);
    return values[lower] + (values[upper] - values[lower]) * (position - lower);
}

/// A few bars of nothing in particular: a kick, a slow swell and a moving melody.
static void MSHFFillPreviewFrame(MSHFFeatureFrame *frame, double time) {
    const double beat = fmod(time, 0.5);
    const double kick = exp(-beat * 6);
    const double swell = 0.65 + 0.35 * sin(time * 0.9);
    for (int index = 0; index < MSHF_PROTOCOL_MAX_FEATURE_VALUES; ++index) {
        const double x = index / (double)MSHF_PROTOCOL_MAX_FEATURE_VALUES;
        const double wave = 0.55 * sin(x * 9 + time * 5.1) +
                            0.45 * sin(x * 17 - time * 7.3) +
                            0.35 * sin(x * 31 + time * 11.9);
        frame->waveform[index] = (float)(wave * (0.26 + 0.42 * kick) * swell);
        const double melody =
            exp(-pow((x - 0.45 - 0.3 * sin(time * 1.7)) * 7, 2));
        const double bass = exp(-x * 9) * (0.35 + 0.6 * kick);
        frame->spectrum[index] = (float)MIN(
            swell * (bass + 0.55 * melody + 0.12 * fabs(sin(x * 23 + time * 6))),
            1);
    }
}

- (BOOL)mshf_isAtTarget {
    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        if (fabs(_heights[index] - _points[index].y) > MSHFDeadband) {
            return NO;
        }
    }
    return YES;
}

/// Fills in the points' targets from a frame's features.
- (void)mshf_setPointsFromFrame:(const MSHFFeatureFrame *)frame {
    const BOOL spectrum = _audioFeatureMode == MSHFAudioFeatureModeSpectrum;
    const float *values = spectrum ? frame->spectrum : frame->waveform;
    // The spectrum reaches the last point with its highest band. The waveform's
    // stride stops short of the last samples.
    const float stride =
        spectrum ? (MSHF_PROTOCOL_MAX_FEATURE_VALUES - 1) / (float)(_numberOfPoints - 1)
                 : MSHF_PROTOCOL_MAX_FEATURE_VALUES / (float)_numberOfPoints;
    const float scale = (spectrum ? -_gain : _gain) * (float)_sensitivity;

    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        float value = MSHFInterpolate(values, index * stride) * scale;
        if (_limiter > 0) {
            value = MIN(MAX(value, -_limiter), _limiter);
        }
        _points[index].y = _waveOffset + value;
    }
    [self mshf_finalizePoints];
    if (![self mshf_isAtTarget]) {
        _lastMovement = _motionTime;
    }
}

- (CGFloat)mshf_pixelBelow:(CGFloat)y {
    const CGFloat scale = fabs(self.transform.d) * self.contentScaleFactor;
    return scale > 0 ? ceil(y * scale - 0.01) / scale : ceil(y);
}

/// The least the waves reach down: in waveform mode they swing below the baseline.
- (CGFloat)mshf_minimumReach {
    const CGFloat swing =
        _audioFeatureMode == MSHFAudioFeatureModeSpectrum ? 0 : 16;
    return MIN(MAX([self mshf_pixelBelow:_waveOffset + swing], 0),
               CGRectGetHeight(self.bounds));
}

/// Follows the waves down at once, but rises only after two windows without a
/// point that low, because each move redraws everything below.
- (void)mshf_updateReach {
    CGFloat lowest = _waveOffset;
    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        lowest = MAX(lowest, MAX(_points[index].y, _heights[index]));
    }
    _lowest[0] = MAX(_lowest[0], lowest);
    CGFloat reach = _mshf_reach;
    if (lowest > reach) {
        reach = lowest + 4;
    } else if (_motionTime - _lowestSince >= MSHFReachWindow) {
        const CGFloat needed = MAX(_lowest[0], _lowest[1]) + 4;
        if (needed + 8 < reach) {
            reach = needed;
        }
        _lowest[1] = _lowest[0];
        _lowest[0] = lowest;
        _lowestSince = _motionTime;
    }
    _mshf_reach = MIN(MAX([self mshf_pixelBelow:reach], [self mshf_minimumReach]),
                      CGRectGetHeight(self.bounds));
}

/// Moves the points towards their targets like critically damped springs: they
/// keep their speed when a target changes, and never swing past it on their own.
- (void)mshf_advanceTo:(CFTimeInterval)time {
    const CFTimeInterval step = MIN(MAX(time - _heightsTime, 0), MSHFLongestStep);
    _heightsTime = MAX(_heightsTime, time);
    _motionTime += step;
    const CGFloat stiffness = [self mshf_stiffness];
    const CGFloat decay = exp(-stiffness * step);
    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        const CGFloat target = _points[index].y;
        const CGFloat offset = _heights[index] - target;
        const CGFloat push = _velocities[index] + stiffness * offset;
        _heights[index] = target + (offset + push * step) * decay;
        _velocities[index] =
            (_velocities[index] - stiffness * push * step) * decay;
    }
}

- (void)mshf_receiveFrame:(const MSHFFeatureFrame *)frame
                     time:(CFTimeInterval)arrival {
    const uint32_t requiredMask =
        _audioFeatureMode == MSHFAudioFeatureModeSpectrum
            ? MSHFFeatureMaskSpectrum
            : MSHFFeatureMaskWaveform;
    if ((frame->presentFeatureMask & requiredMask) == 0) {
        return;
    }
    if (frame->status & MSHFFeatureStatusSilence) {
        [self mshf_audioDidStop];
        return;
    }
    // The waves were on their way to the last target until this audio arrived,
    // which wasn't necessarily when the display asked for a frame.
    [self mshf_advanceTo:arrival];
    [self mshf_setPointsFromFrame:frame];
    if (_audioHidden) {
        [self mshf_setAudioHidden:NO animated:YES];
    }
}

- (void)mshf_receivePreviewAtTime:(CFTimeInterval)time {
    MSHFFeatureFrame frame = {.presentFeatureMask = MSHFFeatureMaskAll};
    MSHFFillPreviewFrame(&frame, time);
    [self mshf_receiveFrame:&frame time:_heightsTime];
}

- (BOOL)mshf_drawAtTime:(CFTimeInterval)time {
    if (_audioHidden) {
        return NO;
    }
    [self mshf_advanceTo:time];
    MSHFHeights *entry = &_history[_historyWrite];
    entry->time = _motionTime;
    memcpy(entry->y, _heights, sizeof(_heights));
    _historyWrite = (_historyWrite + 1) % MSHFHistoryCapacity;
    _historyCount = MIN(_historyCount + 1, MSHFHistoryCapacity);

    [self mshf_updateReach];
    [self redraw];
    _ignoresDeadband = NO;

    if (![self mshf_isAtTarget]) {
        _lastMovement = _motionTime;
    }
    if (self.mshf_isPreviewing) {
        return YES;
    }
    // The trails rest later than the points they follow.
    return _motionTime - _lastMovement <= MSHFTrailAges[MSHFTrailOld] + 0.1;
}

/// Writes the heights the points had `age` seconds of motion ago: the baseline if
/// they hadn't begun to move.
- (void)mshf_copyHeights:(CGFloat *)heights atAge:(CFTimeInterval)age {
    const CFTimeInterval target = _motionTime - age;
    const MSHFHeights *after = NULL;
    for (NSUInteger back = 1; back <= _historyCount; ++back) {
        const MSHFHeights *entry =
            &_history[(_historyWrite + MSHFHistoryCapacity - back) %
                      MSHFHistoryCapacity];
        if (entry->time > target) {
            after = entry;
            continue;
        }
        const CGFloat fraction =
            after ? (target - entry->time) / (after->time - entry->time) : 0;
        for (NSInteger index = 0; index < _numberOfPoints; ++index) {
            heights[index] =
                after ? entry->y[index] +
                            (after->y[index] - entry->y[index]) * fraction
                      : entry->y[index];
        }
        return;
    }
    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        heights[index] = _waveOffset;
    }
}

- (const CGFloat *)mshf_movedHeightsOfTrail:(MSHFTrail)trail {
    CGFloat heights[MSHFMaximumPoints];
    [self mshf_copyHeights:heights atAge:MSHFTrailAges[trail]];
    CGFloat *drawn = _drawnHeights[trail];
    CGFloat movement = _hasDrawn[trail] && !_ignoresDeadband ? 0 : CGFLOAT_MAX;
    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        movement = MAX(movement, fabs(heights[index] - drawn[index]));
    }
    if (movement < MSHFDeadband) {
        return NULL;
    }
    _hasDrawn[trail] = YES;
    memcpy(drawn, heights, _numberOfPoints * sizeof(CGFloat));
    return drawn;
}

- (CGPathRef)mshf_pathForHeights:(const CGFloat *)heights {
    CGPoint points[MSHFMaximumPoints];
    for (NSInteger index = 0; index < _numberOfPoints; ++index) {
        points[index] = CGPointMake(_points[index].x, heights[index]);
    }
    return [self mshf_pathForPoints:points];
}

- (void)mshf_redrawAllTrails {
    _ignoresDeadband = YES;
}

- (void)mshf_updateLayer:(CAShapeLayer *)layer trail:(MSHFTrail)trail {
    const CGFloat *heights = [self mshf_movedHeightsOfTrail:trail];
    if (heights) {
        layer.path = [self mshf_pathForHeights:heights];
    }
}

#pragma mark - Renderers

- (CGFloat)mshf_stiffness {
    return 32;
}

- (CGPathRef)mshf_pathForPoints:(const CGPoint *)points {
    return (CGPathRef)CFAutorelease(CGPathCreateMutable());
}

- (void)mshf_finalizePoints {
}

- (void)initializeWaveLayers {
}

- (void)resetWaveLayers {
}

- (void)redraw {
}

@end
