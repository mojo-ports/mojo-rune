# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Seed-zero XXH64 fingerprint used to identify edit-hint text."""
comptime _P1: UInt64 = 0x9E37_79B1_85EB_CA87
comptime _P2: UInt64 = 0xC2B2_AE3D_27D4_EB4F
comptime _P3: UInt64 = 0x1656_67B1_9E37_79F9
comptime _P4: UInt64 = 0x85EB_CA77_C2B2_AE63
comptime _P5: UInt64 = 0x27D4_EB2F_1656_67C5

def _rotl(x: UInt64, n: UInt64) -> UInt64:
    return (x << n) | (x >> (UInt64(64) - n))

def _round(acc: UInt64, lane: UInt64) -> UInt64:
    return _rotl(acc + lane * _P2, UInt64(31)) * _P1

def _merge_round(acc: UInt64, value: UInt64) -> UInt64:
    return (acc ^ _round(UInt64(0), value)) * _P1 + _P4

def _merge_lanes(v1: UInt64, v2: UInt64, v3: UInt64, v4: UInt64) -> UInt64:
    var hash = _rotl(v1, UInt64(1)) + _rotl(v2, UInt64(7)) + _rotl(v3, UInt64(12)) + _rotl(v4, UInt64(18))
    hash = _merge_round(hash, v1)
    hash = _merge_round(hash, v2)
    hash = _merge_round(hash, v3)
    return _merge_round(hash, v4)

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

def _finalize_tail(mut hash: UInt64, bytes: Span[UInt8, _], var at: Int) -> UInt64:
    while len(bytes) - at >= 8:
        var lane = _round(UInt64(0), _read_u64(bytes, at))
        hash = _rotl(hash ^ lane, UInt64(27)) * _P1 + _P4
        at += 8
    if len(bytes) - at >= 4:
        var lane = _read_u32(bytes, at) * _P1
        hash = _rotl(hash ^ lane, UInt64(23)) * _P2 + _P3
        at += 4
    while at < len(bytes):
        hash = _rotl(hash ^ UInt64(bytes[at]) * _P5, UInt64(11)) * _P1
        at += 1
    hash ^= hash >> 33
    hash *= _P2
    hash ^= hash >> 29
    hash *= _P3
    hash ^= hash >> 32
    return hash

def fx_hash_bytes(bytes: Span[UInt8, _]) -> UInt64:
    """Seed-zero XXH64 fingerprint matching Rune's edit-hint helper."""
    var length = len(bytes)
    var hash: UInt64
    var at = 0
    if length >= 32:
        var v1 = _P1 + _P2
        var v2 = _P2
        var v3: UInt64 = 0
        var v4 = UInt64(0) - _P1
        while length - at >= 32:
            v1 = _round(v1, _read_u64(bytes, at))
            v2 = _round(v2, _read_u64(bytes, at + 8))
            v3 = _round(v3, _read_u64(bytes, at + 16))
            v4 = _round(v4, _read_u64(bytes, at + 24))
            at += 32
        hash = _merge_lanes(v1, v2, v3, v4)
    else:
        hash = _P5
    hash += UInt64(length)
    return _finalize_tail(hash, bytes, at)

def edit_text_hash(text: String) -> UInt64:
    return fx_hash_bytes(text.as_bytes())
