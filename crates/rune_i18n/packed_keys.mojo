# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/packed_keys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""16-key block front-coded runtime key table with `O(1)`-stack lookup.

Each block starts at a byte offset stored in `checkpoints` and encodes up to `BLOCK_SIZE` strictly
byte-sorted UTF-8 keys as `(shared_prefix, suffix_len, suffix_bytes...)` using unsigned LEB128 varints.

Port notes: the Rust `runtime`/`codegen` features are always on. `&'static` slices are owned lists.
`for_each_key(closure)` becomes `decode_keys() -> List[String]` (the keys decoded before the first
invalid entry, in order). `materialize` returns the key list (no leaked backing storage). `KeyTable.blob`
takes a `Dict[String, String]` of messages (as `catalog.spans.blob` does). `find` over a plain sorted
slice (`catalog::find` upstream) lives here as `find_sorted` so the catalog module can import this one
without a cycle; `catalog/mod.mojo` re-exports it as `find`.
"""

from rune_i18n.catalog.spans import BlobBuilder, blob

comptime BLOCK_SIZE = 16
comptime U32_MAX = 0xFFFFFFFF


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def compare_bytes(a: List[UInt8], b: List[UInt8]) -> Int:
    """-1, 0 or 1: byte-wise lexicographic order (upstream `catalog::compare`)."""
    var i = 0
    while i < len(a) and i < len(b):
        if a[i] < b[i]:
            return -1
        if a[i] > b[i]:
            return 1
        i += 1
    if len(a) < len(b):
        return -1
    if len(a) > len(b):
        return 1
    return 0


def find_sorted(keys: List[String], name: String) -> Optional[Int]:
    """Binary search for `name` in byte-sorted `keys`."""
    var lo = 0
    var hi = len(keys)
    var target = _bytes_of(name)
    while lo < hi:
        var mid = (lo + hi) // 2
        var c = compare_bytes(_bytes_of(keys[mid]), target)
        if c < 0:
            lo = mid + 1
        elif c > 0:
            hi = mid
        else:
            return mid
    return None


def _range_bytes(data: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(lo, hi):
        out.append(data[i])
    return out^


def common_prefix_len(a: List[UInt8], alo: Int, ahi: Int, b: List[UInt8], blo: Int, bhi: Int) -> Int:
    var n = 0
    while alo + n < ahi and blo + n < bhi and a[alo + n] == b[blo + n]:
        n += 1
    return n


def decode_varint(data: List[UInt8], mut pos: Int) -> Optional[Int]:
    var value = 0
    var shift = 0
    while True:
        if pos < 0 or pos >= len(data):
            return None
        var byte = Int(data[pos])
        pos += 1
        if shift == 28 and byte > 0x0F:
            return None
        value |= (byte & 0x7F) << shift
        if byte & 0x80 == 0:
            return value
        shift += 7


@fieldwise_init
struct Entry(Copyable, ImplicitlyCopyable):
    """A decoded entry: `shared` prefix length and the suffix bytes' range `[lo, hi)` in the data."""

    var shared: Int
    var lo: Int
    var hi: Int


def decode_entry(data: List[UInt8], mut pos: Int) -> Optional[Entry]:
    var shared = decode_varint(data, pos)
    if not shared:
        return None
    var suffix_len = decode_varint(data, pos)
    if not suffix_len:
        return None
    var end = pos + suffix_len.value()
    if end > len(data):
        return None
    var entry = Entry(shared.value(), pos, end)
    pos = end
    return entry


def _valid_utf8(bs: List[UInt8]) -> Bool:
    var i = 0
    var n = len(bs)
    while i < n:
        var b = Int(bs[i])
        if b < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if b >= 0xC2 and b <= 0xDF:
            need = 1
        elif b >= 0xE0 and b <= 0xEF:
            need = 2
            if b == 0xE0:
                lo = 0xA0
            if b == 0xED:
                hi = 0x9F
        elif b >= 0xF0 and b <= 0xF4:
            need = 3
            if b == 0xF0:
                lo = 0x90
            if b == 0xF4:
                hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        var first = Int(bs[i + 1])
        if first < lo or first > hi:
            return False
        for k in range(2, need + 1):
            var c = Int(bs[i + k])
            if c < 0x80 or c > 0xBF:
                return False
        i += need + 1
    return True


struct PackedKeys(Copyable):
    var checkpoints: List[Int]
    var data: List[UInt8]
    var count: Int

    def __init__(out self, var checkpoints: List[Int], var data: List[UInt8], count: Int):
        self.checkpoints = checkpoints^
        self.data = data^
        self.count = count

    @staticmethod
    def new(var checkpoints: List[Int], var data: List[UInt8], count: Int) -> PackedKeys:
        return PackedKeys(checkpoints^, data^, count)

    def len(self) -> Int:
        return self.count

    def is_empty(self) -> Bool:
        return self.count == 0

    def find(self, name: String) -> Optional[Int]:
        var total = self.count
        var block_count = (total + BLOCK_SIZE - 1) // BLOCK_SIZE
        if len(self.checkpoints) < block_count:
            block_count = len(self.checkpoints)
        if block_count == 0:
            return None
        var target = _bytes_of(name)
        var lo = 0
        var hi = block_count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var pos = self.checkpoints[mid]
            var e = decode_entry(self.data, pos)
            if not e:
                return None
            var ent = e.value()
            if ent.shared != 0:
                return None
            var c = compare_bytes(_range_bytes(self.data, ent.lo, ent.hi), target)
            if c < 0:
                lo = mid + 1
            elif c > 0:
                hi = mid
            else:
                return mid * BLOCK_SIZE
        if lo == 0:
            return None
        var block = lo - 1
        var base = block * BLOCK_SIZE
        var block_len = total - base
        if block_len > BLOCK_SIZE:
            block_len = BLOCK_SIZE
        var pos = self.checkpoints[block]
        var e0 = decode_entry(self.data, pos)
        if not e0:
            return None
        var head = e0.value()
        if head.shared != 0:
            return None
        var prev_len = head.hi - head.lo
        var lcp = common_prefix_len(self.data, head.lo, head.hi, target, 0, len(target))
        for offset in range(1, block_len):
            var ee = decode_entry(self.data, pos)
            if not ee:
                return None
            var ent = ee.value()
            var shared = ent.shared
            if shared > prev_len:
                return None
            prev_len = shared + (ent.hi - ent.lo)
            if shared > lcp:
                continue
            if shared > len(target):
                return None
            var extra = common_prefix_len(self.data, ent.lo, ent.hi, target, shared, len(target))
            var next_lcp = shared + extra
            var sb = -1
            if ent.lo + extra < ent.hi:
                sb = Int(self.data[ent.lo + extra])
            var tb = -1
            if shared + extra < len(target):
                tb = Int(target[shared + extra])
            if sb == tb:
                return base + offset
            elif sb < tb:
                lcp = next_lcp
            else:
                return None
        return None

    def decode_keys(self) -> List[String]:
        """Each key in sorted order, stopping at the first invalid entry."""
        var out = List[String]()
        var total = self.count
        if total == 0:
            return out^
        var buf = List[UInt8]()
        var idx = 0
        for offset in self.checkpoints:
            if idx >= total:
                break
            var pos = offset
            var block_end = total
            if idx + BLOCK_SIZE < block_end:
                block_end = idx + BLOCK_SIZE
            var prev_len = 0
            while idx < block_end:
                var e = decode_entry(self.data, pos)
                if not e:
                    return out^
                var ent = e.value()
                if (idx % BLOCK_SIZE == 0 and ent.shared != 0) or ent.shared > prev_len:
                    return out^
                while len(buf) > ent.shared:
                    _ = buf.pop()
                for k in range(ent.lo, ent.hi):
                    buf.append(self.data[k])
                prev_len = len(buf)
                if not _valid_utf8(buf):
                    return out^
                out.append(String(unsafe_from_utf8=buf))
                idx += 1
        return out^

    def max_entries(self) -> Int:
        var half = len(self.data) // 2
        if self.count < half:
            return self.count
        return half

    def materialize(self) -> List[String]:
        if self.max_entries() == 0:
            return List[String]()
        return self.decode_keys()


union KeyTable(Copyable):
    """Runtime key storage shared between slice-backed and front-coded catalogs."""

    case Slice(List[String])
    case Packed(PackedKeys)

    def len(self) -> Int:
        match self:
            case KeyTable.Slice(keys):
                return len(keys)
            case KeyTable.Packed(packed):
                return packed.len()

    def find(self, name: String) -> Optional[Int]:
        match self:
            case KeyTable.Slice(keys):
                return find_sorted(keys, name)
            case KeyTable.Packed(packed):
                return packed.find(name)

    def as_slice(self) -> List[String]:
        match self:
            case KeyTable.Slice(keys):
                return keys.copy()
            case KeyTable.Packed(packed):
                return packed.materialize()

    def blob(self, message: Dict[String, String]) -> Tuple[String, List[UInt8]]:
        match self:
            case KeyTable.Slice(keys):
                return blob(keys, message, Dict[String, String]())
            case KeyTable.Packed(packed):
                var builder = BlobBuilder.new()
                if packed.max_entries() > 0:
                    for key in packed.decode_keys():
                        var msg = message.get(key)
                        if msg:
                            builder.push(msg.value())
                        else:
                            builder.push_missing()
                return builder.finish()


def encode_varint(mut out: List[UInt8], value: Int):
    var v = value
    while True:
        var byte = v & 0x7F
        v = v >> 7
        if v == 0:
            out.append(UInt8(byte))
            return
        out.append(UInt8(byte | 0x80))


def encode(keys: List[String]) -> Optional[Tuple[List[Int], List[UInt8]]]:
    """Encodes strictly byte-sorted `keys` into `(checkpoints, data)` blocks of 16 keys. None if a
    count, offset or length exceeds `u32::MAX`."""
    if len(keys) > U32_MAX:
        return None
    var checkpoints = List[Int]()
    var data = List[UInt8]()
    var prev = List[UInt8]()
    for idx in range(len(keys)):
        var bytes = _bytes_of(keys[idx])
        var shared = 0
        if idx % BLOCK_SIZE == 0:
            if len(data) > U32_MAX:
                return None
            checkpoints.append(len(data))
        else:
            shared = common_prefix_len(prev, 0, len(prev), bytes, 0, len(bytes))
        encode_varint(data, shared)
        encode_varint(data, len(bytes) - shared)
        for k in range(shared, len(bytes)):
            data.append(bytes[k])
        prev = bytes^
    if len(data) > U32_MAX:
        return None
    return (checkpoints^, data^)
