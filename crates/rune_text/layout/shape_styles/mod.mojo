# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape_styles.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure family-stack, resolved-style, and reusable span-shape scratch data.

TextSystem cache ownership stays in 50.1. `shared_id` preserves the identity semantics of Rust's
`Rc<[FontFamilyName]>` while keeping this value safe to move between Mojo lists.
"""

from std.collections import List
from std.math import isfinite, round
from std.memory import Pointer
from rune_image.pixels.mod import Pixels
from rune_text_fonts.fallback import Route
from rune_text_types.engine_types import Feature, InlineBox, Variation
from rune_text_types.tt_boxes import SpanBoxRun
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import GenericFamily, Language
from rune_text_types.tt_pill import PillChip as PillChipTemplate, Replace as PillReplace
from rune_text_types.tt_span import LineHeightMode, PillMetrics, Span as TextSpan, SpanStyle
from rune_unicode.utf8 import is_boundary

comptime PillChip = PillChipTemplate[Pixels]
comptime DIRTY_INLINE_EXTRAS: UInt32 = 1 << 0
comptime DIRTY_SPAN_SPACING: UInt32 = 1 << 1
comptime DIRTY_SPAN_AXES: UInt32 = 1 << 2
comptime DIRTY_RESOLVED_STYLES: UInt32 = 1 << 3
comptime DIRTY_ZERO_SPACING: UInt32 = 1 << 4
comptime SCRATCH_CAP_LIMIT: Int = 256


def _family_equal(a: FontFamilyName, b: FontFamilyName) -> Bool:
    match a:
        case FontFamilyName.Named(name_a):
            match b:
                case FontFamilyName.Named(name_b):
                    return name_a == name_b
                case FontFamilyName.Generic(_):
                    return False
        case FontFamilyName.Generic(generic_a):
            match b:
                case FontFamilyName.Generic(generic_b):
                    return generic_a == generic_b
                case FontFamilyName.Named(_):
                    return False


struct FamilyStack(Movable):
    """Family candidates with the explicit prefix retained separately from fallback tails."""

    var items: List[FontFamilyName]
    var explicit_count: Int
    var shared_id: UInt64

    def __init__(out self):
        self.items = List[FontFamilyName]()
        self.explicit_count = 0
        self.shared_id = 0

    def __init__(out self, names: Span[FontFamilyName, _]):
        self.items = List[FontFamilyName](capacity=len(names))
        for name in names:
            self.items.append(name.copy())
        self.explicit_count = len(self.items)
        self.shared_id = 0

    @staticmethod
    def from_slice(names: Span[FontFamilyName, _]) -> FamilyStack:
        return FamilyStack(names)

    @staticmethod
    def with_prefix(names: Span[FontFamilyName, _], explicit_count: Int) -> FamilyStack:
        var stack = FamilyStack(names)
        stack.set_explicit_len(explicit_count)
        return stack^

    def push(mut self, name: FontFamilyName):
        var all_explicit = self.explicit_count == len(self.items)
        self.items.append(name.copy())
        if all_explicit:
            self.explicit_count = len(self.items)
        # A mutation creates an owned stack. The cache assigns a new identity after rebuilding.
        self.shared_id = 0

    def as_slice(ref self) -> Span[FontFamilyName, origin_of(self)]:
        var data = Pointer[FontFamilyName, origin_of(self)](
            unsafe_from_address=Int(self.items.unsafe_ptr())
        )
        return Span(unsafe_ptr=data, length=len(self.items))

    def copy(self) -> FamilyStack:
        var out = FamilyStack.from_slice(self.as_slice())
        out.explicit_count = self.explicit_len()
        out.shared_id = self.shared_id
        return out^

    def mark_shared(mut self, id: UInt64):
        self.shared_id = id

    def len(self) -> Int:
        return len(self.items)

    def is_empty(self) -> Bool:
        return len(self.items) == 0

    def explicit_len(self) -> Int:
        return min(max(self.explicit_count, 0), len(self.items))

    def tail_len(self) -> Int:
        return len(self.items) - self.explicit_len()

    def set_explicit_len(mut self, explicit: Int):
        self.explicit_count = min(max(explicit, 0), len(self.items))

    def equals(self, other: Self) -> Bool:
        if self.explicit_len() != other.explicit_len() or len(self.items) != len(other.items):
            return False
        for i in range(len(self.items)):
            if not _family_equal(self.items[i], other.items[i]):
                return False
        return True


@fieldwise_init
struct ShapedPill(Copyable, ImplicitlyCopyable):
    var idx: Int
    var range: Tuple[Int, Int]
    var lead: Float32
    var trail: Float32
    var stands: Optional[Tuple[Float32, Float32]]
    var bare_icon: Bool


def _clear_family_entries(mut values: List[Tuple[Tuple[Int, Int], FamilyStack]], limit: Int):
    values.clear()
    if values.capacity() > limit:
        var replacement = List[Tuple[Tuple[Int, Int], FamilyStack]](capacity=limit)
        values = replacement^


struct ResolvedSpanStyles(Movable):
    """Resolved span-level style values consumed by pure composition helpers."""

    var families: List[Tuple[Tuple[Int, Int], FamilyStack]]
    var family_primary_lens: List[Int]
    var features: List[Tuple[Tuple[Int, Int], List[Feature]]]
    var baselines: List[Tuple[Tuple[Int, Int], Float32, Bool]]
    var letter_spacings: List[Tuple[Tuple[Int, Int], Float32]]
    var locales: List[Tuple[Tuple[Int, Int], Language]]
    var scripts: List[Tuple[Tuple[Int, Int], FamilyStack]]
    var script_primary_lens: List[Int]
    var math_script: List[FontFamilyName]

    def __init__(out self):
        self.families = List[Tuple[Tuple[Int, Int], FamilyStack]]()
        self.family_primary_lens = List[Int]()
        self.features = List[Tuple[Tuple[Int, Int], List[Feature]]]()
        self.baselines = List[Tuple[Tuple[Int, Int], Float32, Bool]]()
        self.letter_spacings = List[Tuple[Tuple[Int, Int], Float32]]()
        self.locales = List[Tuple[Tuple[Int, Int], Language]]()
        self.scripts = List[Tuple[Tuple[Int, Int], FamilyStack]]()
        self.script_primary_lens = List[Int]()
        self.math_script = List[FontFamilyName]()

    def clear(mut self):
        _clear_family_entries(self.families, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.family_primary_lens, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.features, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.baselines, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.letter_spacings, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.locales, SCRATCH_CAP_LIMIT)
        _clear_family_entries(self.scripts, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.script_primary_lens, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.math_script, SCRATCH_CAP_LIMIT)

    def total_capacity(self) -> Int:
        var total = self.families.capacity() + self.family_primary_lens.capacity()
        total += self.features.capacity() + self.baselines.capacity()
        total += self.letter_spacings.capacity() + self.locales.capacity()
        total += self.scripts.capacity() + self.script_primary_lens.capacity()
        total += self.math_script.capacity()
        for i in range(len(self.families)):
            total += self.families[i][1].items.capacity()
        for i in range(len(self.features)):
            total += self.features[i][1].capacity()
        for i in range(len(self.scripts)):
            total += self.scripts[i][1].items.capacity()
        return total


struct ShapeScratch(Movable):
    """Pure reusable inline-extra and per-span axis/spacing inputs for compose."""

    var dirty: UInt32
    var pills: List[ShapedPill]
    var padded_boxes: List[Tuple[Int, Tuple[Int, Int], UInt32, UInt32]]
    var no_wrap: List[Tuple[Int, Int]]
    var placed_boxes: List[InlineBox]
    var zero_spacing: List[Tuple[Int, Int]]
    var span_spacing: List[Optional[Tuple[Float32, Float32]]]
    var span_axes: List[Optional[List[Variation]]]
    var resolved_styles: ResolvedSpanStyles

    def __init__(out self):
        self.dirty = 0
        self.pills = List[ShapedPill]()
        self.padded_boxes = List[Tuple[Int, Tuple[Int, Int], UInt32, UInt32]]()
        self.no_wrap = List[Tuple[Int, Int]]()
        self.placed_boxes = List[InlineBox]()
        self.zero_spacing = List[Tuple[Int, Int]]()
        self.span_spacing = List[Optional[Tuple[Float32, Float32]]]()
        self.span_axes = List[Optional[List[Variation]]]()
        self.resolved_styles = ResolvedSpanStyles()

    def populate_inline_extras(
        mut self,
        text: String,
        pills: Span[PillChip, _],
        span_boxes: Span[SpanBoxRun, _],
        no_wrap_ranges: Span[Tuple[UInt32, UInt32], _],
        style_size: Float32,
        scale: Float32,
    ):
        if len(pills) == 0 and len(span_boxes) == 0 and len(no_wrap_ranges) == 0:
            return
        self.dirty |= DIRTY_INLINE_EXTRAS
        self.pills.clear()
        var bytes = text.as_bytes()
        var metrics = PillMetrics.new(style_size)
        for idx in range(len(pills)):
            var pill = pills[idx].copy()
            var start = min(Int(pill.start), len(bytes))
            var end = min(Int(pill.end), len(bytes))
            if start >= end or not is_boundary(bytes, start) or not is_boundary(bytes, end):
                continue
            var has_newline = False
            for byte in bytes[start:end]:
                if byte == 10:
                    has_newline = True
                    break
            if has_newline:
                continue

            var replace = Optional[PillReplace]()
            if pill.bare:
                replace = pill.bare.value().replace
            var bare_icon = Bool(pill.bare) and not Bool(replace)
            var lead: Float32
            var trail = Float32(0.0)
            var stands = Optional[Tuple[Float32, Float32]]()
            if replace:
                var image = replace.value()
                var width = image.width if isfinite(image.width) else Float32(0.0)
                var ascent = image.ascent if isfinite(image.ascent) else Float32(0.0)
                var descent = image.descent if isfinite(image.descent) else Float32(0.0)
                var rise = image.rise if isfinite(image.rise) else Float32(0.0)
                lead = min(max(width * scale, 0.0), 1.0e7)
                ascent = max(ascent, 0.0)
                descent = max(descent, 0.0)
                stands = Optional[Tuple[Float32, Float32]]((
                    min(max((ascent + descent) * scale, 0.0), 1.0e7),
                    min(max((ascent + rise) * scale, -1.0e7), 1.0e7),
                ))
            elif pill.bare:
                var bare = pill.bare.value().copy()
                lead = max(round((bare.size + bare.gap) * scale), 0.0)
            else:
                var chip = metrics.for_chip(pill.margin_x, pill.pad_x)
                lead = max(round(chip.lead(pill.has_lead_visual()) * scale), 0.0)
                trail = max(round(chip.trail() * scale), 0.0)
            self.pills.append(ShapedPill(idx, (start, end), lead, trail, stands, bare_icon))

        self.padded_boxes.clear()
        for index in range(len(span_boxes)):
            var box = span_boxes[index]
            var lead = UInt32(round(box.style.pad_left() * scale))
            var trail = UInt32(round(box.style.pad_right() * scale))
            if lead == 0 and trail == 0:
                continue
            var start = min(Int(box.start), len(bytes))
            var end = min(Int(box.end), len(bytes))
            if start < end and is_boundary(bytes, start) and is_boundary(bytes, end):
                self.padded_boxes.append((index, (start, end), lead, trail))

        self.no_wrap.clear()
        for bounds in no_wrap_ranges:
            var start = min(Int(bounds[0]), len(bytes))
            var end = min(Int(bounds[1]), len(bytes))
            if start < end and is_boundary(bytes, start) and is_boundary(bytes, end):
                self.no_wrap.append((start, end))
        for i in range(1, len(self.no_wrap)):
            var at = i
            while at > 0 and self.no_wrap[at] < self.no_wrap[at - 1]:
                var swap = self.no_wrap[at]
                self.no_wrap[at] = self.no_wrap[at - 1]
                self.no_wrap[at - 1] = swap
                at -= 1
        var merged = List[Tuple[Int, Int]]()
        for bounds in self.no_wrap:
            if len(merged) > 0 and bounds[0] < merged[len(merged) - 1][1]:
                var prev = merged[len(merged) - 1]
                merged[len(merged) - 1] = (prev[0], max(prev[1], bounds[1]))
            else:
                merged.append(bounds)
        self.no_wrap = merged^

    def clear_for_reuse(mut self):
        if self.dirty == 0:
            return
        self.dirty = 0
        clear_vec_bounded(self.pills, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.padded_boxes, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.no_wrap, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.placed_boxes, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.zero_spacing, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.span_spacing, SCRATCH_CAP_LIMIT)
        clear_vec_bounded(self.span_axes, SCRATCH_CAP_LIMIT)
        self.resolved_styles.clear()

    def push_placed_box(mut self, box: InlineBox):
        self.dirty |= DIRTY_INLINE_EXTRAS
        self.placed_boxes.append(box)

    def push_span_spacing(mut self, value: Optional[Tuple[Float32, Float32]]):
        self.dirty |= DIRTY_SPAN_SPACING
        self.span_spacing.append(value)

    def push_span_axes(mut self, var value: Optional[List[Variation]]):
        self.dirty |= DIRTY_SPAN_AXES
        self.span_axes.append(value^)

    def push_zero_spacing(mut self, bounds: Tuple[Int, Int]):
        self.dirty |= DIRTY_ZERO_SPACING
        self.zero_spacing.append(bounds)

    def mark_resolved_styles_dirty(mut self):
        self.dirty |= DIRTY_RESOLVED_STYLES

    def total_capacity(self) -> Int:
        return (
            self.pills.capacity() + self.padded_boxes.capacity()
            + self.no_wrap.capacity() + self.placed_boxes.capacity()
            + self.zero_spacing.capacity() + self.span_spacing.capacity()
            + self.span_axes.capacity() + self.resolved_styles.total_capacity()
        )


def clear_vec_bounded[T: Copyable & Deinitable](mut values: List[T], limit: Int):
    values.clear()
    if values.capacity() > limit:
        var replacement = List[T](capacity=limit)
        values = replacement^
