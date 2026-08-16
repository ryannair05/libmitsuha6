#import "public/MSHFBarView.h"
#import "MSHFViewInternal.h"

@implementation MSHFBarView

- (CFTimeInterval)mshf_motionDuration {
    return 0.25;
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

- (void)initializeWaveLayers {
    self.layer.sublayers = nil;
    redBars = [CAShapeLayer layer];
    redBars.fillColor = self.waveColor;
    redBars.frame = self.bounds;
    redBars.contentsScale = self.contentScaleFactor;
    redBars.zPosition = 0;
    [self.layer addSublayer:redBars];

    if (self.siriEnabled) {
        greenBars = [CAShapeLayer layer];
        blueBars = [CAShapeLayer layer];
        greenBars.fillColor = self.subwaveColor;
        blueBars.fillColor = self.subSubwaveColor;
        greenBars.frame = self.bounds;
        blueBars.frame = self.bounds;
        greenBars.contentsScale = self.contentScaleFactor;
        blueBars.contentsScale = self.contentScaleFactor;
        greenBars.zPosition = -1;
        blueBars.zPosition = -2;
        redBars.compositingFilter = @"screenBlendMode";
        greenBars.compositingFilter = @"screenBlendMode";
        blueBars.compositingFilter = @"screenBlendMode";
        [self.layer addSublayer:greenBars];
        [self.layer addSublayer:blueBars];
    } else {
        redBars.compositingFilter = nil;
        greenBars = nil;
        blueBars = nil;
    }
    [self resetWaveLayers];
}

- (void)resetWaveLayers {
    CGPathRef baseline = [self mshf_copyPathForPoints:self.points];
    redBars.frame = self.bounds;
    redBars.path = baseline;
    if (greenBars) {
        greenBars.frame = self.bounds;
        greenBars.path = baseline;
    }
    if (blueBars) {
        blueBars.frame = self.bounds;
        blueBars.path = baseline;
    }
    CGPathRelease(baseline);
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor {
    [super updateWaveColor:waveColor
              subwaveColor:subwaveColor
           subSubwaveColor:subwaveColor];
    redBars.fillColor = waveColor;
    greenBars.fillColor = subwaveColor;
    blueBars.fillColor = subwaveColor;
    redBars.hidden = NO;
    greenBars.hidden = NO;
    blueBars.hidden = NO;
    redBars.compositingFilter = nil;
    greenBars.compositingFilter = nil;
    blueBars.compositingFilter = nil;
}

- (void)updateWaveColor:(CGColorRef)waveColor
           subwaveColor:(CGColorRef)subwaveColor
        subSubwaveColor:(CGColorRef)subSubwaveColor {
    [super updateWaveColor:waveColor
              subwaveColor:subwaveColor
           subSubwaveColor:subSubwaveColor];
    redBars.fillColor = waveColor;
    greenBars.fillColor = subwaveColor;
    blueBars.fillColor = subSubwaveColor;
    redBars.hidden = NO;
    greenBars.hidden = NO;
    blueBars.hidden = NO;
    redBars.compositingFilter = @"screenBlendMode";
    greenBars.compositingFilter = @"screenBlendMode";
    blueBars.compositingFilter = @"screenBlendMode";
}

- (CGPathRef)mshf_copyPathForPoints:(const CGPoint *)points {
    CGFloat step = (CGRectGetWidth(self.bounds) - self.barSpacing) /
                   (CGFloat)self.numberOfPoints;
    CGFloat barWidth = MAX(step - self.barSpacing, 1);
    step = MAX(step, 1);
    CGFloat viewHeight = CGRectGetHeight(self.bounds);
    CGMutablePathRef path = CGPathCreateMutable();
    for (NSInteger index = 0; index < self.numberOfPoints; ++index) {
        CGFloat y = isfinite(points[index].y) ? points[index].y : self.waveOffset;
        CGFloat height = MAX(viewHeight - y, 1);
        CGRect rectangle = CGRectMake(index * step + self.barSpacing, y,
                                      barWidth, height);
        CGFloat radius = MIN(MAX(self.barCornerRadius, 0),
                             MIN(barWidth, height) / 2);
        CGPathAddRoundedRect(path, NULL, rectangle, radius, radius);
    }
    return path;
}

- (void)redraw {
    CGPathRef path = [self mshf_copyPathForPoints:self.points];
    [self mshf_setPath:path forLayer:redBars animationKey:@"mshf.path"];
    CGPathRelease(path);
    if (self.siriEnabled) {
        path = [self mshf_copyPathForPoints:
                         [self mshf_pointsAtHistoryAge:0.25]];
        [self mshf_setPath:path forLayer:greenBars animationKey:@"mshf.path"];
        CGPathRelease(path);
        path = [self mshf_copyPathForPoints:
                         [self mshf_pointsAtHistoryAge:0.50]];
        [self mshf_setPath:path forLayer:blueBars animationKey:@"mshf.path"];
        CGPathRelease(path);
    }
}

@end
