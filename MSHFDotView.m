#import "public/MSHFDotView.h"
#import "MSHFViewInternal.h"

@implementation MSHFDotView

- (CFTimeInterval)mshf_motionDuration {
    return 0.25;
}

- (instancetype)initWithFrame:(CGRect)frame barSpacing:(CGFloat)barSpacing {
    self = [self initWithFrame:frame];
    if (self) {
        _barSpacing = barSpacing;
    }
    return self;
}

- (void)initializeWaveLayers {
    self.layer.sublayers = nil;
    redDots = [CAShapeLayer layer];
    redDots.fillColor = self.waveColor;
    redDots.frame = self.bounds;
    redDots.contentsScale = self.contentScaleFactor;
    redDots.zPosition = 0;
    [self.layer addSublayer:redDots];

    if (self.siriEnabled) {
        greenDots = [CAShapeLayer layer];
        blueDots = [CAShapeLayer layer];
        greenDots.fillColor = self.subwaveColor;
        blueDots.fillColor = self.subSubwaveColor;
        greenDots.frame = self.bounds;
        blueDots.frame = self.bounds;
        greenDots.contentsScale = self.contentScaleFactor;
        blueDots.contentsScale = self.contentScaleFactor;
        greenDots.zPosition = -1;
        blueDots.zPosition = -2;
        redDots.compositingFilter = @"screenBlendMode";
        greenDots.compositingFilter = @"screenBlendMode";
        blueDots.compositingFilter = @"screenBlendMode";
        [self.layer addSublayer:greenDots];
        [self.layer addSublayer:blueDots];
    } else {
        redDots.compositingFilter = nil;
        greenDots = nil;
        blueDots = nil;
    }
    [self resetWaveLayers];
}

- (void)resetWaveLayers {
    CGPathRef baseline = [self mshf_pathForPoints:self.points].CGPath;
    redDots.frame = self.bounds;
    redDots.path = baseline;
    if (greenDots) {
        greenDots.frame = self.bounds;
        greenDots.path = baseline;
    }
    if (blueDots) {
        blueDots.frame = self.bounds;
        blueDots.path = baseline;
    }
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor {
    [super updateWaveColor:waveColor subwaveColor:subwaveColor];
    redDots.fillColor = waveColor;
    redDots.compositingFilter = nil;
    greenDots.compositingFilter = nil;
    blueDots.compositingFilter = nil;
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor
        subSubwaveColor:(CGColorRef)subSubwaveColor {
    [super updateWaveColor:waveColor
              subwaveColor:subwaveColor
           subSubwaveColor:subSubwaveColor];
    redDots.fillColor = waveColor;
    greenDots.fillColor = subwaveColor;
    blueDots.fillColor = subSubwaveColor;
}

- (UIBezierPath *)mshf_pathForPoints:(const CGPoint *)points {
    CGFloat step = (CGRectGetWidth(self.bounds) - self.barSpacing) /
                   (CGFloat)self.numberOfPoints;
    CGFloat diameter = MAX(step - self.barSpacing, 1);
    step = MAX(step, 1);
    UIBezierPath *path = [UIBezierPath bezierPath];
    for (NSInteger index = 0; index < self.numberOfPoints; ++index) {
        CGFloat y = isfinite(points[index].y) ? points[index].y : self.waveOffset;
        CGFloat originX = index * step + self.barSpacing;
        CGRect ellipse = CGRectMake(originX, y - diameter / 2,
                                    diameter, diameter);
        [path appendPath:[UIBezierPath bezierPathWithOvalInRect:ellipse]];
    }
    return path;
}

- (void)redraw {
    [self mshf_setPath:[self mshf_pathForPoints:self.points].CGPath
               forLayer:redDots
           animationKey:@"mshf.path"];
    if (self.siriEnabled) {
        [self mshf_setPath:
                  [self mshf_pathForPoints:[self mshf_pointsAtHistoryAge:0.25]].CGPath
                   forLayer:greenDots
               animationKey:@"mshf.path"];
        [self mshf_setPath:
                  [self mshf_pathForPoints:[self mshf_pointsAtHistoryAge:0.50]].CGPath
                   forLayer:blueDots
               animationKey:@"mshf.path"];
    }
}

@end
