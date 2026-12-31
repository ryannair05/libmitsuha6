// Draws every style and color mode with broken and extreme settings, alone and in
// pairs. Run it with run.sh.

#import "../MSHFViewInternal.h"
#import "../public/MSHFConfig.h"

#import <signal.h>

static char currentCase[1024];
static int problems;

static void Crashed(int signal) {
    fprintf(stderr, "crashed (%s) with %s\n", strsignal(signal), currentCase);
    _exit(1);
}

static BOOL IsFinite(CGRect rect) {
    return isfinite(rect.origin.x) && isfinite(rect.origin.y) &&
           isfinite(rect.size.width) && isfinite(rect.size.height);
}

static BOOL LayersAreFinite(CALayer *layer) {
    if (!IsFinite(layer.frame)) {
        return NO;
    }
    if ([layer isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)layer).path &&
        !CGRectIsNull(CGPathGetBoundingBox(((CAShapeLayer *)layer).path)) &&
        !IsFinite(CGPathGetBoundingBox(((CAShapeLayer *)layer).path))) {
        return NO;
    }
    for (CALayer *sublayer in layer.sublayers) {
        if (!LayersAreFinite(sublayer)) {
            return NO;
        }
    }
    return YES;
}

static void Draw(NSDictionary *settings) {
    strlcpy(currentCase,
            [[settings.description stringByReplacingOccurrencesOfString:@"\n"
                                                             withString:@""] UTF8String],
            sizeof(currentCase));
    @try {
        MSHFConfig *config = [[MSHFConfig alloc] initWithDictionary:settings];
        MSHFView *view = [config initializeViewWithFrame:CGRectZero];
        [view layoutIfNeeded];
        view.frame = CGRectMake(0, 0, 390, 200);
        [view layoutIfNeeded];
        for (int step = 1; step <= 6; ++step) {
            [view mshf_receivePreviewAtTime:step / 10.0];
            [view mshf_drawAtTime:step / 10.0];
            if (step == 3) {
                view.frame = CGRectMake(0, 0, 200, 400);
                [view layoutIfNeeded];
            }
        }
        if (!LayersAreFinite(view.layer)) {
            ++problems;
            printf("not finite: %s\n", currentCase);
        }
    } @catch (NSException *exception) {
        ++problems;
        printf("%s: %s\n", exception.name.UTF8String, currentCase);
    }
}

int main(void) {
    @autoreleasepool {
        for (int mode = 0; mode < 3; mode++) {
            MSHFConfig *config = [[MSHFConfig alloc] initWithDictionary:@{
                @"style" : @2,
                @"colorMode" : @(mode),
                @"lineThickness" : @7
            }];
            config.artworkColor = UIColor.blueColor;
            MSHFView *v = [config initializeViewWithFrame:CGRectMake(0, 0, 390, 200)];
            [v setNeedsLayout];
            [v layoutIfNeeded];
            assert(v.layer.sublayers.count == (mode == 1 ? 3 : 1));
            for (CAShapeLayer *line in v.layer.sublayers) {
                assert(line.lineWidth == 7 && CGRectEqualToRect(line.frame, v.bounds));
            }
            if (mode == 0) {
                assert(CGColorEqualToColor(
                    v.waveColor, [UIColor.blueColor colorWithAlphaComponent:0.7].CGColor));
            }
        }
    }
    for (int number = 1; number < NSIG; ++number) {
        if (number == SIGTRAP || number == SIGILL || number == SIGSEGV ||
            number == SIGBUS || number == SIGABRT || number == SIGFPE) {
            signal(number, Crashed);
        }
    }
    @autoreleasepool {
        NSArray<NSString *> *keys = @[
            @"enabled", @"numberOfPoints", @"barSpacing", @"barCornerRadius",
            @"lineThickness", @"dynamicColorAlpha", @"waveColor", @"enableFFT",
            @"gain", @"sensitivity", @"limiter", @"fps", @"waveOffset",
            @"keepsAudioCaptureWarm"
        ];
        NSArray *broken = @[
            @(NAN), @(INFINITY), @(-INFINITY), @1e300, @(LLONG_MAX), @"", @"text",
            @"#12:nan", @"#FFFFFF:9", @"-12345", @[], @{}, NSDate.date, NSData.data
        ];
        NSArray *extreme = @[ @999999, @-999999, @0, @-1, @0.5, @32 ];
        int cases = 0;
        for (id style in [@[ @0, @1, @2, @3, @4 ] arrayByAddingObjectsFromArray:broken]) {
            for (id mode in [@[ @0, @1, @2 ] arrayByAddingObjectsFromArray:broken]) {
                Draw(@{@"style" : style, @"colorMode" : mode});
                ++cases;
            }
        }
        for (int style = 0; style < 5; ++style) {
            for (int mode = 0; mode < 3; ++mode) {
                NSDictionary *base = @{@"style" : @(style), @"colorMode" : @(mode)};
                for (NSString *key in keys) {
                    for (id value in [broken arrayByAddingObjectsFromArray:extreme]) {
                        NSMutableDictionary *one = [base mutableCopy];
                        one[key] = value;
                        Draw(one);
                        ++cases;
                    }
                }
                for (NSUInteger first = 0; first < keys.count; ++first) {
                    for (NSUInteger second = first + 1; second < keys.count; ++second) {
                        for (id left in extreme) {
                            for (id right in extreme) {
                                @autoreleasepool {
                                    NSMutableDictionary *pair = [base mutableCopy];
                                    pair[keys[first]] = left;
                                    pair[keys[second]] = right;
                                    Draw(pair);
                                    ++cases;
                                }
                            }
                        }
                    }
                }
            }
        }
        printf("%d settings: %d problems\n", cases, problems);
    }
    return problems != 0;
}
