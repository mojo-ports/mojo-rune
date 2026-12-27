# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/gather.rs (pointer helpers for step 65)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounds-checked-once bulk helpers over `List` storage (the Mojo stand-in for Rust slice copies)."""

from std.os import abort


def copy_bytes(mut dst: List[UInt8], dst_off: Int, src: List[UInt8], src_off: Int, n: Int):
    if n <= 0:
        return
    if dst_off < 0 or src_off < 0 or dst_off + n > len(dst) or src_off + n > len(src):
        abort("copy_bytes out of range")
    var dp = dst.unsafe_ptr().unsafe_offset(dst_off)
    var sp = src.unsafe_ptr().unsafe_offset(src_off)
    var dq = dp.unsafe_bitcast[UInt64]()
    var sq = sp.unsafe_bitcast[UInt64]()
    var words = n // 8
    for i in range(words):
        dq.unsafe_offset(i)[] = sq.unsafe_offset(i)[]
    for i in range(words * 8, n):
        dp.unsafe_offset(i)[] = sp.unsafe_offset(i)[]
