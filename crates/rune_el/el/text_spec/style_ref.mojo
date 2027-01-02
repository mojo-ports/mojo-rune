# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/text_spec/style_ref.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact reference to a shared `TextStyle` for `TextSpec` (`StyleRef`), plus the bitwise style equality
(`style_bits_eq_ref`, `style_bits_eq`) and the FxHash-style `hash_style_bits` / `style_tag` helpers.

`StyleRef` is `Optional[ArcPointer[StyleBox]]`; `None` is `type_::BODY`.

Deviations (blocked on Mojo 1.3, not ported): upstream interns styles in a thread-local 4-slot MRU plus a 128-slot
table of `Weak<StyleBox>`. Mojo's `ArcPointer` has no weak pointer and the port has no thread-local storage, so
`StyleRef.from_style` allocates a fresh box per non-BODY style and `ptr_eq` compares box identity (two separately built
equal styles are therefore not `ptr_eq`). The interner tests (`four_slot_mru_*`) and the `El` based test
(`el_font_and_set_style_*`, needs `TextSpec`) are not ported. `Family::Named(&'static str)` is a `String`, so
`str_eq_fast` is plain string equality."""
from std.memory import ArcPointer, bitcast

from rune_core.tok import Family, OpticalSize, TextStyle, type_BODY


comptime MRU_SLOTS = 4
comptime CACHE_SLOTS = 128
comptime PROBE_LEN = 4
comptime FX_K: UInt64 = 0x517CC1B727220A95


@always_inline
def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32, 1](SIMD[DType.float32, 1](x))[0]


@always_inline
def style_tag(s: TextStyle) -> UInt64:
    return UInt64(_bits(s.size)) | (UInt64(_bits(s.weight)) << 32)


@always_inline
def _rotl(x: UInt64, n: Int) -> UInt64:
    return (x << UInt64(n)) | (x >> UInt64(64 - n))


@always_inline
def fx_word(h: UInt64, word: UInt64) -> UInt64:
    return (_rotl(h, 5) ^ word) * FX_K


def fx_bytes(h0: UInt64, s: String) -> UInt64:
    var h = h0
    var b = s.as_bytes()
    var n = len(b)
    var i = 0
    while i + 8 <= n:
        var w: UInt64 = 0
        for k in range(8):
            w |= UInt64(b[i + k]) << UInt64(k * 8)
        h = fx_word(h, w)
        i += 8
    if i < n:
        var tail: UInt64 = 0
        var k = 0
        while i + k < n:
            tail |= UInt64(b[i + k]) << UInt64(k * 8)
            k += 1
        h = fx_word(h, tail)
    return fx_word(h, UInt64(n))


def optical_bits_eq(a: OpticalSize, b: OpticalSize) -> Bool:
    match a:
        case OpticalSize.Auto():
            match b:
                case OpticalSize.Auto():
                    return True
                case _:
                    return False
        case OpticalSize.FontDefault():
            match b:
                case OpticalSize.FontDefault():
                    return True
                case _:
                    return False
        case OpticalSize.Fixed(x):
            match b:
                case OpticalSize.Fixed(y):
                    return _bits(x) == _bits(y)
                case _:
                    return False


def family_eq_fast(a: Family, b: Family) -> Bool:
    return a == b


def style_bits_eq_ref(a: TextStyle, b: TextStyle) -> Bool:
    """Bitwise equality: `-0.0 != 0.0` and NaNs with equal bits are equal."""
    return (
        _bits(a.size) == _bits(b.size)
        and _bits(a.weight) == _bits(b.weight)
        and _bits(a.line_height) == _bits(b.line_height)
        and _bits(a.tracking) == _bits(b.tracking)
        and a.italic == b.italic
        and optical_bits_eq(a.optical_size, b.optical_size)
        and family_eq_fast(a.family, b.family)
        and a.variations == b.variations
        and a.features == b.features
    )


def style_bits_eq(a: TextStyle, b: TextStyle) -> Bool:
    return style_bits_eq_ref(a, b)


def hash_style_bits(s: TextStyle) -> Int:
    var opt_tag: UInt64 = 0
    var opt_bits: UInt32 = 0
    match s.optical_size:
        case OpticalSize.Auto():
            opt_tag = 0
        case OpticalSize.FontDefault():
            opt_tag = 1
        case OpticalSize.Fixed(v):
            opt_tag = 2
            opt_bits = _bits(v)
    var fam_tag: UInt64 = 0
    var fam_name = String("")
    var has_name = False
    match s.family:
        case Family.Sans():
            fam_tag = 0
        case Family.Mono():
            fam_tag = 1
        case Family.SystemMono():
            fam_tag = 2
        case Family.Named(name):
            fam_tag = 3
            fam_name = name
            has_name = True
    var w0 = UInt64(_bits(s.size)) | (UInt64(_bits(s.weight)) << 32)
    var w1 = UInt64(_bits(s.line_height)) | (UInt64(_bits(s.tracking)) << 32)
    var has_var = UInt64(1) if s.variations.byte_length() > 0 else UInt64(0)
    var has_feat = UInt64(1) if s.features.byte_length() > 0 else UInt64(0)
    var w2 = (
        UInt64(1 if s.italic else 0)
        | (opt_tag << 1)
        | (fam_tag << 3)
        | (has_var << 5)
        | (has_feat << 6)
        | (UInt64(opt_bits) << 32)
    )
    var h = fx_word(fx_word(fx_word(0, w0), w1), w2)
    if has_name:
        h = fx_bytes(h, fam_name)
    if s.variations.byte_length() > 0:
        h = fx_bytes(h, s.variations)
    if s.features.byte_length() > 0:
        h = fx_bytes(h, s.features)
    return Int((h ^ (h >> 32)) & UInt64(CACHE_SLOTS - 1))


struct StyleBox(Copyable):
    """Wrapper so `TextSpec` can expose `spec.style`."""

    var style: TextStyle

    def __init__(out self, var style: TextStyle):
        self.style = style^


struct StyleRef(Copyable):
    """Compact reference to a `StyleBox`; `None` represents `type_::BODY`."""

    var rc: Optional[ArcPointer[StyleBox]]

    def __init__(out self):
        self.rc = None

    @staticmethod
    def NONE() -> StyleRef:
        return StyleRef()

    def as_style(self) -> TextStyle:
        """`as_box().style`."""
        if self.rc:
            return self.rc.value()[].style.copy()
        return type_BODY()

    def is_none(self) -> Bool:
        return not self.rc

    @staticmethod
    def ptr_eq(a: StyleRef, b: StyleRef) -> Bool:
        if not a.rc and not b.rc:
            return True
        if a.rc and b.rc:
            return a.rc.value() is b.rc.value()
        return False

    def matches(self, style: TextStyle) -> Bool:
        return self.matches_ref(style)

    def matches_ref(self, style: TextStyle) -> Bool:
        return style_bits_eq_ref(self.as_style(), style)

    def reuse_or_intern(self, style: TextStyle) -> StyleRef:
        if self.matches_ref(style):
            return self.copy()
        return StyleRef.from_style_ref(style)

    @staticmethod
    def from_style(style: TextStyle) -> StyleRef:
        return StyleRef.from_style_ref(style)

    @staticmethod
    def from_style_ref(style: TextStyle) -> StyleRef:
        if style_bits_eq_ref(style, type_BODY()):
            return StyleRef.NONE()
        return StyleRef.intern_non_body(style)

    @staticmethod
    def intern_non_body(style: TextStyle) -> StyleRef:
        """Boxes `style` (no shared interner; see the module note)."""
        var r = StyleRef()
        r.rc = Optional[ArcPointer[StyleBox]](ArcPointer[StyleBox](StyleBox(style.copy())))
        return r^
