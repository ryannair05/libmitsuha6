#import "public/MSHFBarView.h"
#import "MSHFViewInternal.h"

@interface MSHFBarView () {
    /// The part of each bar that moves, down to `_joint`, and the still rest.
    CALayer *_caps[MSHFTrailCount][MSHFMaximumPoints];
    CALayer *_bodies[MSHFTrailCount][MSHFMaximumPoints];
    CGFloat _joint;
    CGFloat _drawnReach;
    NSInteger _activeTrailCount;
    NSInteger _activeBarCount;
}
@end

@implementation MSHFBarView

- (CGFloat)mshf_stiffness {
    return 14;
}

- (instancetype)initWithFrame:(CGRect)frame
                    barSpacing:(CGFloat)spacing
                barCornerRadius:(CGFloat)cornerRadius {
    self = [self initWithFrame:frame];
    if (self) {
        _barSpacing = spacing;
        _barCornerRadius = cornerRadius;
    }
    return self;
}

- (void)mshf_rebuildBarsIfNeeded {
    const NSInteger trails = self.siriEnabled ? MSHFTrailCount : 1;
    const NSInteger count = self.numberOfPoints;
    if (_activeTrailCount == trails && _activeBarCount == count) {
        return;
    }
    self.layer.sublayers = nil;
    for (NSInteger trail = 0; trail < MSHFTrailCount; ++trail) {
        for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
            const BOOL used = trail < trails && index < count;
            CALayer *cap = used ? [CALayer layer] : nil;
            CALayer *body = used ? [CALayer layer] : nil;
            cap.anchorPoint = CGPointMake(0.5, 1);
            cap.zPosition = body.zPosition = -(CGFloat)trail;
            if (used) {
                [self.layer addSublayer:cap];
                [self.layer addSublayer:body];
            }
            _caps[trail][index] = cap;
            _bodies[trail][index] = body;
        }
    }
    _activeTrailCount = trails;
    _activeBarCount = count;
    [self mshf_applyTrailColorsWithFilter:self.siriEnabled ? @"screenBlendMode"
                                                           : nil];
}

/// Places everything but the caps' tops, which move.
- (void)mshf_layoutBars {
    const CGFloat height = CGRectGetHeight(self.bounds);
    const CGFloat step =
        (CGRectGetWidth(self.bounds) - self.barSpacing) / _activeBarCount;
    const CGFloat width = MAX(step - self.barSpacing, 1);
    const CGFloat radius = MIN(MAX(self.barCornerRadius, 0), width / 2);

    // Each part needs room for its rounded corners.
    _drawnReach = self.mshf_reach;
    _joint = [self mshf_pixelBelow:_drawnReach + 2 * radius];
    const BOOL split = _joint + 2 * radius < height;
    if (!split) {
        _joint = height;
    }
    const CACornerMask top = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    const CACornerMask bottom = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    for (NSInteger trail = 0; trail < _activeTrailCount; ++trail) {
        for (NSInteger index = 0; index < _activeBarCount; ++index) {
            const CGFloat x = index * MAX(step, 1) + self.barSpacing;
            CALayer *cap = _caps[trail][index];
            cap.position = CGPointMake(x + width / 2, _joint);
            cap.bounds = CGRectMake(0, 0, width, 1);
            cap.cornerRadius = radius;
            cap.maskedCorners = split ? top : top | bottom;
            CALayer *body = _bodies[trail][index];
            body.hidden = !split;
            body.frame = CGRectMake(x, _joint, width, height - _joint);
            body.cornerRadius = radius;
            body.maskedCorners = bottom;
        }
    }
}

/// Moves the tops of one trail's bars.
- (void)mshf_applyHeights:(const CGFloat *)heights toTrail:(NSInteger)trail {
    for (NSInteger index = 0; index < _activeBarCount; ++index) {
        CALayer *cap = _caps[trail][index];
        CGRect bounds = cap.bounds;
        bounds.size.height = MAX(_joint - heights[index], 1);
        cap.bounds = bounds;
    }
}

- (void)initializeWaveLayers {
    _activeTrailCount = 0;
    [self resetWaveLayers];
}

- (void)resetWaveLayers {
    [self mshf_rebuildBarsIfNeeded];
    [self mshf_layoutBars];
    CGFloat baseline[MSHFMaximumPoints];
    for (NSInteger index = 0; index < _activeBarCount; ++index) {
        baseline[index] = self.points[index].y;
    }
    for (NSInteger trail = 0; trail < _activeTrailCount; ++trail) {
        [self mshf_applyHeights:baseline toTrail:trail];
    }
}

- (void)mshf_applyTrailColorsWithFilter:(nullable id)filter {
    CGColorRef colors[MSHFTrailCount] = {
        self.waveColor,
        self.subwaveColor,
        self.subSubwaveColor,
    };
    for (NSInteger trail = 0; trail < _activeTrailCount; ++trail) {
        for (NSInteger index = 0; index < _activeBarCount; ++index) {
            CALayer *cap = _caps[trail][index];
            CALayer *body = _bodies[trail][index];
            cap.backgroundColor = body.backgroundColor = colors[trail];
            cap.compositingFilter = body.compositingFilter = filter;
        }
    }
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor {
    [super updateWaveColor:waveColor
              subwaveColor:subwaveColor
           subSubwaveColor:subwaveColor];
    [self mshf_applyTrailColorsWithFilter:nil];
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor
        subSubwaveColor:(CGColorRef)subSubwaveColor {
    [super updateWaveColor:waveColor
              subwaveColor:subwaveColor
           subSubwaveColor:subSubwaveColor];
    [self mshf_applyTrailColorsWithFilter:@"screenBlendMode"];
}

- (void)redraw {
    if (_drawnReach != self.mshf_reach) {
        [self mshf_layoutBars];
        [self mshf_redrawAllTrails];
    }
    for (NSInteger trail = 0; trail < _activeTrailCount; ++trail) {
        const CGFloat *heights = [self mshf_movedHeightsOfTrail:(MSHFTrail)trail];
        if (heights) {
            [self mshf_applyHeights:heights toTrail:trail];
        }
    }
}

@end
