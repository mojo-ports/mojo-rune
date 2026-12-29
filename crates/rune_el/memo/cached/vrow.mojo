# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/memo/cached/vrow.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lazy virtual-row tag scoping for `virtual_rows` / `virtual_items`.

A plain virtual row that never reads a memo derives no tag. The first memo read materializes
and caches the tag `virtual_row_tag(list_path, row_key)` for the rest of the row.

Deviations from the Rust module:
- The Rust `ACTIVE_VIRTUAL_ROW` thread-local cell is an explicit `VirtualRowState` the caller
  owns (thread rule: the port is single-threaded, so no thread-local storage).
- The closure entry points (`in_virtual_row_eager`, `in_virtual_row_lazy`,
  `in_virtual_row_lazy_bytes`, `VirtualRowResetGuard`) become two-step APIs: `enter_*` returns
  the previous scope, and the caller passes it back to `restore_active_virtual_row`. Mojo 1.3
  has no closures, and unwinding is not ported, so the Drop-based restore is explicit.
- `LAZY_VROW_HASHES` (test-only in Rust) is always counted in `VirtualRowState.lazy_hashes`.
- `VirtualRowScope.key_buf` is a `List[UInt8]` of length `key_len` (at most 24 bytes), not a
  fixed 24-byte array. Behaviour is unchanged.
"""

from std.bit import rotate_bits_right

from rune_core.fx import FxHasher


comptime INLINE_VROW_KEY_MAX: Int = 24

comptime SCOPE_NONE: UInt8 = 0
comptime SCOPE_TAG: UInt8 = 1
comptime SCOPE_LAZY: UInt8 = 2


struct VirtualRowScope(Movable):
    """`VirtualRowScope`: no scope, a materialized tag, or a lazy seed plus inline key bytes."""

    var kind: UInt8
    var tag: UInt64
    var list_seed: UInt64
    var key_buf: List[UInt8]

    def __init__(out self):
        self.kind = SCOPE_NONE
        self.tag = 0
        self.list_seed = 0
        self.key_buf = List[UInt8]()

    @staticmethod
    def tagged(tag: UInt64) -> VirtualRowScope:
        var out = VirtualRowScope()
        out.kind = SCOPE_TAG
        out.tag = tag
        return out^

    @staticmethod
    def lazy(list_seed: UInt64, key: List[UInt8]) -> VirtualRowScope:
        var out = VirtualRowScope()
        out.kind = SCOPE_LAZY
        out.list_seed = list_seed
        out.key_buf = key.copy()
        return out^

    def copy(self) -> VirtualRowScope:
        var out = VirtualRowScope()
        out.kind = self.kind
        out.tag = self.tag
        out.list_seed = self.list_seed
        out.key_buf = self.key_buf.copy()
        return out^


struct VirtualRowState(Movable):
    """The per-thread `ACTIVE_VIRTUAL_ROW` cell and the lazy-hash counter, held by the caller."""

    var active: VirtualRowScope
    var lazy_hashes: UInt64

    def __init__(out self):
        self.active = VirtualRowScope()
        self.lazy_hashes = 0


def bytes_of(text: String) -> List[UInt8]:
    """The UTF-8 bytes of `text` as an owned list."""
    var out = List[UInt8](capacity=len(text.as_bytes()))
    for b in text.as_bytes():
        out.append(b)
    return out^


def virtual_list_seed(list_path: String) -> UInt64:
    """`virtual_list_seed`: Fx hash of the path (`str` hash: bytes then 0xff), rotated right."""
    return virtual_list_seed_bytes(bytes_of(list_path))


def virtual_list_seed_bytes(list_path: List[UInt8]) -> UInt64:
    """`virtual_list_seed` over the UTF-8 bytes of the path."""
    var h = FxHasher()
    hash_str_bytes(h, list_path.copy())
    return rotate_bits_right[26](h.finish())


def hash_str_bytes(mut h: FxHasher, bytes: List[UInt8]):
    """`hash_str_bytes`: raw bytes plus `0xff`, matching `impl Hash for str`."""
    h.write_bytes(bytes)
    h.write_u8(0xFF)


def finish_virtual_row_tag_bytes(mut state: VirtualRowState, list_seed: UInt64, row_key: List[UInt8]) -> UInt64:
    """`finish_virtual_row_tag_bytes`: seeded Fx hash of the key, never zero."""
    state.lazy_hashes += 1
    var h = FxHasher.with_seed(list_seed)
    hash_str_bytes(h, row_key)
    var out = h.finish()
    return out if out != 0 else UInt64(1)


def current_virtual_row(mut state: VirtualRowState) -> UInt64:
    """`current_virtual_row`: 0 outside a row; a lazy scope materializes its tag and caches it."""
    if state.active.kind == SCOPE_NONE:
        return 0
    if state.active.kind == SCOPE_TAG:
        return state.active.tag
    var len_key = min(len(state.active.key_buf), INLINE_VROW_KEY_MAX)
    var seed = state.active.list_seed
    var key = List[UInt8](capacity=len_key)
    for i in range(len_key):
        key.append(state.active.key_buf[i])
    var tag = finish_virtual_row_tag_bytes(state, seed, key)
    state.active = VirtualRowScope.tagged(tag)
    return tag


def enter_eager(mut state: VirtualRowState, tag: UInt64) -> VirtualRowScope:
    """`in_virtual_row_eager` as an enter step: tag 0 means no row. Returns the previous scope."""
    var prev = state.active.copy()
    if tag == 0:
        state.active = VirtualRowScope()
    else:
        state.active = VirtualRowScope.tagged(tag)
    return prev^


def enter_lazy_bytes(mut state: VirtualRowState, list_seed: UInt64, var row_key: List[UInt8]) -> VirtualRowScope:
    """`in_virtual_row_lazy_bytes` as an enter step. Keys over 24 bytes hash eagerly."""
    var prev = state.active.copy()
    if len(row_key) <= INLINE_VROW_KEY_MAX:
        state.active = VirtualRowScope.lazy(list_seed, row_key)
    else:
        state.active = VirtualRowScope.tagged(finish_virtual_row_tag_bytes(state, list_seed, row_key))
    return prev^


def enter_lazy(mut state: VirtualRowState, list_seed: UInt64, row_key: String) -> VirtualRowScope:
    """`in_virtual_row_lazy` as an enter step (UTF-8 key bytes)."""
    return enter_lazy_bytes(state, list_seed, bytes_of(row_key))


def enter_reset(mut state: VirtualRowState) -> VirtualRowScope:
    """`VirtualRowResetGuard::enter` as an enter step: clears the scope, returns the previous."""
    var prev = state.active.copy()
    state.active = VirtualRowScope()
    return prev^


def restore_active_virtual_row(mut state: VirtualRowState, var prev: VirtualRowScope):
    """`restore_active_virtual_row`: the explicit counterpart of every `enter_*` above."""
    state.active = prev^
