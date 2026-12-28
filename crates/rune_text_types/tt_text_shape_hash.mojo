# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout-aware text/style hash, excluding paint-only span fields."""
from std.memory import bitcast
from rune_core.tok import Family, OpticalSize, TextStyle
from rune_text_types.tt_run_hash import KeyHasher
from rune_text_types.tt_span import Span as TextSpan

comptime _STYLE_K0: UInt64 = 0x9E37_79B9_7F4A_7C15
comptime _STYLE_K1: UInt64 = 0xBF58_476D_1CE4_E5B9
comptime _STYLE_K2: UInt64 = 0x94D0_49BB_1331_11EB
comptime _SPAN_SALT: UInt64 = 0x7370_616E_7300_0001


def _mix64(var x: UInt64) -> UInt64:
    x ^= x >> 30
    x *= _STYLE_K1
    x ^= x >> 27
    x *= _STYLE_K2
    return x ^ (x >> 31)


def _float_bits(value: Float32) -> UInt32:
    return bitcast[DType.uint32](value)


def _layout_span_hash(mut hasher: KeyHasher, span: TextSpan):
    var flags = UInt64(span.mono) | (UInt64(span.italic) << 1)
    flags |= UInt64(Bool(span.bg)) << 2
    flags |= UInt64(Bool(span.underline)) << 3
    flags |= UInt64(Bool(span.weight)) << 4
    flags |= UInt64(Bool(span.size)) << 5
    var weight_bits: UInt32 = 0
    var size_bits: UInt32 = 0
    var pad_bits: UInt32 = 0
    if span.weight:
        weight_bits = _float_bits(span.weight.value())
    if span.size:
        size_bits = _float_bits(span.size.value())
    if span.bg:
        pad_bits = _float_bits(span.bg_pad)
    hasher.write_u64(UInt64(span.start) | (UInt64(span.end) << 32))
    hasher.write_u64(flags | (UInt64(weight_bits) << 32))
    hasher.write_u64(UInt64(size_bits) | (UInt64(pad_bits) << 32))


def text_hash(
    text: StringSpan,
    spans: Span[TextSpan, _],
    style: TextStyle,
    scale: Float32,
    width: Optional[Float32] = None,
) -> UInt64:
    """Hashes text, layout-affecting spans, style, scale, and optional width like Rust."""
    var key = KeyHasher()
    key.write(text.as_bytes())
    var any_layout = False
    for span in spans:
        if span.affects_layout():
            if not any_layout:
                key.write_u64(_SPAN_SALT)
                any_layout = True
            _layout_span_hash(key, span)

    var family_tag: UInt64
    match style.family:
        case Family.Sans():
            family_tag = 0
        case Family.Mono():
            family_tag = 1
        case Family.SystemMono():
            family_tag = 2
        case Family.Named(_):
            family_tag = 3
    var optical_tag: UInt64 = 0
    var optical_bits: UInt32 = 0
    match style.optical_size:
        case OpticalSize.Auto():
            pass
        case OpticalSize.FontDefault():
            optical_tag = 1
        case OpticalSize.Fixed(size):
            optical_tag = 2
            optical_bits = _float_bits(size)
    var has_variations = style.variations.byte_length() != 0
    var has_features = style.features.byte_length() != 0
    var w0 = UInt64(_float_bits(style.size)) | (UInt64(_float_bits(style.weight)) << 32)
    var w1 = UInt64(_float_bits(style.line_height)) | (UInt64(_float_bits(style.tracking)) << 32)
    var w2 = UInt64(_float_bits(scale)) | (UInt64(Bool(width)) << 32) | (family_tag << 33)
    w2 |= UInt64(style.italic) << 35
    w2 |= optical_tag << 36
    w2 |= UInt64(has_variations) << 38
    w2 |= UInt64(has_features) << 39
    var acc = key.finish()
    acc = _mix64((acc + _STYLE_K0) ^ (w0 * _STYLE_K0))
    acc = _mix64((acc + _STYLE_K1) ^ (w1 * _STYLE_K1))
    acc = _mix64((acc + _STYLE_K2) ^ (w2 * _STYLE_K2))
    key = KeyHasher.from_state(acc)
    if width:
        key.write_u64(UInt64(_float_bits(width.value())))
    match style.family:
        case Family.Named(name):
            key.write(name.as_bytes())
        case _:
            pass
    if optical_tag == 2:
        key.write_u64(UInt64(optical_bits))
    if has_variations:
        key.write(style.variations.as_bytes())
    if has_features:
        key.write(style.features.as_bytes())
    return key.finish()
