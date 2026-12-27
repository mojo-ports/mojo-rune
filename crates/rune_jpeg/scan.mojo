# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Entropy-coded MCU and block decoders for sequential and progressive scans.

Blocks are decoded in place into per-component `List[Int16]` coefficient buffers (natural
order, `block_offset + 0..64`). The buffers start zeroed; sequential blocks are only written at
non-zero positions, which equals Rust's "clear then fill" because each block is decoded once.
"""

from rune_jpeg.huffman import BitReader, HuffmanTable, lookup_table
from rune_jpeg.idct import zz
from rune_jpeg.info import FrameHeader, MAX_COMPONENTS, ScanHeader


struct RestartState(Copyable):
    var interval: Int
    var remaining: Int
    var next_rst: Int

    def __init__(out self, restart_interval: Int):
        self.interval = restart_interval
        self.remaining = restart_interval
        self.next_rst = 0

    def step_if_due(
        mut self,
        mut br: BitReader[_],
        mut dc_preds: List[Int32],
        mut eob_run: Int,
        has_more: Bool,
    ) raises:
        if self.interval == 0:
            return
        self.remaining -= 1
        if self.remaining == 0 and has_more:
            br.consume_restart(self.next_rst)
            self.next_rst = (self.next_rst + 1) & 7
            self.remaining = self.interval
            for i in range(MAX_COMPONENTS):
                dc_preds[i] = 0
            eob_run = 0


def decode_block_sequential(
    mut br: BitReader[_],
    dc_huff: HuffmanTable,
    ac_huff: HuffmanTable,
    mut dc_pred: Int32,
    mut block: List[Int16],
    off: Int,
) raises -> Bool:
    """Decodes one sequential block; returns `True` if all AC coefficients are zero."""
    var s = dc_huff.decode(br)
    if s > 15:
        raise Error("InvalidHuffmanCode")
    var diff = br.receive_extend(s)
    dc_pred = dc_pred + Int32(diff)

    var first_rs = ac_huff.decode(br)
    var first_r = first_rs >> 4
    var first_s = first_rs & 0x0F
    if first_s == 0 and first_r != 15:
        block[off] = Int16(dc_pred)
        return True

    block[off] = Int16(dc_pred)
    var k = 1
    if first_s == 0:
        k += 16
    else:
        k += first_r
        if k >= 64:
            raise Error("InvalidScanData")
        block[off + zz(k)] = Int16(br.receive_extend(first_s))
        k += 1

    while k < 64:
        var rs = ac_huff.decode(br)
        var r = rs >> 4
        var ss = rs & 0x0F
        if ss == 0:
            if r == 15:
                if k + 16 > 63:
                    raise Error("InvalidScanData")
                k += 16
            else:
                break
        else:
            k += r
            if k >= 64:
                raise Error("InvalidScanData")
            block[off + zz(k)] = Int16(br.receive_extend(ss))
            k += 1
    return False


def decode_dc_first(
    mut br: BitReader[_],
    dc_huff: HuffmanTable,
    mut dc_pred: Int32,
    al: Int,
    mut block: List[Int16],
    off: Int,
) raises:
    var s = dc_huff.decode(br)
    if s > 15:
        raise Error("InvalidHuffmanCode")
    var diff = br.receive_extend(s)
    dc_pred = dc_pred + Int32(diff)
    block[off] = Int16(dc_pred << Int32(al))


def decode_dc_refine(mut br: BitReader[_], al: Int, mut block: List[Int16], off: Int) raises:
    var bit = Int16(br.read_bit())
    block[off] = block[off] | (bit << Int16(al))


def decode_ac_first(
    mut br: BitReader[_],
    ac_huff: HuffmanTable,
    ss: Int,
    se: Int,
    al: Int,
    mut eob_run: Int,
    mut block: List[Int16],
    off: Int,
) raises:
    if eob_run > 0:
        eob_run -= 1
        return
    var k = ss
    while k <= se:
        var rs = ac_huff.decode(br)
        var r = rs >> 4
        var s = rs & 0x0F
        if s == 0:
            if r == 15:
                if k + 16 > se:
                    raise Error("InvalidScanData")
                k += 16
            else:
                var run = 1 << r
                if r > 0:
                    run += br.read_bits(r)
                eob_run = run - 1
                break
        else:
            k += r
            if k > se:
                raise Error("InvalidScanData")
            var val = br.receive_extend(s)
            block[off + zz(k)] = Int16(Int32(val) << Int32(al))
            k += 1


def refine_nonzero(mut br: BitReader[_], mut block: List[Int16], idx: Int, p1: Int16, m1: Int16) raises:
    if br.read_bit() != 0 and (block[idx] & p1) == 0:
        if block[idx] >= 0:
            block[idx] = block[idx] + p1
        else:
            block[idx] = block[idx] + m1


def decode_ac_refine(
    mut br: BitReader[_],
    ac_huff: HuffmanTable,
    ss: Int,
    se: Int,
    al: Int,
    mut eob_run: Int,
    mut block: List[Int16],
    off: Int,
) raises:
    var p1 = Int16(1) << Int16(al)
    var m1 = Int16(-1) << Int16(al)
    var k = ss

    if eob_run == 0:
        while k <= se:
            var rs = ac_huff.decode(br)
            var r = rs >> 4
            var s = rs & 0x0F
            var new_val = Int16(0)
            if s != 0:
                if s != 1:
                    raise Error("InvalidScanData")
                new_val = p1 if br.read_bit() != 0 else m1
            elif r != 15:
                var run = 1 << r
                if r > 0:
                    run += br.read_bits(r)
                eob_run = run
                break

            while True:
                if k > se:
                    raise Error("InvalidScanData")
                var idx = off + zz(k)
                if block[idx] != 0:
                    refine_nonzero(br, block, idx, p1, m1)
                else:
                    if r == 0:
                        break
                    r -= 1
                k += 1
            if new_val != 0:
                block[off + zz(k)] = new_val
            k += 1

    if eob_run > 0:
        while k <= se:
            var idx = off + zz(k)
            if block[idx] != 0:
                refine_nonzero(br, block, idx, p1, m1)
            k += 1
        eob_run -= 1


def decode_scan_into_coeffs(
    mut br: BitReader[_],
    frame: FrameHeader,
    scan: ScanHeader,
    dc_huff: List[HuffmanTable],
    ac_huff: List[HuffmanTable],
    restart_interval: Int,
    mut coeffs: List[List[Int16]],
) raises:
    """Decodes a full scan into the MCU-padded per-component coefficient buffers."""
    var dc_preds = List[Int32](length=MAX_COMPONENTS, fill=0)
    var eob_run = 0
    var restart = RestartState(restart_interval)

    var is_progressive = scan.ss > 0 or scan.se < 63 or scan.ah > 0 or scan.al > 0
    if scan.num_components == 1:
        var sc = scan.components[0]
        var bc = frame.comp_blocks(sc.comp_idx)
        var bx_count = bc[0]
        var by_count = bc[1]
        var total_blocks = bx_count * by_count
        if total_blocks == 0:
            return
        # mode: 0 Seq, 1 DcFirst, 2 DcRefine, 3 AcFirst, 4 AcRefine
        var mode: Int
        if not is_progressive:
            lookup_table(dc_huff, sc.dc_table, False)
            lookup_table(ac_huff, sc.ac_table, True)
            mode = 0
        elif scan.ss == 0 and scan.ah == 0:
            lookup_table(dc_huff, sc.dc_table, False)
            mode = 1
        elif scan.ss == 0:
            mode = 2
        elif scan.ah == 0:
            lookup_table(ac_huff, sc.ac_table, True)
            mode = 3
        else:
            lookup_table(ac_huff, sc.ac_table, True)
            mode = 4
        var padded_bx = frame.padded_blocks(sc.comp_idx)[0]
        var ci = sc.comp_idx

        var seen = 0
        for by in range(by_count):
            for bx in range(bx_count):
                var off = (by * padded_bx + bx) * 64
                if mode == 0:
                    _ = decode_block_sequential(
                        br, dc_huff[sc.dc_table], ac_huff[sc.ac_table], dc_preds[ci], coeffs[ci], off
                    )
                elif mode == 1:
                    decode_dc_first(br, dc_huff[sc.dc_table], dc_preds[ci], scan.al, coeffs[ci], off)
                elif mode == 2:
                    decode_dc_refine(br, scan.al, coeffs[ci], off)
                elif mode == 3:
                    decode_ac_first(
                        br, ac_huff[sc.ac_table], scan.ss, scan.se, scan.al, eob_run, coeffs[ci], off
                    )
                else:
                    decode_ac_refine(
                        br, ac_huff[sc.ac_table], scan.ss, scan.se, scan.al, eob_run, coeffs[ci], off
                    )
                seen += 1
                restart.step_if_due(br, dc_preds, eob_run, seen < total_blocks)
        return

    # Interleaved scan (ns >= 2).
    var total_mcus = frame.mcus_x * frame.mcus_y
    if total_mcus == 0:
        return
    var checked = List[Bool](length=MAX_COMPONENTS, fill=False)

    var seen = 0
    for my in range(frame.mcus_y):
        for mx in range(frame.mcus_x):
            for si in range(scan.num_components):
                var sc = scan.components[si]
                var comp = frame.components[sc.comp_idx]
                var h = comp.h_samp
                var v = comp.v_samp
                if h == 0 or v == 0:
                    continue
                # tmode: 0 sequential, 1 dc first, 2 dc refine
                var tmode = 2
                if not (is_progressive and scan.ah != 0):
                    if not checked[si]:
                        lookup_table(dc_huff, sc.dc_table, False)
                        if not is_progressive:
                            lookup_table(ac_huff, sc.ac_table, True)
                        checked[si] = True
                    tmode = 1 if is_progressive else 0
                var padded_bx = frame.padded_blocks(sc.comp_idx)[0]
                var ci = sc.comp_idx
                for vy in range(v):
                    var by = my * v + vy
                    for hx in range(h):
                        var bx = mx * h + hx
                        var off = (by * padded_bx + bx) * 64
                        if tmode == 0:
                            _ = decode_block_sequential(
                                br,
                                dc_huff[sc.dc_table],
                                ac_huff[sc.ac_table],
                                dc_preds[ci],
                                coeffs[ci],
                                off,
                            )
                        elif tmode == 1:
                            decode_dc_first(
                                br, dc_huff[sc.dc_table], dc_preds[ci], scan.al, coeffs[ci], off
                            )
                        else:
                            decode_dc_refine(br, scan.al, coeffs[ci], off)
            seen += 1
            restart.step_if_due(br, dc_preds, eob_run, seen < total_mcus)
