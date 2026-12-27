#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>

#include <stdint.h>

@interface RuneContent : NSView
@property(nonatomic) NSPoint mouseDownPoint;
@property(nonatomic) NSPoint mouseUpPoint;
@property(nonatomic) BOOL trackingClick;
@property(nonatomic) BOOL hasClick;
@end

@implementation RuneContent
- (BOOL)isFlipped {
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (void)mouseDown:(NSEvent *)event {
    self.mouseDownPoint = [self convertPoint:event.locationInWindow fromView:nil];
    self.trackingClick = YES;
}

- (void)mouseUp:(NSEvent *)event {
    if (self.trackingClick) {
        self.mouseUpPoint = [self convertPoint:event.locationInWindow fromView:nil];
        self.hasClick = YES;
        self.trackingClick = NO;
    }
}
@end

@interface RuneWindowDelegate : NSObject <NSWindowDelegate>
@property(nonatomic) BOOL closed;
@end

@implementation RuneWindowDelegate
- (void)windowWillClose:(NSNotification *)notification {
    self.closed = YES;
}
@end

static NSWindow *window;
static RuneContent *content;
static RuneWindowDelegate *delegate;

int32_t rune_window_open(int32_t width, int32_t height) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        NSRect rect = NSMakeRect(0, 0, width, height);
        window = [[NSWindow alloc] initWithContentRect:rect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
            backing:NSBackingStoreBuffered defer:NO];
        if (!window) {
            return 0;
        }
        window.releasedWhenClosed = NO;
        window.title = @"Hello";
        delegate = [RuneWindowDelegate new];
        window.delegate = delegate;

        content = [[RuneContent alloc] initWithFrame:rect];
        content.layer = [CALayer layer];
        content.wantsLayer = YES;
        content.layer.opaque = YES;
        content.layer.contentsGravity = kCAGravityResize;
        content.layer.magnificationFilter = kCAFilterNearest;
        window.contentView = content;
        [window center];
        [app finishLaunching];
        return 1;
    }
}

void rune_window_show(void) {
    @autoreleasepool {
        [window makeKeyAndOrderFront:nil];
        [NSApp activate];
        [CATransaction flush];
    }
}

void rune_window_close(void) {
    @autoreleasepool {
        [window close];
        window = nil;
        content = nil;
        delegate = nil;
    }
}

int32_t rune_window_present(const uint8_t *bgra, int32_t width, int32_t height) {
    @autoreleasepool {
        size_t stride = (size_t)width * 4;
        // The layer can retain and read this frame after Mojo frees its buffer.
        CFDataRef bytes = CFDataCreate(NULL, bgra, (CFIndex)(stride * (size_t)height));
        if (!bytes) {
            return 0;
        }
        CGDataProviderRef provider = CGDataProviderCreateWithCFData(bytes);
        CFRelease(bytes);
        if (!provider) {
            return 0;
        }

        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef image = NULL;
        if (space) {
            image = CGImageCreate((size_t)width, (size_t)height, 8, 32, stride, space,
                kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst,
                provider, NULL, false, kCGRenderingIntentDefault);
            CGColorSpaceRelease(space);
        }
        CGDataProviderRelease(provider);
        if (!image) {
            return 0;
        }

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        content.layer.contents = (__bridge id)image;
        [CATransaction commit];
        CGImageRelease(image);
        [CATransaction flush];
        return 1;
    }
}

// Return one complete primary-button click, zero on close, or -1 on timeout.
int32_t rune_window_next_click(double timeout) {
    @autoreleasepool {
        NSDate *deadline = timeout > 0 ? [NSDate dateWithTimeIntervalSinceNow:timeout] : NSDate.distantFuture;
        while (!delegate.closed && !content.hasClick) {
            @autoreleasepool {
                NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
                    untilDate:deadline inMode:NSDefaultRunLoopMode dequeue:YES];
                if (!event) {
                    return -1;
                }
                [NSApp sendEvent:event];
                [NSApp updateWindows];
            }
        }
        int32_t result = content.hasClick ? 1 : 0;
        content.hasClick = NO;
        return result;
    }
}

double rune_window_click_coordinate(int32_t coordinate) {
    switch (coordinate) {
        case 0: return content.mouseDownPoint.x;
        case 1: return content.mouseDownPoint.y;
        case 2: return content.mouseUpPoint.x;
        case 3: return content.mouseUpPoint.y;
        default: return 0;
    }
}

double rune_window_now(void) {
    return CACurrentMediaTime();
}

// Smoke test helpers exercise AppKit dispatch and inspect the displayed image.
int32_t rune_window_visible(void) {
    return window.visible;
}

void rune_window_send_test_click(double downX, double downY, double upX, double upY) {
    @autoreleasepool {
        NSPoint down = [content convertPoint:NSMakePoint(downX, downY) toView:nil];
        NSPoint up = [content convertPoint:NSMakePoint(upX, upY) toView:nil];
        NSEventType types[] = {NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp};
        NSPoint points[] = {down, up};
        for (int i = 0; i < 2; i++) {
            NSEvent *event = [NSEvent mouseEventWithType:types[i] location:points[i]
                modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1.0];
            [window sendEvent:event];
        }
    }
}

uint64_t rune_window_image_hash(void) {
    @autoreleasepool {
        CGImageRef image = (__bridge CGImageRef)content.layer.contents;
        if (!image) {
            return 0;
        }
        CFDataRef bytes = CGDataProviderCopyData(CGImageGetDataProvider(image));
        if (!bytes) {
            return 0;
        }
        const uint8_t *pixels = CFDataGetBytePtr(bytes);
        uint64_t hash = UINT64_C(14695981039346656037);
        for (CFIndex i = 0; i < CFDataGetLength(bytes); i++) {
            hash = (hash ^ pixels[i]) * UINT64_C(1099511628211);
        }
        CFRelease(bytes);
        return hash;
    }
}
