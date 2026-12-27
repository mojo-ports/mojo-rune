# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""On-demand font descriptors with family, weight, style, and scalar-range matching."""
from std.math import isfinite


@fieldwise_init
struct LazyFont:
    var family: Optional[String]
    var url: String
    var has_weight: Bool
    var weight_min: Float32
    var weight_max: Float32
    var italic: Optional[Bool]
    var unicode_ranges: List[Tuple[UInt32, UInt32]]

    @staticmethod
    def for_family(family: String, url: String) -> LazyFont:
        return LazyFont(Optional(family), url, False, 0.0, 0.0, None, List[Tuple[UInt32, UInt32]]())

    @staticmethod
    def for_ranges(url: String, ranges: Span[Tuple[UInt32, UInt32], _]) -> LazyFont:
        var copied = List[Tuple[UInt32, UInt32]]()
        for range in ranges:
            copied.append(range)
        return LazyFont(None, url, False, 0.0, 0.0, None, copied^)

    def set_family(mut self, family: String):
        self.family = Optional(family)

    def set_weight(mut self, weight: Float32):
        self.has_weight = True
        self.weight_min = weight
        self.weight_max = weight

    def set_weight_range(mut self, low: Float32, high: Float32):
        self.has_weight = True
        self.weight_min = low
        self.weight_max = high

    def set_italic(mut self, italic: Bool):
        self.italic = Optional(italic)

    def set_unicode_ranges(mut self, ranges: Span[Tuple[UInt32, UInt32], _]):
        self.unicode_ranges.clear()
        for range in ranges:
            self.unicode_ranges.append(range)

    def matches_weight(self, weight: Float32) -> Bool:
        if not self.has_weight:
            return True
        return isfinite(weight) and self.weight_min <= weight and weight <= self.weight_max

    def matches_italic(self, italic: Bool) -> Bool:
        if not self.italic:
            return True
        return self.italic.value() == italic

    def matches_codepoint(self, codepoint: UInt32) -> Bool:
        if len(self.unicode_ranges) == 0:
            return True
        for range in self.unicode_ranges:
            if range[0] <= codepoint and codepoint <= range[1]:
                return True
        return False

    def matches_family(self, requested: String) -> Bool:
        if not self.family:
            return True
        var wanted = self.family.value().as_bytes()
        var actual = requested.as_bytes()
        if len(wanted) != len(actual):
            return False
        for i in range(len(wanted)):
            var a = wanted[i]
            var b = actual[i]
            if a >= 65 and a <= 90:
                a += 32
            if b >= 65 and b <= 90:
                b += 32
            if a != b:
                return False
        return True
