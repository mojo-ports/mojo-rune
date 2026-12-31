# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape_styles/variations.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve CSS font variation settings, optical size, and hidden axes."""

from std.collections import List
from std.math import isfinite
from rune_core.tok import OpticalSize, TextStyle
from rune_text_types.engine_types import ByteTag, Variation
from rune_text_types.tt_css import parse_css_variation_list


def _has_tag(values: Span[Variation, _], tag: ByteTag) -> Bool:
    for value in values:
        if value.tag == tag:
            return True
    return False


def resolve_variations(
    style: TextStyle, size: Float32, axes: Span[Variation, _]
) -> Tuple[Optional[Variation], List[Variation]]:
    """Resolve style settings and hidden axes with an allocation-free plain-style fast path."""
    comptime OPSZ = ByteTag(111, 112, 115, 122)
    if style.variations.byte_length() == 0 and len(axes) == 0:
        var value = Optional[Float32]()
        match style.optical_size:
            case OpticalSize.Auto():
                value = Optional[Float32](size)
            case OpticalSize.Fixed(fixed):
                value = Optional[Float32](fixed)
            case _:
                pass
        if value and isfinite(value.value()) and value.value() > 0.0:
            return (Optional[Variation](Variation.new(OPSZ, value.value())), List[Variation]())
        return (None, List[Variation]())

    var settings = List[Variation]()
    for entry in parse_css_variation_list(style.variations):
        if entry:
            settings.append(entry.value())
    var value = Optional[Float32]()
    match style.optical_size:
        case OpticalSize.Auto():
            var existing = _has_tag(settings, OPSZ)
            if not existing:
                value = Optional[Float32](size)
        case OpticalSize.Fixed(fixed):
            var retained = List[Variation]()
            for entry in settings:
                if entry.tag != OPSZ:
                    retained.append(entry)
            settings = retained^
            value = Optional[Float32](fixed)
        case _:
            pass
    if value and isfinite(value.value()) and value.value() > 0.0:
        settings.append(Variation.new(OPSZ, value.value()))
    var base_len = len(settings)
    for axis in axes:
        var explicit = False
        for i in range(base_len):
            if settings[i].tag == axis.tag:
                explicit = True
                break
        if not explicit:
            settings.append(axis)
    return (None, settings^)
