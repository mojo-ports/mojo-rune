"""Port of upstream rune-host (upstream/src/crates/rune-host).

Module map follows upstream/src/crates/rune-host/src/lib.rs. Parts are not
yet ported; this file only reserves the crate directory so Haiku agents can
add owned files under it. Platform modules (layer_shell, win32, appkit) are
compiled per platform and are not started.
"""
