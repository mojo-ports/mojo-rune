# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp4/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ISO BMFF / M4A audio demuxer: selects the first `soun` track in `moov`, extracts the codec
configuration from `stsd`, parses `iTunSMPB` and `edts/elst` trim metadata, and yields sample
packets as byte ranges of the input (`Mp4AudioReader.next_sample`).

Errors are raised as `Error(<Rust Debug text of Mp4Error>)`. The reader takes the input bytes as an
argument to `next_sample` instead of storing a borrow.

Deviations from upstream `mp4/mod.rs`:
- `Mp4Codec` and `Mp4Trim` payloads are copies of the codec configuration bytes, not borrows.
- `Mp4Codec.kind` is an Int (CODEC_* in boxes.mojo) and `Mp4Codec.other` holds the fourcc for
  `Other`.
- Sample positions are absolute byte offsets `[lo, hi)`; see `Mp4Sample`.
"""

from rune_audio.mp4.boxes import (
    ItunSmpb,
    Mp4Box,
    ParsedStsd,
    check_container_depth,
    enter_depth,
    fcc,
    find_itunsmpb_in_meta,
    find_itunsmpb_in_udta,
    is_plain_container,
    next_box,
    parse_elst,
    parse_stsd,
    parse_timescale_duration,
    rd_u32,
    require_full_box_v0,
)
from rune_audio.mp4.tables import (
    SampleTables,
    parse_sample_tables_with_limit,
    read_sample_count,
    read_stsc_desc_index,
)

comptime NO_LIMIT: Int = 4611686018427387904  # 2^62, stands in for Rust's `usize::MAX` budget.


@fieldwise_init
struct Mp4Codec(Copyable):
    """`kind` is a CODEC_* value; `payload` is the ASC (AAC), dOps (Opus), dfLa body (FLAC) or
    alac magic cookie (ALAC); `other` is the sample entry fourcc for `CODEC_OTHER`."""

    var kind: Int
    var payload: List[UInt8]
    var other: Int


@fieldwise_init
struct Mp4Trim(Copyable, ImplicitlyCopyable):
    """Gapless metadata: `iTunSMPB` values (`total_set` when non-zero) and the `elst` entry."""

    var encoder_delay: Int
    var encoder_padding: Int
    var total_samples: Int
    var total_set: Bool
    var elst_set: Bool
    var elst_media_time: Int
    var elst_segment_duration: Int

    def has_itunsmpb(self) -> Bool:
        return self.encoder_delay != 0 or self.encoder_padding != 0 or self.total_set

    def is_empty(self) -> Bool:
        return not self.has_itunsmpb() and not self.elst_set


@fieldwise_init
struct Mp4AudioInfo(Copyable):
    var major_brand: Int
    var movie_timescale: Int
    var movie_duration: Int
    var media_timescale: Int
    var media_duration: Int
    var codec: Mp4Codec
    var sample_rate: Int
    var channels: Int
    var sample_size: Int
    var sample_count: Int
    var trim: Mp4Trim


@fieldwise_init
struct Mp4Sample(Copyable, ImplicitlyCopyable):
    """One packet: bytes `data[lo:hi]` of the input, `duration` in media ticks, cumulative `pts`.
    `has` is false at end of stream."""

    var has: Bool
    var lo: Int
    var hi: Int
    var duration: Int
    var pts: Int


struct Mp4AudioReader(Copyable):
    var info: Mp4AudioInfo
    var tables: SampleTables
    var active: Bool
    var sample_index: Int
    var stts_idx: Int
    var stts_remaining: Int
    var pts: Int
    var stsc_idx: Int
    var chunk_index: Int
    var sample_in_chunk: Int
    var offset_in_chunk: Int

    def __init__(out self, info: Mp4AudioInfo, var tables: SampleTables):
        self.info = info.copy()
        self.tables = tables.copy()
        self.active = False
        self.sample_index = 0
        self.stts_idx = 0
        self.stts_remaining = 0
        self.pts = 0
        self.stsc_idx = 0
        self.chunk_index = 0
        self.sample_in_chunk = 0
        self.offset_in_chunk = 0
        self.reset()

    def reset(mut self):
        """Rewinds the cursor to sample 0 (`initial_cursor`)."""
        self.sample_index = 0
        self.stts_idx = 0
        self.pts = 0
        self.stsc_idx = 0
        self.chunk_index = 0
        self.sample_in_chunk = 0
        self.offset_in_chunk = 0
        self.active = False
        if self.tables.sample_count == 0:
            return
        if len(self.tables.stts_count) == 0:
            return
        self.stts_remaining = self.tables.stts_count[0]
        self.active = True

    def sample_index_now(self) -> Int:
        if self.active:
            return self.sample_index
        return self.info.sample_count

    def next_sample(mut self, data: List[UInt8]) raises -> Mp4Sample:
        """Yields the next sample, or `Mp4Sample(has=False)` once all samples have been read.

        On an out-of-bounds offset or malformed table state the reader latches to EOF and raises."""
        if not self.active:
            return Mp4Sample(False, 0, 0, 0, 0)
        if self.chunk_index >= len(self.tables.chunk_offsets):
            self.active = False
            raise Error("InvalidBox")
        var size_opt = self.tables.size_at(self.sample_index)
        if not size_opt:
            self.active = False
            raise Error("InvalidBox")
        var size = size_opt.value()
        var chunk_base = self.tables.chunk_offsets[self.chunk_index]
        var start = chunk_base + self.offset_in_chunk
        var end = start + size
        if start < 0 or end < 0:
            self.active = False
            raise Error("UnexpectedEof")
        if end > len(data):
            self.active = False
            raise Error("UnexpectedEof")
        if self.stts_idx >= len(self.tables.stts_count):
            self.active = False
            raise Error("InvalidBox")
        if self.stsc_idx >= len(self.tables.stsc_first):
            self.active = False
            raise Error("InvalidBox")
        var duration = self.tables.stts_delta[self.stts_idx]
        var cur_sample = self.sample_index
        var cur_pts = self.pts
        var next_index = cur_sample + 1
        if next_index >= self.info.sample_count:
            self.active = False
            return Mp4Sample(True, start, end, duration, cur_pts)
        var next_pts = cur_pts + duration
        self.stts_remaining -= 1
        if self.stts_remaining <= 0:
            self.stts_idx += 1
            if self.stts_idx >= len(self.tables.stts_count):
                self.active = False
                raise Error("InvalidBox")
            self.stts_remaining = self.tables.stts_count[self.stts_idx]
        self.sample_in_chunk += 1
        if self.sample_in_chunk == self.tables.stsc_spc[self.stsc_idx]:
            self.chunk_index += 1
            self.sample_in_chunk = 0
            self.offset_in_chunk = 0
            var next_chunk_1based = self.chunk_index + 1
            if self.stsc_idx + 1 < len(self.tables.stsc_first) and self.tables.stsc_first[self.stsc_idx + 1] == next_chunk_1based:
                self.stsc_idx += 1
        else:
            self.offset_in_chunk += size
        self.sample_index = next_index
        self.pts = next_pts
        return Mp4Sample(True, start, end, duration, cur_pts)


@fieldwise_init
struct ParsedTrack(Copyable):
    var media_timescale: Int
    var media_duration: Int
    var codec: Mp4Codec
    var sample_rate: Int
    var channels: Int
    var sample_size: Int
    var sample_count: Int
    var elst_set: Bool
    var elst_media_time: Int
    var elst_segment_duration: Int
    var has_tables: Bool
    var tables: SampleTables
    var table_bytes: Int


def map_codec(d: List[UInt8], s: ParsedStsd) -> Mp4Codec:
    var payload = List[UInt8]()
    for i in range(s.codec_lo, s.codec_hi):
        payload.append(d[i])
    return Mp4Codec(s.codec_kind, payload^, s.codec_other)


def parse_mdia_stbl(
    d: List[UInt8],
    stbl_lo: Int,
    stbl_hi: Int,
    media_timescale: Int,
    depth: Int,
    max_table_bytes: Int,
    has_max: Bool,
) raises -> Tuple[ParsedStsd, Int, Bool, SampleTables, Int]:
    """`parse_stbl`: returns (stsd, sample_count, has_tables, tables, table_bytes)."""
    var stsd_raw = Optional[Mp4Box]()
    var stts_raw = Optional[Mp4Box]()
    var stsc_raw = Optional[Mp4Box]()
    var sizes_raw = Optional[Mp4Box]()
    var sizes_is_stz2 = False
    var chunks_raw = Optional[Mp4Box]()
    var chunks_is_co64 = False
    var pos = stbl_lo
    while True:
        var nb = next_box(d, pos, stbl_hi)
        if not nb:
            break
        var item = nb.value()
        var k = item.kind
        if k == fcc("stsd") and not stsd_raw:
            stsd_raw = Optional[Mp4Box](item)
        elif k == fcc("stts") and not stts_raw:
            stts_raw = Optional[Mp4Box](item)
        elif k == fcc("stsc") and not stsc_raw:
            stsc_raw = Optional[Mp4Box](item)
        elif k == fcc("stsz") and not sizes_raw:
            sizes_raw = Optional[Mp4Box](item)
            sizes_is_stz2 = False
        elif k == fcc("stz2") and not sizes_raw:
            sizes_raw = Optional[Mp4Box](item)
            sizes_is_stz2 = True
        elif k == fcc("stco") and not chunks_raw:
            chunks_raw = Optional[Mp4Box](item)
            chunks_is_co64 = False
        elif k == fcc("co64") and not chunks_raw:
            chunks_raw = Optional[Mp4Box](item)
            chunks_is_co64 = True
        elif is_plain_container(k):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))

    if not stsd_raw:
        raise Error("MissingBox")
    var stsd_b = stsd_raw.value()
    var entry_index = 1
    if stsc_raw:
        var sc = stsc_raw.value()
        var idx = read_stsc_desc_index(d, sc.lo, sc.hi)
        if idx != 0:
            entry_index = idx
    var stsd = parse_stsd(d, stsd_b.lo, stsd_b.hi, entry_index, media_timescale, enter_depth(depth))
    if not sizes_raw:
        raise Error("MissingBox")
    var sz = sizes_raw.value()

    if has_max:
        if not stts_raw or not stsc_raw or not chunks_raw:
            raise Error("MissingBox")
        var st = stts_raw.value()
        var sc2 = stsc_raw.value()
        var ch = chunks_raw.value()
        var parsed = parse_sample_tables_with_limit(
            d,
            st.lo,
            st.hi,
            sc2.lo,
            sc2.hi,
            sizes_is_stz2,
            sz.lo,
            sz.hi,
            chunks_is_co64,
            ch.lo,
            ch.hi,
            max_table_bytes,
        )
        var tables = parsed[0].copy()
        var table_bytes = parsed[1]
        var sample_count = tables.sample_count
        return (stsd, sample_count, True, tables^, table_bytes)
    var sample_count2 = read_sample_count(d, sz.lo, sz.hi, sizes_is_stz2)
    return (stsd, sample_count2, False, SampleTables(0, List[Int](), List[Int](), List[Int](), List[Int](), 0, List[Int](), List[Int]()), 0)


def parse_mdia(
    d: List[UInt8], lo: Int, hi: Int, depth: Int, max_table_bytes: Int, has_max: Bool
) raises -> Optional[ParsedTrack]:
    var mdhd = Optional[Mp4Box]()
    var hdlr = Optional[Mp4Box]()
    var minf = Optional[Mp4Box]()
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        if item.kind == fcc("mdhd") and not mdhd:
            mdhd = Optional[Mp4Box](item)
        elif item.kind == fcc("hdlr") and not hdlr:
            hdlr = Optional[Mp4Box](item)
        elif item.kind == fcc("minf") and not minf:
            minf = Optional[Mp4Box](item)
        elif is_plain_container(item.kind):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))

    if not hdlr:
        if minf:
            var mf = minf.value()
            check_container_depth(d, mf.lo, mf.hi, enter_depth(depth))
        return None
    var h = hdlr.value()
    if h.hi - h.lo < 12:
        raise Error("UnexpectedEof")
    var handler = fcc("soun")
    if rd_u32(d, h.lo + 8, h.hi) != handler:
        if minf:
            var mf2 = minf.value()
            check_container_depth(d, mf2.lo, mf2.hi, enter_depth(depth))
        return None

    if not mdhd:
        raise Error("MissingBox")
    var md = mdhd.value()
    var mt = parse_timescale_duration(d, md.lo, md.hi)
    var media_timescale = mt[0]
    var media_duration = mt[1]
    if media_timescale == 0:
        raise Error("InvalidBox")

    if not minf:
        raise Error("MissingBox")
    var mf3 = minf.value()
    var minf_depth = enter_depth(depth)
    var stbl = Optional[Mp4Box]()
    var mpos = mf3.lo
    while True:
        var nb2 = next_box(d, mpos, mf3.hi)
        if not nb2:
            break
        var item2 = nb2.value()
        if item2.kind == fcc("stbl") and not stbl:
            stbl = Optional[Mp4Box](item2)
        elif is_plain_container(item2.kind):
            check_container_depth(d, item2.lo, item2.hi, enter_depth(minf_depth))
    if not stbl:
        raise Error("MissingBox")
    var sb = stbl.value()
    var stbl_depth = enter_depth(minf_depth)
    var res = parse_mdia_stbl(d, sb.lo, sb.hi, media_timescale, stbl_depth, max_table_bytes, has_max)
    var stsd = res[0]
    var sample_count = res[1]
    var codec = map_codec(d, stsd)
    return Optional[ParsedTrack](
        ParsedTrack(
            media_timescale,
            media_duration,
            codec^,
            stsd.sample_rate,
            stsd.channels,
            stsd.sample_size,
            sample_count,
            False,
            0,
            0,
            res[2],
            res[3].copy(),
            res[4],
        )
    )


def parse_trak(
    d: List[UInt8], lo: Int, hi: Int, depth: Int, max_table_bytes: Int, has_max: Bool
) raises -> Optional[ParsedTrack]:
    var edts = Optional[Mp4Box]()
    var mdia = Optional[Mp4Box]()
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        if item.kind == fcc("edts") and not edts:
            edts = Optional[Mp4Box](item)
        elif item.kind == fcc("mdia") and not mdia:
            mdia = Optional[Mp4Box](item)
        elif is_plain_container(item.kind):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))

    if not mdia:
        if edts:
            var e0 = edts.value()
            check_container_depth(d, e0.lo, e0.hi, enter_depth(depth))
        return None
    var m = mdia.value()
    var mdia_depth = enter_depth(depth)
    var track_opt = parse_mdia(d, m.lo, m.hi, mdia_depth, max_table_bytes, has_max)
    if not track_opt:
        if edts:
            var e1 = edts.value()
            check_container_depth(d, e1.lo, e1.hi, enter_depth(depth))
        return None
    var track = track_opt.value().copy()

    if edts:
        var e2 = edts.value()
        var edts_depth = enter_depth(depth)
        var epos = e2.lo
        while True:
            var nb2 = next_box(d, epos, e2.hi)
            if not nb2:
                break
            var item2 = nb2.value()
            if item2.kind == fcc("elst") and not track.elst_set:
                var el = parse_elst(d, item2.lo, item2.hi)
                if el:
                    var v = el.value()
                    track.elst_set = True
                    track.elst_media_time = v[0]
                    track.elst_segment_duration = v[1]
            elif is_plain_container(item2.kind):
                check_container_depth(d, item2.lo, item2.hi, enter_depth(edts_depth))
    return Optional[ParsedTrack](track^)


def parse_moov(
    d: List[UInt8],
    lo: Int,
    hi: Int,
    major_brand: Int,
    top_itunsmpb: Optional[ItunSmpb],
    depth: Int,
    max_table_bytes: Int,
    has_max: Bool,
) raises -> Tuple[Mp4AudioInfo, Bool, SampleTables, Int]:
    var mvhd = Optional[Mp4Box]()
    var audio_track = Optional[ParsedTrack]()
    var itunsmpb = Optional[ItunSmpb]()
    var pos = lo
    while True:
        var nb = next_box(d, pos, hi)
        if not nb:
            break
        var item = nb.value()
        var k = item.kind
        if k == fcc("mvhd"):
            if not mvhd:
                mvhd = Optional[Mp4Box](item)
        elif k == fcc("trak"):
            var child_depth = enter_depth(depth)
            if not audio_track:
                audio_track = parse_trak(d, item.lo, item.hi, child_depth, max_table_bytes, has_max)
            else:
                check_container_depth(d, item.lo, item.hi, child_depth)
        elif k == fcc("udta"):
            var child_depth2 = enter_depth(depth)
            var parsed = find_itunsmpb_in_udta(d, item.lo, item.hi, child_depth2)
            if not itunsmpb and parsed.__bool__():
                itunsmpb = parsed
        elif k == fcc("meta"):
            var child_depth3 = enter_depth(depth)
            var body = require_full_box_v0(d, item.lo, item.hi)
            var parsed2 = find_itunsmpb_in_meta(d, body, item.hi, child_depth3)
            if not itunsmpb and parsed2.__bool__():
                itunsmpb = parsed2
        elif is_plain_container(k):
            check_container_depth(d, item.lo, item.hi, enter_depth(depth))

    if not mvhd:
        raise Error("MissingBox")
    var mv = mvhd.value()
    var mt = parse_timescale_duration(d, mv.lo, mv.hi)
    if not audio_track:
        raise Error("NoAudioTrack")
    var track = audio_track.value().copy()

    var trim = Mp4Trim(0, 0, 0, False, False, 0, 0)
    var smpb = itunsmpb if itunsmpb else top_itunsmpb
    if smpb:
        var s = smpb.value()
        trim.encoder_delay = s.delay
        trim.encoder_padding = s.padding
        trim.total_samples = s.total
        trim.total_set = s.total_set
    if track.elst_set:
        trim.elst_set = True
        trim.elst_media_time = track.elst_media_time
        trim.elst_segment_duration = track.elst_segment_duration

    var info = Mp4AudioInfo(
        major_brand,
        mt[0],
        mt[1],
        track.media_timescale,
        track.media_duration,
        track.codec.copy(),
        track.sample_rate,
        track.channels,
        track.sample_size,
        track.sample_count,
        trim,
    )
    return (info^, track.has_tables, track.tables.copy(), track.table_bytes)


def parse_container(
    d: List[UInt8], max_table_bytes: Int, has_max: Bool
) raises -> Tuple[Mp4AudioInfo, Bool, SampleTables, Int]:
    var n = len(d)
    var pos = 0
    var first_opt = next_box(d, pos, n)
    if not first_opt:
        raise Error("UnexpectedEof")
    var first = first_opt.value()
    if first.kind != fcc("ftyp"):
        raise Error("InvalidSignature")
    if first.hi - first.lo < 8:
        raise Error("InvalidBox")
    var major_brand = rd_u32(d, first.lo, first.hi)

    var moov = Optional[Mp4Box]()
    var top_itunsmpb = Optional[ItunSmpb]()
    while True:
        var nb = next_box(d, pos, n)
        if not nb:
            break
        var item = nb.value()
        if item.kind == fcc("moov") and not moov:
            moov = Optional[Mp4Box](item)
        elif item.kind == fcc("meta"):
            var child_depth = enter_depth(0)
            var body = require_full_box_v0(d, item.lo, item.hi)
            var parsed = find_itunsmpb_in_meta(d, body, item.hi, child_depth)
            if not top_itunsmpb and parsed.__bool__():
                top_itunsmpb = parsed
        elif is_plain_container(item.kind):
            check_container_depth(d, item.lo, item.hi, enter_depth(0))

    if not moov:
        raise Error("MissingBox")
    var mv = moov.value()
    var moov_depth = enter_depth(0)
    return parse_moov(d, mv.lo, mv.hi, major_brand, top_itunsmpb, moov_depth, max_table_bytes, has_max)


def probe_mp4(d: List[UInt8]) raises -> Mp4AudioInfo:
    """Container and first-audio-track metadata without allocating sample tables."""
    var r = parse_container(d, 0, False)
    return r[0].copy()


def new_mp4_reader(d: List[UInt8]) raises -> Mp4AudioReader:
    """`Mp4AudioReader::new` (budget `usize::MAX`)."""
    var r = parse_container(d, NO_LIMIT, True)
    if not r[1]:
        raise Error("MissingBox")
    return Mp4AudioReader(r[0].copy(), r[2].copy())


def new_mp4_reader_with_max_bytes(d: List[UInt8], max_bytes: Int) raises -> Tuple[Mp4AudioReader, Int]:
    """`Mp4AudioReader::new_with_max_bytes`: returns the reader and the reserved table bytes."""
    var r = parse_container(d, max_bytes, True)
    if not r[1]:
        raise Error("MissingData")
    var reader = Mp4AudioReader(r[0].copy(), r[2].copy())
    return (reader^, r[3])
