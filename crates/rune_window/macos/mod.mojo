# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/macos/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MacOS backend module root: the AppKit-free constants only."""

from rune_window.event import DeviceId


def device_id() -> DeviceId:
    """Fixed input device identifier emitted by the macOS AppKit backend (upstream DEVICE_ID)."""
    return DeviceId(0)


# DEFERRED: MainThreadMarker (NSThread.isMainThread FFI), MainThreadBound and run_on_main (closures
#           and thread-bound values), build_event_loop (AppKit EventLoop), and the ffi module
#           (CoreFoundation, CoreGraphics, CVDisplayLink, TIS/UCKey C symbols).
