# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Source/display byte mapping and canonical ranges for display projections."""
from rune_alloc.alloc_sort import PairU64U32, sort_by_u64_key_stable, sort_u32_pairs
from rune_unicode.utf8 import floor_boundary

comptime CaseBoundary = Tuple[UInt32, UInt32]
comptime CaseRange = Tuple[UInt, UInt]
comptime CaseReplacement = Tuple[UInt32, UInt32, String]


enum TextCase(Copyable, ImplicitlyCopyable, Equatable):
    case Uppercase
    case Lowercase


struct CaseSource(Copyable):
    var text: String
    var _bounds: List[CaseBoundary]
    var _has_concealed: Bool

    def __init__(out self, var text: String, var bounds: List[CaseBoundary], has_concealed: Bool):
        """Takes a projection map with increasing source offsets and nondecreasing display offsets.

        The map ends at the source and display lengths. Concealed source bytes share a display
        boundary with the next piece.
        """
        self.text = text^
        self._bounds = bounds^
        self._has_concealed = has_concealed

    def has_concealed(self) -> Bool:
        return self._has_concealed

    def shown_len(self) -> UInt32:
        if len(self._bounds) == 0:
            return 0
        return self._bounds[len(self._bounds) - 1][1]

    def _boundary_index[lane: Int](self, byte: UInt32, up: Bool) -> Int:
        var start = 0
        var end = len(self._bounds)
        while start < end:
            var mid = start + (end - start) // 2
            var offset = self._bounds[mid][lane]
            if offset < byte or (not up and offset == byte):
                start = mid + 1
            else:
                end = mid
        if up:
            return start
        return max(start - 1, 0)

    def _source_at(self, index: Int) -> UInt32:
        if index < len(self._bounds):
            return self._bounds[index][0]
        return UInt32(self.text.byte_length())

    def shown(self, byte: UInt32, up: Bool) -> UInt32:
        var index = self._boundary_index[0](byte, up)
        if index < len(self._bounds):
            return self._bounds[index][1]
        return self.shown_len()

    def source(self, byte: UInt32, up: Bool) -> UInt32:
        if not up and byte == 0:
            return 0
        if up and byte >= self.shown_len():
            return UInt32(self.text.byte_length())
        return self._source_at(self._boundary_index[1](byte, up))

    def source_range(self, start: UInt32, end: UInt32) -> Optional[CaseBoundary]:
        if start > end:
            return None
        var lo = self.source(start, False)
        var hi = self.source(end, True)
        return (min(lo, hi), hi)

    def inner_source_range(self, start: UInt32, end: UInt32) -> Optional[CaseBoundary]:
        if start > end:
            return None
        var b = min(end, self.shown_len())
        var a = min(start, b)
        var lo = self._source_at(self._boundary_index[1](a, False))
        var hi = self._source_at(self._boundary_index[1](b, True))
        return (min(lo, hi), hi)


def _floor(bytes: Span[UInt8, _], byte: UInt) -> UInt32:
    return UInt32(floor_boundary(bytes, Int(min(byte, UInt(len(bytes))))))


def canonicalize_concealed(text: StringSpan, ranges: Span[CaseRange, _]) -> List[CaseBoundary]:
    var bytes = text.as_bytes()
    var ordered = List[PairU64U32](capacity=len(ranges))
    for entry in ranges:
        var start = _floor(bytes, entry[0])
        var end = _floor(bytes, entry[1])
        if start < end:
            ordered.append(PairU64U32(UInt64(start), end))
    sort_u32_pairs(ordered)
    var result = List[CaseBoundary](capacity=len(ordered))
    for entry in ordered:
        var start = UInt32(entry.key)
        var last = len(result) - 1
        if last >= 0 and start <= result[last][1]:
            result[last][1] = max(result[last][1], entry.value)
        else:
            result.append((start, entry.value))
    return result^


def _range_key(entry: CaseReplacement) -> UInt64:
    return (UInt64(entry[0]) << 32) | UInt64(entry[1])


def sort_dedup_replacements(mut replacements: List[CaseReplacement]) raises:
    if len(replacements) <= 1:
        return
    for i in range(1, len(replacements)):
        if _range_key(replacements[i]) < _range_key(replacements[i - 1]):
            var keys = List[UInt64](capacity=len(replacements))
            for entry in replacements:
                keys.append(_range_key(entry))
            sort_by_u64_key_stable(replacements, keys)
            break
    var write = 1
    var last_end = replacements[0][1]
    for read in range(1, len(replacements)):
        if replacements[read][0] >= last_end:
            last_end = replacements[read][1]
            if write != read:
                replacements.swap_elements(write, read)
            write += 1
    replacements.resize(write, (UInt32(0), UInt32(0), String()))


def canonicalize_replacements(
    text: StringSpan, replacements: Span[Tuple[CaseRange, String], _],
) raises -> List[CaseReplacement]:
    var bytes = text.as_bytes()
    var result = List[CaseReplacement](capacity=len(replacements))
    for replacement in replacements:
        var start = _floor(bytes, replacement[0][0])
        var end = _floor(bytes, replacement[0][1])
        if start < end:
            result.append((start, end, replacement[1].copy()))
    sort_dedup_replacements(result)
    return result^
