# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/spec/options/linux.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linux/BSD window creation options (`LinuxWindowOptions`).

Deviation: Mojo cannot have a field and a method with the same name, so the field is
`skip_taskbar_hint` and the builder is `skip_taskbar(skip)`. Upstream has no tests in this file."""


struct LinuxWindowOptions(Copyable, ImplicitlyCopyable, Defaultable):
    """Linux/BSD properties for an ordinary window, reapplied on native recreation and ignored on
    other platforms. Omitted properties keep winit's defaults."""

    var skip_taskbar_hint: Bool

    def __init__(out self):
        self.skip_taskbar_hint = False

    def skip_taskbar(var self, skip: Bool) -> Self:
        """Hints that the window should be omitted from (`True`) or shown in (`False`) the
        taskbar / window list (EWMH `_NET_WM_STATE_SKIP_TASKBAR` on X11). Defaults to `False`.
        On Wayland and on non-Linux/BSD platforms this option is a no-op."""
        self.skip_taskbar_hint = skip
        return self^
