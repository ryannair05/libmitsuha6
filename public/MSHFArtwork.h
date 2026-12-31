#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// What color a picture is on average, for `MSHFConfig.artworkColor`. Reading one takes
// a millisecond or two, so do it off the main thread.

/// The average color of an image, opaque.
FOUNDATION_EXPORT UIColor *MSHFAverageColorOfImage(CGImageRef image);
/// The average color of an encoded image, which is decoded no larger than needed. Nil if
/// it can't be read.
FOUNDATION_EXPORT UIColor *_Nullable MSHFAverageColorOfImageData(NSData *data);

NS_ASSUME_NONNULL_END
