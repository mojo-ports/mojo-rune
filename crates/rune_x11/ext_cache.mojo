# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/conn/ext_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Extension cache for the nine known X11 extensions plus an overflow list, and the
`ExtensionInformation` / `ExtensionSet` types that conn.rs defines.

Deviations from Rust:
- Single-threaded (the port has no threads): the seqlock and the overflow `Mutex` are dropped.
  `insert_batch` writes the same entries; `snapshot` reads them directly.
- Slots are packed as in Rust: 0 unqueried, 1 absent, otherwise a present tag and the three
  bytes (major opcode, first event, first error).
- `get` returns `Tuple[Bool, Optional[ExtensionInformation]]`: (queried, info) since Rust's
  `Option<Option<_>>` cannot be nested in Mojo 1.3 without ambiguity."""

from std.collections import Optional


comptime KNOWN_EXT_COUNT = 9
comptime EXT_UNQUERIED: UInt32 = 0
comptime EXT_ABSENT: UInt32 = 1
comptime EXT_PRESENT_TAG: UInt32 = 2


@fieldwise_init
struct ExtensionInformation(Copyable, ImplicitlyCopyable):
    """Cached metadata for one queried X11 extension (`QueryExtension`)."""

    var major_opcode: UInt8
    var first_event: UInt8
    var first_error: UInt8


struct ExtensionSet(Copyable, Movable):
    """Snapshot of known extension opcodes/event bases used to decode incoming events and errors."""

    var randr: Optional[ExtensionInformation]
    var xinput: Optional[ExtensionInformation]
    var xfixes: Optional[ExtensionInformation]
    var sync: Optional[ExtensionInformation]
    var shape: Optional[ExtensionInformation]
    var shm: Optional[ExtensionInformation]
    var render: Optional[ExtensionInformation]
    var xkb: Optional[ExtensionInformation]
    var dri3: Optional[ExtensionInformation]

    def __init__(out self):
        self.randr = None
        self.xinput = None
        self.xfixes = None
        self.sync = None
        self.shape = None
        self.shm = None
        self.render = None
        self.xkb = None
        self.dri3 = None


def ext_slot_index(name: String) -> Int:
    """Rust `ext_slot_index`: index into the known slots, or -1."""
    if name == "RANDR":
        return 0
    if name == "XInputExtension":
        return 1
    if name == "XFIXES":
        return 2
    if name == "SYNC":
        return 3
    if name == "SHAPE":
        return 4
    if name == "MIT-SHM":
        return 5
    if name == "RENDER":
        return 6
    if name == "XKEYBOARD":
        return 7
    if name == "DRI3":
        return 8
    return -1


def pack_ext(info: Optional[ExtensionInformation]) -> UInt32:
    if not info:
        return EXT_ABSENT
    var i = info.value()
    return (
        EXT_PRESENT_TAG
        | (UInt32(i.major_opcode) << 8)
        | (UInt32(i.first_event) << 16)
        | (UInt32(i.first_error) << 24)
    )


def unpack_ext(raw: UInt32) -> Optional[ExtensionInformation]:
    """Packed slot to info. `EXT_UNQUERIED` and `EXT_ABSENT` both give None (see `ExtensionCache.get`)."""
    if raw == EXT_UNQUERIED or raw == EXT_ABSENT:
        return None
    return ExtensionInformation(
        UInt8((raw >> 8) & 0xFF), UInt8((raw >> 16) & 0xFF), UInt8((raw >> 24) & 0xFF)
    )


struct ExtensionCache(Movable):
    var known: List[UInt32]
    var other_names: List[String]
    var other_packed: List[UInt32]

    def __init__(out self):
        self.known = List[UInt32](length=KNOWN_EXT_COUNT, fill=EXT_UNQUERIED)
        self.other_names = List[String]()
        self.other_packed = List[UInt32]()

    def get(self, name: String) -> Tuple[Bool, Optional[ExtensionInformation]]:
        """(queried, info). Not queried gives (False, None)."""
        var idx = ext_slot_index(name)
        if idx >= 0:
            var raw = self.known[idx]
            if raw == EXT_UNQUERIED:
                return (False, None)
            return (True, unpack_ext(raw))
        for i in range(len(self.other_names)):
            if self.other_names[i] == name:
                var raw = self.other_packed[i]
                return (True, unpack_ext(raw))
        return (False, None)

    def _store(mut self, name: String, info: Optional[ExtensionInformation]):
        var idx = ext_slot_index(name)
        var packed = pack_ext(info)
        if idx >= 0:
            self.known[idx] = packed
            return
        for i in range(len(self.other_names)):
            if self.other_names[i] == name:
                self.other_packed[i] = packed
                return
        self.other_names.append(name)
        self.other_packed.append(packed)

    def insert(mut self, name: String, info: Optional[ExtensionInformation]):
        self._store(name, info)

    def insert_batch(mut self, names: List[String], infos: List[Optional[ExtensionInformation]]):
        for i in range(len(names)):
            self._store(names[i], infos[i])

    def snapshot(self) -> ExtensionSet:
        var s = ExtensionSet()
        s.randr = unpack_ext(self.known[0])
        s.xinput = unpack_ext(self.known[1])
        s.xfixes = unpack_ext(self.known[2])
        s.sync = unpack_ext(self.known[3])
        s.shape = unpack_ext(self.known[4])
        s.shm = unpack_ext(self.known[5])
        s.render = unpack_ext(self.known[6])
        s.xkb = unpack_ext(self.known[7])
        s.dri3 = unpack_ext(self.known[8])
        return s^
