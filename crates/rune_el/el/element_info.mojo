# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/element_info.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A whole `ElementInfo` to build from, so a stub doesn't break when Rune adds a field.

`impl Default for ElementInfo` is `element_info_default()`; `ElementInfo::stub(key)` is `element_info_stub(key)`."""
from rune_core.color import Color

from rune_el.runtime.elements.info import ElementInfo, ResolvedTextStyle
from rune_el.runtime.elements.inspect import FlexInfo


def element_info_default() -> ElementInfo:
    """A plain, fully opaque element at rest with no key: `el()` with nothing set, before layout (zero rects)."""
    var z4 = SIMD[DType.float32, 4](0.0)
    var z2 = SIMD[DType.float32, 2](0.0)
    return ElementInfo(
        Optional[String](),
        Optional[Tuple[String, String]](),
        Optional[Float64](),
        False,
        False,
        False,
        False,
        False,
        False,
        False,
        String(),
        Optional[String](),
        Optional[String](),
        String("group"),
        Optional[String](),
        Optional[String](),
        Optional[String](),
        z4,
        z4,
        1.0,
        1.0,
        1.0,
        0.0,
        0.0,
        0.0,
        Color.TRANSPARENT(),
        Optional[Color](),
        Optional[Color](),
        Optional[Color](),
        Optional[ResolvedTextStyle](),
        z4,
        z4,
        Optional[FlexInfo](FlexInfo.default()),
        Optional[Tuple[String, UInt64]](),
        Optional[SIMD[DType.float32, 2]](),
        False,
        False,
        False,
        False,
        SIMD[DType.bool, 2](fill=False),
        False,
        0.0,
        0.0,
        False,
        Optional[UInt64](),
        z4,
        False,
        False,
        False,
        z2,
        False,
        0,
        Optional[SIMD[DType.float32, 4]](),
        Optional[SIMD[DType.uint64, 2]](),
        Optional[SIMD[DType.uint64, 2]](),
        0.0,
        False,
        Optional[String](),
        Optional[String](),
        Optional[String](),
        Optional[UInt32](),
        Optional[Bool](),
        False,
        False,
        0.0,
        z2,
        False,
    )


def element_info_stub(key: String) -> ElementInfo:
    """The default element keyed `key` (its path is the key too)."""
    var info = element_info_default()
    info.path = key
    info.key = Optional[String](key)
    return info^
