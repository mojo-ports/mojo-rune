# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Step 31's Hello window (port/mac/hello_window.mojo + window.m) on the ported rune_objc
bindings: no Objective-C shim. The view, hit test and press dispatch come unchanged from
port/mac/hello_window.mojo; the AppKit side of window.m (an `NSView` subclass that records one
primary click, a window delegate that notices close, the `CALayer` showing a `CGImage` of the
CPU frame, the event loop and the self-test's synthetic clicks) is written here with
`ClassBuilder`, `send` and the CoreGraphics / QuartzCore wrappers.

Run (from the repository root): see `run_hello_window.sh` beside this file. `--self-test` needs
an interactive macOS login session, like port/mac/run.sh.
"""

from std.sys import argv

from mac.hello_window import HEIGHT, WIDTH, HitTarget, press_at, render
from rune_objc.cf.values import CFData
from rune_objc.class_builder import ClassBuilder, ivar_ptr_mut, register_once
from rune_objc.core_graphics.types import CGBitmapInfo, CGColorRenderingIntent
from rune_objc.core_graphics.wrappers import CGColorSpace, CGDataProvider, CGImage
from rune_objc.quartz_core.animation import CATransaction
from rune_objc.quartz_core.sys import CACurrentMediaTime, kCAGravityResize
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NSPoint, NSRect, NSSize, calloc, cfn, expect, fn_addr, free, global_ptr, ns_string, peek, poke
from rune_objc.sel import require_class

# Click state shared by the view and the delegate (bytes): 0 down x | 8 down y | 16 up x
# | 24 up y | 32 tracking | 40 has click | 48 closed.
comptime _STATE_SIZE = 56
comptime _IVAR = "_rune_state"


def _state(this: Int) -> Int:
    return peek[Int](expect(ivar_ptr_mut(this, _IVAR), "state ivar"))


def _view_point(this: Int, event: Int) -> NSPoint:
    var p = send[NSPoint](event, "locationInWindow")
    return send[NSPoint](this, "convertPoint:fromView:", p, 0)


def _is_flipped(this: Int, _cmd: Int) abi("C") -> Bool:
    return True


def _accepts_first_mouse(this: Int, _cmd: Int, event: Int) abi("C") -> Bool:
    return True


def _mouse_down(this: Int, _cmd: Int, event: Int) abi("C"):
    var s = _state(this)
    var p = _view_point(this, event)
    poke[Float64](s, p.x)
    poke[Float64](s + 8, p.y)
    poke[Int](s + 32, 1)


def _mouse_up(this: Int, _cmd: Int, event: Int) abi("C"):
    var s = _state(this)
    if peek[Int](s + 32) != 0:
        var p = _view_point(this, event)
        poke[Float64](s + 16, p.x)
        poke[Float64](s + 24, p.y)
        poke[Int](s + 40, 1)
        poke[Int](s + 32, 0)


def _window_will_close(this: Int, _cmd: Int, note: Int) abi("C"):
    poke[Int](_state(this) + 48, 1)


def _configure_content(mut b: ClassBuilder):
    _ = b.add_ivar[Int](_IVAR, "^v")
    var flipped: def(Int, Int) thin abi("C") -> Bool = _is_flipped
    var first: def(Int, Int, Int) thin abi("C") -> Bool = _accepts_first_mouse
    var down: def(Int, Int, Int) thin abi("C") -> None = _mouse_down
    var up: def(Int, Int, Int) thin abi("C") -> None = _mouse_up
    _ = b.add_method("isFlipped", fn_addr(flipped), "B@:")
    _ = b.add_method("acceptsFirstMouse:", fn_addr(first), "B@:@")
    _ = b.add_method("mouseDown:", fn_addr(down), "v@:@")
    _ = b.add_method("mouseUp:", fn_addr(up), "v@:@")


def _configure_delegate(mut b: ClassBuilder):
    _ = b.add_ivar[Int](_IVAR, "^v")
    var close: def(Int, Int, Int) thin abi("C") -> None = _window_will_close
    _ = b.add_method("windowWillClose:", fn_addr(close), "v@:@")


struct HelloWindow(Movable):
    """The statics of window.m: the window, its content view, its delegate and the click state."""

    var app: Int
    var window: Int
    var content: Int
    var delegate: Int
    var state: Int

    def __init__(out self, width: Int, height: Int) raises:
        self.state = calloc(1, _STATE_SIZE)
        var pool = send[Int](require_class("NSAutoreleasePool"), "new")
        self.app = send[Int](require_class("NSApplication"), "sharedApplication")
        _ = send[Bool](self.app, "setActivationPolicy:", 0)  # Regular
        var rect = NSRect(NSPoint(0, 0), NSSize(Float64(width), Float64(height)))
        # Titled | Closable | Miniaturizable, NSBackingStoreBuffered.
        var allocated = send[Int](require_class("NSWindow"), "alloc")
        self.window = send[Int](allocated, "initWithContentRect:styleMask:backing:defer:", rect, UInt(1 | 2 | 4), UInt(2), False)
        if self.window == 0:
            free(self.state)
            raise Error("Could not create the NSWindow")
        send_v(self.window, "setReleasedWhenClosed:", False)
        send_v(self.window, "setTitle:", ns_string("Hello"))

        var dcls = register_once(require_class("NSObject"), "RuneObjcHelloDelegate", _configure_delegate)
        self.delegate = send[Int](dcls, "new")
        poke[Int](ivar_ptr_mut(self.delegate, _IVAR).value(), self.state)
        send_v(self.window, "setDelegate:", self.delegate)

        var ccls = register_once(require_class("NSView"), "RuneObjcHelloContent", _configure_content)
        self.content = send[Int](send[Int](ccls, "alloc"), "initWithFrame:", rect)
        poke[Int](ivar_ptr_mut(self.content, _IVAR).value(), self.state)
        var layer = send[Int](require_class("CALayer"), "layer")
        send_v(self.content, "setLayer:", layer)
        send_v(self.content, "setWantsLayer:", True)
        send_v(layer, "setOpaque:", True)
        send_v(layer, "setContentsGravity:", kCAGravityResize())
        send_v(layer, "setMagnificationFilter:", global_ptr("kCAFilterNearest"))
        send_v(self.window, "setContentView:", self.content)
        send_v(self.window, "center")
        send_v(self.app, "finishLaunching")
        send_v(pool, "drain")

    def __deinit__(deinit self):
        send_v(self.window, "close")
        send_v(self.window, "release")
        send_v(self.content, "release")
        send_v(self.delegate, "release")
        free(self.state)

    def show(self):
        send_v(self.window, "makeKeyAndOrderFront:", 0)
        send_v(self.app, "activate")
        CATransaction.flush()

    def layer(self) -> Int:
        return send[Int](self.content, "layer")

    def present(self, pixels: List[UInt8], width: Int, height: Int) -> Bool:
        """Show a copy of the premultiplied BGRA frame as the layer's `CGImage`."""
        var pool = send[Int](require_class("NSAutoreleasePool"), "new")
        var data = CFData.from_bytes(pixels)
        var provider = CGDataProvider.with_cf_data(data[])
        var space = CGColorSpace.srgb()
        if not provider or not space:
            send_v(pool, "drain")
            return False
        # kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst
        var image = CGImage.new(
            UInt(width), UInt(height), 8, 32, UInt(width * 4), space.value().as_ptr(),
            CGBitmapInfo(UInt32(0x2000 | 2)), provider.value().as_ptr(), 0, False,
            CGColorRenderingIntent.RenderingIntentDefault,
        )
        _ = data^
        _ = provider^
        _ = space^
        if not image:
            send_v(pool, "drain")
            return False
        CATransaction.begin()
        CATransaction.set_disable_actions(True)
        send_v(self.layer(), "setContents:", image.value().as_ptr())
        CATransaction.commit()
        _ = image^
        CATransaction.flush()
        send_v(pool, "drain")
        return True

    def next_click(self, timeout: Float64) -> Int32:
        """One complete primary-button click (1), the window closed (0), or a timeout (-1)."""
        var outer = send[Int](require_class("NSAutoreleasePool"), "new")
        var date_cls = require_class("NSDate")
        var deadline = send[Int](date_cls, "dateWithTimeIntervalSinceNow:", timeout) if timeout > 0 else send[Int](date_cls, "distantFuture")
        var mode = global_ptr("NSDefaultRunLoopMode")
        var result: Int32 = 0
        while peek[Int](self.state + 48) == 0 and peek[Int](self.state + 40) == 0:
            var pool = send[Int](require_class("NSAutoreleasePool"), "new")
            var event = send[Int](self.app, "nextEventMatchingMask:untilDate:inMode:dequeue:", UInt64.max, deadline, mode, True)
            if event == 0:
                send_v(pool, "drain")
                send_v(outer, "drain")
                return -1
            send_v(self.app, "sendEvent:", event)
            send_v(self.app, "updateWindows")
            send_v(pool, "drain")
        if peek[Int](self.state + 40) != 0:
            result = 1
        poke[Int](self.state + 40, 0)
        send_v(outer, "drain")
        return result

    def click(self) -> Tuple[Float64, Float64, Float64, Float64]:
        var s = self.state
        return (peek[Float64](s), peek[Float64](s + 8), peek[Float64](s + 16), peek[Float64](s + 24))

    def visible(self) -> Bool:
        return send[Bool](self.window, "isVisible")

    def send_test_click(self, down_x: Float64, down_y: Float64, up_x: Float64, up_y: Float64):
        var pool = send[Int](require_class("NSAutoreleasePool"), "new")
        var down = send[NSPoint](self.content, "convertPoint:toView:", NSPoint(down_x, down_y), 0)
        var up = send[NSPoint](self.content, "convertPoint:toView:", NSPoint(up_x, up_y), 0)
        var number = send[Int](self.window, "windowNumber")
        var info = send[Int](require_class("NSProcessInfo"), "processInfo")
        for i in range(2):
            var kind = UInt(1) if i == 0 else UInt(2)  # LeftMouseDown, LeftMouseUp
            var at = down if i == 0 else up
            var event = send[Int](
                require_class("NSEvent"),
                "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:",
                kind, at, UInt(0), send[Float64](info, "systemUptime"), number, 0, 0, 1, Float32(1.0),
            )
            send_v(self.window, "sendEvent:", event)
        send_v(pool, "drain")

    def image_hash(self) -> UInt64:
        """FNV-1a of the layer image's bytes (0 with no image)."""
        var image = send[Int](self.layer(), "contents")
        if image == 0:
            return 0
        var provider = cfn[def(Int) thin abi("C") -> Int]("CGImageGetDataProvider")(image)
        var bytes = cfn[def(Int) thin abi("C") -> Int]("CGDataProviderCopyData")(provider)
        if bytes == 0:
            return 0
        var p = cfn[def(Int) thin abi("C") -> Int]("CFDataGetBytePtr")(bytes)
        var n = cfn[def(Int) thin abi("C") -> Int]("CFDataGetLength")(bytes)
        var hash: UInt64 = 14695981039346656037
        for i in range(n):
            hash = (hash ^ UInt64(peek[UInt8](p + i))) * 1099511628211
        cfn[def(Int) thin abi("C") -> None]("CFRelease")(bytes)
        return hash


def redraw(w: HelloWindow, on: Bool) raises -> HitTarget:
    var frame = render(on)
    if not w.present(frame[1], WIDTH, HEIGHT):
        raise Error("Could not create the window's CPU image")
    return frame[0].copy()


def dispatch_click(w: HelloWindow, target: HitTarget, mut on: Bool) -> Bool:
    var c = w.click()
    return press_at(target, on, c[0], c[1], c[2], c[3])


def check_ignored_click(w: HelloWindow, target: HitTarget, mut on: Bool, start_on_switch: Bool) raises:
    var x = Float64(target.x) + Float64(target.width) / 2
    var y = Float64(target.y) + Float64(target.height) / 2
    w.send_test_click(x if start_on_switch else 4.0, y if start_on_switch else 4.0, 4.0, 4.0)
    if w.next_click(2) != 1:
        raise Error("AppKit did not deliver the click outside the switch")
    if dispatch_click(w, target, on) or on:
        raise Error("A click ending outside the switch changed its state")


def smoke_test(w: HelloWindow, mut on: Bool, var target: HitTarget) raises:
    if not w.visible():
        raise Error("The Hello window is not visible")
    var off_image = w.image_hash()
    if off_image == 0:
        raise Error("The Hello window has no image")
    check_ignored_click(w, target, on, False)
    check_ignored_click(w, target, on, True)
    if w.image_hash() != off_image:
        raise Error("A click outside the switch changed the image")
    var worst_ms = Float64(0)
    for index in range(20):
        var x = Float64(target.x) + Float64(target.width) / 2
        var y = Float64(target.y) + Float64(target.height) / 2
        w.send_test_click(x, y, x, y)
        if w.next_click(2) != 1:
            raise Error("AppKit did not deliver the switch click")
        var start = CACurrentMediaTime()
        if not dispatch_click(w, target, on) or on != (index % 2 == 0):
            raise Error("Click did not toggle the switch")
        target = redraw(w, on)
        worst_ms = max(worst_ms, (CACurrentMediaTime() - start) * 1000)
        var image = w.image_hash()
        if image == 0 or ((image == off_image) == on):
            raise Error("Layer image did not follow switch state")
    print("320x200 CPU click-to-layer redraw on rune_objc, 20 toggles, worst ms =", worst_ms)
    if worst_ms >= 16:
        raise Error("A redraw took at least 16 ms")


def main() raises:
    var args = argv()
    if len(args) != 1 and (len(args) != 2 or args[1] != "--self-test"):
        raise Error("Usage: hello-window-objc [--self-test]")
    var w = HelloWindow(WIDTH, HEIGHT)
    var on = False
    var target = redraw(w, on)
    w.show()
    if len(args) == 2:
        smoke_test(w, on, target^)
    else:
        while w.next_click(0) == 1:
            if dispatch_click(w, target, on):
                target = redraw(w, on)
    _ = w^
