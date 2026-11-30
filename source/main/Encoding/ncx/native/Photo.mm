// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
namespace ubx {
Obj grayPhoto(NSData *data) {
  require(data.length == 96 * 96, @"Photo pixel size");
  const uint8_t *p = (const uint8_t *)data.bytes;
  std::vector<double> v(p, p + data.length);
  auto bits = [NSMutableData dataWithLength:1168];
  uint8_t *b = (uint8_t *)bits.mutableBytes;
  uint8_t hdr[] = {0, 0, 0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 96, 0, 96};
  memcpy(b, hdr, 16);
  for (int y = 0; y < 96; y++)
    for (int x = 0; x < 96; x++) {
      size_t i = y * 96 + x;
      double old = v[i], value = old >= 128 ? 255 : 0;
      if (!value)
        b[16 + y * 12 + x / 8] |= 128 >> (x % 8);
      double error = old - value;
      const int dx[] = {1, -1, 0, 1}, dy[] = {0, 1, 1, 1};
      const double weights[] = {7. / 16, 3. / 16, 5. / 16, 1. / 16};
      for (int j = 0; j < 4; j++)
        if (x + dx[j] >= 0 && x + dx[j] < 96 && y + dy[j] < 96)
          v[(y + dy[j]) * 96 + x + dx[j]] += error * weights[j];
    }
  return @{@"width" : @96, @"height" : @96, @"bits" : hex(bits)};
}
Obj photo(NSData *data) {
  require(data.length && data.length <= responseLimit, @"Photo input limit");
  CGImageSourceRef src =
      CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
  require(src, @"Photo is corrupt or unsupported");
  NSDictionary *props =
      CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
  double w = [props[(__bridge NSString *)kCGImagePropertyPixelWidth]
             doubleValue],
         h = [props[(__bridge NSString *)kCGImagePropertyPixelHeight]
             doubleValue];
  if (w <= 0 || h <= 0 || w * h > 40000000) {
    CFRelease(src);
    throw Error(@"Photo is corrupt or unsupported", @"invalid-source");
  }
  NSDictionary *options = @{
    (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
    (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform : @YES,
    (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @96,
    (__bridge NSString *)kCGImageSourceShouldCacheImmediately : @YES
  };
  CGImageRef image = CGImageSourceCreateThumbnailAtIndex(
      src, 0, (__bridge CFDictionaryRef)options);
  CFRelease(src);
  require(image, @"Photo is corrupt or unsupported");
  size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
  uint8_t pixels[96 * 96];
  memset(pixels, 255, sizeof(pixels));
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  CGContextRef context = CGBitmapContextCreate(pixels, 96, 96, 8, 96, gray,
                                               (CGBitmapInfo)kCGImageAlphaNone);
  CGColorSpaceRelease(gray);
  if (!context) {
    CGImageRelease(image);
    throw Error(@"Photo decode failed", @"invalid-source");
  }
  CGContextSetGrayFillColor(context, 1, 1);
  CGContextFillRect(context, CGRectMake(0, 0, 96, 96));
  CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
  CGContextDrawImage(
      context, CGRectMake((96 - width) / 2, (96 - height) / 2, width, height),
      image);
  CGImageRelease(image);
  CGContextRelease(context);
  return grayPhoto([NSData dataWithBytes:pixels length:sizeof(pixels)]);
}
} // namespace ubx
