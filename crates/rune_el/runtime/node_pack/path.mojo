# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/node_pack/path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact reference-counted prehashed `NodePath`.

Upstream stores an 8-byte `Option<NonNull<PathHeader>>` pointing at one heap block: a header
(`strong: usize`, `len: u32`, `fx_hash: u32`) followed by the UTF-8 bytes. The Mojo port keeps the
same block layout and holds the block's address as an `Int` (`0` is upstream's `None`, the empty
path with no allocation). Reads and writes go through `Pointer[..., MutUntrackedOrigin]`, the
convention used by `rune_objc` and `rune_text_fonts` for raw addresses.

Deviations:
- `Drop` records a retired path into the process-wide thread-local scratch upstream. Mojo has no
  globals or thread-locals, and `__deinit__` cannot reach a caller's scratch. The port therefore
  splits the work: `__deinit__` frees or decrements, and `note_drop(scratch)` performs the record
  that upstream's `Drop` makes (strong 2 -> 1). The caller calls `note_drop` just before dropping
  the value. See `pool.mojo` for the scratch.
- `Deref<Target = str>`, `as_str` and `Display` return an owned `String` copy, because Mojo 1.3
  cannot return a borrowed `str` tied to `self`. Comparisons read the bytes in place.
- `ptr_addr()` returns `Int`, with `0` for `None`.
- Layout rule: upstream's `const` asserts on `size_of::<NodePath>() == 8` and
  `size_of::<PathHeader>() == 16` are not ported. The field offsets (strong at 0, len at 8,
  fx_hash at 12, bytes at 16) are the same, and `HEADER_BYTES` is 16.
- `strong == usize::MAX` abort on clone is not ported (unreachable in practice).
- Not ported: `Hash` and `Borrow<str>` (they exist only for upstream's hash maps, and the
  hashing contract is the same bytes as `str`). `Hash` is covered by `fx_hash`.
"""

from std.ffi import external_call
from std.memory import Pointer

from rune_el.runtime.node_pack.pool import RetiredPathScratch

comptime HEADER_BYTES = 16
comptime _FX_K: UInt64 = 0x517C_C1B7_2722_0A95


def _header_strong(addr: Int) -> Int:
    return Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _set_header_strong(addr: Int, value: Int):
    Pointer[Int, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _header_len(addr: Int) -> Int:
    return Int(Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr + 8)[])


def _header_fx(addr: Int) -> UInt32:
    return Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr + 12)[]


def _byte_at(addr: Int, i: Int) -> UInt8:
    return Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr + HEADER_BYTES + i)[]


def _rotl5(h: UInt64) -> UInt64:
    return (h << 5) | (h >> 59)


def fx_hash_bytes(s: String) -> UInt32:
    """Upstream `fx_hash_bytes`: 8-byte, then 4-byte, then 1-byte words; never zero (bit 0 set)."""
    var b = s.as_bytes()
    var n = len(b)
    var h = UInt64(n) * _FX_K
    var i = 0
    while i + 8 <= n:
        var word = UInt64(0)
        for k in range(8):
            word |= UInt64(b[i + k]) << UInt64(8 * k)
        h = (_rotl5(h) ^ word) * _FX_K
        i += 8
    if i + 4 <= n:
        var word = UInt64(0)
        for k in range(4):
            word |= UInt64(b[i + k]) << UInt64(8 * k)
        h = (_rotl5(h) ^ word) * _FX_K
        i += 4
    while i < n:
        h = (_rotl5(h) ^ UInt64(b[i])) * _FX_K
        i += 1
    return UInt32((h ^ (h >> 32)) & 0xFFFF_FFFF) | 1


struct NodePath(Copyable, Movable):
    """Thin immutable path; clones share one block, the last drop frees it.

    `addr == 0` is the empty path (`None` upstream), with no block and no refcount.
    """

    var addr: Int

    def __init__(out self):
        """The empty path (upstream `NodePath::empty`, `Default`)."""
        self.addr = 0

    def __init__(out self, *, copy: Self):
        """Upstream `Clone`: bumps the shared strong count."""
        self.addr = copy.addr
        if self.addr != 0:
            _set_header_strong(self.addr, _header_strong(self.addr) + 1)

    def __deinit__(deinit self):
        """Upstream `Drop` without the retired-path record (see `note_drop`)."""
        if self.addr == 0:
            return
        var strong = _header_strong(self.addr)
        if strong == 1:
            external_call["free", NoneType](UInt(self.addr))
        else:
            _set_header_strong(self.addr, strong - 1)

    @staticmethod
    def from_str(s: String) -> Self:
        """Upstream `From<&str>` (and `From<String>`, `From<Rc<str>>`): empty input gives `None`."""
        var n = s.byte_length()
        var out = Self()
        if n == 0:
            return out^
        var addr = Int(external_call["malloc", UInt](UInt(HEADER_BYTES + n)))
        if addr == 0:
            external_call["abort", NoneType]()
        _set_header_strong(addr, 1)
        Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr + 8)[] = UInt32(n)
        Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr + 12)[] = fx_hash_bytes(s)
        var src = s.as_bytes()
        for i in range(n):
            Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr + HEADER_BYTES + i)[] = src[i]
        out.addr = addr
        return out^

    def byte_len(self) -> Int:
        """Upstream `str::len` through `Deref`; `0` for the empty path."""
        if self.addr == 0:
            return 0
        return _header_len(self.addr)

    def as_str(self) -> String:
        """Upstream `as_str`, as an owned copy (see the module docstring)."""
        var n = self.byte_len()
        if n == 0:
            return String()
        var buf = List[UInt8](capacity=n)
        for i in range(n):
            buf.append(_byte_at(self.addr, i))
        return String(unsafe_from_utf8=buf)

    def strong_count(self) -> Int:
        """Upstream `strong_count`: `0` for the empty path."""
        if self.addr == 0:
            return 0
        return _header_strong(self.addr)

    def fx_hash(self) -> UInt32:
        """Upstream `fx_hash`: `0` for the empty path."""
        if self.addr == 0:
            return 0
        return _header_fx(self.addr)

    def ptr_addr(self) -> Int:
        """Upstream `ptr_addr`: the block address, `0` for `None`."""
        return self.addr

    def note_drop(self, mut scratch: RetiredPathScratch):
        """Records the retirement upstream's `Drop` makes: a drop that leaves one owner (2 -> 1).

        Call it just before the value is dropped (assigned over, or ended), while the count still
        reads 2. The surviving owner keeps the block alive, and the record copies the bytes and the
        address only.
        """
        if self.addr != 0 and _header_strong(self.addr) == 2:
            scratch.record(self.as_str(), self.addr)

    def eq_str(self, other: String) -> Bool:
        """Upstream `PartialEq<str>`."""
        return self.as_str() == other

    def cmp_str(self, other: String) -> Int:
        """Upstream `Ord::cmp` as `-1`, `0` or `1` (byte-wise, like `str`)."""
        var n = self.byte_len()
        var m = len(other.as_bytes())
        var o = other.as_bytes()
        var i = 0
        while i < n and i < m:
            var a = _byte_at(self.addr, i)
            if a != o[i]:
                return -1 if a < o[i] else 1
            i += 1
        if n == m:
            return 0
        return -1 if n < m else 1

    def __eq__(self, other: Self) -> Bool:
        """Upstream `PartialEq`: pointer and length and fx checks, then the bytes."""
        if self.addr == other.addr:
            return True
        if self.addr == 0 or other.addr == 0:
            return False
        if self.byte_len() != other.byte_len() or self.fx_hash() != other.fx_hash():
            return False
        return self.cmp_str(other.as_str()) == 0

    def __lt__(self, other: Self) -> Bool:
        return self.cmp_str(other.as_str()) < 0
