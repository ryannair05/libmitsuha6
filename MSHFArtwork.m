#import "public/MSHFArtwork.h"

#import <ImageIO/ImageIO.h>

/// Few pixels, but enough that scaling down to them keeps the average.
enum { MSHFArtworkSide = 40 };

UIColor *MSHFAverageColorOfImage(CGImageRef image) {
    // Drawn anew, a picture in any format has this one. The proportions don't matter.
    uint8_t pixels[MSHFArtworkSide][MSHFArtworkSide][4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(
        pixels, MSHFArtworkSide, MSHFArtworkSide, 8, sizeof(pixels[0]), space,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGContextDrawImage(context,
                       CGRectMake(0, 0, MSHFArtworkSide, MSHFArtworkSide), image);
    CGContextRelease(context);

    uint32_t red = 0, green = 0, blue = 0;
    for (int row = 0; row < MSHFArtworkSide; ++row) {
        for (int column = 0; column < MSHFArtworkSide; ++column) {
            red += pixels[row][column][0];
            green += pixels[row][column][1];
            blue += pixels[row][column][2];
        }
    }
    const CGFloat total = MSHFArtworkSide * MSHFArtworkSide * 255;
    return [UIColor colorWithRed:red / total
                           green:green / total
                            blue:blue / total
                           alpha:1];
}

UIColor *MSHFAverageColorOfImageData(NSData *data) {
    CGImageSourceRef source =
        CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) {
        return nil;
    }
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(
        source, 0, (__bridge CFDictionaryRef)@{
            (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize : @(MSHFArtworkSide),
        });
    CFRelease(source);
    if (!image) {
        return nil;
    }
    UIColor *color = MSHFAverageColorOfImage(image);
    CGImageRelease(image);
    return color;
}
