# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-xkb/src/compose.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""C ABI values and the resolved dead-key compose entry points of libxkbcommon (V_0.5.0+).

Deviations from Rust:
- The Rust `xkb_compose_*` enums are `comptime` Int32 values (the C ABI value).
- Opaque compose table and state are `Int` addresses (0 = NULL); no drop-time unref.
- `XkbCommonCompose` wraps its own `OwnedDLHandle` (same SONAME search as ffi.mojo, opened once
  by the caller), with one method per Rust function-pointer field.
- `xkb_compose_table_new_from_buffer` and `xkb_compose_table_ref` are used directly by Rune and are
  kept here."""

from std.collections import Optional
from std.ffi import OwnedDLHandle
from std.sys import CompilationTarget
from rune_xkb.ffi import xkbcommon_sonames

comptime XKB_COMPOSE_COMPILE_NO_FLAGS: Int32 = 0
comptime XKB_COMPOSE_FORMAT_TEXT_V1: Int32 = 1
comptime XKB_COMPOSE_STATE_NO_FLAGS: Int32 = 0

comptime XKB_COMPOSE_NOTHING: Int32 = 0
comptime XKB_COMPOSE_COMPOSING: Int32 = 1
comptime XKB_COMPOSE_COMPOSED: Int32 = 2
comptime XKB_COMPOSE_CANCELLED: Int32 = 3

comptime XKB_COMPOSE_FEED_IGNORED: Int32 = 0
comptime XKB_COMPOSE_FEED_ACCEPTED: Int32 = 1


struct XkbCommonCompose(Movable):
    var lib: OwnedDLHandle

    def __init__(out self, var lib: OwnedDLHandle):
        self.lib = lib^

    def table_new_from_locale(self, ctx: Int, locale: Int, flags: Int32) -> Int:
        return self.lib.call["xkb_compose_table_new_from_locale", Int](ctx, locale, flags)

    def table_new_from_buffer(
        self, ctx: Int, buf: Int, length: Int, locale: Int, fmt: Int32, flags: Int32
    ) -> Int:
        return self.lib.call["xkb_compose_table_new_from_buffer", Int](
            ctx, buf, length, locale, fmt, flags
        )

    def table_ref(self, table: Int) -> Int:
        return self.lib.call["xkb_compose_table_ref", Int](table)

    def table_unref(self, table: Int):
        self.lib.call["xkb_compose_table_unref", NoneType](table)

    def state_new(self, table: Int, flags: Int32) -> Int:
        return self.lib.call["xkb_compose_state_new", Int](table, flags)

    def state_unref(self, state: Int):
        self.lib.call["xkb_compose_state_unref", NoneType](state)

    def state_feed(self, state: Int, keysym: UInt32) -> Int32:
        return self.lib.call["xkb_compose_state_feed", Int32](state, keysym)

    def state_reset(self, state: Int):
        self.lib.call["xkb_compose_state_reset", NoneType](state)

    def state_get_status(self, state: Int) -> Int32:
        return self.lib.call["xkb_compose_state_get_status", Int32](state)

    def state_get_utf8(self, state: Int, buf: Int, size: Int) -> Int32:
        return self.lib.call["xkb_compose_state_get_utf8", Int32](state, buf, size)


def open_xkbcommon_compose() -> Optional[XkbCommonCompose]:
    """Loads the compose entry points from libxkbcommon, or returns None."""
    comptime if CompilationTarget.is_macos():
        return None
    var required: List[String] = [
        "xkb_compose_table_new_from_locale", "xkb_compose_table_new_from_buffer",
        "xkb_compose_table_ref", "xkb_compose_table_unref", "xkb_compose_state_new",
        "xkb_compose_state_unref", "xkb_compose_state_feed", "xkb_compose_state_reset",
        "xkb_compose_state_get_status", "xkb_compose_state_get_utf8",
    ]
    var sonames = xkbcommon_sonames()
    for i in range(len(sonames)):
        try:
            var h = OwnedDLHandle(sonames[i])
            var ok = True
            for j in range(len(required)):
                if not h.check_symbol(required[j]):
                    ok = False
                    break
            if ok:
                return Optional[XkbCommonCompose](XkbCommonCompose(h^))
        except:
            pass
    return None
