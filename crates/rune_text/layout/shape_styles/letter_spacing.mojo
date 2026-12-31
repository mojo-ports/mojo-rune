# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape_styles/letter_spacing.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-span letter spacing overrides and exact-spacing retry after shaping."""

from std.collections import List, Optional
from std.math import abs, isfinite
from rune_core.sort import sort_usize
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedFace
from rune_text.engine.views.mod import lines
from rune_text_types.tt_span_map import SpanMap, SpanMapEntry


trait PredictedTrak:
    def predicted_trak(self, byte_index: Int) -> Float32:
        ...


trait GivenSpacing:
    def given_spacing(self, byte_index: Int) -> Float32:
        ...


trait RunTrak:
    def run_trak(
        mut self,
        face: Pointer[ShapedFace, ImmUntrackedOrigin],
        run_size: Float32,
    ) -> Float32:
        ...


@fieldwise_init
struct SpacingSubrange(Copyable):
    var start: Int
    var end: Int
    var entry: Optional[Tuple[Float32, Float32]]


struct SpanLetterSpacings(Movable):
    """Pushed `LetterSpacing` values plus the override/pushed map by byte range.
    """

    var pushed: List[Tuple[Tuple[Int, Int], Float32]]
    var map: SpanMap[Tuple[Float32, Float32]]
    var raw_entries: List[SpanMapEntry[Tuple[Float32, Float32]]]

    def __init__(out self):
        self.pushed = List[Tuple[Tuple[Int, Int], Float32]]()
        self.map = SpanMap[Tuple[Float32, Float32]]()
        self.raw_entries = List[SpanMapEntry[Tuple[Float32, Float32]]]()

    @staticmethod
    def empty() -> SpanLetterSpacings:
        return SpanLetterSpacings()

    @staticmethod
    def new[
        P: PredictedTrak
    ](
        overrides: List[Tuple[Tuple[Int, Int], Float32]],
        predicted_trak: P,
    ) -> SpanLetterSpacings:
        var out = SpanLetterSpacings()
        for override in overrides:
            var range = override[0]
            var value = override[1]
            var pushed = value + predicted_trak.predicted_trak(range[0])
            out.pushed.append((range, pushed))
            out.raw_entries.append(
                SpanMapEntry[Tuple[Float32, Float32]](
                    UInt(max(range[0], 0)),
                    UInt(max(range[1], 0)),
                    (value, pushed),
                )
            )
        out.map = SpanMap[Tuple[Float32, Float32]].new(out.raw_entries.copy())
        return out^

    def is_empty(self) -> Bool:
        return len(self.pushed) == 0

    def given_at(mut self, at: Int, fallback: Float32) -> Float32:
        if at < 0:
            return fallback
        var value = self.map.get(UInt(at))
        if value:
            return value.value()[1]
        return fallback

    def override_at(mut self, at: Int) -> Optional[Float32]:
        if at < 0:
            return None
        var value = self.map.get(UInt(at))
        if value:
            return Optional[Float32](value.value()[0])
        return None

    def visit_run_subranges(
        mut self,
        byte_range: Tuple[Int, Int],
        zero_spacing: List[Tuple[Int, Int]],
    ) -> List[SpacingSubrange]:
        var out = List[SpacingSubrange]()
        if byte_range[0] >= byte_range[1]:
            return out^
        if len(zero_spacing) == 0 and self.map.is_empty():
            out.append(SpacingSubrange(byte_range[0], byte_range[1], None))
            return out^
        var cuts = List[Int]()
        cuts.append(byte_range[0])
        cuts.append(byte_range[1])
        for zero in zero_spacing:
            if zero[0] < byte_range[1] and byte_range[0] < zero[1]:
                cuts.append(max(byte_range[0], zero[0]))
                cuts.append(min(byte_range[1], zero[1]))
        for entry in self.raw_entries:
            var a = Int(entry.start)
            var b = Int(entry.end)
            if a < byte_range[1] and byte_range[0] < b:
                cuts.append(max(byte_range[0], a))
                cuts.append(min(byte_range[1], b))
        sort_usize(cuts)
        var unique = List[Int]()
        for cut in cuts:
            if len(unique) == 0 or unique[len(unique) - 1] != cut:
                unique.append(cut)
        for i in range(max(len(unique) - 1, 0)):
            var start = unique[i]
            var end = unique[i + 1]
            if start >= end:
                continue
            var excluded = False
            for zero in zero_spacing:
                if zero[0] <= start and end <= zero[1]:
                    excluded = True
                    break
            if excluded:
                continue
            var entry = self.map.get(UInt(max(start, 0)))
            if entry:
                out.append(
                    SpacingSubrange(
                        start,
                        end,
                        Optional[Tuple[Float32, Float32]](entry.value()),
                    )
                )
            else:
                out.append(SpacingSubrange(start, end, None))
        return out^

    def exact_spacings[
        G: GivenSpacing, R: RunTrak
    ](
        mut self,
        mut layout: BrokenParagraph,
        zero_spacing: List[Tuple[Int, Int]],
        style_tracking: Float32,
        scale: Float32,
        given: G,
        mut run_trak: R,
    ) -> List[Tuple[Tuple[Int, Int], Float32]]:
        var mismatch = False
        var last_id = UInt64(0)
        var last_index = UInt32(0)
        var last_size_bits = UInt32(0)
        var last_trak = Float32(0.0)
        var has_last_face = False
        var line_views = lines(layout)
        while True:
            var maybe_line = line_views.next()
            if not maybe_line:
                break
            var runs = maybe_line.value().runs()
            while True:
                var maybe_run = runs.next()
                if not maybe_run:
                    break
                var run = maybe_run.value()
                var font_size = run.font_size()
                var run_size = font_size / scale
                var default_tracking = (
                    style_tracking if run_size > 0.0 else Float32(0.0)
                )
                var face = run.font()
                var id = face[].blob.id()
                var face_index = face[].index
                var size_bits = UInt32(font_size.to_bits())
                var trak: Float32
                if (
                    has_last_face
                    and id == last_id
                    and face_index == last_index
                    and size_bits == last_size_bits
                ):
                    trak = last_trak
                else:
                    trak = run_trak.run_trak(face, run_size)
                    last_id = id
                    last_index = face_index
                    last_size_bits = size_bits
                    last_trak = trak
                    has_last_face = True
                var subranges = self.visit_run_subranges(
                    run.text_range(), zero_spacing
                )
                for sub in subranges:
                    var needed = default_tracking + trak
                    var actual = given.given_spacing(sub.start)
                    if sub.entry:
                        needed = sub.entry.value()[0] + trak
                        actual = sub.entry.value()[1]
                    if abs(needed - actual) > 1.0e-4:
                        mismatch = True
                        break
                if mismatch:
                    break
            if mismatch:
                break
        var exact = List[Tuple[Tuple[Int, Int], Float32]]()
        if not mismatch:
            return exact^
        last_id = 0
        last_index = 0
        last_size_bits = 0
        has_last_face = False
        line_views = lines(layout)
        while True:
            var maybe_line = line_views.next()
            if not maybe_line:
                break
            var runs = maybe_line.value().runs()
            while True:
                var maybe_run = runs.next()
                if not maybe_run:
                    break
                var run = maybe_run.value()
                var font_size = run.font_size()
                var run_size = font_size / scale
                var default_tracking = (
                    style_tracking if run_size > 0.0 else Float32(0.0)
                )
                var face = run.font()
                var id = face[].blob.id()
                var face_index = face[].index
                var size_bits = UInt32(font_size.to_bits())
                var trak: Float32
                if (
                    has_last_face
                    and id == last_id
                    and face_index == last_index
                    and size_bits == last_size_bits
                ):
                    trak = last_trak
                else:
                    trak = run_trak.run_trak(face, run_size)
                    last_id = id
                    last_index = face_index
                    last_size_bits = size_bits
                    last_trak = trak
                    has_last_face = True
                var subranges = self.visit_run_subranges(
                    run.text_range(), zero_spacing
                )
                for sub in subranges:
                    var needed = default_tracking + trak
                    if sub.entry:
                        needed = sub.entry.value()[0] + trak
                    if (
                        len(exact) > 0
                        and exact[len(exact) - 1][0][1] == sub.start
                        and exact[len(exact) - 1][1] == needed
                    ):
                        var previous = exact[len(exact) - 1]
                        exact[len(exact) - 1] = (
                            (previous[0][0], sub.end),
                            previous[1],
                        )
                    else:
                        exact.append(((sub.start, sub.end), needed))
        return exact^

    def matches_preselected[
        R: RunTrak
    ](
        mut self,
        layout: BrokenParagraph,
        text_len: Int,
        zero_spacing: List[Tuple[Int, Int]],
        style_tracking: Float32,
        base_spacing: Float32,
        scale: Float32,
        pre_exact: List[Tuple[Tuple[Int, Int], Float32]],
        mut run_trak: R,
    ) -> Bool:
        if (
            not self.map.is_empty()
            or len(zero_spacing) > 0
            or len(pre_exact) == 0
            or _is_neg_zero(style_tracking)
            or _is_neg_zero(base_spacing)
        ):
            return False
        var pre_end = 0
        for entry in pre_exact:
            if entry[0][0] != pre_end or entry[0][0] >= entry[0][1]:
                return False
            pre_end = entry[0][1]
        if pre_end != text_len:
            return False
        var covered = 0
        var pre_index = 0
        var has_diff = False
        var last_id = UInt64(0)
        var last_index = UInt32(0)
        var last_size_bits = UInt32(0)
        var last_trak = Float32(0.0)
        var has_last_face = False
        for run in layout.shaped.runs:
            var byte_range = run.byte_range()
            var start = Int(byte_range[0])
            var end = Int(byte_range[1])
            if start >= end:
                continue
            if start != covered or end > text_len:
                return False
            var run_size = run.font_size / scale
            var default_tracking = (
                style_tracking if run_size > 0.0 else Float32(0.0)
            )
            var face_ptr = Pointer(
                to=layout.shaped.faces[Int(run.face_id)]
            ).unsafe_origin_cast[MutUntrackedOrigin]()
            var id = face_ptr[].blob.id()
            var face_index = face_ptr[].index
            var size_bits = UInt32(run.font_size.to_bits())
            var trak: Float32
            if (
                has_last_face
                and id == last_id
                and face_index == last_index
                and size_bits == last_size_bits
            ):
                trak = last_trak
            else:
                trak = run_trak.run_trak(face_ptr, run_size)
                last_id = id
                last_index = face_index
                last_size_bits = size_bits
                last_trak = trak
                has_last_face = True
            var needed = default_tracking + trak
            if (
                not isfinite(needed)
                or _is_neg_zero(trak)
                or _is_neg_zero(needed)
            ):
                return False
            has_diff = has_diff or abs(needed - base_spacing) > 1.0e-4
            var pos = start
            while pos < end:
                while (
                    pre_index < len(pre_exact)
                    and pre_exact[pre_index][0][1] <= pos
                ):
                    pre_index += 1
                if pre_index >= len(pre_exact):
                    return False
                var pre = pre_exact[pre_index]
                if pre[0][0] > pos or pre[1].to_bits() != needed.to_bits():
                    return False
                pos = min(pre[0][1], end)
            covered = end
        return covered == text_len and has_diff


def _is_neg_zero(value: Float32) -> Bool:
    return value == 0.0 and value.to_bits() == Float32(-0.0).to_bits()
