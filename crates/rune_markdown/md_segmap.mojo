# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines/segmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mapping between a contiguous inline buffer and exact UTF-8 offsets in the source.

The Rust version borrows `src` directly for contiguous spans; here the buffer is always an owned
copy (`buf`), with `fast_base` marking the identity mapping `buf[i] == src[fast_base + i]`.
"""

from rune_markdown.md_types import Event, EventKind, SpanLine, ev_text
from rune_markdown.md_util import replace_nul, replace_nul_str, sub, unescape_and_decode


@fieldwise_init
struct Segment(Copyable, ImplicitlyCopyable):
    var buf_start: Int
    var buf_end: Int
    var src_start: Int
    var src_end: Int
    # True when `buf[buf_start..buf_end]` equals `src[src_start..src_end]` byte for byte.
    var identity: Bool


struct SegMap(Copyable, Movable):
    var buf: List[UInt8]
    # -1 when not a borrowed contiguous span.
    var fast_base: Int
    var segments: List[Segment]

    def __init__(out self):
        self.buf = List[UInt8]()
        self.fast_base = 0
        self.segments = List[Segment]()

    @staticmethod
    def from_borrowed(src: List[UInt8], start: Int, end: Int) -> SegMap:
        var m = SegMap()
        m.buf.reserve(end - start)
        for k in range(start, end):
            m.buf.append(src[k])
        m.fast_base = start
        return m^

    @staticmethod
    def from_lines(src: List[UInt8], lines: List[SpanLine]) -> SegMap:
        if len(lines) == 0:
            var m = SegMap()
            m.fast_base = 0
            return m^
        if len(lines) == 1:
            return SegMap.from_borrowed(src, lines[0].start, lines[0].end)
        var contiguous = True
        for k in range(len(lines) - 1):
            if not (lines[k].end + 1 == lines[k + 1].start and src[lines[k].end] == 10):
                contiguous = False
                break
        if contiguous:
            return SegMap.from_borrowed(src, lines[0].start, lines[len(lines) - 1].end)
        var m = SegMap()
        m.fast_base = -1
        for idx in range(len(lines)):
            var line = lines[idx]
            if idx > 0:
                var prev = lines[idx - 1]
                var bs = len(m.buf)
                m.buf.append(10)
                var is_lf = prev.nl_end == prev.end + 1 and prev.end < len(src) and src[prev.end] == 10
                m.segments.append(Segment(bs, bs + 1, prev.end, prev.nl_end, is_lf))
            if line.start < line.end:
                var bs = len(m.buf)
                for k in range(line.start, line.end):
                    m.buf.append(src[k])
                m.segments.append(Segment(bs, len(m.buf), line.start, line.end, True))
        return m^

    @staticmethod
    def from_table_cell(src: List[UInt8], start: Int, end: Int, has_escaped_pipe: Bool) -> SegMap:
        if (not has_escaped_pipe) or start >= end:
            return SegMap.from_borrowed(src, start, end)
        var m = SegMap()
        m.buf.reserve(end - start)
        m.fast_base = -1
        var chunk_start = start
        var i = start
        while i < end:
            if src[i] == 92 and i + 1 < end and src[i + 1] == 124:
                if chunk_start < i:
                    var bs = len(m.buf)
                    for k in range(chunk_start, i):
                        m.buf.append(src[k])
                    m.segments.append(Segment(bs, len(m.buf), chunk_start, i, True))
                chunk_start = i + 1
                i += 2
                continue
            i += 1
        if chunk_start < end:
            var bs = len(m.buf)
            for k in range(chunk_start, end):
                m.buf.append(src[k])
            m.segments.append(Segment(bs, len(m.buf), chunk_start, end, True))
        return m^

    def _first_seg_end_gt(self, buf_pos: Int) -> Int:
        """Index of the first segment with `buf_end > buf_pos` (partition_point(buf_end <= pos))."""
        var lo = 0
        var hi = len(self.segments)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            if self.segments[mid].buf_end <= buf_pos:
                lo = mid + 1
            else:
                hi = mid
        return lo

    def _first_seg_end_ge(self, buf_pos: Int) -> Int:
        """partition_point(buf_end < pos)."""
        var lo = 0
        var hi = len(self.segments)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            if self.segments[mid].buf_end < buf_pos:
                lo = mid + 1
            else:
                hi = mid
        return lo

    def src_start(self, buf_pos: Int) -> Int:
        if self.fast_base >= 0:
            return self.fast_base + buf_pos
        if len(self.segments) == 0:
            return 0
        var idx = self._first_seg_end_gt(buf_pos)
        if idx < len(self.segments):
            var seg = self.segments[idx]
            if seg.identity:
                return seg.src_start + (buf_pos - seg.buf_start)
            return seg.src_start
        return self.segments[len(self.segments) - 1].src_end

    def src_end(self, buf_pos: Int) -> Int:
        if buf_pos == 0:
            return self.src_start(0)
        if self.fast_base >= 0:
            return self.fast_base + buf_pos
        if len(self.segments) == 0:
            return 0
        var idx = self._first_seg_end_ge(buf_pos)
        if idx < len(self.segments):
            var seg = self.segments[idx]
            if buf_pos <= seg.buf_start:
                return seg.src_start
            if seg.identity:
                return seg.src_start + (buf_pos - seg.buf_start)
            return seg.src_end
        return self.segments[len(self.segments) - 1].src_end

    def span(self, buf_start: Int, buf_end: Int) -> Tuple[Int, Int]:
        if buf_start >= buf_end:
            var at = self.src_start(buf_start)
            return (at, at)
        return (self.src_start(buf_start), self.src_end(buf_end))

    def to_cow(self, buf_start: Int, buf_end: Int) -> String:
        """`buf[buf_start..buf_end]` with U+0000 replaced."""
        if buf_start >= buf_end:
            return String()
        return replace_nul(self.buf, buf_start, buf_end)

    def to_raw_cow(self, src: List[UInt8], buf_start: Int, buf_end: Int) -> String:
        """Source text for the range when the segments tile it contiguously, else `to_cow`."""
        if buf_start >= buf_end:
            return String()
        if self.fast_base >= 0:
            return replace_nul(src, self.fast_base + buf_start, self.fast_base + buf_end)
        var idx = self._first_seg_end_gt(buf_start)
        var have_expected = False
        var expected = 0
        var raw_start = 0
        var raw_end = 0
        while idx < len(self.segments):
            var seg = self.segments[idx]
            if seg.buf_start >= buf_end:
                break
            var lo = max(buf_start, seg.buf_start)
            var hi = min(buf_end, seg.buf_end)
            if lo < hi:
                var s: Int
                var e: Int
                if seg.identity:
                    s = seg.src_start + (lo - seg.buf_start)
                    e = s + (hi - lo)
                elif lo == seg.buf_start and hi == seg.buf_end:
                    s = seg.src_start
                    e = seg.src_end
                else:
                    return self.to_cow(buf_start, buf_end)
                if not have_expected:
                    raw_start = s
                elif expected != s:
                    return self.to_cow(buf_start, buf_end)
                have_expected = True
                expected = e
                raw_end = e
            idx += 1
        if have_expected:
            return replace_nul(src, raw_start, raw_end)
        return String()

    def unescape_to_cow(self, buf_start: Int, buf_end: Int) -> String:
        if buf_start >= buf_end:
            return String()
        return unescape_and_decode(self.buf, buf_start, buf_end)

    def emit_text(self, buf_start: Int, buf_end: Int, mut out: List[Event]):
        """Emits `buf[buf_start..buf_end]` as one or more Text events, split at segment bounds."""
        if buf_start >= buf_end:
            return
        if self.fast_base >= 0:
            var s = self.fast_base + buf_start
            var e = self.fast_base + buf_end
            out.append(ev_text(EventKind.Text, replace_nul(self.buf, buf_start, buf_end), s, e))
            return
        var idx = self._first_seg_end_gt(buf_start)
        while idx < len(self.segments):
            var seg = self.segments[idx]
            if seg.buf_start >= buf_end:
                break
            var lo = max(buf_start, seg.buf_start)
            var hi = min(buf_end, seg.buf_end)
            if lo < hi:
                if seg.identity:
                    var s = seg.src_start + (lo - seg.buf_start)
                    var e = s + (hi - lo)
                    out.append(ev_text(EventKind.Text, replace_nul(self.buf, lo, hi), s, e))
                else:
                    out.append(
                        ev_text(EventKind.Text, replace_nul(self.buf, lo, hi), seg.src_start, seg.src_end)
                    )
            idx += 1
