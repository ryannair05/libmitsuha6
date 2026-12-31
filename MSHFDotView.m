#import "public/MSHFDotView.h"
#import "MSHFViewInternal.h"

@interface MSHFDotView () {
    CALayer *_dots[MSHFTrailCount][MSHFMaximumPoints];
    /// The first dot's center, and the distance to the next.
    CGFloat _firstX;
    CGFloat _step;
    NSInteger _activeTrailCount;
    NSInteger _activeDotCount;
}
@end

@implementation MSHFDotView

- (CGFloat)mshf_stiffness {
    return 14;
}

- (instancetype)initWithFrame:(CGRect)frame barSpacing:(CGFloat)barSpacing {
    self = [self initWithFrame:frame];
    if (self) {
        _barSpacing = barSpacing;
    }
    return self;
}

- (void)mshf_rebuildDotsIfNeeded {
    const NSInteger trails = self.siriEnabled ? MSHFTrailCount : 1;
    const NSInteger count = self.numberOfPoints;
    if (_activeTrailCount == trails && _activeDotCount == count) {
        return;
    }
    self.layer.sublayers = nil;
    for (NSInteger trail = 0; trail < MSHFTrailCount; ++trail) {
        for (NSInteger index = 0; index < MSHFMaximumPoints; ++index) {
            CALayer *dot = trail < trails && index < count ? [CALayer layer] : nil;
            dot.zPosition = -(CGFloat)trail;
            if (dot) {
                [self.layer addSublayer:dot];
            }
            _dots[trail][index] = dot;
        }
    }
    _activeTrailCount = trails;
    _activeDotCount = count;
    [self mshf_applyTrailColorsWithFilter:self.siriEnabled ? @"screenBlendMode"
                                                           : nil];
}

- (void)mshf_layoutDotSizes {
    const CGFloat step =
        (CGRectGetWidth(self.bounds) - self.barSpacing) / _activeDotCount;
    const CGFloat diameter = MAX(step - self.barSpacing, 1);
    _step = MAX(step, 1);
    _firstX = self.barSpacing + diameter / 2;
    for (NSInteger trail = 0; trail < _activeTrailCount; ++trail) {
        for (NSInteger index = 0; index < _activeDotCount; ++index) {
            CALayer *dot = _dots[trail][index];
            dot.bounds = CGRectMake(0, 0, diameter, diameter);
            dot.cornerRadius = diameter / 2;
        }
    }
}

/// Moves one trail's dots.
- (void)mshf_applyHeights:(const CGFloat *)heights toTrail:(NSInteger)trail {
    for (NSInteger index = 0; index < _activeDotCount; ++index) {
        _dots[trail][index].position =
            CGPointMake(_firstX + index * _step, heights[index]);
    }
}

- (void)initializeWaveLayers {
    _activeTrailCount = 0;
    [self resetWaveLayers];
}

- (void)resetWaveLayers {
    [self mshf_rebuildDotsIfNeeded];
    [self mshf_layoutDotSizes];
    CGFloat baseline[MSHFMaximumPoints];
    for (NSInteger index = 0; index < _activeDotCount; ++index) {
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
        for (NSInteger index = 0; index < _activeDotCount; ++index) {
            CALayer *dot = _dots[trail][index];
            dot.backgroundColor = colors[trail];
            dot.compositingFilter = filter;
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
    for (NSInteger trail = 0; trail < _activeTrailCount; ++trail) {
        const CGFloat *heights = [self mshf_movedHeightsOfTrail:(MSHFTrail)trail];
        if (heights) {
            [self mshf_applyHeights:heights toTrail:trail];
        }
    }
}

@end
