# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-xkb/src/ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lazily opened `libxkbcommon.so.0` (or `libxkbcommon.so`) and `libxkbcommon-x11.so.0` bindings.

Deviations from Rust:
- Rust resolves a table of `extern "C"` function pointers. Mojo keeps one `OwnedDLHandle` per
  library and each wrapper method calls `handle.call["symbol", Ret](...)` (the lookup happens per
  call). `has_all` checks that every required symbol exists, which replaces the all-or-nothing
  `dlsym(...)?` chain: a library missing one symbol is closed and the next SONAME is tried.
- Pointers (context, keymap, state, strings, xcb connection) are `Int` addresses; 0 is NULL.
- `OnceLock` caching becomes `open_xkbcommon()` / `open_xkbcommon_x11()`, which the caller calls once
  and keeps. The library handle is not closed (no drop), so resolved symbols stay valid.
- The X11 helper symbols are in `XkbCommonX11` (Rust `x11` module).
- Rust `xkbcommon_handle()` panics; here `open_xkbcommon()` returns `Optional`, and the caller raises.
- Apple, Android and WASM targets: libxkbcommon is not expected there; the loader returns None.
  Runtime checks were run only on Linux (rune-linux container), not on this Mac."""

from std.collections import Optional
from std.ffi import OwnedDLHandle
from std.sys import CompilationTarget

def xkbcommon_sonames() -> List[String]:
    return ["libxkbcommon.so.0", "libxkbcommon.so"]


def xkbcommon_x11_sonames() -> List[String]:
    return ["libxkbcommon-x11.so.0", "libxkbcommon-x11.so"]

comptime XKB_X11_MIN_MAJOR_XKB_VERSION: UInt16 = 1
comptime XKB_X11_MIN_MINOR_XKB_VERSION: UInt16 = 0
comptime XKB_X11_SETUP_XKB_EXTENSION_NO_FLAGS: Int32 = 0


def _open_first_handle(sonames: List[String], required: List[String]) -> Optional[OwnedDLHandle]:
    """First SONAME that loads and has every `required` symbol (Rust `open_first` + `resolve`)."""
    for i in range(len(sonames)):
        try:
            var h = OwnedDLHandle(sonames[i])
            var ok = True
            for j in range(len(required)):
                if not h.check_symbol(required[j]):
                    ok = False
                    break
            if ok:
                return Optional[OwnedDLHandle](h^)
        except:
            pass
    return None


def _core_symbols() -> List[String]:
    return [
        "xkb_keysym_to_utf8", "xkb_keysym_to_utf32", "xkb_context_new", "xkb_context_unref",
        "xkb_keymap_new_from_buffer", "xkb_keymap_new_from_names", "xkb_keymap_ref",
        "xkb_keymap_unref", "xkb_keymap_key_get_syms_by_level", "xkb_keymap_key_repeats",
        "xkb_keymap_mod_get_index", "xkb_keymap_led_get_index", "xkb_keymap_num_layouts",
        "xkb_state_new", "xkb_state_unref", "xkb_state_update_mask", "xkb_state_key_get_utf8",
        "xkb_state_key_get_one_sym", "xkb_state_key_get_layout", "xkb_state_mod_name_is_active",
        "xkb_state_led_index_is_active", "xkb_state_serialize_mods", "xkb_state_serialize_layout",
    ]


struct XkbCommon(Movable):
    """Core libxkbcommon entry points. Wrappers take and return raw addresses as `Int`."""

    var lib: OwnedDLHandle

    def __init__(out self, var lib: OwnedDLHandle):
        self.lib = lib^

    def keysym_to_utf32(self, keysym: UInt32) -> UInt32:
        return self.lib.call["xkb_keysym_to_utf32", UInt32](keysym)

    def context_new(self, flags: Int32) -> Int:
        return self.lib.call["xkb_context_new", Int](flags)

    def context_unref(self, ctx: Int):
        self.lib.call["xkb_context_unref", NoneType](ctx)

    def keymap_new_from_names(self, ctx: Int, names: Int, flags: Int32) -> Int:
        """`names` is the address of an `XkbRuleNames`-layout struct, or 0 for defaults."""
        return self.lib.call["xkb_keymap_new_from_names", Int](ctx, names, flags)

    def keymap_new_from_buffer(
        self, ctx: Int, buf: Int, length: Int, fmt: Int32, flags: Int32
    ) -> Int:
        return self.lib.call["xkb_keymap_new_from_buffer", Int](ctx, buf, length, fmt, flags)

    def keymap_ref(self, keymap: Int) -> Int:
        return self.lib.call["xkb_keymap_ref", Int](keymap)

    def keymap_unref(self, keymap: Int):
        self.lib.call["xkb_keymap_unref", NoneType](keymap)

    def keymap_key_repeats(self, keymap: Int, key: UInt32) -> Int32:
        return self.lib.call["xkb_keymap_key_repeats", Int32](keymap, key)

    def keymap_mod_get_index(self, keymap: Int, name: Int) -> UInt32:
        return self.lib.call["xkb_keymap_mod_get_index", UInt32](keymap, name)

    def keymap_led_get_index(self, keymap: Int, name: Int) -> UInt32:
        return self.lib.call["xkb_keymap_led_get_index", UInt32](keymap, name)

    def keymap_num_layouts(self, keymap: Int) -> UInt32:
        return self.lib.call["xkb_keymap_num_layouts", UInt32](keymap)

    def state_new(self, keymap: Int) -> Int:
        return self.lib.call["xkb_state_new", Int](keymap)

    def state_unref(self, state: Int):
        self.lib.call["xkb_state_unref", NoneType](state)

    def state_update_mask(
        self, state: Int, depressed: UInt32, latched: UInt32, locked: UInt32,
        depressed_layout: UInt32, latched_layout: UInt32, locked_layout: UInt32,
    ) -> UInt32:
        return self.lib.call["xkb_state_update_mask", UInt32](
            state, depressed, latched, locked, depressed_layout, latched_layout, locked_layout
        )

    def state_key_get_one_sym(self, state: Int, key: UInt32) -> UInt32:
        return self.lib.call["xkb_state_key_get_one_sym", UInt32](state, key)

    def state_key_get_layout(self, state: Int, key: UInt32) -> UInt32:
        return self.lib.call["xkb_state_key_get_layout", UInt32](state, key)

    def state_mod_name_is_active(self, state: Int, name: Int, comp: UInt32) -> Int32:
        return self.lib.call["xkb_state_mod_name_is_active", Int32](state, name, comp)

    def state_led_index_is_active(self, state: Int, led: UInt32) -> Int32:
        return self.lib.call["xkb_state_led_index_is_active", Int32](state, led)


struct XkbCommonX11(Movable):
    """libxkbcommon-x11 helpers. The xcb connection is an `Int` address."""

    var lib: OwnedDLHandle

    def __init__(out self, var lib: OwnedDLHandle):
        self.lib = lib^

    def setup_xkb_extension(
        self, conn: Int, major: UInt16, minor: UInt16, flags: Int32,
        major_out: Int, minor_out: Int, base_event: Int, base_error: Int,
    ) -> Int32:
        return self.lib.call["xkb_x11_setup_xkb_extension", Int32](
            conn, major, minor, flags, major_out, minor_out, base_event, base_error
        )

    def get_core_keyboard_device_id(self, conn: Int) -> Int32:
        return self.lib.call["xkb_x11_get_core_keyboard_device_id", Int32](conn)

    def keymap_new_from_device(self, ctx: Int, conn: Int, device: Int32, flags: Int32) -> Int:
        return self.lib.call["xkb_x11_keymap_new_from_device", Int](ctx, conn, device, flags)

    def state_new_from_device(self, keymap: Int, conn: Int, device: Int32) -> Int:
        return self.lib.call["xkb_x11_state_new_from_device", Int](keymap, conn, device)


def open_xkbcommon() -> Optional[XkbCommon]:
    """Loads libxkbcommon, or returns None (no library, or a symbol is missing)."""
    comptime if CompilationTarget.is_macos():
        return None
    var h = _open_first_handle(xkbcommon_sonames(), _core_symbols())
    if h:
        return Optional[XkbCommon](XkbCommon(h.take()))
    return None


def open_xkbcommon_x11() -> Optional[XkbCommonX11]:
    """Loads libxkbcommon-x11, or returns None."""
    comptime if CompilationTarget.is_macos():
        return None
    var required: List[String] = [
        "xkb_x11_setup_xkb_extension", "xkb_x11_get_core_keyboard_device_id",
        "xkb_x11_keymap_new_from_device", "xkb_x11_state_new_from_device",
    ]
    var h = _open_first_handle(xkbcommon_x11_sonames(), required)
    if h:
        return Optional[XkbCommonX11](XkbCommonX11(h.take()))
    return None
