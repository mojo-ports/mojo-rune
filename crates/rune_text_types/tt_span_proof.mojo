# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/proof.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Structural and layout-impact proofs for collections of text spans."""
from std.memory import Pointer
from rune_text_types.tt_span import ColorSpan, Span as TextSpan, flatten_spans

comptime _PAINT_ONLY: UInt8 = 1
comptime _SORTED_DISJOINT: UInt8 = 2


@fieldwise_init
struct SpanProof(Copyable, ImplicitlyCopyable, Equatable):
    var _bits: UInt8

    comptime UNCERTIFIED = SpanProof(0)
    comptime EMPTY = SpanProof(_PAINT_ONLY | _SORTED_DISJOINT)

    @staticmethod
    def from_resolved(paint_only: Bool, sorted_disjoint: Bool) -> SpanProof:
        return SpanProof(UInt8(paint_only) | (UInt8(sorted_disjoint) << 1))

    def is_paint_only(self) -> Bool:
        return (self._bits & _PAINT_ONLY) != 0

    def is_sorted_disjoint(self) -> Bool:
        return (self._bits & _SORTED_DISJOINT) != 0

    def is_paint_only_and_disjoint(self) -> Bool:
        return self == SpanProof.EMPTY

    @staticmethod
    def verify(spans: Span[TextSpan, _]) -> SpanProof:
        return _verify_with_end(spans)[0]

    @staticmethod
    def verify_color_spans(spans: Span[ColorSpan, _]) -> SpanProof:
        var last_end: UInt32 = 0
        for span in spans:
            if span.start >= span.end or span.start < last_end:
                return SpanProof.from_resolved(True, False)
            last_end = span.end
        return SpanProof.EMPTY


def _verify_with_end(spans: Span[TextSpan, _]) -> Tuple[SpanProof, UInt32]:
    var paint_only = True
    var sorted_disjoint = True
    var last_end: UInt32 = 0
    for span in spans:
        if span.affects_layout():
            paint_only = False
        if span.start >= span.end or span.start < last_end:
            sorted_disjoint = False
        last_end = max(last_end, span.end)
    return (SpanProof.from_resolved(paint_only, sorted_disjoint), last_end)


def is_slice_sorted_disjoint(spans: Span[TextSpan, _]) -> Bool:
    var last_end: UInt32 = 0
    for span in spans:
        if span.start >= span.end or span.start < last_end:
            return False
        last_end = span.end
    return True


def resolve_layout_spans(
    spans: Span[TextSpan, _], proof: SpanProof,
) -> Tuple[List[TextSpan], Bool, Bool]:
    var layout = List[TextSpan]()
    if len(spans) == 0 or proof.is_paint_only_and_disjoint():
        return (layout^, True, True)
    if proof.is_paint_only():
        return (layout^, True, is_slice_sorted_disjoint(spans))
    if proof.is_sorted_disjoint():
        for span in spans:
            if span.start < span.end and span.affects_layout():
                layout.append(span.copy())
        return (layout^, True, True)
    var disjoint_spans = True
    var layout_disjoint = True
    var last_end: UInt32 = 0
    var last_layout_end: UInt32 = 0
    for span in spans:
        if span.start >= span.end or span.start < last_end:
            disjoint_spans = False
        last_end = max(last_end, span.end)
        if span.start < span.end and span.affects_layout():
            if span.start < last_layout_end:
                layout_disjoint = False
            last_layout_end = max(last_layout_end, span.end)
            layout.append(span.copy())
    return (layout^, layout_disjoint, disjoint_spans)


def _saturating_add(a: UInt32, b: UInt32) -> UInt32:
    return UInt32(min(UInt64(a) + UInt64(b), UInt64(UInt32.max)))


struct CertifiedSpans(Copyable, Equatable, Sized):
    var _spans: List[TextSpan]
    var _last_end: UInt32
    var _proof: SpanProof

    def __init__(out self, capacity: Int = 0):
        self._spans = List[TextSpan](capacity=capacity)
        self._last_end = 0
        self._proof = SpanProof.EMPTY

    @staticmethod
    def with_capacity(capacity: Int) -> CertifiedSpans:
        return CertifiedSpans(capacity)

    @staticmethod
    def from_spans(var spans: List[TextSpan]) -> CertifiedSpans:
        var result = CertifiedSpans()
        result._spans = spans^
        _ = result.recertify()
        return result^

    def __eq__(self, other: Self) -> Bool:
        if self._proof != other._proof or len(self) != len(other):
            return False
        for i in range(len(self)):
            if self._spans[i] != other._spans[i]:
                return False
        return True

    def proof(self) -> SpanProof:
        return self._proof

    def is_paint_only(self) -> Bool:
        return self._proof.is_paint_only()

    def is_sorted_disjoint(self) -> Bool:
        return self._proof.is_sorted_disjoint()

    def is_paint_only_and_disjoint(self) -> Bool:
        return self._proof.is_paint_only_and_disjoint()

    def as_slice(ref self) -> Span[TextSpan, origin_of(self)]:
        # The returned view borrows the owner of the list storage.
        var data = Pointer[TextSpan, origin_of(self)](unsafe_from_address=Int(self._spans.unsafe_ptr()))
        return Span(unsafe_ptr=data, length=len(self))

    def __len__(self) -> Int:
        return len(self._spans)

    def is_empty(self) -> Bool:
        return len(self) == 0

    def capacity(self) -> Int:
        return self._spans.capacity()

    def push(mut self, var span: TextSpan):
        if span.affects_layout():
            self._proof._bits &= ~_PAINT_ONLY
        if span.start >= span.end or span.start < self._last_end:
            self._proof._bits &= ~_SORTED_DISJOINT
        self._last_end = max(self._last_end, span.end)
        self._spans.append(span^)

    def clear(mut self):
        self._spans.clear()
        self._last_end = 0
        self._proof = SpanProof.EMPTY

    def truncate(mut self, length: Int):
        if length == 0:
            self.clear()
        elif 0 < length < len(self):
            self._spans.resize(length, TextSpan(0, 0))
            if self._proof.is_sorted_disjoint():
                self._last_end = self._spans[length - 1].end

    def invalidate_proof(mut self):
        self._proof = SpanProof.UNCERTIFIED

    def recertify(mut self) -> SpanProof:
        var result = _verify_with_end(Span(self._spans))
        self._proof = result[0]
        self._last_end = result[1]
        return self._proof

    def as_mut_slice(mut self) -> Span[TextSpan, origin_of(self)]:
        self.invalidate_proof()
        var data = Pointer[TextSpan, origin_of(self)](unsafe_from_address=Int(self._spans.unsafe_ptr()))
        return Span(unsafe_ptr=data, length=len(self))

    def merge(mut self, extra: Span[TextSpan, _]):
        self.invalidate_proof()
        for span in extra:
            self._spans.append(span.copy())
        self._spans = flatten_spans(self._spans)

    def remap_ranges[S: AnyType](
        mut self, mut state: S, map_range: def(mut S, UInt32, UInt32) thin -> Tuple[UInt32, UInt32],
    ):
        self.invalidate_proof()
        for i in range(len(self)):
            var span = self._spans[i].copy()
            var mapped = map_range(state, span.start, span.end)
            span.start = mapped[0]
            span.end = mapped[1]
            self._spans[i] = span^

    def replace_byte_range(mut self, old_start: UInt32, old_end: UInt32, new_len: UInt32):
        self.invalidate_proof()
        var end = max(old_start, old_end)
        var new_end = _saturating_add(old_start, new_len)
        var write = 0
        for read in range(len(self)):
            var span = self._spans[read].copy()
            if span.start >= span.end:
                continue
            if span.end > old_start:
                if span.start >= end:
                    span.start = _saturating_add(new_end, span.start - end)
                    span.end = _saturating_add(new_end, span.end - end)
                elif span.start < old_start:
                    span.end = _saturating_add(new_end, span.end - end) if span.end > end else old_start
                elif span.end > end:
                    span.start = new_end
                    span.end = _saturating_add(new_end, span.end - end)
                else:
                    continue
            if span.start < span.end:
                self._spans[write] = span^
                write += 1
        self._spans.resize(write, TextSpan(0, 0))

    def splice_in_place(
        mut self, start: Int, end: Int, replacement: Span[TextSpan, _], delta: Int,
    ) raises:
        if start < 0 or end < start or end > len(self):
            raise Error("invalid CertifiedSpans splice range")
        var old_length = len(self)
        var tail_start = start + len(replacement)
        var new_length = tail_start + old_length - end
        if tail_start > end:
            self._spans.resize(new_length, TextSpan(0, 0))
            for i in range(old_length - end - 1, -1, -1):
                self._spans[tail_start + i] = self._spans[end + i].copy()
        elif tail_start < end:
            for i in range(old_length - end):
                self._spans[tail_start + i] = self._spans[end + i].copy()
            self._spans.resize(new_length, TextSpan(0, 0))
        for i in range(len(replacement)):
            self._spans[start + i] = replacement[i].copy()
        if delta != 0:
            var write = tail_start
            for read in range(tail_start, len(self)):
                var span = self._spans[read].copy()
                var shifted_start = Int128(span.start) + Int128(delta)
                var shifted_end = Int128(span.end) + Int128(delta)
                if shifted_start >= 0 and shifted_start < shifted_end and shifted_end <= Int128(UInt32.max):
                    span.start = UInt32(shifted_start)
                    span.end = UInt32(shifted_end)
                    self._spans[write] = span^
                    write += 1
            self._spans.resize(write, TextSpan(0, 0))
        _ = self.recertify()

    def into_list(var self) -> List[TextSpan]:
        return self._spans^
