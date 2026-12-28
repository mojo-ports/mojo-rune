# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate entry point: the `NONE` and `CURRENT_TIME` sentinels and `connect`.

Deviations from Rust: there is no `pub use` re-export in Mojo. Import each name from its module
(`rune_x11.conn`, `rune_x11.events`, `rune_x11.props`, `rune_x11.setup`, `rune_x11.extensions.*`).
`atom_manager` is `rune_x11.props.intern_atoms`. The no_std cfg for non-desktop targets is not
ported: this crate is only built for Linux and macOS.
"""

from rune_x11.conn import XcbConn

comptime NONE: UInt32 = 0
comptime CURRENT_TIME: UInt32 = 0


def connect(dpy_name: Optional[String]) raises -> Tuple[XcbConn, Int]:
    """Connects to an X11 display (`None` reads `$DISPLAY`), returning `(conn, default_screen)`."""
    if dpy_name:
        return XcbConn.connect(True, dpy_name.value())
    return XcbConn.connect(False, "")
