# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact 64-bit OwnedIcon content fingerprint for the 64-bit Rune target."""
from rune_text_types.tt_owned_icon_content import canonical_icon_view_bits

comptime _SEED1: UInt64 = 0x243F_6A88_85A3_08D3
comptime _SEED2: UInt64 = 0x1319_8A2E_0370_7344
comptime _PREVENT: UInt64 = 0xA409_3822_299F_31D0
comptime _K: UInt64 = 0xF135_7AEA_2E62_A9C5

def _mul_mix(a: UInt64, b: UInt64) -> UInt64:
    var product = UInt128(a) * UInt128(b)
    return UInt64(product) ^ UInt64(product >> 64)

def _read_u64(bytes: Span[UInt8, _], at: Int) -> UInt64:
    var value: UInt64 = 0
    for i in range(8):
        value |= UInt64(bytes[at + i]) << UInt64(i * 8)
    return value

def _read_u32(bytes: Span[UInt8, _], at: Int) -> UInt64:
    var value: UInt64 = 0
    for i in range(4):
        value |= UInt64(bytes[at + i]) << UInt64(i * 8)
    return value

def _hash_bytes(bytes: Span[UInt8, _]) -> UInt64:
    var length = len(bytes)
    var s0 = _SEED1
    var s1 = _SEED2
    if length <= 16:
        if length >= 8:
            s0 ^= _read_u64(bytes, 0)
            s1 ^= _read_u64(bytes, length - 8)
        elif length >= 4:
            s0 ^= _read_u32(bytes, 0)
            s1 ^= _read_u32(bytes, length - 4)
        elif length > 0:
            s0 ^= UInt64(bytes[0])
            s1 ^= (UInt64(bytes[length - 1]) << 8) | UInt64(bytes[length // 2])
    else:
        var at = 0
        var bulk_end = length - 1
        while bulk_end - at >= 16:
            var x = _read_u64(bytes, at)
            var y = _read_u64(bytes, at + 8)
            var mixed = _mul_mix(s0 ^ x, _PREVENT ^ y)
            s0 = s1
            s1 = mixed
            at += 16
        var suffix = length - 16
        s0 ^= _read_u64(bytes, suffix)
        s1 ^= _read_u64(bytes, suffix + 8)
    return _mul_mix(s0, s1) ^ UInt64(length)

def _add_to_hash(mut state: UInt64, value: UInt64) -> UInt64:
    return (state + value) * _K

def _write_string(mut state: UInt64, text: String) -> UInt64:
    state = _add_to_hash(state, _hash_bytes(text.as_bytes()))
    return _add_to_hash(state, UInt64(0xFF))

def owned_icon_content_hash(name: String, view: Float32, body: String) -> UInt64:
    """Hashes name, canonical view bits, and body using Rune's FxHasher sequence."""
    var state: UInt64 = 0
    state = _write_string(state, name)
    state = _add_to_hash(state, UInt64(canonical_icon_view_bits(view)))
    state = _write_string(state, body)
    return (state << 26) | (state >> 38)
