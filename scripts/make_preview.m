#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#include <math.h>
#include <stdio.h>

static void draw_str(CGContextRef ctx, const char *utf8, CGFloat x, CGFloat y, CTFontRef font, CGColorRef color, CGFloat *outW) {
    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    const void *keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    const void *vals[2] = { font, color };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 2,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef as = CFAttributedStringCreate(kCFAllocatorDefault, s, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(as);
    if (outW) *outW = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CGContextSetTextPosition(ctx, x, y);
    CTLineDraw(line, ctx);
    CFRelease(line);
    CFRelease(as);
    CFRelease(attrs);
    CFRelease(s);
}

static CGFloat measure_str(const char *utf8, CTFontRef font) {
    CFStringRef s = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
    const void *keys[1] = { kCTFontAttributeName };
    const void *vals[1] = { font };
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 1,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef as = CFAttributedStringCreate(kCFAllocatorDefault, s, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(as);
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    CFRelease(as);
    CFRelease(attrs);
    CFRelease(s);
    return w;
}

static void draw_rounded_card(CGContextRef ctx, CGRect r, CGFloat rad) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
    CGContextSetRGBFillColor(ctx, 0.088, 0.095, 0.115, 1.0);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.11);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);
}

static void draw_menubar(CGContextRef ctx, CGRect card, const char *timerText, BOOL isRedPill, BOOL isDimmed, CGFloat progress, CGFloat *outTimerCenterX) {
    CGFloat barH = 28.0;
    CGRect bar = CGRectMake(card.origin.x, CGRectGetMaxY(card) - barH, card.size.width, barH);

    CGContextSaveGState(ctx);
    CGPathRef clip = CGPathCreateWithRoundedRect(card, 14.0, 14.0, NULL);
    CGContextAddPath(ctx, clip);
    CGContextClip(ctx);

    CGContextSetRGBFillColor(ctx, 0.125, 0.132, 0.155, 0.96);
    CGContextFillRect(ctx, bar);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.08);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextMoveToPoint(ctx, bar.origin.x, bar.origin.y + 0.5);
    CGContextAddLineToPoint(ctx, CGRectGetMaxX(bar), bar.origin.y + 0.5);
    CGContextStrokePath(ctx);

    CTFontRef barFont = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightMedium];
    CTFontRef barSemi = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightSemibold];
    CTFontRef sysFont = (__bridge CTFontRef)[NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];

    CGColorRef white95 = CGColorCreateSRGB(1.0, 1.0, 1.0, isDimmed ? 0.48 : 0.96);
    CGColorRef white65 = CGColorCreateSRGB(1.0, 1.0, 1.0, 0.55);
    CGColorRef white100 = CGColorCreateSRGB(1.0, 1.0, 1.0, 1.0);

    CGFloat textY = bar.origin.y + 9.5;
    // Right side clock
    const char *clockTxt = "18:30";
    CGFloat clockW = measure_str(clockTxt, barFont);
    CGFloat clockX = CGRectGetMaxX(bar) - 14.0 - clockW;
    draw_str(ctx, clockTxt, clockX, textY, barFont, white65, NULL);

    // Subtle battery pill icon
    CGFloat batX = clockX - 30.0;
    CGFloat batY = bar.origin.y + 9.0;
    CGPathRef bat = CGPathCreateWithRoundedRect(CGRectMake(batX, batY, 19.0, 10.0), 2.5, 2.5, NULL);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.45);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextAddPath(ctx, bat);
    CGContextStrokePath(ctx);
    CGPathRelease(bat);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.45);
    CGContextFillRect(ctx, CGRectMake(batX + 2.0, batY + 2.0, 13.0, 6.0));
    CGContextFillRect(ctx, CGRectMake(batX + 20.0, batY + 3.0, 1.5, 4.0));

    // Timer item
    CGFloat tw = measure_str(timerText, isRedPill ? barSemi : barFont);
    CGFloat pillW = 48.0;
    CGFloat pillX = batX - 14.0 - pillW;
    if (outTimerCenterX) *outTimerCenterX = pillX + pillW * 0.5;

    if (isRedPill) {
        // Soft outer red pulse halo
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat gc[8] = { 1.0, 0.271, 0.227, 0.35, 1.0, 0.271, 0.227, 0.0 };
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, gc, NULL, 2);
        CGContextDrawRadialGradient(ctx, g, CGPointMake(pillX + pillW * 0.5, bar.origin.y + barH * 0.5), 0,
                                    CGPointMake(pillX + pillW * 0.5, bar.origin.y + barH * 0.5), 42.0, 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(cs);

        CGPathRef redPill = CGPathCreateWithRoundedRect(CGRectMake(pillX + 2.0, bar.origin.y + 5.0, pillW - 4.0, 18.0), 5.0, 5.0, NULL);
        CGContextSetRGBFillColor(ctx, 1.0, 0.271, 0.227, 1.0);
        CGContextAddPath(ctx, redPill);
        CGContextFillPath(ctx);
        CGPathRelease(redPill);
        draw_str(ctx, timerText, pillX + floor((pillW - tw) * 0.5), textY, barSemi, white100, NULL);
    } else {
        draw_str(ctx, timerText, pillX + floor((pillW - tw) * 0.5), textY, barFont, white95, NULL);
        if (progress >= 0.0) {
            CGFloat trackX = pillX + 4.0;
            CGFloat trackW = pillW - 8.0;
            CGFloat barY = bar.origin.y + 4.5;
            CGPathRef track = CGPathCreateWithRoundedRect(CGRectMake(trackX, barY, trackW, 1.5), 0.75, 0.75, NULL);
            CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.16);
            CGContextAddPath(ctx, track);
            CGContextFillPath(ctx);
            CGPathRelease(track);

            CGFloat fillW = MAX(1.5, trackW * MIN(1.0, progress));
            CGPathRef fill = CGPathCreateWithRoundedRect(CGRectMake(trackX, barY, fillW, 1.5), 0.75, 0.75, NULL);
            CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.74);
            CGContextAddPath(ctx, fill);
            CGContextFillPath(ctx);
            CGPathRelease(fill);
        }
    }

    // Left menu label
    draw_str(ctx, "BasicTimer", bar.origin.x + 14.0, textY, sysFont, white65, NULL);

    CGColorRelease(white95);
    CGColorRelease(white65);
    CGColorRelease(white100);
    CGPathRelease(clip);
    CGContextRestoreGState(ctx);
}

static void draw_popover(CGContextRef ctx, CGFloat ox, CGFloat oy) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, ox, oy);
    CGRect bounds = CGRectMake(0, 0, 232.0, 119.0);

    // Drop shadow
    CGContextSaveGState(ctx);
    CGColorRef sc = CGColorCreateSRGB(0, 0, 0, 0.55);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -10), 22, sc);
    CGPathRef outer = CGPathCreateWithRoundedRect(CGRectInset(bounds, 0.5, 0.5), 11.0, 11.0, NULL);
    CGContextSetRGBFillColor(ctx, 0.145, 0.145, 0.157, 0.98);
    CGContextAddPath(ctx, outer);
    CGContextFillPath(ctx);
    CGColorRelease(sc);
    CGContextRestoreGState(ctx);

    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.16);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextAddPath(ctx, outer);
    CGContextStrokePath(ctx);
    CGPathRelease(outer);

    CGPathRef innerRim = CGPathCreateWithRoundedRect(CGRectInset(bounds, 1.5, 1.5), 10.0, 10.0, NULL);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.05);
    CGContextAddPath(ctx, innerRim);
    CGContextStrokePath(ctx);
    CGPathRelease(innerRim);

    // Input well
    CGRect field = CGRectMake(7.0, 86.0, 134.0, 26.0);
    CGPathRef well = CGPathCreateWithRoundedRect(CGRectInset(field, 0.5, 0.5), 7.0, 7.0, NULL);
    CGContextSetRGBFillColor(ctx, 0.09, 0.09, 0.10, 0.98);
    CGContextAddPath(ctx, well);
    CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 0.04, 0.52, 1.0, 0.70);
    CGContextSetLineWidth(ctx, 1.25);
    CGContextAddPath(ctx, well);
    CGContextStrokePath(ctx);
    CGPathRelease(well);

    // Exact peek text + caret
    CTFontRef phFont = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightRegular];
    CGColorRef muted = CGColorCreateSRGB(1.0, 1.0, 1.0, 0.45);
    draw_str(ctx, "24:17 left", 18.0, 94.5, phFont, muted, NULL);
    CGColorRelease(muted);

    CGPathRef caret = CGPathCreateWithRoundedRect(CGRectMake(15.0, 91.5, 1.6, 15.0), 0.8, 0.8, NULL);
    CGContextSetRGBFillColor(ctx, 0.04, 0.52, 1.0, 0.95);
    CGContextAddPath(ctx, caret);
    CGContextFillPath(ctx);
    CGPathRelease(caret);

    // Pause icon (147..171)
    CGPoint pc = CGPointMake(159.0, 99.0);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.68);
    CGPathRef b1 = CGPathCreateWithRoundedRect(CGRectMake(pc.x - 3.6, pc.y - 4.6, 2.4, 9.2), 0.9, 0.9, NULL);
    CGPathRef b2 = CGPathCreateWithRoundedRect(CGRectMake(pc.x + 1.2, pc.y - 4.6, 2.4, 9.2), 0.9, 0.9, NULL);
    CGContextAddPath(ctx, b1); CGContextAddPath(ctx, b2); CGContextFillPath(ctx);
    CGPathRelease(b1); CGPathRelease(b2);

    // Reset icon (174..198)
    CGPoint rc = CGPointMake(186.0, 99.0);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.65);
    CGContextSetLineWidth(ctx, 1.55);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGFloat r = 4.8, sa = (CGFloat)(135.0 * M_PI / 180.0), ea = (CGFloat)(-150.0 * M_PI / 180.0);
    CGContextAddArc(ctx, rc.x, rc.y, r, sa, ea, 1);
    CGContextStrokePath(ctx);
    CGFloat ax = rc.x + r * cos(sa), ay = rc.y + r * sin(sa);
    CGContextMoveToPoint(ctx, ax - 0.5, ay + 3.0);
    CGContextAddLineToPoint(ctx, ax, ay);
    CGContextAddLineToPoint(ctx, ax + 3.0, ay + 0.4);
    CGContextStrokePath(ctx);

    // Quit icon (201..225)
    CGPoint qc = CGPointMake(213.0, 99.0);
    CGFloat d = 3.9;
    CGContextMoveToPoint(ctx, qc.x - d, qc.y - d); CGContextAddLineToPoint(ctx, qc.x + d, qc.y + d);
    CGContextMoveToPoint(ctx, qc.x - d, qc.y + d); CGContextAddLineToPoint(ctx, qc.x + d, qc.y - d);
    CGContextStrokePath(ctx);

    // Preset pills
    const char *labels[4] = { "5m", "15m", "25m", "50m" };
    CTFontRef pFont = (__bridge CTFontRef)[NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium];
    CGFloat capH = CTFontGetCapHeight(pFont);
    CGColorRef pFg = CGColorCreateSRGB(1.0, 1.0, 1.0, 0.82);
    CGColorRef pHi = CGColorCreateSRGB(1.0, 1.0, 1.0, 0.98);
    for (int i = 0; i < 4; i++) {
        CGRect pr = CGRectMake(7.0 + i * 56.0, 55.0, 50.0, 23.0);
        BOOL hi = (i == 2);
        CGPathRef pill = CGPathCreateWithRoundedRect(CGRectInset(pr, 0.5, 0.5), 6.5, 6.5, NULL);
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, hi ? 0.15 : 0.06);
        CGContextAddPath(ctx, pill);
        CGContextFillPath(ctx);
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, hi ? 0.24 : 0.09);
        CGContextSetLineWidth(ctx, 1.0);
        CGContextAddPath(ctx, pill);
        CGContextStrokePath(ctx);
        CGPathRelease(pill);
        CGFloat tw = measure_str(labels[i], pFont);
        draw_str(ctx, labels[i], pr.origin.x + floor((pr.size.width - tw) * 0.5),
                 pr.origin.y + floor((pr.size.height - capH) * 0.5) + 0.5, pFont, hi ? pHi : pFg, NULL);
    }

    // Dedicated Launch at Login toggle row
    CGRect loginRect = CGRectMake(7.0, 26.0, 218.0, 23.0);
    CGPathRef loginPill = CGPathCreateWithRoundedRect(CGRectInset(loginRect, 0.5, 0.5), 6.5, 6.5, NULL);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.06);
    CGContextAddPath(ctx, loginPill);
    CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.09);
    CGContextSetLineWidth(ctx, 1.0);
    CGContextAddPath(ctx, loginPill);
    CGContextStrokePath(ctx);
    CGPathRelease(loginPill);

    CTFontRef loginFont = (__bridge CTFontRef)[NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    CGFloat loginCapH = CTFontGetCapHeight(loginFont);
    draw_str(ctx, "Launch at Login",
             loginRect.origin.x + 9.0,
             loginRect.origin.y + floor((loginRect.size.height - loginCapH) * 0.5) + 0.5,
             loginFont, pHi, NULL);

    CGRect swRect = CGRectMake(CGRectGetMaxX(loginRect) - 9.0 - 26.0,
                               loginRect.origin.y + (loginRect.size.height - 14.0) * 0.5,
                               26.0, 14.0);
    CGPathRef swPath = CGPathCreateWithRoundedRect(swRect, 7.0, 7.0, NULL);
    CGContextSetRGBFillColor(ctx, 0.19, 0.82, 0.35, 1.0);
    CGContextAddPath(ctx, swPath);
    CGContextFillPath(ctx);
    CGPathRelease(swPath);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.96);
    CGContextAddArc(ctx, CGRectGetMaxX(swRect) - 7.0, CGRectGetMidY(swRect), 5.0, 0.0, 2.0 * M_PI, 0);
    CGContextFillPath(ctx);

    // Subtle version & update footer
    CTFontRef fFont = (__bridge CTFontRef)[NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
    CGColorRef fMuted = CGColorCreateSRGB(1.0, 1.0, 1.0, 0.34);
    CGColorRef fGreen = CGColorCreateSRGB(0.19, 0.82, 0.35, 0.85);
    draw_str(ctx, "v1.5.0", 9.0, 9.0, fFont, fMuted, NULL);
    const char *upd = "Up to date";
    CGFloat uw = measure_str(upd, fFont);
    draw_str(ctx, upd, 223.0 - ceil(uw), 9.0, fFont, fGreen, NULL);
    CGColorRelease(fMuted);
    CGColorRelease(fGreen);

    CGColorRelease(pFg);
    CGColorRelease(pHi);
    CGContextRestoreGState(ctx);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const char *outPath = (argc > 1) ? argv[1] : "docs/preview.png";
        CGFloat W = 760.0, H = 316.0, scale = 2.0;

        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL
                          pixelsWide:(NSInteger)(W * scale)
                          pixelsHigh:(NSInteger)(H * scale)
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
        CGContextScaleCTM(ctx, scale, scale);
        CGContextSetAllowsAntialiasing(ctx, true);
        CGContextSetShouldAntialias(ctx, true);

        // Background
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat bgc[8] = { 0.065, 0.070, 0.088, 1.0, 0.043, 0.047, 0.058, 1.0 };
        CGGradientRef bg = CGGradientCreateWithColorComponents(cs, bgc, NULL, 2);
        CGContextDrawLinearGradient(ctx, bg, CGPointMake(0, H), CGPointMake(0, 0), 0);
        CGGradientRelease(bg);
        CGColorSpaceRelease(cs);

        CTFontRef capBold = (__bridge CTFontRef)[NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
        CTFontRef capSub  = (__bridge CTFontRef)[NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        CGColorRef fgMain = CGColorCreateSRGB(0.95, 0.96, 0.98, 0.95);
        CGColorRef fgMute = CGColorCreateSRGB(0.60, 0.63, 0.69, 0.95);

        // Left big card: Menubar + Open Popover
        CGRect leftCard = CGRectMake(24.0, 24.0, 396.0, 268.0);
        draw_rounded_card(ctx, leftCard, 14.0);
        CGFloat tcx = 0;
        draw_menubar(ctx, leftCard, "24m", NO, NO, 0.96, &tcx);
        draw_popover(ctx, floor(tcx - 116.0), CGRectGetMaxY(leftCard) - 28.0 - 119.0 - 10.0);

        draw_str(ctx, "Compact Zero-TextKit Popover", leftCard.origin.x + 20.0, leftCard.origin.y + 42.0, capBold, fgMain, NULL);
        draw_str(ctx, "Live MM:SS peek, @14:30 targets, presets & Launch at Login", leftCard.origin.x + 20.0, leftCard.origin.y + 22.0, capSub, fgMute, NULL);

        // Top-right card: Final-minute 1s countdown
        CGRect trCard = CGRectMake(438.0, 166.0, 298.0, 126.0);
        draw_rounded_card(ctx, trCard, 14.0);
        draw_menubar(ctx, trCard, "00:42", NO, NO, 0.70, NULL);
        draw_str(ctx, "Adaptive 1m \xE2\x86\x92 1s + Progress Bar", trCard.origin.x + 18.0, trCard.origin.y + 40.0, capBold, fgMain, NULL);
        draw_str(ctx, "0.0% CPU >1m, 1.5px hairline & live final minute", trCard.origin.x + 18.0, trCard.origin.y + 20.0, capSub, fgMute, NULL);

        // Bottom-right card: Finished red pill
        CGRect brCard = CGRectMake(438.0, 24.0, 298.0, 126.0);
        draw_rounded_card(ctx, brCard, 14.0);
        draw_menubar(ctx, brCard, "00:00", YES, NO, -1.0, NULL);
        draw_str(ctx, "Pulsing Red 00:00 Finish Alert", brCard.origin.x + 18.0, brCard.origin.y + 40.0, capBold, fgMain, NULL);
        draw_str(ctx, "5 GPU pulses, solid red \xE2\x80\x94 click to dismiss", brCard.origin.x + 18.0, brCard.origin.y + 20.0, capSub, fgMute, NULL);

        CGColorRelease(fgMain);
        CGColorRelease(fgMute);
        [NSGraphicsContext restoreGraphicsState];

        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (![png writeToFile:[NSString stringWithUTF8String:outPath] atomically:YES]) {
            fprintf(stderr, "Failed writing %s\n", outPath);
            return 1;
        }
    }
    return 0;
}
