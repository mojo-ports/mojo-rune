# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wayland/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate entry point: the platform gate and the entry points ported so far.

Partial port (step 122.2). Not yet ported from lib.rs: the protocol-family namespaces
(`protocol`, `xdg`, `wp`, `ext`, `wlr`, `plasma`), which re-export `proto::all` items that come
with proto/ (steps 122.10 to 122.12), and the `Connection`, `EventQueue`, `QueueHandle`,
`ConnectError`, `Dispatch` and related re-exports from queue/ and types/ (steps 122.3 to 122.5).
The `FxHasher` subset (`fx`) is used by dispatch and queue and is ported with them.

Deviations from Rust:
- No `pub use` or `pub mod` re-exports in Mojo: import each name from its module
  (`rune_wayland.backend`, `rune_wayland.ffi`).
- The upstream `#![no_std]` cfg and the `cfg(all(unix, ...))` module gates are not ported as
  attributes. `WAYLAND_ENABLED` carries the same platform rule: the client runtime exists only
  on desktop Unix, so it is false on Apple platforms (macOS builds get no libwayland backend).
- The `feature = "wayland"` / `"wayland-core"` split is not modelled: the modules above are
  ported in full, and extended protocols are added with proto/.
- Upstream `mod tests` (the crate-level test module) is ported
  with tests/test_crate.mojo in step 122.5, not here.
"""

from std.sys import CompilationTarget

comptime WAYLAND_ENABLED: Bool = not CompilationTarget.is_macos()


def desktop_unix(
    is_unix: Bool, is_apple: Bool, is_android: Bool, is_redox: Bool, is_wasm: Bool
) -> Bool:
    """`unix` and not (`target_vendor = "apple"` / `android` / `redox` / `target_family = "wasm"`).

    Mirrors the upstream `cfg(all(unix, not(any(...))))` gate with the target facts as inputs,
    so the golden in golden/lib/ can check every combination.
    """
    return is_unix and not (is_apple or is_android or is_redox or is_wasm)


def core_enabled(desktop: Bool, wayland_feature: Bool, core_feature: Bool) -> Bool:
    """Gate for backend, dispatch, ffi, globals, macros, marshal, proto, queue and types.

    Upstream: `any(feature = "wayland", feature = "wayland-core")` on top of `desktop`.
    """
    return desktop and (wayland_feature or core_feature)


def ext_enabled(desktop: Bool, wayland_feature: Bool) -> Bool:
    """Gate for the ext, wlr and plasma namespaces: `feature = "wayland"` only."""
    return desktop and wayland_feature
