# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp4/boxes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ISO BMFF box framing, bounds-checked big-endian readers, `stsd`/`esds`, `elst` and `iTunSMPB`.

Ranges are absolute `[lo, hi)` offsets into the input byte list; no payload is copied.
Errors are raised as `Error(<Rust Debug text of Mp4Error>)`, for example `Error("UnexpectedEof")`.

Deviations from upstream `mp4/boxes.rs`:
- u64 and i64 fields are read into the signed `Int`. A value >= 2^63 becomes negative; the callers
  treat negative offsets and sizes as out of range, which gives the same error class as Rust in the
  checked cases. `u64` sums that would overflow `u64` but not `i64` are not detected.
- `iTunSMPB` text is parsed as ASCII. Non-ASCII bytes make the tag invalid (Rust accepts Unicode
  whitespace as separators; this does not occur in practice).
"""

from std.memory import bitcast

comptime MAX_BOX_DEPTH: Int = 16
comptime MAX_TABLE_ENTRIES: Int = 1_048_576
comptime MAX_SAMPLES: Int = 4_194_304


def fcc(s: StaticString) -> Int:
    """Four-character code as a big-endian Int."""
    var b = s.as_bytes()
    return (Int(b[0]) << 24) | (Int(b[1]) << 16) | (Int(b[2]) << 8) | Int(b[3])


def rd_u8(d: List[UInt8], off: Int, hi: Int) raises -> Int:
    if off < 0 or off + 1 > hi:
        raise Error("UnexpectedEof")
    return Int(d[off])


def rd_u16(d: List[UInt8], off: Int, hi: Int) raises -> Int:
    if off < 0 or off + 2 > hi:
        raise Error("UnexpectedEof")
    return (Int(d[off]) << 8) | Int(d[off + 1])


def rd_i16(d: List[UInt8], off: Int, hi: Int) raises -> Int:
    var v = rd_u16(d, off, hi)
    if v >= 0x8000:
        v -= 0x10000
    return v


def rd_u32(d: List[UInt8], off: Int, hi: Int) raises -> Int:
    if off < 0 or off + 4 > hi:
        raise Error("UnexpectedEof")
    return (
        (Int(d[off]) << 24)
        | (Int(d[off + 1]) << 16)
        | (Int(d[off + 2]) << 8)
        | Int(d[off + 3])
    )


def rd_i32(d: List[UInt8], off: Int, hi: Int) raises -> Int:
    var v = rd_u32(d, off, hi)
    if v >= 0x8000_0000:
        v -= 0x1_0000_0000
    return v


def rd_u64_bits(d: List[UInt8], off: Int, hi: Int) raises -> UInt64:
    if off < 0 or off + 8 > hi:
        raise Error("UnexpectedEof")
    var v = UInt64(0)
    for i in range(8):
        v = (v << 8) | UInt64(d[off + i])
    return v


def rd_u64(d: List[UInt8], off: Int, hi: Int) raises -> Int:
    """Reads a big-endian u64 as a wrapping `Int` (see module deviations)."""
    return Int(bitcast[DType.int64](rd_u64_bits(d, off, hi)))


@fieldwise_init
struct Mp4Box(Copyable, ImplicitlyCopyable):
    """One box: `kind` is the fourcc, `lo`/`hi` bound the payload (after the header)."""

    var kind: Int
    var lo: Int
    var hi: Int


def read_box(d: List[UInt8], pos: Int, hi: Int) raises -> Tuple[Mp4Box, Int]:
    """Reads the box at `pos` within `[pos, hi)`. Returns the box and the next position."""
    var rem = hi - pos
    if rem < 8:
        raise Error("UnexpectedEof")
    var raw_size = rd_u32(d, pos, hi)
    var kind = rd_u32(d, pos + 4, hi)
    var size: Int
    var hdr: Int
    if raw_size == 0:
        size = rem
        hdr = 8
    elif raw_size == 1:
        if rem < 16:
            raise Error("UnexpectedEof")
        size = rd_u64(d, pos + 8, hi)
        hdr = 16
    else:
        size = raw_size
        hdr = 8
    if kind == fcc("uuid"):
        hdr += 16
    # Sizes >= 2^63 are negative here; Rust sees them as larger than `rem` (UnexpectedEof).
    if size < 0:
        raise Error("UnexpectedEof")
    if size < hdr:
        raise Error("InvalidBox")
    if size > rem:
        raise Error("UnexpectedEof")
    return (Mp4Box(kind, pos + hdr, pos + size), pos + size)


def next_box(d: List[UInt8], mut pos: Int, hi: Int) raises -> Optional[Mp4Box]:
    """`BoxIter::next_box`: `None` at the end of `[pos, hi)`; advances `pos` on success."""
    if pos == hi:
        return None
    var r = read_box(d, pos, hi)
    pos = r[1]
    return r[0]


def enter_depth(depth: Int) raises -> Int:
    var nxt = depth + 1
    if nxt > MAX_BOX_DEPTH:
        raise Error("NestingTooDeep")
    return nxt


def is_plain_container(kind: Int) -> Bool:
    return (
        kind == fcc("moov")
        or kind == fcc("trak")
        or kind == fcc("edts")
        or kind == fcc("mdia")
        or kind == fcc("minf")
        or kind == fcc("stbl")
        or kind == fcc("dinf")
        or kind == fcc("udta")
        or kind == fcc("wave")
        or kind == fcc("mvex")
        or kind == fcc("moof")
        or kind == fcc("traf")
    )


def check_container_depth(d: List[UInt8], lo: Int, hi: Int, depth: Int) raises:
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        if is_plain_container(item.kind):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))
        elif item.kind == fcc("meta"):
            var child = enter_depth(depth)
            var body = require_full_box_v0(d, item.lo, item.hi)
            check_container_depth(d, body, item.hi, child)


def find_box(d: List[UInt8], lo: Int, hi: Int, target: Int) raises -> Optional[Mp4Box]:
    """First box with fourcc `target` among the children of `[lo, hi)`."""
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            return None
        var item = nb.value()
        if item.kind == target:
            return item^


def read_full_box(d: List[UInt8], lo: Int, hi: Int) raises -> Tuple[Int, Int]:
    """Returns (version, body_lo). The body starts after the 4-byte FullBox header."""
    if hi - lo < 4:
        raise Error("UnexpectedEof")
    return (Int(d[lo]), lo + 4)


def require_full_box_v0(d: List[UInt8], lo: Int, hi: Int) raises -> Int:
    """Requires version 0 and returns the body start."""
    var r = read_full_box(d, lo, hi)
    if r[0] != 0:
        raise Error("Unsupported")
    return r[1]


def require_full_box_v0_flags0(d: List[UInt8], lo: Int, hi: Int) raises -> Int:
    var body = require_full_box_v0(d, lo, hi)
    if Int(d[lo + 1]) != 0 or Int(d[lo + 2]) != 0 or Int(d[lo + 3]) != 0:
        raise Error("InvalidBox")
    return body


def checked_advance(pos: Int, delta: Int, limit: Int) raises -> Int:
    var end = pos + delta
    if delta < 0 or end > limit or end < pos:
        raise Error("UnexpectedEof")
    return end


def parse_timescale_duration(d: List[UInt8], lo: Int, hi: Int) raises -> Tuple[Int, Int]:
    """`mvhd`/`mdhd` (version 0 or 1) -> (timescale, duration)."""
    var r = read_full_box(d, lo, hi)
    if r[0] == 0:
        var timescale = rd_u32(d, lo + 12, hi)
        var duration = rd_u32(d, lo + 16, hi)
        return (timescale, duration)
    if r[0] == 1:
        var timescale = rd_u32(d, lo + 20, hi)
        var duration = rd_u64(d, lo + 24, hi)
        return (timescale, duration)
    raise Error("Unsupported")


@fieldwise_init
struct ParsedStsd(Copyable, ImplicitlyCopyable):
    var codec_kind: Int  # 0 Aac, 1 Opus, 2 Flac, 3 Alac, 4 Other
    var codec_lo: Int  # payload range of the codec configuration (asc, dops, dfla, magic)
    var codec_hi: Int
    var codec_other: Int  # fourcc when codec_kind == 4
    var sample_rate: Int
    var channels: Int
    var sample_size: Int


comptime CODEC_AAC: Int = 0
comptime CODEC_OPUS: Int = 1
comptime CODEC_FLAC: Int = 2
comptime CODEC_ALAC: Int = 3
comptime CODEC_OTHER: Int = 4


def parse_stsd(
    d: List[UInt8], lo: Int, hi: Int, entry_index: Int, media_timescale: Int, depth: Int
) raises -> ParsedStsd:
    var r = read_full_box(d, lo, hi)
    var stsd_version = r[0]
    var body = r[1]
    if stsd_version > 1:
        raise Error("Unsupported")
    var entry_count = rd_u32(d, body, hi)
    if entry_count == 0:
        raise Error("MissingBox")
    if entry_index == 0 or entry_index > entry_count:
        raise Error("InvalidBox")
    var entries = body + 4
    var pos = entries
    var seen = 0
    var found = False
    var selected = Mp4Box(0, 0, 0)
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        seen += 1
        if seen == entry_index and not found:
            selected = nb.value()
            found = True
    if seen < entry_count:
        raise Error("UnexpectedEof")
    if not found:
        raise Error("UnexpectedEof")
    return parse_audio_sample_entry(d, selected, stsd_version, media_timescale, enter_depth(depth))


def parse_audio_sample_entry(
    d: List[UInt8], entry: Mp4Box, stsd_version: Int, media_timescale: Int, depth: Int
) raises -> ParsedStsd:
    var p = entry.lo
    var phi = entry.hi
    if phi - p < 28:
        raise Error("UnexpectedEof")
    var entry_version = rd_u16(d, p + 8, phi)
    var channels_v0 = rd_u16(d, p + 16, phi)
    var sample_size_v0 = rd_u16(d, p + 18, phi)
    var sr_v0 = rd_u32(d, p + 24, phi) >> 16
    var is_iso_v1 = stsd_version == 1 and entry_version == 1

    var children: Int
    var stsd_sr: Int
    var channels: Int
    var sample_size: Int
    if entry_version == 0 or (stsd_version == 1 and entry_version == 1):
        children = p + 28
        stsd_sr = sr_v0
        channels = channels_v0
        sample_size = sample_size_v0
    elif stsd_version == 0 and entry_version == 1:
        children = p + 44
        if children > phi:
            raise Error("UnexpectedEof")
        stsd_sr = sr_v0
        channels = channels_v0
        sample_size = sample_size_v0
    elif entry_version == 2:
        var sz = rd_u32(d, p + 28, phi)
        if sz < 72:
            raise Error("InvalidBox")
        var kids = p + sz - 8
        if sz - 8 > phi - p or kids > phi:
            raise Error("UnexpectedEof")
        children = kids
        var sr_f = bitcast[DType.float64](rd_u64_bits(d, p + 32, phi))
        if sr_f >= 1.0 and sr_f <= 4294967295.0:
            stsd_sr = Int(sr_f + 0.5)
        else:
            stsd_sr = 0
        var ch = rd_u32(d, p + 40, phi)
        if ch > 65535:
            raise Error("InvalidBox")
        channels = ch
        var bits = rd_u32(d, p + 48, phi)
        if bits > 65535:
            raise Error("InvalidBox")
        if bits > 0:
            sample_size = bits
        else:
            sample_size = sample_size_v0
    else:
        raise Error("Unsupported")

    check_container_depth(d, children, phi, depth)
    if is_iso_v1:
        var srat = find_box(d, children, phi, fcc("srat"))
        if srat:
            var s = srat.value()
            var rate = rd_u32(d, require_full_box_v0_flags0(d, s.lo, s.hi), s.hi)
            if rate == 0:
                raise Error("InvalidBox")
            stsd_sr = rate

    var codec_kind = CODEC_OTHER
    var codec_lo = 0
    var codec_hi = 0
    var codec_other = entry.kind
    if entry.kind == fcc("mp4a"):
        var esds = find_codec_box(d, children, phi, fcc("esds"), depth)
        if not esds:
            raise Error("MissingBox")
        var e = esds.value()
        var cfg = parse_esds_codec(d, e.lo, e.hi)
        codec_kind = cfg[0]
        codec_lo = cfg[1]
        codec_hi = cfg[2]
        codec_other = cfg[3]
    elif entry.kind == fcc("Opus"):
        var dops = find_box(d, children, phi, fcc("dOps"))
        if not dops:
            raise Error("MissingBox")
        var o = dops.value()
        var dlen = o.hi - o.lo
        if dlen < 11:
            raise Error("InvalidBox")
        var version = Int(d[o.lo])
        if version != 0:
            raise Error("Unsupported")
        var ch_count = Int(d[o.lo + 1])
        var family = Int(d[o.lo + 10])
        if ch_count == 0 or (family == 0 and ch_count > 2) or (family != 0 and dlen < 13 + ch_count):
            raise Error("InvalidBox")
        if channels == 0:
            channels = ch_count
        codec_kind = CODEC_OPUS
        codec_lo = o.lo
        codec_hi = o.hi
    elif entry.kind == fcc("fLaC"):
        var raw = find_box(d, children, phi, fcc("dfLa"))
        if not raw:
            raise Error("MissingBox")
        var rw = raw.value()
        var body = require_full_box_v0_flags0(d, rw.lo, rw.hi)
        var dfla_len = rw.hi - body
        if dfla_len < 38 or (Int(d[body]) & 0x7F) != 0:
            raise Error("InvalidBox")
        var blen = (Int(d[body + 1]) << 16) | (Int(d[body + 2]) << 8) | Int(d[body + 3])
        if blen != 34:
            raise Error("InvalidBox")
        codec_kind = CODEC_FLAC
        codec_lo = body
        codec_hi = rw.hi
    elif entry.kind == fcc("alac"):
        var raw2 = find_codec_box(d, children, phi, fcc("alac"), depth)
        if not raw2:
            raise Error("MissingBox")
        var rw2 = raw2.value()
        var magic = require_full_box_v0(d, rw2.lo, rw2.hi)
        if rw2.hi - magic < 24:
            raise Error("InvalidBox")
        codec_kind = CODEC_ALAC
        codec_lo = magic
        codec_hi = rw2.hi

    var sample_rate: Int
    if stsd_sr != 0 or is_iso_v1:
        sample_rate = stsd_sr
    else:
        sample_rate = media_timescale
    return ParsedStsd(codec_kind, codec_lo, codec_hi, codec_other, sample_rate, channels, sample_size)


def find_codec_box(
    d: List[UInt8], lo: Int, hi: Int, target: Int, depth: Int
) raises -> Optional[Mp4Box]:
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            return None
        var item = nb.value()
        if item.kind == target:
            return item^
        if item.kind == fcc("wave"):
            var child = enter_depth(depth)
            var found = find_codec_box(d, item.lo, item.hi, target, child)
            if found:
                return found^


def read_descriptor(d: List[UInt8], pos: Int, hi: Int) raises -> Tuple[Int, Int, Int, Int]:
    """Returns (tag, body_lo, body_hi, next_pos)."""
    if pos >= hi:
        raise Error("UnexpectedEof")
    var tag = Int(d[pos])
    var p = pos + 1
    var length = 0
    var done = False
    for _ in range(4):
        if p >= hi:
            raise Error("UnexpectedEof")
        var byte = Int(d[p])
        p += 1
        length = (length << 7) | (byte & 0x7F)
        if (byte & 0x80) == 0:
            done = True
            break
    if not done:
        raise Error("InvalidBox")
    var end = checked_advance(p, length, hi)
    return (tag, p, end, end)


def parse_esds_codec(d: List[UInt8], lo: Int, hi: Int) raises -> Tuple[Int, Int, Int, Int]:
    """Returns (codec_kind, lo, hi, other_fourcc) for the `esds` payload."""
    var desc = require_full_box_v0(d, lo, hi)
    var pos = desc
    while pos < hi:
        var t = read_descriptor(d, pos, hi)
        pos = t[3]
        var found = (-1, 0, 0, 0)
        var has = False
        if t[0] == 0x03:
            var r = parse_es_descriptor(d, t[1], t[2])
            if r[0] >= 0:
                found = r
                has = True
        elif t[0] == 0x04:
            var r2 = parse_decoder_config(d, t[1], t[2])
            if r2[0] >= 0:
                found = r2
                has = True
        if has:
            return found
    raise Error("MissingBox")


def parse_es_descriptor(d: List[UInt8], lo: Int, hi: Int) raises -> Tuple[Int, Int, Int, Int]:
    """Returns codec tuple (kind < 0 when no decoder config was found)."""
    if hi - lo < 3:
        raise Error("UnexpectedEof")
    var flags = Int(d[lo + 2])
    var pos = lo + 3
    if (flags & 0x80) != 0:
        pos = checked_advance(pos, 2, hi)
    if (flags & 0x40) != 0:
        if pos >= hi:
            raise Error("UnexpectedEof")
        var url_len = Int(d[pos])
        pos = checked_advance(pos + 1, url_len, hi)
    if (flags & 0x20) != 0:
        pos = checked_advance(pos, 2, hi)
    while pos < hi:
        var t = read_descriptor(d, pos, hi)
        pos = t[3]
        if t[0] == 0x04:
            var r = parse_decoder_config(d, t[1], t[2])
            if r[0] >= 0:
                return r
    return (-1, 0, 0, 0)


def parse_decoder_config(d: List[UInt8], lo: Int, hi: Int) raises -> Tuple[Int, Int, Int, Int]:
    """Returns the codec tuple (kind, lo, hi, other) or kind -1 when there is no AAC config."""
    if hi - lo < 13:
        raise Error("UnexpectedEof")
    if (Int(d[lo + 1]) >> 2) != 0x05:
        raise Error("InvalidBox")
    var oti = Int(d[lo])
    if not (oti == 0x40 or oti == 0x66 or oti == 0x67 or oti == 0x68):
        return (CODEC_OTHER, 0, 0, fcc("mp4a"))
    var pos = lo + 13
    while pos < hi:
        var t = read_descriptor(d, pos, hi)
        pos = t[3]
        if t[0] == 0x05:
            if t[2] == t[1]:
                raise Error("InvalidBox")
            return (CODEC_AAC, t[1], t[2], 0)
    return (-1, 0, 0, 0)


def parse_elst(d: List[UInt8], lo: Int, hi: Int) raises -> Optional[Tuple[Int, Int]]:
    """The single normal-rate non-empty edit entry as (media_time, segment_duration)."""
    var r = read_full_box(d, lo, hi)
    var version = r[0]
    var body = r[1]
    var entry_size: Int
    if version == 0:
        entry_size = 12
    elif version == 1:
        entry_size = 20
    else:
        raise Error("Unsupported")
    var count = rd_u32(d, body, hi)
    if count > MAX_TABLE_ENTRIES:
        raise Error("LimitExceeded")
    var entries = body + 4
    var needed = count * entry_size
    if needed > hi - entries:
        raise Error("UnexpectedEof")

    var has_found = False
    var f_media = 0
    var f_seg = 0
    for i in range(count):
        var c = entries + i * entry_size
        var seg_dur: Int
        var media_time: Int
        var rate_int: Int
        if version == 0:
            seg_dur = rd_u32(d, c, hi)
            media_time = rd_i32(d, c + 4, hi)
            rate_int = rd_i16(d, c + 8, hi)
        else:
            seg_dur = rd_u64(d, c, hi)
            media_time = rd_u64(d, c + 8, hi)
            rate_int = rd_i16(d, c + 16, hi)
        if media_time < 0:
            continue
        if rate_int != 1 or has_found:
            return None
        has_found = True
        f_media = media_time
        f_seg = seg_dur
    if has_found:
        return Optional[Tuple[Int, Int]]((f_media, f_seg))
    return None


@fieldwise_init
struct ItunSmpb(Copyable, ImplicitlyCopyable):
    """Parsed `iTunSMPB` values; `total_set` is false when the sample count was zero."""

    var delay: Int
    var padding: Int
    var total: Int
    var total_set: Bool


def find_itunsmpb_in_udta(d: List[UInt8], lo: Int, hi: Int, depth: Int) raises -> Optional[ItunSmpb]:
    var found = Optional[ItunSmpb]()
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        if item.kind == fcc("meta"):
            var child = enter_depth(depth)
            var body = require_full_box_v0(d, item.lo, item.hi)
            var parsed = find_itunsmpb_in_meta(d, body, item.hi, child)
            if not found and parsed.__bool__():
                found = parsed
        elif is_plain_container(item.kind):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))
    return found


def find_itunsmpb_in_meta(d: List[UInt8], lo: Int, hi: Int, depth: Int) raises -> Optional[ItunSmpb]:
    var found = Optional[ItunSmpb]()
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        if item.kind == fcc("ilst"):
            var child = enter_depth(depth)
            var parsed = find_itunsmpb_in_ilst(d, item.lo, item.hi, child)
            if not found and parsed.__bool__():
                found = parsed
        elif is_plain_container(item.kind):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))
        elif item.kind == fcc("meta"):
            var child2 = enter_depth(depth)
            var body = require_full_box_v0(d, item.lo, item.hi)
            check_container_depth(d, body, item.hi, child2)
    return found


def find_itunsmpb_in_ilst(d: List[UInt8], lo: Int, hi: Int, depth: Int) raises -> Optional[ItunSmpb]:
    var found = Optional[ItunSmpb]()
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        if item.kind != fcc("----"):
            continue
        var item_depth = enter_depth(depth)
        var parsed = parse_freeform_itunsmpb(d, item.lo, item.hi, item_depth)
        if not found and parsed.__bool__():
            found = parsed
    return found


def ascii_lower(c: Int) -> Int:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def bytes_eq_ci(d: List[UInt8], lo: Int, hi: Int, s: StaticString) -> Bool:
    var b = s.as_bytes()
    if hi - lo != len(b):
        return False
    for i in range(len(b)):
        if ascii_lower(Int(d[lo + i])) != ascii_lower(Int(b[i])):
            return False
    return True


def bytes_eq(d: List[UInt8], lo: Int, hi: Int, s: StaticString) -> Bool:
    var b = s.as_bytes()
    if hi - lo != len(b):
        return False
    for i in range(len(b)):
        if Int(d[lo + i]) != Int(b[i]):
            return False
    return True


def parse_freeform_itunsmpb(d: List[UInt8], lo: Int, hi: Int, depth: Int) raises -> Optional[ItunSmpb]:
    # `mean`, `name` and `data` payloads as (lo, hi); (-1, -1) when absent.
    var mean_lo = -1
    var mean_hi = -1
    var name_lo = -1
    var name_hi = -1
    var data_lo = -1
    var data_hi = -1
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var child = nb.value()
        if child.kind == fcc("mean"):
            if mean_lo < 0 and child.hi - child.lo >= 4:
                mean_lo = child.lo + 4
                mean_hi = child.hi
        elif child.kind == fcc("name"):
            if name_lo < 0 and child.hi - child.lo >= 4:
                name_lo = child.lo + 4
                name_hi = child.hi
        elif child.kind == fcc("data"):
            if data_lo < 0 and child.hi - child.lo >= 8:
                data_lo = child.lo + 8
                data_hi = child.hi
        elif is_plain_container(child.kind):
            check_container_depth(d, child.lo, child.hi, enter_depth(depth))

    # When `mean` is present, enforce the `com.apple.iTunes` namespace.
    if mean_lo >= 0 and not bytes_eq_ci(d, mean_lo, mean_hi, "com.apple.iTunes"):
        return None
    if name_lo < 0:
        return None
    if not bytes_eq_ci(d, name_lo, name_hi, "iTunSMPB"):
        return None
    if data_lo < 0:
        return None
    return parse_itunsmpb_str(d, data_lo, data_hi)


def is_ws(c: Int) -> Bool:
    return c == 32 or (c >= 9 and c <= 13)


def parse_hex_u64(d: List[UInt8], lo: Int, hi: Int) -> Optional[Int]:
    """`u64::from_str_radix(_, 16)`: an optional leading '+', then 1..16 hex digits."""
    var p = lo
    if p < hi and Int(d[p]) == 43:
        p += 1
    if p >= hi:
        return None
    var v = UInt64(0)
    for i in range(p, hi):
        var c = Int(d[i])
        var nib: Int
        if c >= 48 and c <= 57:
            nib = c - 48
        elif c >= 97 and c <= 102:
            nib = c - 87
        elif c >= 65 and c <= 70:
            nib = c - 55
        else:
            return None
        if (v >> 60) != 0:
            return None
        v = (v << 4) | UInt64(nib)
    return Optional[Int](Int(bitcast[DType.int64](v)))


def parse_itunsmpb_str(d: List[UInt8], lo: Int, hi: Int) -> Optional[ItunSmpb]:
    """Splits on ASCII whitespace; fields: reserved, delay, padding, num_samples (all hex)."""
    var fields = List[Int]()
    var field_ends = List[Int]()
    var p = lo
    while p < hi:
        while p < hi and is_ws(Int(d[p])):
            p += 1
        if p >= hi:
            break
        var start = p
        while p < hi and not is_ws(Int(d[p])):
            p += 1
        fields.append(start)
        field_ends.append(p)
    if len(fields) < 4:
        return None
    var vals = List[Int]()
    for i in range(4):
        var v = parse_hex_u64(d, fields[i], field_ends[i])
        if not v:
            return None
        vals.append(v.value())
    var delay = vals[1]
    var padding = vals[2]
    var num = vals[3]
    if delay == 0 and padding == 0 and num == 0:
        return None
    return Optional[ItunSmpb](ItunSmpb(delay, padding, num, num > 0))
