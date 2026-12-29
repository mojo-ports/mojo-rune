# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/macos/menu.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Default macOS Application menu (`About`, `Services`, `Hide`, `Hide Others`, `Show All`, `Quit`)."""

# DEFERRED: whole file is AppKit: NSApplication/NSMenu/NSMenuItem construction, selectors (sel!),
#           NSProcessInfo and main-thread checks; no pure function to port.
