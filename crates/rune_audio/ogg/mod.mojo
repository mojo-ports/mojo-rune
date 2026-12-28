# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/ogg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 3533 Ogg page framing, CRC-32 validation and multi-page packet reassembly.

Pages are parsed from `bytes[start:]` (`parse_page_at`) and copied into the page struct; packets
own their payload. Stream identification lives in `ogg/ident.mojo`.

Deviations from the Rust streaming reader (same packets and same error variants on the golden
inputs): assembly buffers are never trimmed or reused (`shrink_to_fit`, `release_idle_buffers`
and the `pending_cleanup` deferral are dropped), and the fallible-allocation `OutOfMemory`
path does not exist in Mojo. The byte budget (`max_bytes`) checks are the same as Rust's.
Granule positions are `UInt64`; `has_granule` replaces Rust's `Option`.
Errors are raised as `Error(<Rust Debug text of AudioError>)`.
"""

from rune_audio.error import DecodeLimits, err_memory

comptime OGG_PAGE_HEADER_LEN: Int = 27
comptime FLAG_CONTINUED: Int = 0x01
comptime FLAG_BOS: Int = 0x02
comptime FLAG_EOS: Int = 0x04
comptime FLAG_VALID_MASK: Int = 0x07
comptime MAX_OGG_STREAMS: Int = 64


def _crc32_update(start_crc: UInt32, b: List[UInt8], start: Int, end: Int) -> UInt32:
    """RFC 3533 CRC-32 (poly 0x04C11DB7, init 0, unreflected, no final XOR), table-free."""
    var crc = start_crc
    for i in range(start, end):
        var r = (crc >> 24) ^ UInt32(b[i])
        r = r << 24
        for _ in range(8):
            if (r & 0x8000_0000) != 0:
                r = (r << 1) ^ 0x04C1_1DB7
            else:
                r = r << 1
        crc = (crc << 8) ^ r
    return crc


def crc32(data: List[UInt8]) -> UInt32:
    return _crc32_update(0, data, 0, len(data))


def _page_crc32(b: List[UInt8], start: Int, total_len: Int) -> UInt32:
    """CRC over the page with its 4 checksum bytes (offset 22..26) read as zero."""
    var c = _crc32_update(0, b, start, start + 22)
    var zeros = List[UInt8]()
    for _ in range(4):
        zeros.append(0)
    c = _crc32_update(c, zeros, 0, 4)
    return _crc32_update(c, b, start + 26, start + total_len)


def _le_int(b: List[UInt8], off: Int, n: Int) -> Int:
    """Little-endian unsigned value of `n` bytes (`n <= 7`)."""
    var v = 0
    for i in range(n):
        v |= Int(b[off + i]) << (8 * i)
    return v


def _le_u64(b: List[UInt8], off: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v |= UInt64(b[off + i]) << UInt64(8 * i)
    return v


def slice_bytes(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(b[i])
    return out^


def _is_tag(b: List[UInt8], off: Int, s: StaticString) -> Bool:
    var t = s.as_bytes()
    for i in range(len(t)):
        if b[off + i] != t[i]:
            return False
    return True


@fieldwise_init
struct OggPage(Copyable):
    """A CRC-verified RFC 3533 page. `serial`, `sequence_number` and `crc` are u32 values."""

    var version: Int
    var header_type: Int
    var granule_position: UInt64  # UInt64.MAX (0xFFFF...) means no packet finishes on this page
    var serial: Int
    var sequence_number: Int
    var crc: Int
    var segment_table: List[UInt8]
    var body: List[UInt8]

    def is_continued(self) -> Bool:
        return (self.header_type & FLAG_CONTINUED) != 0

    def is_bos(self) -> Bool:
        return (self.header_type & FLAG_BOS) != 0

    def is_eos(self) -> Bool:
        return (self.header_type & FLAG_EOS) != 0

    def has_granule(self) -> Bool:
        return self.granule_position != 0xFFFF_FFFF_FFFF_FFFF


def parse_page_at(b: List[UInt8], start: Int) raises -> Tuple[OggPage, Int]:
    """Parses and CRC-checks the page at `b[start]`. Returns the page and the bytes consumed."""
    var avail = len(b) - start
    if avail < OGG_PAGE_HEADER_LEN:
        if avail >= 4 and not _is_tag(b, start, "OggS"):
            raise Error("InvalidSignature")
        raise Error("UnexpectedEof")
    if not _is_tag(b, start, "OggS"):
        raise Error("InvalidSignature")
    var version = Int(b[start + 4])
    if version != 0:
        raise Error("UnsupportedFormat")
    var header_type = Int(b[start + 5])
    if (header_type & ~FLAG_VALID_MASK) != 0:
        raise Error("InvalidHeader")
    var granule_position = _le_u64(b, start + 6)
    var serial = _le_int(b, start + 14, 4)
    var sequence_number = _le_int(b, start + 18, 4)
    var crc = _le_int(b, start + 22, 4)
    var page_segments = Int(b[start + 26])

    var body_start = start + OGG_PAGE_HEADER_LEN + page_segments
    if avail < OGG_PAGE_HEADER_LEN + page_segments:
        raise Error("UnexpectedEof")
    var seg_start = start + OGG_PAGE_HEADER_LEN
    var body_len = 0
    for i in range(page_segments):
        body_len += Int(b[seg_start + i])
    var total_len = OGG_PAGE_HEADER_LEN + page_segments + body_len
    if avail < total_len:
        raise Error("UnexpectedEof")
    if Int(_page_crc32(b, start, total_len)) != crc:
        raise Error("ChecksumMismatch")

    var page = OggPage(
        version,
        header_type,
        granule_position,
        serial,
        sequence_number,
        crc,
        slice_bytes(b, seg_start, body_start),
        slice_bytes(b, body_start, start + total_len),
    )
    return (page^, total_len)


def next_lacing_chunk(segs: List[UInt8], start: Int) -> Tuple[Int, Bool, Int]:
    """Returns `(length, terminated, next_index)` for the lacing run beginning at `start`."""
    var ln = 0
    var i = start
    while i < len(segs):
        var lacing = Int(segs[i])
        i += 1
        ln += lacing
        if lacing < 255:
            return (ln, True, i)
    return (ln, False, i)


@fieldwise_init
struct OggPacket(Copyable):
    var serial: Int
    var data: List[UInt8]
    var has_granule: Bool
    var granule_position: UInt64
    var is_bos: Bool
    var is_eos: Bool


@fieldwise_init
struct OggStreamState(Copyable):
    var serial: Int
    var next_sequence: Int
    var buf: List[UInt8]
    var in_progress: Bool
    var is_bos: Bool


struct OggPacketReader(Movable):
    """Streaming demuxer over an owned copy of the input. Yields packets in page order."""

    var data: List[UInt8]
    var page_pos: Int
    var limits: DecodeLimits
    var streams: List[OggStreamState]
    var has_active: Bool
    var active: OggPage
    var act_stream: Int
    var act_seg: Int
    var act_body_off: Int
    var act_last_end: Int
    var act_first_bos: Bool
    var buffered_bytes: Int
    var finished: Bool

    def __init__(out self, var data: List[UInt8], limits: DecodeLimits):
        self.data = data^
        self.page_pos = 0
        self.limits = limits
        self.streams = List[OggStreamState]()
        self.has_active = False
        self.active = OggPage(0, 0, 0, 0, 0, 0, List[UInt8](), List[UInt8]())
        self.act_stream = 0
        self.act_seg = 0
        self.act_body_off = 0
        self.act_last_end = 0
        self.act_first_bos = False
        self.buffered_bytes = 0
        self.finished = False

    def next_packet(mut self) raises -> Optional[OggPacket]:
        """Returns the next completed packet, or `None` at a clean end of stream."""
        try:
            return self._advance()
        except e:
            self._abort()
            raise e^

    def next_packet_matching_serial(mut self, serial: Int) raises -> Optional[OggPacket]:
        """`next_packet_matching(|p| p.serial == serial)`: skips other streams' packets."""
        while True:
            var pkt = self.next_packet()
            if not pkt:
                return pkt^
            if pkt.value().serial == serial:
                return pkt^

    def next_packet_matching_granule(mut self, granule: UInt64) raises -> Optional[OggPacket]:
        """`next_packet_matching(|p| p.granule_position == Some(granule))`."""
        while True:
            var pkt = self.next_packet()
            if not pkt:
                return pkt^
            if pkt.value().has_granule and pkt.value().granule_position == granule:
                return pkt^

    def _abort(mut self):
        self.finished = True
        self.has_active = False
        self.streams = List[OggStreamState]()
        self.buffered_bytes = 0

    def _advance(mut self) raises -> Optional[OggPacket]:
        while True:
            if self.has_active:
                var pkt = self._step_active()
                if pkt:
                    return pkt^
                continue
            if self.finished:
                return Optional[OggPacket]()
            if self.page_pos >= len(self.data):
                var incomplete = False
                for s in self.streams:
                    if s.in_progress:
                        incomplete = True
                self._abort()
                if incomplete:
                    raise Error("UnexpectedEof")
                return Optional[OggPacket]()
            var parsed = parse_page_at(self.data, self.page_pos)
            self.page_pos += parsed[1]
            self._activate_page(parsed[0].copy())

    def _remove_stream(mut self, idx: Int):
        """`swap_remove` semantics (order is never observed, only serial lookups)."""
        var last = len(self.streams) - 1
        if idx != last:
            self.streams[idx] = self.streams[last].copy()
        _ = self.streams.pop()

    def _activate_page(mut self, var page: OggPage) raises:
        if page.is_continued() and page.is_bos():
            raise Error("InvalidHeader")
        var idx = -1
        for i in range(len(self.streams)):
            if self.streams[i].serial == page.serial:
                idx = i
                break
        if idx >= 0:
            if page.is_bos() or self.streams[idx].next_sequence != page.sequence_number:
                raise Error("InvalidChunk")
            self.streams[idx].next_sequence = (self.streams[idx].next_sequence + 1) & 0xFFFF_FFFF
        else:
            if not page.is_bos() or page.sequence_number != 0:
                raise Error("InvalidChunk")
            if len(self.streams) >= MAX_OGG_STREAMS:
                raise Error("UnsupportedFormat")
            self.streams.append(
                OggStreamState(page.serial, 1, List[UInt8](), False, False)
            )
            idx = len(self.streams) - 1

        var is_building = self.streams[idx].in_progress
        if page.is_continued() != is_building:
            raise Error("InvalidChunk")
        # Validate per-chunk byte limits and EOS termination before any packet on this page is
        # yielded, so the error order matches page-at-a-time ingestion.
        var probe_buffered = self.buffered_bytes
        var seg_idx = 0
        var last_end = 0
        var ends_unterminated = is_building
        var segs = page.segment_table.copy()
        while seg_idx < len(segs):
            var chunk = next_lacing_chunk(segs, seg_idx)
            var ln = chunk[0]
            var terminated = chunk[1]
            seg_idx = chunk[2]
            probe_buffered += ln
            self.limits.check_bytes(probe_buffered)
            ends_unterminated = not terminated
            if terminated:
                last_end = seg_idx
        if page.is_eos() and ends_unterminated:
            raise Error("InvalidChunk")
        if len(segs) > 0:
            self.active = page^
            self.has_active = True
            self.act_stream = idx
            self.act_seg = 0
            self.act_body_off = 0
            self.act_last_end = last_end
            self.act_first_bos = self.active.is_bos()
        elif page.is_eos():
            self._remove_stream(idx)

    def _step_active(mut self) raises -> Optional[OggPacket]:
        var chunk_start = self.act_body_off
        var seg = next_lacing_chunk(self.active.segment_table, self.act_seg)
        var ln = seg[0]
        var terminated = seg[1]
        self.act_seg = seg[2]
        self.act_body_off += ln
        var chunk = slice_bytes(self.active.body, chunk_start, self.act_body_off)
        var at_page_end = self.act_seg == len(self.active.segment_table)
        var idx = self.act_stream
        var is_eos_page = self.active.is_eos()
        if at_page_end:
            self.has_active = False

        if not terminated:
            var mult = len(self.streams) > 1
            var cur = self.streams[idx].buf.copy()
            var cur_len = len(cur)
            if self.streams[idx].in_progress and not mult:
                var max_packet = self.limits.max_bytes - (self.buffered_bytes - cur_len)
                if cur_len + ln > max_packet:
                    raise err_memory(cur_len + ln, max_packet)
            if not self.streams[idx].in_progress:
                self.streams[idx].in_progress = True
                self.streams[idx].is_bos = self.act_first_bos
            for c in chunk:
                self.streams[idx].buf.append(c)
            self.buffered_bytes += ln
            return Optional[OggPacket]()

        var is_bos: Bool
        var payload: List[UInt8]
        if not self.streams[idx].in_progress:
            is_bos = self.act_first_bos
            self.act_first_bos = False
            payload = chunk^
            if at_page_end and is_eos_page:
                self._remove_stream(idx)
        else:
            var built = self.streams[idx].buf.copy()
            self.buffered_bytes -= len(built)
            for c in chunk:
                built.append(c)
            self.streams[idx].buf = List[UInt8]()
            self.streams[idx].in_progress = False
            is_bos = self.streams[idx].is_bos
            self.streams[idx].is_bos = False
            payload = built^
            if at_page_end and is_eos_page:
                self._remove_stream(idx)

        var is_last = self.act_seg == self.act_last_end
        var serial = self.active.serial
        var has_gran = is_last and self.active.has_granule()
        var gran = self.active.granule_position if has_gran else UInt64(0)
        var is_eos = is_last and is_eos_page
        return Optional[OggPacket](
            OggPacket(serial, payload^, has_gran, gran, is_bos, is_eos)
        )
