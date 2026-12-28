# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mac/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small macOS helpers for Rune apps (upstream crate `rune-mac`): a remembered window frame,
full screen, quiet relaunches (`quiet.mojo`) and the `busy` relaunch marker.

Deviations: the crate lives in `rune_objc/mac/` (step 101 owns both crates); `notify`
(`pub use rune_notify as notify`) is not re-exported because `rune-notify` is not ported; the
off-macOS no-op branches are not ported (this module is macOS only); `busy` writes the marker
with `open(..., "w")` and removes it with `std.os.remove`.
"""

from std.ffi import external_call
from std.os import getenv, makedirs, remove
from std.os.path import exists

from rune_objc.mac.quiet import launch
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import ns_string, read_cstr
from rune_objc.sel import require_class


def remember_frame(name: String) -> Bool:
    """Has AppKit save every window's frame under `name` (`setFrameAutosaveName:`); true once a
    window exists. Call it from `poll` until it returns true."""
    var app = send[Int](require_class("NSApplication"), "sharedApplication")
    var windows = send[Int](app, "windows")
    var n = send[Int](windows, "count")
    var ns_name = ns_string(name)
    for i in range(n):
        var w = send[Int](windows, "objectAtIndex:", i)
        _ = send[Bool](w, "setFrameAutosaveName:", ns_name)
    return n > 0


def key_window() -> Int:
    """The key window, else the main window; 0 with neither."""
    var app = send[Int](require_class("NSApplication"), "sharedApplication")
    var w = send[Int](app, "keyWindow")
    if w == 0:
        return send[Int](app, "mainWindow")
    return w


def toggle_full_screen():
    """Takes the key window into macOS full screen, or back out. No window: does nothing."""
    var w = key_window()
    if w != 0:
        send_v(w, "toggleFullScreen:", 0)


def is_full_screen() -> Bool:
    """Whether the key window is in macOS full screen (`NSWindowStyleMaskFullScreen`)."""
    var w = key_window()
    if w != 0:
        var mask = send[UInt](w, "styleMask")
        return mask & (1 << 14) != 0
    return False


def saved_size(name: String) -> Optional[Tuple[Float32, Float32]]:
    """The size `remember_frame(name)` saved, in points."""
    var key = ns_string("NSWindow Frame " + name)
    var defaults = send[Int](require_class("NSUserDefaults"), "standardUserDefaults")
    var value = send[Int](defaults, "stringForKey:", key)
    if value == 0:
        return None
    return parse_size(read_cstr(send[Int](value, "UTF8String")))


def parse_size(frame: String) -> Optional[Tuple[Float32, Float32]]:
    """AppKit's frame string, "x y width height" then the screen's: the width and height."""
    var parts = frame.split()
    if len(parts) < 4:
        return None
    try:
        var w = Float32(atof(parts[2]))
        var h = Float32(atof(parts[3]))
        if w >= 1.0 and h >= 1.0:
            return (w, h)
    except:
        pass
    return None


def _busy_dir() -> String:
    return getenv("HOME") + "/Library/Caches/mac-app/busy"


def _pid() -> Int32:
    return external_call["getpid", Int32]()


def busy(on: Bool):
    """Holds `scripts/mac-app`'s relaunch while `on`: a marker named for this pid in
    `~/Library/Caches/mac-app/busy/`."""
    if getenv("HOME") == "":
        return
    var dir = _busy_dir()
    var path = dir + "/" + String(_pid())
    try:
        if on:
            if not exists(dir):
                makedirs(dir)
            with open(path, "w") as f:
                f.write("")
        else:
            remove(path)
    except:
        pass
