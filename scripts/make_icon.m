#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <math.h>
#include <stdio.h>

static void draw_icon(CGContextRef ctx, CGFloat size) {
    CGFloat s = size / 1024.0;
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx, s, s);
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    // Standard macOS Big Sur / Tahoe icon squircle geometry (824x824 centered in 1024x1024)
    CGRect sqRect = CGRectMake(100.0, 100.0, 824.0, 824.0);
    CGFloat radius = 186.0;
    CGPathRef sqPath = CGPathCreateWithRoundedRect(sqRect, radius, radius, NULL);

    // 1. Soft outer drop shadow
    CGContextSaveGState(ctx);
    CGColorRef shadowColor = CGColorCreateSRGB(0.0, 0.0, 0.0, 0.38);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, -14.0 * s), 26.0 * s, shadowColor);
    CGContextSetRGBFillColor(ctx, 0.09, 0.095, 0.11, 1.0);
    CGContextAddPath(ctx, sqPath);
    CGContextFillPath(ctx);
    CGColorRelease(shadowColor);
    CGContextRestoreGState(ctx);

    // 2. Clip to squircle & draw dark obsidian vertical gradient
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, sqPath);
    CGContextClip(ctx);

    CGFloat bgComps[8] = {
        0.165, 0.170, 0.195, 1.0, // top
        0.075, 0.078, 0.092, 1.0  // bottom
    };
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgComps, NULL, 2);
    CGContextDrawLinearGradient(ctx, bgGrad, CGPointMake(512, 924), CGPointMake(512, 100), 0);
    CGGradientRelease(bgGrad);

    // Subtle radial top sheen
    CGFloat sheenComps[8] = {
        1.0, 1.0, 1.0, 0.07,
        1.0, 1.0, 1.0, 0.00
    };
    CGGradientRef sheen = CGGradientCreateWithColorComponents(cs, sheenComps, NULL, 2);
    CGContextDrawRadialGradient(ctx, sheen, CGPointMake(512, 820), 0, CGPointMake(512, 760), 560, 0);
    CGGradientRelease(sheen);

    // Subtle red ambient glow near the 12 o'clock red finish accent
    CGFloat glowComps[8] = {
        1.0, 0.271, 0.227, 0.26,
        1.0, 0.271, 0.227, 0.00
    };
    CGGradientRef redGlow = CGGradientCreateWithColorComponents(cs, glowComps, NULL, 2);
    CGContextDrawRadialGradient(ctx, redGlow, CGPointMake(512, 756), 0, CGPointMake(512, 756), 210, 0);
    CGGradientRelease(redGlow);

    // 3. Minimalist timer dial
    CGPoint center = CGPointMake(512.0, 512.0);
    CGFloat dialR = 244.0;
    CGFloat ringW = 40.0;

    // Recessed circular track
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.085);
    CGContextSetLineWidth(ctx, ringW);
    CGContextAddArc(ctx, center.x, center.y, dialR, 0, 2.0 * M_PI, 0);
    CGContextStrokePath(ctx);

    // 12 precision inner tick marks
    for (int i = 0; i < 12; i++) {
        CGFloat angle = (CGFloat)(M_PI_2 - (double)i * (2.0 * M_PI / 12.0));
        BOOL cardinal = (i % 3 == 0);
        CGFloat rOuter = dialR - 46.0;
        CGFloat rInner = cardinal ? (rOuter - 26.0) : (rOuter - 15.0);
        CGContextSetLineWidth(ctx, cardinal ? 8.5 : 5.5);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        if (i == 0) {
            CGContextSetRGBStrokeColor(ctx, 1.0, 0.271, 0.227, 0.95); // 12 o'clock red mark
        } else {
            CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, cardinal ? 0.36 : 0.16);
        }
        CGContextMoveToPoint(ctx, center.x + rInner * cos(angle), center.y + rInner * sin(angle));
        CGContextAddLineToPoint(ctx, center.x + rOuter * cos(angle), center.y + rOuter * sin(angle));
        CGContextStrokePath(ctx);
    }

    // Active countdown progress arc: crisp luminous white sweeping clockwise from ~12:08 to ~9:00
    // (In Y-up radians: 12 o'clock = pi/2, clockwise decreases angle)
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineWidth(ctx, ringW);

    // Main white arc (from 12 o'clock clockwise to 9 o'clock)
    CGFloat whiteStart = (CGFloat)(M_PI_2 - 0.12);
    CGFloat whiteEnd   = (CGFloat)(M_PI_2 - 1.50 * M_PI);
    CGContextSetRGBStrokeColor(ctx, 0.95, 0.96, 0.98, 0.96);
    CGContextAddArc(ctx, center.x, center.y, dialR, whiteStart, whiteEnd, 1);
    CGContextStrokePath(ctx);

    // Final red countdown zone arc approaching 12 o'clock
    CGFloat redStart = (CGFloat)(M_PI_2 + 0.72);
    CGFloat redEnd   = (CGFloat)(M_PI_2 + 0.12);
    CGContextSetRGBStrokeColor(ctx, 1.0, 0.271, 0.227, 1.0);
    CGContextAddArc(ctx, center.x, center.y, dialR, redStart, redEnd, 1);
    CGContextStrokePath(ctx);

    // Sleek minimal countdown pointer hand pointing to the leading edge (9 o'clock)
    CGFloat handAngle = whiteEnd;
    CGFloat handLen = 148.0;
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.96);
    CGContextSetLineWidth(ctx, 22.0);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextMoveToPoint(ctx, center.x, center.y);
    CGContextAddLineToPoint(ctx, center.x + handLen * cos(handAngle), center.y + handLen * sin(handAngle));
    CGContextStrokePath(ctx);

    // Center hub (white ring + Apple systemRed center dot)
    CGContextSetRGBFillColor(ctx, 0.96, 0.97, 0.99, 1.0);
    CGContextAddArc(ctx, center.x, center.y, 32.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    CGContextSetRGBFillColor(ctx, 1.0, 0.271, 0.227, 1.0);
    CGContextAddArc(ctx, center.x, center.y, 16.0, 0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    // 4. Crisp subtle glass inner border on the squircle
    CGPathRef rimPath = CGPathCreateWithRoundedRect(CGRectInset(sqRect, 2.5, 2.5), radius - 2.5, radius - 2.5, NULL);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.14);
    CGContextSetLineWidth(ctx, 4.5);
    CGContextAddPath(ctx, rimPath);
    CGContextStrokePath(ctx);
    CGPathRelease(rimPath);

    CGContextRestoreGState(ctx);
    CGPathRelease(sqPath);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(ctx);
}

static BOOL write_png(const char *path, int px) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:px
                      pixelsHigh:px
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    NSGraphicsContext *gctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gctx];
    CGContextRef ctx = gctx.CGContext;
    CGContextClearRect(ctx, CGRectMake(0, 0, px, px));
    draw_icon(ctx, (CGFloat)px);
    [NSGraphicsContext restoreGraphicsState];

    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) {
            fprintf(stderr, "Usage: make_icon <iconset_dir> <preview_png>\n");
            return 1;
        }
        const char *dir = argv[1];
        const char *preview = argv[2];

        struct { const char *name; int px; } specs[] = {
            { "icon_16x16.png",      16 },
            { "icon_16x16@2x.png",   32 },
            { "icon_32x32.png",      32 },
            { "icon_32x32@2x.png",   64 },
            { "icon_128x128.png",   128 },
            { "icon_128x128@2x.png",256 },
            { "icon_256x256.png",   256 },
            { "icon_256x256@2x.png",512 },
            { "icon_512x512.png",   512 },
            { "icon_512x512@2x.png",1024 }
        };

        for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); i++) {
            char path[512];
            snprintf(path, sizeof(path), "%s/%s", dir, specs[i].name);
            if (!write_png(path, specs[i].px)) {
                fprintf(stderr, "Failed writing %s\n", path);
                return 1;
            }
        }
        if (!write_png(preview, 512)) {
            fprintf(stderr, "Failed writing %s\n", preview);
            return 1;
        }
    }
    return 0;
}
