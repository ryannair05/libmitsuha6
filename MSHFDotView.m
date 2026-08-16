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
    CGPathRef baseline = [self mshf_copyPathForPoints:self.points];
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
    CGPathRelease(baseline);
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor {
    [super updateWaveColor:waveColor
              subwaveColor:subwaveColor
           subSubwaveColor:subwaveColor];
    redDots.fillColor = waveColor;
    greenDots.fillColor = subwaveColor;
    blueDots.fillColor = subwaveColor;
    redDots.hidden = NO;
    greenDots.hidden = NO;
    blueDots.hidden = NO;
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
    redDots.hidden = NO;
    greenDots.hidden = NO;
    blueDots.hidden = NO;
    redDots.compositingFilter = @"screenBlendMode";
    greenDots.compositingFilter = @"screenBlendMode";
    blueDots.compositingFilter = @"screenBlendMode";
}

- (CGPathRef)mshf_copyPathForPoints:(const CGPoint *)points {
    CGFloat step = (CGRectGetWidth(self.bounds) - self.barSpacing) /
                   (CGFloat)self.numberOfPoints;
    CGFloat diameter = MAX(step - self.barSpacing, 1);
    step = MAX(step, 1);
    CGMutablePathRef path = CGPathCreateMutable();
    for (NSInteger index = 0; index < self.numberOfPoints; ++index) {
        CGFloat y = isfinite(points[index].y) ? points[index].y : self.waveOffset;
        CGFloat originX = index * step + self.barSpacing;
        CGRect ellipse = CGRectMake(originX, y - diameter / 2,
                                    diameter, diameter);
        CGPathAddEllipseInRect(path, NULL, ellipse);
    }
    return path;
}

- (void)redraw {
    CGPathRef path = [self mshf_copyPathForPoints:self.points];
    [self mshf_setPath:path forLayer:redDots animationKey:@"mshf.path"];
    CGPathRelease(path);
    if (self.siriEnabled) {
        path = [self mshf_copyPathForPoints:
                         [self mshf_pointsAtHistoryAge:0.25]];
        [self mshf_setPath:path forLayer:greenDots animationKey:@"mshf.path"];
        CGPathRelease(path);
        path = [self mshf_copyPathForPoints:
                         [self mshf_pointsAtHistoryAge:0.50]];
        [self mshf_setPath:path forLayer:blueDots animationKey:@"mshf.path"];
        CGPathRelease(path);
    }
}

@end
