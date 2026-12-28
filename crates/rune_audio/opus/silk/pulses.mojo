# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/pulses.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.2.7.8 SILK excitation pulse, shell, LSB and sign decoding.

Deviation: `decode_pulses` returns a fresh `MAX_FRAME_LEN` pulse list (Rust passes a caller array).
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.silk.arith import MAX_FRAME_LEN, shl, zeros32
from rune_audio.opus.silk.tables import (
    tbl_lsb_icdf,
    tbl_pulses_per_block_icdf,
    tbl_rate_levels_icdf,
    tbl_shell_code_offsets,
    tbl_shell_code_table_0,
    tbl_shell_code_table_1,
    tbl_shell_code_table_2,
    tbl_shell_code_table_3,
    tbl_sign_icdf,
)

comptime SHELL_BLOCK_LEN: Int = 16
comptime LOG2_SHELL_BLOCK_LEN: Int = 4
comptime MAX_SHELL_BLOCKS: Int = MAX_FRAME_LEN // SHELL_BLOCK_LEN
comptime MAX_PULSES: Int32 = 16
comptime ESCAPE_RATE_LEVEL: Int = 9
comptime MAX_LSHIFTS: Int = 10


def decode_pulses(
    mut rd: RangeDecoder, signal_type: Int32, quant_offset_type: Int32, frame_len: Int
) -> List[Int32]:
    var pulses = zeros32(MAX_FRAME_LEN)
    var sum_pulses = zeros32(MAX_SHELL_BLOCKS)
    var n_lshifts = zeros32(MAX_SHELL_BLOCKS)

    var voiced_idx = Int(signal_type >> 1)
    var rate_icdf = tbl_rate_levels_icdf()
    var rate_level = rd.dec_icdf_span(rate_icdf, voiced_idx * 9, voiced_idx * 9 + 9, 8)
    var n_blocks = (frame_len + SHELL_BLOCK_LEN // 2) >> LOG2_SHELL_BLOCK_LEN

    var pp = tbl_pulses_per_block_icdf()
    for i in range(n_blocks):
        var shifts: Int32 = 0
        var count = Int32(rd.dec_icdf_span(pp, rate_level * 18, rate_level * 18 + 18, 8))
        while count == MAX_PULSES + 1:
            shifts += 1
            var off = 0
            if Int(shifts) == MAX_LSHIFTS:
                off = 1
            count = Int32(
                rd.dec_icdf_span(pp, ESCAPE_RATE_LEVEL * 18 + off, ESCAPE_RATE_LEVEL * 18 + 18, 8)
            )
        sum_pulses[i] = count
        n_lshifts[i] = shifts

    var t0 = tbl_shell_code_table_0()
    var t1 = tbl_shell_code_table_1()
    var t2 = tbl_shell_code_table_2()
    var t3 = tbl_shell_code_table_3()
    var offs = tbl_shell_code_offsets()
    for i in range(n_blocks):
        if sum_pulses[i] > 0:
            shell_decode(pulses, i * SHELL_BLOCK_LEN, rd, sum_pulses[i], t0, t1, t2, t3, offs)

    var lsb = tbl_lsb_icdf()
    for i in range(n_blocks):
        var shifts = n_lshifts[i]
        if shifts > 0:
            for j in range(SHELL_BLOCK_LEN):
                var idx = i * SHELL_BLOCK_LEN + j
                for _ in range(Int(shifts)):
                    pulses[idx] = shl(pulses[idx], 1) + Int32(rd.dec_icdf_span(lsb, 0, 2, 8))
            # Mark the block non-zero so sign decoding still inspects LSB-only pulses.
            sum_pulses[i] = sum_pulses[i] | (shifts << 5)

    decode_signs(rd, pulses, n_blocks, signal_type, quant_offset_type, sum_pulses)
    return pulses^


def decode_split(
    mut children: List[Int32],
    c_off: Int,
    mut rd: RangeDecoder,
    total: Int32,
    table: List[UInt8],
    offs: List[UInt8],
):
    if total > 0:
        var off = Int(offs[Int(total)])
        var left = Int32(rd.dec_icdf_span(table, off, len(table), 8))
        children[c_off] = left
        children[c_off + 1] = total - left
    else:
        children[c_off] = 0
        children[c_off + 1] = 0


def shell_decode(
    mut pulses: List[Int32],
    base: Int,
    mut rd: RangeDecoder,
    total: Int32,
    t0: List[UInt8],
    t1: List[UInt8],
    t2: List[UInt8],
    t3: List[UInt8],
    offs: List[UInt8],
):
    var p3 = zeros32(2)
    var p2 = zeros32(4)
    var p1 = zeros32(8)
    var p0 = zeros32(16)

    decode_split(p3, 0, rd, total, t3, offs)
    for half in range(2):
        decode_split(p2, half * 2, rd, p3[half], t2, offs)
        for q in range(2):
            var i2 = half * 2 + q
            decode_split(p1, i2 * 2, rd, p2[i2], t1, offs)
            for leaf in range(2):
                var i1 = i2 * 2 + leaf
                decode_split(p0, i1 * 2, rd, p1[i1], t0, offs)
    for j in range(16):
        pulses[base + j] = p0[j]


def decode_signs(
    mut rd: RangeDecoder,
    mut pulses: List[Int32],
    n_blocks: Int,
    signal_type: Int32,
    quant_offset_type: Int32,
    sum_pulses: List[Int32],
):
    var sign_tbl = tbl_sign_icdf()
    var base = 7 * (Int(quant_offset_type) + (Int(signal_type) << 1))
    for i in range(n_blocks):
        var p = sum_pulses[i]
        if p > 0:
            var k = Int(p & 0x1F)
            if k > 6:
                k = 6
            var icdf = List[UInt8]()
            icdf.append(sign_tbl[base + k])
            icdf.append(0)
            for j in range(SHELL_BLOCK_LEN):
                var idx = i * SHELL_BLOCK_LEN + j
                if pulses[idx] > 0:
                    if rd.dec_icdf_span(icdf, 0, 2, 8) == 0:
                        pulses[idx] = -pulses[idx]
