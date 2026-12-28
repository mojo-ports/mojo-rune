# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/catalog/spans.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Contiguous message text blobs and self-identifying span tables.

Each locale's present messages are concatenated into one UTF-8 `text` blob, paired with a
byte-oriented `spans` table in one of three little-endian encodings:

- Checkpointed u16 lengths (magic 0xFFFFFFFD): `[magic, count, checkpoints[ceil(N/32)], lens[N]]`,
  lens 0xFFFF marks an absent key.
- Monotonic u32 offsets (magic 0xFFFFFFFE): `[magic, count, offsets[N+1]]`, bit 31 marks an absent
  key, entry N is the terminal end offset.
- Legacy (start, len) u32 pairs: N pairs, start 0xFFFFFFFF marks an absent key.

Port notes: the Rust `runtime` feature gate is always on. `Messages` keeps no isolated-table cache:
`get_isolated` wraps the message on each call (same output). Rust closures in `blob` are `Dict`
lookups. `publish_with` is folded into `publish_owned`.
"""

comptime PACKED_U16_MAGIC = 0xFFFFFFFD
comptime PACKED_U32_MAGIC = 0xFFFFFFFE
comptime MISSING_U32 = 0xFFFFFFFF
comptime MISSING_U16 = 0xFFFF
comptime U32_MISSING_BIT = 0x80000000
comptime U32_OFFSET_MASK = 0x7FFFFFFF
comptime SPAN_BLOCK_KEYS = 32
comptime PACKED_HEADER_BYTES = 8
comptime MISSING_LEN = -1
comptime LRI = "\u2066"
comptime PDI = "\u2069"


def packed_u16_len(count: Int) -> Tuple[Int, Int]:
    """Returns (lens_offset, total_bytes) for a packed u16 table of `count` keys."""
    var blocks = (count + SPAN_BLOCK_KEYS - 1) // SPAN_BLOCK_KEYS
    var lens_offset = PACKED_HEADER_BYTES + blocks * 4
    return (lens_offset, lens_offset + count * 2)


def packed_u32_len(count: Int) -> Int:
    """Returns total_bytes for a packed u32 offset table of `count` keys."""
    return PACKED_HEADER_BYTES + (count + 1) * 4


def read_u32_le(bytes: List[UInt8], offset: Int) -> Optional[Int]:
    if offset < 0 or offset + 4 > len(bytes):
        return None
    return (
        Int(bytes[offset])
        | (Int(bytes[offset + 1]) << 8)
        | (Int(bytes[offset + 2]) << 16)
        | (Int(bytes[offset + 3]) << 24)
    )


def read_u16_le(bytes: List[UInt8], offset: Int) -> Optional[Int]:
    if offset < 0 or offset + 2 > len(bytes):
        return None
    return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)


def push_u32_le(mut out: List[UInt8], value: Int):
    for shift in range(4):
        out.append(UInt8((value >> (8 * shift)) & 0xFF))


def push_u16_le(mut out: List[UInt8], value: Int):
    out.append(UInt8(value & 0xFF))
    out.append(UInt8((value >> 8) & 0xFF))


def is_char_boundary(text: String, i: Int) -> Bool:
    var n = text.byte_length()
    if i == 0 or i == n:
        return True
    if i < 0 or i > n:
        return False
    return (Int(text.as_bytes()[i]) & 0xC0) != 0x80


def text_range(text: String, start: Int, end: Int) -> Optional[String]:
    """`str::get(start..end)`: None when out of range or off a UTF-8 boundary."""
    if start < 0 or end < start or end > text.byte_length():
        return None
    if not is_char_boundary(text, start) or not is_char_boundary(text, end):
        return None
    return String(text[byte=start:end])


def sub_bytes(bytes: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(bytes[i])
    return out^


union SpanFormat(Copyable):
    """`PackedU16(count, lens_offset)`, `PackedU32(count)`, or `Legacy()`."""

    case PackedU16(Int, Int)
    case PackedU32(Int)
    case Legacy()


def parse_header(spans: List[UInt8]) -> Optional[SpanFormat]:
    """Inspects the leading word and checks the exact length for packed encodings.

    None when a packed magic has a truncated header, zero key count, or a length that does not
    match the header's key count.
    """
    if len(spans) < 4:
        return SpanFormat.Legacy()
    var magic = read_u32_le(spans, 0).value()
    if magic == PACKED_U16_MAGIC:
        var count_opt = read_u32_le(spans, 4)
        if not count_opt:
            return None
        var count = count_opt.value()
        if count == 0:
            return None
        var layout = packed_u16_len(count)
        if len(spans) != layout[1]:
            return None
        return SpanFormat.PackedU16(count, layout[0])
    if magic == PACKED_U32_MAGIC:
        var count_opt = read_u32_le(spans, 4)
        if not count_opt:
            return None
        var count = count_opt.value()
        if count == 0:
            return None
        if len(spans) != packed_u32_len(count):
            return None
        return SpanFormat.PackedU32(count)
    return SpanFormat.Legacy()


def span_count(spans: List[UInt8]) -> Int:
    var fmt = parse_header(spans)
    if not fmt:
        return 0
    match fmt.value():
        case SpanFormat.PackedU16(count, _):
            return count
        case SpanFormat.PackedU32(count):
            return count
        case SpanFormat.Legacy():
            return len(spans) // 8
    return 0


@fieldwise_init
struct Blob(Copyable, Movable):
    """One locale's `(text, spans)` pair."""

    var text: String
    var spans: List[UInt8]


def slice_in(raw: Blob, key: Int) -> Optional[String]:
    """The message for key index `key` in `raw`, or None when absent."""
    if key < 0:
        return None
    var fmt = parse_header(raw.spans)
    if not fmt:
        return None
    match fmt.value():
        case SpanFormat.PackedU16(count, lens_offset):
            if key >= count:
                return None
            var key_off = lens_offset + key * 2
            var length_opt = read_u16_le(raw.spans, key_off)
            if not length_opt:
                return None
            var length = length_opt.value()
            if length == MISSING_U16:
                return None
            var block = key // SPAN_BLOCK_KEYS
            var block_start = block * SPAN_BLOCK_KEYS
            var cp_off = PACKED_HEADER_BYTES + block * 4
            var start_opt = read_u32_le(raw.spans, cp_off)
            if not start_opt:
                return None
            var start = start_opt.value()
            var scan = lens_offset + block_start * 2
            var k = scan
            while k < key_off:
                var prev = read_u16_le(raw.spans, k).value()
                if prev != MISSING_U16:
                    start += prev
                k += 2
            return text_range(raw.text, start, start + length)
        case SpanFormat.PackedU32(count):
            if key >= count:
                return None
            var at = PACKED_HEADER_BYTES + key * 4
            var lo = read_u32_le(raw.spans, at)
            var hi = read_u32_le(raw.spans, at + 4)
            if not lo or not hi:
                return None
            if lo.value() & U32_MISSING_BIT != 0:
                return None
            return text_range(raw.text, lo.value(), hi.value() & U32_OFFSET_MASK)
        case SpanFormat.Legacy():
            if key >= len(raw.spans) // 8:
                return None
            var at = key * 8
            var start_opt = read_u32_le(raw.spans, at)
            if not start_opt:
                return None
            var start = start_opt.value()
            if start == MISSING_U32:
                return None
            var length_opt = read_u32_le(raw.spans, at + 4)
            if not length_opt:
                return None
            return text_range(raw.text, start, start + length_opt.value())


def isolated_in(raw: Blob, key: Int) -> Optional[String]:
    """`slice_in` wrapped in LRI/PDI so an LTR fallback renders in order inside RTL text."""
    var msg = slice_in(raw, key)
    if not msg:
        return None
    return LRI + msg.value() + PDI


@fieldwise_init
struct WebAssets(Copyable, Movable):
    var text_path: String
    var spans_path: String


@fieldwise_init
struct Messages(Copyable, Movable):
    """One locale's messages: in the program (`embedded`), loaded at run time (`loaded`), or
    fetched from hashed web asset paths (`web`)."""

    var embedded: Optional[Blob]
    var web: Optional[WebAssets]
    var loaded: Optional[Blob]

    @staticmethod
    def new(var text: String, var spans: List[UInt8]) -> Messages:
        return Messages(Optional[Blob](Blob(text^, spans^)), None, None)

    @staticmethod
    def later() -> Messages:
        """A locale whose messages come at run time: until then every lookup falls back."""
        return Messages(None, None, None)

    @staticmethod
    def later_web(var text_path: String, var spans_path: String) -> Messages:
        return Messages(None, Optional[WebAssets](WebAssets(text_path^, spans_path^)), None)

    def web_assets(self) -> Optional[WebAssets]:
        return self.web.copy()

    def present(self) -> Bool:
        """Whether the messages are here: in the program, or loaded."""
        if self.embedded:
            return True
        return Bool(self.loaded)

    def raw(self) -> Optional[Blob]:
        if self.embedded:
            return self.embedded.copy()
        if self.loaded:
            return self.loaded.copy()
        return None

    def get(self, key: Int) -> Optional[String]:
        var raw = self.raw()
        if not raw:
            return None
        return slice_in(raw.value(), key)

    def get_isolated(self, key: Int) -> Optional[String]:
        var raw = self.raw()
        if not raw:
            return None
        return isolated_in(raw.value(), key)

    def publish_owned(mut self, var text: String, var spans: List[UInt8]) -> Bool:
        """Publishes a run-time `(text, spans)` at most once. False when embedded or already loaded."""
        if self.embedded:
            return False
        if self.loaded:
            return False
        self.loaded = Optional[Blob](Blob(text^, spans^))
        return True


@fieldwise_init
struct BlobBuilder(Copyable, Movable):
    """Accumulates a contiguous `(text, spans)` blob; `finish` emits the smallest valid encoding."""

    var text: String
    var lens: List[Int]
    var max_len: Int

    @staticmethod
    def new() -> BlobBuilder:
        return BlobBuilder(String(), List[Int](), 0)

    def record(mut self, length: Int):
        if length > self.max_len:
            self.max_len = length
        self.lens.append(length)

    def push(mut self, msg: String):
        self.text += msg
        self.record(msg.byte_length())

    def push_isolated(mut self, msg: String):
        var piece = LRI + msg + PDI
        self.text += piece
        self.record(piece.byte_length())

    def push_missing(mut self):
        self.lens.append(MISSING_LEN)

    def finish(self) -> Tuple[String, List[UInt8]]:
        var count = len(self.lens)
        if count == 0:
            return (self.text.copy(), List[UInt8]())
        var legacy_bytes = count * 8
        var text_len = self.text.byte_length()
        if self.max_len < MISSING_U16 and text_len < PACKED_U16_MAGIC:
            var layout = packed_u16_len(count)
            if layout[1] < legacy_bytes:
                return (self.text.copy(), encode_packed_u16(self.lens, layout[1]))
        if text_len <= U32_OFFSET_MASK:
            var total = packed_u32_len(count)
            if total < legacy_bytes:
                return (self.text.copy(), encode_packed_u32(self.lens, total))
        return (self.text.copy(), encode_legacy(self.lens))


def encode_packed_u16(lens: List[Int], total: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.reserve(total)
    push_u32_le(out, PACKED_U16_MAGIC)
    push_u32_le(out, len(lens))
    var cursor = 0
    var i = 0
    while i < len(lens):
        push_u32_le(out, cursor)
        var stop = min(i + SPAN_BLOCK_KEYS, len(lens))
        for j in range(i, stop):
            if lens[j] != MISSING_LEN:
                cursor += lens[j]
        i += SPAN_BLOCK_KEYS
    for length in lens:
        if length == MISSING_LEN:
            push_u16_le(out, MISSING_U16)
        else:
            push_u16_le(out, length)
    return out^


def encode_packed_u32(lens: List[Int], total: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.reserve(total)
    push_u32_le(out, PACKED_U32_MAGIC)
    push_u32_le(out, len(lens))
    var cursor = 0
    for length in lens:
        if length == MISSING_LEN:
            push_u32_le(out, cursor | U32_MISSING_BIT)
        else:
            push_u32_le(out, cursor)
            cursor += length
    push_u32_le(out, cursor)
    return out^


def encode_legacy(lens: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    var cursor = 0
    for length in lens:
        if length == MISSING_LEN:
            push_u32_le(out, MISSING_U32)
            push_u32_le(out, 0)
        else:
            push_u32_le(out, cursor)
            push_u32_le(out, length)
            cursor += length
    return out^


def blob(
    keys: List[String], message: Dict[String, String], isolate: Dict[String, String]
) -> Tuple[String, List[UInt8]]:
    """The messages for `keys` concatenated with their span table. A key missing from `message`
    takes its LTR fallback from `isolate`, stored between LRI and PDI; otherwise it is absent."""
    var builder = BlobBuilder.new()
    for key in keys:
        var msg = message.get(key)
        var fallback = isolate.get(key)
        if msg:
            builder.push(msg.value())
        elif fallback:
            builder.push_isolated(fallback.value())
        else:
            builder.push_missing()
    return builder.finish()


def invalid_span(key: Int, start: Int, length: Int, text_len: Int) -> Error:
    return Error(
        "invalid span for key "
        + String(key)
        + ": start="
        + String(start)
        + ", len="
        + String(length)
        + ", text_len="
        + String(text_len)
    )


def span_table_mismatch(nbytes: Int, keys: Int) -> Error:
    return Error(
        "the span table has " + String(nbytes) + " bytes, the catalog has " + String(keys) + " keys"
    )


def validate_packed_u16(text: String, spans: List[UInt8], count: Int, lens_offset: Int) raises:
    var cursor = 0
    var text_len = text.byte_length()
    var blocks = (lens_offset - PACKED_HEADER_BYTES) // 4
    for block in range(blocks):
        var cp = read_u32_le(spans, PACKED_HEADER_BYTES + block * 4).value()
        if cp != cursor:
            raise Error(
                "invalid span checkpoint for block "
                + String(block)
                + ": got "
                + String(cp)
                + ", expected "
                + String(cursor)
            )
        var first_key = block * SPAN_BLOCK_KEYS
        var end_key = min(count, first_key + SPAN_BLOCK_KEYS)
        for key in range(first_key, end_key):
            var raw_len = read_u16_le(spans, lens_offset + key * 2).value()
            if raw_len == MISSING_U16:
                continue
            var end = cursor + raw_len
            if end > text_len or not is_char_boundary(text, cursor) or not is_char_boundary(text, end):
                raise invalid_span(key, cursor, raw_len, text_len)
            cursor = end


def validate_packed_u32(text: String, spans: List[UInt8], count: Int) raises:
    var text_len = text.byte_length()
    var cur = read_u32_le(spans, PACKED_HEADER_BYTES).value()
    for key in range(count):
        var nxt = read_u32_le(spans, PACKED_HEADER_BYTES + (key + 1) * 4).value()
        var missing = cur & U32_MISSING_BIT != 0
        var start = cur & U32_OFFSET_MASK
        var end = nxt & U32_OFFSET_MASK
        if (
            end < start
            or (missing and start != end)
            or end > text_len
            or not is_char_boundary(text, start)
            or not is_char_boundary(text, end)
        ):
            raise invalid_span(key, start, max(end - start, 0), text_len)
        cur = nxt
    if cur & U32_MISSING_BIT != 0:
        raise invalid_span(count, cur, 0, text_len)
    if cur > text_len or not is_char_boundary(text, cur):
        raise invalid_span(count, cur, 0, text_len)


def validate_legacy(text: String, spans: List[UInt8], key_count: Int) raises:
    var text_len = text.byte_length()
    if len(spans) != key_count * 8:
        raise span_table_mismatch(len(spans), key_count)
    for idx in range(key_count):
        var start = read_u32_le(spans, idx * 8).value()
        if start == MISSING_U32:
            continue
        var length = read_u32_le(spans, idx * 8 + 4).value()
        var end = start + length
        if end > text_len or not is_char_boundary(text, start) or not is_char_boundary(text, end):
            raise invalid_span(idx, start, length, text_len)


def validate_spans(text: String, spans: List[UInt8], key_count: Int) raises:
    """Checks every span entry against `text` and `key_count` before a blob is published."""
    var text_len = text.byte_length()
    if text_len >= PACKED_U16_MAGIC:
        raise Error("text blob has " + String(text_len) + " bytes, maximum is " + String(PACKED_U16_MAGIC - 1))
    var fmt = parse_header(spans)
    if not fmt:
        raise span_table_mismatch(len(spans), key_count)
    match fmt.value():
        case SpanFormat.PackedU16(count, lens_offset):
            if count != key_count:
                raise span_table_mismatch(len(spans), key_count)
            validate_packed_u16(text, spans, count, lens_offset)
        case SpanFormat.PackedU32(count):
            if count != key_count:
                raise span_table_mismatch(len(spans), key_count)
            validate_packed_u32(text, spans, count)
        case SpanFormat.Legacy():
            validate_legacy(text, spans, key_count)
