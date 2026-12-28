# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/xkb/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared libxkbcommon handles, keysym and keycode newtypes, and UTF-8 helpers.

Slices 1 to 3 of part 127.6 (2026-12-28). Holds what compose.mojo needs from the Rust mod.rs, and
(slice 3) KeyboardContext, XkbError, keysym_to_utf8/32 and the dead-key reset.

Deviations from Rust (recorded 2026-12-28):
- No OnceLock cells: `open_core()` and `open_compose()` dlopen libxkbcommon on each call (the OS
  refcounts the library); the loaded handle is shared through ArcPointer.
- Slice 3: `reset_dead_keys` is a method on KeyboardContext, not a free function over a process
  AtomicBool. The flag is an ArcPointer cell owned by the context (no threads in the port).
- Slice 3: `KeyContext` is folded into `KeyboardContext.process_key_event` (Mojo 1.3 has no
  structs that hold `&mut` fields). `key_context()`, `state_mut()` and `keymap_mut()` are not
  ported; they returned `Option<&mut _>`.
- Slice 3: the x11 pieces (`from_x11_xkb`, `apply_x11_keymap_pair`, `set_keymap_from_x11`,
  `core_keyboard_id`, `xkbxh`) are deferred (feature `x11` is not built by this port).
- Slice 3: `diag_log!` warnings in set_keymap_from_fd are dropped; the fallback logic is kept.
- libxkbcommon is not loaded on macOS (ffi.mojo returns None there), so XkbContext.new() returns
  None on this platform and every test that needs a live context is a marker.
"""

from std.memory import ArcPointer
from rune_window.event_state import ElementState
from rune_window.keyboard import Key, KeyEvent, KeyLocation, from_xkb_keycode
from rune_window.smol_str import SmolStr
from rune_window.unix.xkb.compose import ComposeStatus, State as ComposeState, Table as ComposeTable
from rune_window.unix.xkb.keymap import XkbKeymap, keysym_location, keysym_to_key
from rune_window.unix.xkb.state import XkbState
from rune_xkb.ffi import XkbCommon, open_xkbcommon
from rune_xkb.types import (
    XKB_CONTEXT_NO_FLAGS,
    XKB_LAYOUT_INVALID,
    XKB_STATE_LAYOUT_DEPRESSED,
    XKB_STATE_LAYOUT_LATCHED,
    XKB_STATE_LAYOUT_LOCKED,
    XKB_STATE_MODS_DEPRESSED,
    XKB_STATE_MODS_LATCHED,
    XKB_STATE_MODS_LOCKED,
)
from rune_xkb.compose import (
    XKB_COMPOSE_COMPOSED,
    XKB_COMPOSE_COMPOSING,
    XkbCommonCompose,
    open_xkbcommon_compose,
)


struct Keycode(Copyable, ImplicitlyCopyable, Equatable):
    """XKB keycode (Wayland evdev scancode + 8)."""

    var _raw: UInt32

    def __init__(out self, raw: UInt32):
        self._raw = raw

    def raw(self) -> UInt32:
        return self._raw

    def __eq__(self, other: Self) -> Bool:
        return self._raw == other._raw


struct Keysym(Copyable, ImplicitlyCopyable, Equatable):
    """XKB keysym (`xkb_keysym_t`)."""

    var _raw: UInt32

    def __init__(out self, raw: UInt32):
        self._raw = raw

    def raw(self) -> UInt32:
        return self._raw

    def __eq__(self, other: Self) -> Bool:
        return self._raw == other._raw


def open_core() -> Optional[ArcPointer[XkbCommon]]:
    """Loads libxkbcommon (the Rust `xkbcommon_option()`), or returns None."""
    var lib = open_xkbcommon()
    if not lib:
        return None
    return ArcPointer(lib.take())


def open_compose() -> Optional[ArcPointer[XkbCommonCompose]]:
    """Loads the compose entry points (the Rust `xkbcommon_compose_option()`), or returns None."""
    var lib = open_xkbcommon_compose()
    if not lib:
        return None
    return ArcPointer(lib.take())


def is_valid_utf8[o: ImmOrigin](bytes: Span[UInt8, o]) -> Bool:
    """Strict UTF-8 validation (RFC 3629: no overlongs, no surrogates, max U+10FFFF)."""
    var n = len(bytes)
    var i = 0
    while i < n:
        var c0 = Int(bytes[i])
        if c0 < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if c0 >= 0xC2 and c0 <= 0xDF:
            need = 1
        elif c0 == 0xE0:
            need = 2
            lo = 0xA0
        elif (c0 >= 0xE1 and c0 <= 0xEC) or c0 == 0xEE or c0 == 0xEF:
            need = 2
        elif c0 == 0xED:
            need = 2
            hi = 0x9F
        elif c0 == 0xF0:
            need = 3
            lo = 0x90
        elif c0 >= 0xF1 and c0 <= 0xF3:
            need = 3
        elif c0 == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        var c1 = Int(bytes[i + 1])
        if c1 < lo or c1 > hi:
            return False
        for k in range(2, need + 1):
            var ck = Int(bytes[i + k])
            if ck < 0x80 or ck > 0xBF:
                return False
        i += need + 1
    return True


def utf8_string_from_bytes[o: ImmOrigin](bytes: Span[UInt8, o]) -> Optional[String]:
    """Decodes validated UTF-8 bytes; None when the bytes are not valid UTF-8."""
    if not is_valid_utf8(bytes):
        return None
    return String(unsafe_from_utf8=bytes)


def smol_str_from_bytes[o: ImmOrigin](bytes: Span[UInt8, o]) -> Optional[SmolStr]:
    """Builds a SmolStr from validated UTF-8 bytes (the Rust `byte_slice_to_smol_str`)."""
    var text = utf8_string_from_bytes(bytes)
    if not text:
        return None
    return SmolStr(text.take())


struct XkbContext(Movable):
    """Owned `xkb_context` handle."""

    var core: ArcPointer[XkbCommon]
    var context: Int

    def __init__(out self, var core: ArcPointer[XkbCommon], context: Int):
        self.core = core^
        self.context = context

    @staticmethod
    def new() -> Optional[XkbContext]:
        """Creates a new `xkb_context`, or None when libxkbcommon cannot be loaded."""
        var core = open_core()
        if not core:
            return None
        var lib = core.take()
        var ctx = lib[].context_new(XKB_CONTEXT_NO_FLAGS)
        if ctx == 0:
            return None
        return XkbContext(lib^, ctx)

    def __deinit__(deinit self):
        self.core[].context_unref(self.context)


def keysym_to_utf8(sym: Keysym) -> String:
    """Converts `sym` to its UTF-8 text (empty when unmapped or libxkbcommon is absent)."""
    var core = open_core()
    if not core:
        return String("")
    var handle = core.take()
    var buf = List[UInt8](length=16, fill=0)
    var n = handle[].lib.call["xkb_keysym_to_utf8", Int32](sym.raw(), Int(buf.unsafe_ptr()), 16)
    if n <= 1:
        return String("")
    var text_len = min(Int(n) - 1, 16)
    var text = utf8_string_from_bytes(Span(buf)[0:text_len])
    if text:
        return text.value()
    return String("")


def keysym_to_utf32(sym: Keysym) -> UInt32:
    """Converts `sym` to its UCS-4 scalar value (0 when unmapped or libxkbcommon is absent)."""
    var core = open_core()
    if not core:
        return 0
    var handle = core.take()
    return handle[].keysym_to_utf32(sym.raw())


union XkbError(Copyable, ImplicitlyCopyable):
    """Error from initializing libxkbcommon (upstream `XkbError`; the x11 variant is deferred)."""

    case XkbNotFound()

    def message(self) -> String:
        match self:
            case Self.XkbNotFound():
                return String("libxkbcommon.so.0 could not be loaded or initialized")


struct ResetDeadKeysFlag(Movable):
    """Shared cell for the pending dead-key reset (upstream `RESET_DEAD_KEYS`, per context)."""

    var set: Bool

    def __init__(out self):
        self.set = False


def _clamp_group(group: UInt32, num_layouts: UInt32) -> UInt32:
    if num_layouts == 0 or group == XKB_LAYOUT_INVALID:
        return 0
    return min(group, num_layouts - 1)


def _accepted_status(status: ComposeStatus) -> Optional[Int32]:
    """The compose status when the feed was accepted (upstream `ComposeStatus::Accepted`)."""
    match status:
        case ComposeStatus.Accepted(value):
            return value
        case _:
            return None


def _is_unidentified(key: Key) -> Bool:
    match key:
        case Key.Unidentified(_):
            return True
        case _:
            return False


def _first_codepoint(text: String) -> Optional[Codepoint]:
    for cp in text.codepoints():
        return Optional(cp)
    return None


struct KeyboardContext(Movable):
    """Per-seat keyboard translation: keymap, state, dead-key compose (upstream `KeyboardContext`).

    Owned by one thread. Upstream's `Result` return of `new` is `raises` on `try_new`.
    """

    var context: XkbContext
    var state: Optional[XkbState]
    var keymap: Optional[XkbKeymap]
    var compose_state1: Optional[ComposeState]
    var compose_state2: Optional[ComposeState]
    var compose_table: Optional[ComposeTable]
    var scratch_buffer: List[UInt8]
    var reset_flag: ArcPointer[ResetDeadKeysFlag]

    def __init__(
        out self,
        var context: XkbContext,
        var state: Optional[XkbState],
        var keymap: Optional[XkbKeymap],
        var compose_state1: Optional[ComposeState],
        var compose_state2: Optional[ComposeState],
        var compose_table: Optional[ComposeTable],
    ):
        self.context = context^
        self.state = state^
        self.keymap = keymap^
        self.compose_state1 = compose_state1^
        self.compose_state2 = compose_state2^
        self.compose_table = compose_table^
        self.scratch_buffer = List[UInt8]()
        self.reset_flag = ArcPointer(ResetDeadKeysFlag())

    @staticmethod
    def try_new() raises -> KeyboardContext:
        """Creates an empty context (no keymap yet). Raises when libxkbcommon is unavailable."""
        var ctx_opt = XkbContext.new()
        if not ctx_opt:
            raise Error(XkbError.XkbNotFound().message())
        var context = ctx_opt.take()
        var table = ComposeTable.new(context)
        var st1 = Optional[ComposeState]()
        var st2 = Optional[ComposeState]()
        if table:
            st1 = table.value().new_state()
            st2 = table.value().new_state()
        if not table or not st1 or not st2:
            st1 = None
            st2 = None
            table = None
        return KeyboardContext(
            context^, Optional[XkbState](), Optional[XkbKeymap](), st1^, st2^, table^
        )

    @staticmethod
    def new() -> Optional[KeyboardContext]:
        """Like `try_new`, returning None instead of raising."""
        try:
            return KeyboardContext.try_new()
        except:
            return None

    @staticmethod
    def from_in_memory(
        keymap_str: String, compose_str: String, locale: String
    ) -> Optional[KeyboardContext]:
        """Builds a context from an in-memory keymap and compose table (the upstream test helper)."""
        var ctx_opt = XkbContext.new()
        if not ctx_opt:
            return None
        var context = ctx_opt.take()
        var km_opt = XkbKeymap.new_from_str(context, keymap_str)
        if not km_opt:
            return None
        var km = km_opt.take()
        var st_opt = XkbState.new(km)
        if not st_opt:
            return None
        var bytes = List[UInt8]()
        for b in compose_str.as_bytes():
            bytes.append(b)
        var table_opt = ComposeTable.new_from_buffer(context, Span(bytes), locale)
        if not table_opt:
            return None
        var table = table_opt.take()
        var s1 = table.new_state()
        var s2 = table.new_state()
        if not s1 or not s2:
            return None
        return KeyboardContext(
            context^,
            Optional(st_opt.take()),
            Optional(km^),
            Optional(s1.take()),
            Optional(s2.take()),
            Optional(table^),
        )

    def reset_dead_keys(mut self):
        """Asks the next compose-enabled key press to drop any pending dead-key sequence."""
        self.reset_flag[].set = True

    def _replace_wayland_keymap(mut self, var keymap: XkbKeymap) -> Bool:
        var st_opt = XkbState.new_wayland(keymap)
        if not st_opt:
            return False
        var state = st_opt.take()
        if self.state:
            var num_layouts = keymap.num_layouts()
            state.update_modifiers(
                self.state.value().serialize_mods(XKB_STATE_MODS_DEPRESSED),
                self.state.value().serialize_mods(XKB_STATE_MODS_LATCHED),
                self.state.value().serialize_mods(XKB_STATE_MODS_LOCKED),
                _clamp_group(self.state.value().serialize_layout(XKB_STATE_LAYOUT_DEPRESSED), num_layouts),
                _clamp_group(self.state.value().serialize_layout(XKB_STATE_LAYOUT_LATCHED), num_layouts),
                _clamp_group(self.state.value().serialize_layout(XKB_STATE_LAYOUT_LOCKED), num_layouts),
            )
        self.state = Optional(state^)
        self.keymap = Optional(keymap^)
        return True

    def set_default_keymap(mut self) -> Bool:
        """Compiles the default RMLVO keymap and installs it (upstream `set_default_keymap`)."""
        var km_opt = XkbKeymap.new_default(self.context)
        if not km_opt:
            return False
        return self._replace_wayland_keymap(km_opt.take())

    def set_keymap_from_fd(mut self, fd: Int32, size: Int) -> Bool:
        """Installs a keymap read from a Wayland fd. On failure keeps the previous keymap, or falls
        back to the default one when none is loaded (upstream `set_keymap_from_fd`)."""
        var km_opt = XkbKeymap.from_fd(self.context, fd, size)
        if km_opt:
            if self._replace_wayland_keymap(km_opt.take()):
                return True
        if self.keymap and self.state:
            return False
        return self.set_default_keymap()

    def _keysym_to_utf8_raw(self, keysym: UInt32) -> Optional[SmolStr]:
        """Upstream `keysym_to_utf8_raw`: grows the buffer on -1, empty on 0."""
        var cap = 16
        while True:
            var buf = List[UInt8](length=cap, fill=0)
            var n = self.context.core[].lib.call["xkb_keysym_to_utf8", Int32](
                keysym, Int(buf.unsafe_ptr()), cap
            )
            if n == 0:
                return None
            if n == -1:
                cap *= 2
                continue
            var text_len = Int(n) - 1
            if text_len < 0:
                return None
            return smol_str_from_bytes(Span(buf)[0:text_len])

    def _composed_text(mut self, compose: ComposeStatus) -> Tuple[Bool, Optional[SmolStr]]:
        """Upstream `composed_text`: (True, text) when Ok, (False, None) when Err."""
        var status = _accepted_status(compose)
        if not status:
            return (False, None)
        var value = status.value()
        if value == XKB_COMPOSE_COMPOSED:
            if not self.compose_state1:
                return (False, None)
            return (True, self.compose_state1.value().get_string(self.scratch_buffer))
        if value == XKB_COMPOSE_COMPOSING:
            return (True, None)
        return (False, None)

    def _feed_compose(mut self, keysym: UInt32, compose_on: Bool) -> ComposeStatus:
        """Upstream `KeyEventResults::new` compose step (reset flag, then feed compose_state1)."""
        if not compose_on or not self.compose_state1:
            return ComposeStatus.NoneStatus()
        if self.reset_flag[].set:
            self.reset_flag[].set = False
            self.compose_state1.value().reset()
            if self.compose_state2:
                self.compose_state2.value().reset()
        return self.compose_state1.value().feed_raw(keysym)

    def process_key_event(
        mut self, keycode: UInt32, state: ElementState, repeat: Bool
    ) -> Optional[KeyEvent]:
        """Translates one key press or release (upstream `KeyContext::process_key_event`).

        Returns None when no keymap or state is loaded.
        """
        if not self.state or not self.keymap:
            return None
        var keysym = self.state.value().get_one_sym_raw(keycode)
        var compose = self._feed_compose(keysym, not repeat and state == ElementState.Pressed)
        var physical_key = from_xkb_keycode(keycode)

        # key(): known keysym, then compose-in-progress (Dead), then composed or raw text.
        var known = keysym_to_key(keysym)
        var location = keysym_location(keysym)
        var logical_key = known
        if _is_unidentified(known):
            var status = _accepted_status(compose)
            var composing = status and status.value() == XKB_COMPOSE_COMPOSING
            if composing:
                var dead_text = Optional[Codepoint]()
                if self.compose_state2:
                    self.compose_state2.value().reset()
                    _ = self.compose_state2.value().feed_raw(keysym)
                    var second = self.compose_state2.value().feed_raw(keysym)
                    if _accepted_status(second):
                        var text = self.compose_state2.value().get_string(self.scratch_buffer)
                        if text:
                            dead_text = _first_codepoint(text.value().as_str())
                logical_key = Key.Dead(dead_text)
            else:
                var composed = self._composed_text(compose)
                if composed[0]:
                    if composed[1]:
                        logical_key = Key.character(composed[1].value().as_str())
                else:
                    var raw = self._keysym_to_utf8_raw(keysym)
                    if raw:
                        logical_key = Key.Character(raw.value())

        # text(): composed text, else the keysym's UTF-8.
        var text: Optional[SmolStr] = None
        var composed_for_text = self._composed_text(compose)
        if composed_for_text[0]:
            text = composed_for_text[1]
        else:
            text = self._keysym_to_utf8_raw(keysym)

        # key_without_modifiers(): the base keysym of the current layout and level 0.
        var layout = self.state.value().layout(keycode)
        var base_sym = self.keymap.value().first_keysym_by_level(layout, keycode)
        var key_without_modifiers = keysym_to_key(base_sym)
        if _is_unidentified(key_without_modifiers):
            var raw_base = self._keysym_to_utf8_raw(base_sym)
            if raw_base:
                key_without_modifiers = Key.Character(raw_base.value())

        # text_with_all_modifiers(): composed text, else the state's UTF-8 for the keycode.
        var text_with_all: Optional[SmolStr] = None
        var composed_all = self._composed_text(compose)
        if composed_all[0]:
            text_with_all = composed_all[1]
        else:
            text_with_all = self.state.value().get_utf8_raw(keycode, self.scratch_buffer)

        return Optional(
            KeyEvent(
                physical_key,
                logical_key,
                text,
                location,
                state,
                repeat,
                text_with_all,
                key_without_modifiers,
            )
        )
