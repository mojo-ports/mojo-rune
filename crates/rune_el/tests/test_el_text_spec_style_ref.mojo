# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/text_spec/style_ref.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ported: style_bits_eq_ref_parity_across_signed_zero_nan_and_fields. Blocked: el_font_and_set_style_* (needs TextSpec),
# four_slot_mru_* (needs Weak pointers and thread-local storage).
from std.testing import TestSuite, assert_true, assert_false
from std.memory import bitcast

from rune_core.tok import Family, OpticalSize, TextStyle, type_BODY
from rune_el.el.text_spec.style_ref import StyleRef, style_bits_eq_ref, style_bits_eq


def _f(bits: UInt32) -> Float32:
    return bitcast[DType.float32, 1](SIMD[DType.uint32, 1](bits))[0]


def test_style_bits_eq_ref_parity_across_signed_zero_nan_and_fields() raises:
    var base = type_BODY()
    var v = List[TextStyle]()
    v.append(base.copy())
    var s = base.copy(); s.size = 0.0; v.append(s^)
    s = base.copy(); s.size = -0.0; v.append(s^)
    s = base.copy(); s.weight = 0.0; v.append(s^)
    s = base.copy(); s.weight = -0.0; v.append(s^)
    s = base.copy(); s.line_height = -0.0; v.append(s^)
    s = base.copy(); s.tracking = -0.0; v.append(s^)
    s = base.copy(); s.optical_size = OpticalSize.Fixed(0.0); v.append(s^)
    s = base.copy(); s.optical_size = OpticalSize.Fixed(-0.0); v.append(s^)
    s = base.copy(); s.size = _f(0x7FC00000); v.append(s^)
    s = base.copy(); s.size = _f(0x7FC00001); v.append(s^)
    s = base.copy(); s.size = _f(0x7FC00002); v.append(s^)
    s = base.copy(); s.optical_size = OpticalSize.Fixed(_f(0x7FC00000)); v.append(s^)
    s = base.copy(); s.size = 15.0; v.append(s^)
    s = base.copy(); s.weight = 600.0; v.append(s^)
    s = base.copy(); s.family = Family.Mono(); v.append(s^)
    s = base.copy(); s.family = Family.SystemMono(); v.append(s^)
    s = base.copy(); s.family = Family.Named(String("Inter")); v.append(s^)
    s = base.copy(); s.family = Family.Named(String("Mono")); v.append(s^)
    s = base.copy(); s.line_height = 20.0; v.append(s^)
    s = base.copy(); s.tracking = 0.25; v.append(s^)
    s = base.copy(); s.variations = String("'wght' 500"); v.append(s^)
    s = base.copy(); s.features = String("'tnum' 1"); v.append(s^)
    s = base.copy(); s.optical_size = OpticalSize.FontDefault(); v.append(s^)
    s = base.copy(); s.optical_size = OpticalSize.Fixed(13.0); v.append(s^)
    s = base.copy(); s.italic = True; v.append(s^)
    for i in range(len(v)):
        assert_true(style_bits_eq_ref(v[i], v[i]))
        for j in range(len(v)):
            assert_true(style_bits_eq_ref(v[i], v[j]) == style_bits_eq(v[i], v[j]))
    var a = base.copy(); a.tracking = 0.0
    var b = base.copy(); b.tracking = -0.0
    assert_false(style_bits_eq_ref(a, b))
    a = base.copy(); a.size = _f(0x7FC00001)
    b = base.copy(); b.size = _f(0x7FC00002)
    assert_false(style_bits_eq_ref(a, b))
    a = base.copy(); a.size = _f(0x7FC00000)
    b = base.copy(); b.size = _f(0x7FC00000)
    assert_true(style_bits_eq_ref(a, b))


def test_style_ref_body_is_none_and_custom_boxes() raises:
    var r = StyleRef.from_style(type_BODY())
    assert_true(r.is_none())
    var c = TextStyle(16.0, 600.0)
    var rc = StyleRef.from_style(c)
    assert_false(rc.is_none())
    assert_true(rc.matches(c))
    assert_false(r.matches(c))
    var cp = rc.copy()
    assert_true(StyleRef.ptr_eq(rc, cp))
    assert_true(StyleRef.ptr_eq(r, StyleRef.NONE()))
    assert_true(StyleRef.from_style(type_BODY()).is_none())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
