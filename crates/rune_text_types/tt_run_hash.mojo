# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-cryptographic cache hashing for shared text runs."""
from std.memory import bitcast
from rune_core.tok import Family, OpticalSize, TextStyle

comptime SEED: UInt64 = 0x243F_6A88_85A3_08D3
comptime STYLE_K0: UInt64 = 0x9E37_79B9_7F4A_7C15
comptime STYLE_K1: UInt64 = 0xBF58_476D_1CE4_E5B9
comptime STYLE_K2: UInt64 = 0x94D0_49BB_1331_11EB
comptime HASH_K0: UInt64 = 0xA076_1D64_78BD_642F
comptime HASH_K1: UInt64 = 0xE703_7ED1_A0B4_28DB
comptime HASH_K2: UInt64 = 0x8EBC_6AF0_9C88_C6E3
comptime HASH_K3: UInt64 = 0x5899_65CC_7537_4CC3


def _mix64(var x: UInt64) -> UInt64:
    x ^= x >> 30
    x *= STYLE_K1
    x ^= x >> 27
    x *= STYLE_K2
    return x ^ (x >> 31)


def _rotate_left(x: UInt64, count: UInt64) -> UInt64:
    return (x << count) | (x >> (64 - count))


def _folded_mul(a: UInt64, b: UInt64) -> UInt64:
    var product = UInt128(a) * UInt128(b)
    return UInt64(product) ^ UInt64(product >> 64)


def _read_word[width: Int](bytes: Span[UInt8, _], at: Int) -> UInt64:
    var word: UInt64 = 0
    comptime for i in range(width):
        word |= UInt64(bytes[at + i]) << UInt64(8 * i)
    return word


def _lane[state_rotation: UInt64, word_rotation: UInt64](
    state: UInt64, a: UInt64, b: UInt64, key: UInt64,
) -> UInt64:
    return _folded_mul(a ^ state, b + key) ^ (_rotate_left(state, state_rotation) + (a + _rotate_left(b, word_rotation)))


@fieldwise_init
struct KeyHasher(Copyable, ImplicitlyCopyable):
    var _state: UInt64

    def __init__(out self):
        self._state = 0

    @staticmethod
    def from_state(state: UInt64) -> KeyHasher:
        return KeyHasher(state)

    def write_u64(mut self, word: UInt64):
        self._state = _mix64((self._state + SEED) ^ word)

    def finish(self) -> UInt64:
        return self._state

    def write(mut self, bytes: Span[UInt8, _]):
        var count = len(bytes)
        if count <= 16:
            var a: UInt64 = 0
            var b: UInt64 = 0
            if count >= 8:
                a = _read_word[8](bytes, 0)
                b = _read_word[8](bytes, count - 8)
            elif count >= 4:
                a = _read_word[4](bytes, 0)
                b = _read_word[4](bytes, count - 4)
            elif count > 0:
                a = (UInt64(bytes[0]) << 16) | (UInt64(bytes[count >> 1]) << 8) | UInt64(bytes[count - 1])
            var state = self._state
            self._state = _folded_mul(state ^ a ^ HASH_K0, (b + HASH_K1) ^ UInt64(count)) ^ (
                _rotate_left(state, 27) + (a + _rotate_left(b, 13))
            )
            return
        var s0 = self._state ^ HASH_K0
        var s1 = self._state + HASH_K1
        var at = 0
        while count - at >= 32:
            s0 = _lane[27, 13](s0, _read_word[8](bytes, at), _read_word[8](bytes, at + 8), HASH_K2)
            s1 = _lane[31, 17](s1, _read_word[8](bytes, at + 16), _read_word[8](bytes, at + 24), HASH_K3)
            at += 32
        var remaining = count - at
        if remaining >= 17:
            s0 = _lane[27, 13](s0, _read_word[8](bytes, at), _read_word[8](bytes, at + 8), HASH_K2)
            s1 = _lane[31, 17](s1, _read_word[8](bytes, count - 16), _read_word[8](bytes, count - 8), HASH_K3)
        elif remaining > 0:
            var t0 = _read_word[8](bytes, count - 16)
            var t1 = _read_word[8](bytes, count - 8)
            s0 = _folded_mul(s0 ^ t0, HASH_K2) ^ (_rotate_left(s0, 27) + t0)
            s1 = _folded_mul(s1 ^ t1, HASH_K3) ^ (_rotate_left(s1, 31) + t1)
        self._state = _folded_mul(s0 ^ UInt64(count), HASH_K2) ^ _folded_mul(s1 ^ HASH_K1, HASH_K3) ^ (
            _rotate_left(s0, 19) + s1
        )


def _bits(value: Float32) -> UInt64:
    return UInt64(bitcast[DType.uint32](value))


def _plain_style_key(style: TextStyle, scale: Float32) -> UInt64:
    # The plain style key starts with the same empty byte write as text_hash.
    var empty = StringSpan("")
    var key = KeyHasher()
    key.write(empty.as_bytes())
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
    var optical_bits: UInt64 = 0
    match style.optical_size:
        case OpticalSize.Auto():
            pass
        case OpticalSize.FontDefault():
            optical_tag = 1
        case OpticalSize.Fixed(size):
            optical_tag = 2
            optical_bits = _bits(size)
    var has_variations = style.variations.byte_length() != 0
    var has_features = style.features.byte_length() != 0
    var w0 = _bits(style.size) | (_bits(style.weight) << 32)
    var w1 = _bits(style.line_height) | (_bits(style.tracking) << 32)
    var w2 = _bits(scale) | (family_tag << 33) | (UInt64(style.italic) << 35) | (optical_tag << 36) | (
        UInt64(has_variations) << 38
    ) | (UInt64(has_features) << 39)
    var state = _mix64((key.finish() + STYLE_K0) ^ (w0 * STYLE_K0))
    state = _mix64((state + STYLE_K1) ^ (w1 * STYLE_K1))
    state = _mix64((state + STYLE_K2) ^ (w2 * STYLE_K2))
    key = KeyHasher.from_state(state)
    match style.family:
        case Family.Named(name):
            key.write(name.as_bytes())
        case _:
            pass
    if optical_tag == 2:
        key.write_u64(optical_bits)
    if has_variations:
        key.write(style.variations.as_bytes())
    if has_features:
        key.write(style.features.as_bytes())
    return key.finish()


def run_hash(text: StringSpan) -> UInt64:
    var key = KeyHasher()
    key.write(text.as_bytes())
    # Rust hashes a str as bytes followed by a 0xFF terminator.
    key.write_u64(0xFF)
    return key.finish()


def run_key(run: UInt64, style: TextStyle, scale: Float32) -> UInt64:
    var key = KeyHasher()
    key.write_u64(run)
    key.write_u64(_plain_style_key(style, scale))
    return key.finish()
