// Draws the app icon and writes it as an .iconset folder: make_icon <folder>

#import <AppKit/AppKit.h>

static void draw(CGFloat size) {
    const CGFloat unit = size / 1024;
    NSAffineTransform* scale = [NSAffineTransform transform];
    [scale scaleBy:unit];
    [scale concat];

    NSBezierPath* tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100, 100, 824, 824) xRadius:186 yRadius:186];
    [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.20 green:0.18 blue:0.17 alpha:1]
                                   endingColor:[NSColor colorWithSRGBRed:0.09 green:0.08 blue:0.08 alpha:1]] drawInBezierPath:tile angle:-90];
    [tile addClip];

    // Two orbits: weightless, and still moving.
    for (int i = 0; i < 2; ++i) {
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform* tilt = [NSAffineTransform transform];
        [tilt translateXBy:512 yBy:512];
        [tilt rotateByDegrees:i ? -32 : 28];
        [tilt concat];
        NSBezierPath* orbit = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(-340, -128, 680, 256)];
        orbit.lineWidth = 15;
        [[NSColor colorWithWhite:1 alpha:i ? 0.13 : 0.24] setStroke];
        [orbit stroke];
        [NSGraphicsContext restoreGraphicsState];
    }

    NSBezierPath* arrow = [NSBezierPath bezierPath];
    [arrow moveToPoint:NSMakePoint(356, 724)];
    [arrow lineToPoint:NSMakePoint(452, 330)];
    [arrow lineToPoint:NSMakePoint(542, 478)];
    [arrow lineToPoint:NSMakePoint(716, 522)];
    [arrow closePath];
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    NSShadow* shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.5];
    shadow.shadowBlurRadius = 46 * unit;
    shadow.shadowOffset = NSMakeSize(0, -18 * unit);
    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    [NSColor.whiteColor set];
    arrow.lineWidth = 92;
    [arrow stroke];
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor colorWithSRGBRed:0xD9 / 255.0 green:0x77 / 255.0 blue:0x57 / 255.0 alpha:1] set];
    arrow.lineWidth = 50;
    [arrow stroke];
    [arrow fill];
}

int main(int, char** argv) {
    @autoreleasepool {
        NSString* folder = @(argv[1]);
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        for (int points : {16, 32, 128, 256, 512})
            for (int density : {1, 2}) {
                const int size = points * density;
                NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:size pixelsHigh:size bitsPerSample:8
                                                                              samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                                  bytesPerRow:0 bitsPerPixel:0];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
                draw(size);
                NSString* name = [NSString stringWithFormat:@"icon_%dx%d%@.png", points, points, density == 2 ? @"@2x" : @""];
                [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES];
            }
    }
}
