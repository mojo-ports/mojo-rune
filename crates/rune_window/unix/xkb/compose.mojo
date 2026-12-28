# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/xkb/compose.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XKB dead-key compose table and state."""
#
# Deviations from Rust (recorded 2026-12-28):
# - Table and State hold the compose library through ArcPointer and raw Int addresses (0 = NULL)
#   instead of NonNull; they are not Send or Sync and the Rust Send impl of OwnedSendTable is not
#   ported (no threads).
# - Drop becomes __del__ (unref), Clone becomes __copyinit__ (xkb_compose_table_ref).
# - The enums FeedResult and Status are unions; the Rust `ComposeStatus::None` is `NoneStatus`.
# - `read_utf8_snprintf` and `make_string_with` are inlined in utf8() and get_string() because Mojo
#   has no closures; the buffer logic is the same (64-byte stack path, one heap retry).

from std.memory import ArcPointer
from rune_core.env import var_
from rune_window.smol_str import SmolStr
from rune_window.unix.xkb.mod import (
    Keysym,
    XkbContext,
    open_compose,
    smol_str_from_bytes,
    utf8_string_from_bytes,
)
from rune_xkb.compose import (
    XKB_COMPOSE_COMPILE_NO_FLAGS,
    XKB_COMPOSE_FEED_ACCEPTED,
    XKB_COMPOSE_FORMAT_TEXT_V1,
    XKB_COMPOSE_STATE_NO_FLAGS,
    XKB_COMPOSE_COMPOSING,
    XKB_COMPOSE_COMPOSED,
    XKB_COMPOSE_CANCELLED,
    XkbCommonCompose,
)


union FeedResult(Copyable, ImplicitlyCopyable):
    """Result of feeding a keysym into a compose state."""

    case Ignored()
    case Accepted()


union Status(Copyable, ImplicitlyCopyable):
    """Current status of an XKB compose state."""

    case Nothing()
    case Composing()
    case Composed()
    case Cancelled()


union ComposeStatus(Copyable, ImplicitlyCopyable):
    """Status returned by State.feed_raw (the Rust `ComposeStatus`)."""

    case Accepted(Int32)
    case Ignored()
    case NoneStatus()


def _c_string(text: String) -> List[UInt8]:
    """NUL-terminated copy of `text` for passing to libxkbcommon."""
    var out = List[UInt8](capacity=text.byte_length() + 1)
    for b in text.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _locale_from_env() -> String:
    """LC_ALL, then LC_CTYPE, then LANG (non-empty), otherwise "C"."""
    var v = var_("LC_ALL")
    if v and v.value().byte_length() > 0:
        return v.take()
    v = var_("LC_CTYPE")
    if v and v.value().byte_length() > 0:
        return v.take()
    v = var_("LANG")
    if v and v.value().byte_length() > 0:
        return v.take()
    return String("C")


struct Table(Copyable, Movable):
    """Owned `xkb_compose_table` handle."""

    var lib: ArcPointer[XkbCommonCompose]
    var table: Int

    def __init__(out self, var lib: ArcPointer[XkbCommonCompose], table: Int):
        self.lib = lib^
        self.table = table

    def __copyinit__(out self, existing: Self):
        self.lib = existing.lib
        self.table = existing.lib[].table_ref(existing.table)

    def __deinit__(deinit self):
        self.lib[].table_unref(self.table)

    @staticmethod
    def new(context: XkbContext) -> Optional[Table]:
        """Compiles the table for the locale taken from the environment."""
        return Table.new_from_locale(context, _locale_from_env())

    @staticmethod
    def new_from_locale(context: XkbContext, locale: String) -> Optional[Table]:
        var lib = open_compose()
        if not lib:
            return None
        var handle = lib.take()
        var c_locale = _c_string(locale)
        var ptr = handle[].table_new_from_locale(
            context.context,
            Int(c_locale.unsafe_ptr()),
            XKB_COMPOSE_COMPILE_NO_FLAGS,
        )
        _ = len(c_locale)  # keep the locale buffer alive across the C call
        if ptr == 0:
            return None
        return Table(handle^, ptr)

    @staticmethod
    def new_from_buffer[o: ImmOrigin](context: XkbContext, buffer: Span[UInt8, o], locale: String) -> Optional[Table]:
        var lib = open_compose()
        if not lib:
            return None
        var handle = lib.take()
        var c_locale = _c_string(locale)
        var ptr = handle[].table_new_from_buffer(
            context.context,
            Int(buffer.unsafe_ptr()),
            len(buffer),
            Int(c_locale.unsafe_ptr()),
            XKB_COMPOSE_FORMAT_TEXT_V1,
            XKB_COMPOSE_COMPILE_NO_FLAGS,
        )
        _ = len(c_locale)
        if ptr == 0:
            return None
        return Table(handle^, ptr)

    def new_state(self) -> Optional[State]:
        return State.new(self)


struct OwnedSendTable(Movable):
    """Uniquely owned compiled table. The Rust Send impl is not ported (no threads)."""

    var table: Table

    def __init__(out self, var table: Table):
        self.table = table^

    @staticmethod
    def new_from_locale(locale: String) -> Optional[OwnedSendTable]:
        """Compiles a table for `locale` with a private temporary XkbContext."""
        var ctx_opt = XkbContext.new()
        if not ctx_opt:
            return None
        var ctx = ctx_opt.take()
        var table = Table.new_from_locale(ctx, locale)
        if not table:
            return None
        return OwnedSendTable(table.take())

    def into_table(deinit self) -> Table:
        return self.table^


struct State(Movable):
    """Owned `xkb_compose_state` handle."""

    var lib: ArcPointer[XkbCommonCompose]
    var state: Int

    def __init__(out self, var lib: ArcPointer[XkbCommonCompose], state: Int):
        self.lib = lib^
        self.state = state

    @staticmethod
    def new(table: Table) -> Optional[State]:
        var st = table.lib[].state_new(table.table, XKB_COMPOSE_STATE_NO_FLAGS)
        if st == 0:
            return None
        return State(table.lib, st)

    def __deinit__(deinit self):
        self.lib[].state_unref(self.state)

    def feed(mut self, sym: Keysym) -> FeedResult:
        var res = self.lib[].state_feed(self.state, sym.raw())
        if res == XKB_COMPOSE_FEED_ACCEPTED:
            return FeedResult.Accepted()
        return FeedResult.Ignored()

    def reset(mut self):
        self.lib[].state_reset(self.state)

    def status(self) -> Status:
        var s = self.lib[].state_get_status(self.state)
        if s == XKB_COMPOSE_COMPOSING:
            return Status.Composing()
        if s == XKB_COMPOSE_COMPOSED:
            return Status.Composed()
        if s == XKB_COMPOSE_CANCELLED:
            return Status.Cancelled()
        return Status.Nothing()

    def utf8(self) -> Optional[String]:
        """Pending compose text (the Rust read_utf8_snprintf over xkb_compose_state_get_utf8)."""
        var buf = List[UInt8](length=64, fill=0)
        var n = Int(self.lib[].state_get_utf8(self.state, Int(buf.unsafe_ptr()), 64))
        if n <= 0:
            return None
        if n < 64:
            return utf8_string_from_bytes(Span(buf)[0:n])
        var cap = n + 1
        var heap = List[UInt8](length=cap, fill=0)
        var written = Int(self.lib[].state_get_utf8(self.state, Int(heap.unsafe_ptr()), cap))
        if written <= 0:
            return None
        var take = min(written, n)
        return utf8_string_from_bytes(Span(heap)[0:take])

    def get_string(mut self, mut scratch_buffer: List[UInt8]) -> Optional[SmolStr]:
        """Rust make_string_with over xkb_compose_state_get_utf8, reusing `scratch_buffer`."""
        var size = Int(self.lib[].state_get_utf8(self.state, 0, 0))
        if size <= 0:
            return None
        scratch_buffer = List[UInt8](length=size + 1, fill=0)
        var written = Int(self.lib[].state_get_utf8(self.state, Int(scratch_buffer.unsafe_ptr()), size + 1))
        if written != size:
            return None
        return smol_str_from_bytes(Span(scratch_buffer)[0:size])

    def feed_raw(mut self, keysym: UInt32) -> ComposeStatus:
        var res = self.lib[].state_feed(self.state, keysym)
        if res == XKB_COMPOSE_FEED_ACCEPTED:
            return ComposeStatus.Accepted(self.status_raw())
        return ComposeStatus.Ignored()

    def status_raw(self) -> Int32:
        return self.lib[].state_get_status(self.state)
