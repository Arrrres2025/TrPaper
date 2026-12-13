#import <Cocoa/Cocoa.h>

// The approved art is a 1254 px square preview. Render its tile inside a
// continuous-corner mask, leaving transparent padding for the Dock.
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) return 2;
        NSImage *art = [[NSImage alloc] initWithContentsOfFile:@(argv[3])];
        if (!art) return 3;
        CGFloat size = atoi(argv[2]);
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
            isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
        NSRectFillUsingOperation(NSMakeRect(0, 0, size, size), NSCompositingOperationClear);
        NSBezierPath *tile = [NSBezierPath bezierPath];
        for (int i = 0; i < 4; i++) {
            NSAffineTransform *t = [NSAffineTransform transform];
            [t translateXBy:size/2 yBy:size/2];
            [t rotateByDegrees:90*i];
            [t scaleBy:size*0.4];
            NSPoint start = [t transformPoint:NSMakePoint(0.40, -1)];
            if (!i) [tile moveToPoint:start]; else [tile lineToPoint:start];
            [tile curveToPoint:[t transformPoint:NSMakePoint(1, -0.40)]
                 controlPoint1:[t transformPoint:NSMakePoint(0.84, -1)]
                 controlPoint2:[t transformPoint:NSMakePoint(1, -0.84)]];
        }
        [tile closePath];
        [tile addClip];
        art.size = NSMakeSize(1254, 1254);
        [art drawInRect:NSInsetRect(NSMakeRect(0, 0, size, size), size*0.1, size*0.1)
               fromRect:NSMakeRect(142, 136, 970, 970)
              operation:NSCompositingOperationSourceOver fraction:1];
        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:@(argv[1]) atomically:YES] ? 0 : 4;
    }
}
