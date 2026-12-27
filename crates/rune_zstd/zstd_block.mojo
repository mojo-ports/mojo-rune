# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/block.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 8878 block decoding (Raw, RLE, Compressed: literals, sequences, repeat offsets).
Deviation: the "fast refill" and capacity-based fast-limit paths are not ported; every emit is checked
against the block and output limits (the same accept/reject behaviour). Errors: see zstd_error."""

from rune_zstd.zstd_error import INT_MAX
from rune_zstd.zstd_fse import (
    CodeTables,
    FseEntry,
    FseRead,
    MAX_LL_LOG,
    MAX_LL_SYM,
    MAX_ML_LOG,
    MAX_ML_SYM,
    MAX_OF_LOG,
    MAX_OF_SYM,
    PREDEF_LL_LOG,
    PREDEF_ML_LOG,
    PREDEF_OF_LOG,
    RevBitReader,
    fse_from_probs,
    fse_read,
    predef_ll,
    predef_ml,
    predef_of,
)
from rune_zstd.zstd_huffman import HuffTable


enum BlockType(Copyable, ImplicitlyCopyable):
    case Raw
    case Rle
    case Compressed


struct BlockHeader(Copyable):
    var last: Bool
    var kind: BlockType
    var size: Int

    def __init__(out self, last: Bool, kind: BlockType, size: Int):
        self.last = last
        self.kind = kind
        self.size = size

    @staticmethod
    def parse(b0: UInt8, b1: UInt8, b2: UInt8, max_block_size: Int) raises -> BlockHeader:
        var bh = Int(b0) | (Int(b1) << 8) | (Int(b2) << 16)
        var last = (bh & 1) != 0
        var k = (bh >> 1) & 3
        var kind: BlockType
        if k == 0:
            kind = BlockType.Raw
        elif k == 1:
            kind = BlockType.Rle
        elif k == 2:
            kind = BlockType.Compressed
        else:
            raise Error("InvalidBlockType")
        var size = bh >> 3
        if size > max_block_size:
            raise Error("BlockSizeTooLarge block_size=" + String(size) + " max_block_size=" + String(max_block_size))
        return BlockHeader(last, kind, size)

    def payload_len(self) -> Int:
        match self.kind:
            case BlockType.Rle:
                return 1
            case BlockType.Raw:
                return self.size
            case BlockType.Compressed:
                return self.size


@fieldwise_init
struct SeqDecEntry(Copyable, ImplicitlyCopyable):
    var val_base: Int
    var next_base: Int
    var ext_bits: Int
    var nb_bits: Int


# Sequence kinds.
comptime KIND_LL: Int = 0
comptime KIND_OF: Int = 1
comptime KIND_ML: Int = 2


def _bake(t: CodeTables, kind: Int, e: FseEntry) raises -> SeqDecEntry:
    var sym = e.symbol
    if kind == KIND_LL and sym <= MAX_LL_SYM:
        return SeqDecEntry(t.ll_base[sym], e.baseline, t.ll_bits[sym], e.nb_bits)
    if kind == KIND_OF and sym <= MAX_OF_SYM:
        return SeqDecEntry(1 << sym, e.baseline, sym, e.nb_bits)
    if kind == KIND_ML and sym <= MAX_ML_SYM:
        return SeqDecEntry(t.ml_base[sym], e.baseline, t.ml_bits[sym], e.nb_bits)
    raise Error("InvalidSequences")


def _bake_predef(t: CodeTables, kind: Int, probs: List[Int], log: Int) raises -> List[SeqDecEntry]:
    var entries = fse_from_probs(probs, log)
    var out = List[SeqDecEntry]()
    for i in range(len(entries)):
        out.append(_bake(t, kind, entries[i]))
    return out^


# SeqSlot.active values (Rust SeqActive).
comptime ACTIVE_NONE: Int = 0
comptime ACTIVE_PREDEF: Int = 1
comptime ACTIVE_RLE: Int = 2
comptime ACTIVE_CUSTOM: Int = 3


struct SeqSlot(Copyable):
    """The active table always lives in `table` (one list reused for all modes)."""

    var active: Int
    var log: Int
    var table: List[SeqDecEntry]

    def __init__(out self):
        self.active = ACTIVE_NONE
        self.log = 0
        self.table = List[SeqDecEntry]()


struct FrameState(Copyable):
    """Per-frame decoder entropy tables and repeat offsets."""

    var huff: HuffTable
    var ll: SeqSlot
    var of: SeqSlot
    var ml: SeqSlot
    var rep0: Int
    var rep1: Int
    var rep2: Int
    var tables: CodeTables
    var fast: Bool
    var predef_ll_t: List[SeqDecEntry]
    var predef_of_t: List[SeqDecEntry]
    var predef_ml_t: List[SeqDecEntry]

    def __init__(out self, fast: Bool = True) raises:
        self.fast = fast
        self.huff = HuffTable()
        self.ll = SeqSlot()
        self.of = SeqSlot()
        self.ml = SeqSlot()
        self.rep0 = 1
        self.rep1 = 4
        self.rep2 = 8
        self.tables = CodeTables()
        self.predef_ll_t = _bake_predef(self.tables, KIND_LL, predef_ll(), PREDEF_LL_LOG)
        self.predef_of_t = _bake_predef(self.tables, KIND_OF, predef_of(), PREDEF_OF_LOG)
        self.predef_ml_t = _bake_predef(self.tables, KIND_ML, predef_ml(), PREDEF_ML_LOG)


def reserve_emit(
    block_emitted: Int, add: Int, max_block_size: Int, prior_total: Int, max_output_bytes: Int
) raises -> Int:
    """Limit checks of the Rust `reserve_emit`; returns the new per-block total."""
    var new_block = block_emitted + add
    if new_block > max_block_size:
        raise Error("BlockSizeTooLarge block_size=" + String(new_block) + " max_block_size=" + String(max_block_size))
    var new_total = prior_total + new_block
    if new_total > max_output_bytes:
        raise Error("OutputLimitExceeded needed=" + String(new_total))
    return new_block


def decode_block(
    header: BlockHeader,
    payload: List[UInt8],
    window_size: Int,
    max_block_size: Int,
    frame_start: Int,
    prior_total: Int,
    max_output_bytes: Int,
    mut state: FrameState,
    mut literals: List[UInt8],
    mut out: List[UInt8],
) raises -> Int:
    """Decode one block whose exact payload bytes are in `payload`; appends to `out`; returns bytes emitted."""
    match header.kind:
        case BlockType.Raw:
            if len(payload) < header.size:
                raise Error("UnexpectedEof")
            _ = reserve_emit(0, header.size, max_block_size, prior_total, max_output_bytes)
            for i in range(header.size):
                out.append(payload[i])
            return header.size
        case BlockType.Rle:
            if len(payload) == 0:
                raise Error("UnexpectedEof")
            var byte = payload[0]
            _ = reserve_emit(0, header.size, max_block_size, prior_total, max_output_bytes)
            for _ in range(header.size):
                out.append(byte)
            return header.size
        case BlockType.Compressed:
            if len(payload) < header.size:
                raise Error("UnexpectedEof")
            var block = List[UInt8]()
            for i in range(header.size):
                block.append(payload[i])
            var lit_used = _decode_literals(block, max_block_size, state.huff, literals, state.fast)
            return _decode_sequences(
                block,
                lit_used,
                literals,
                state,
                frame_start,
                window_size,
                max_block_size,
                prior_total,
                max_output_bytes,
                out,
            )


def _sub(data: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var r = List[UInt8]()
    for i in range(a, b):
        r.append(data[i])
    return r^


def _decode_literals(
    block: List[UInt8], max_block_size: Int, mut huff: HuffTable, mut literals: List[UInt8], fast: Bool
) raises -> Int:
    literals.clear()
    var n = len(block)
    if n == 0:
        raise Error("InvalidLiterals")
    var h0 = Int(block[0])
    var lit_type = h0 & 3
    var size_fmt = (h0 >> 2) & 3
    if lit_type <= 1:
        var regen: Int
        var hdr_len: Int
        if size_fmt == 0 or size_fmt == 2:
            regen = h0 >> 3
            hdr_len = 1
        elif size_fmt == 1:
            if n < 2:
                raise Error("InvalidLiterals")
            regen = ((Int(block[0]) | (Int(block[1]) << 8)) >> 4) & 0x0FFF
            hdr_len = 2
        else:
            if n < 3:
                raise Error("InvalidLiterals")
            var v = Int(block[0]) | (Int(block[1]) << 8) | (Int(block[2]) << 16)
            regen = (v >> 4) & 0x0FFFFF
            hdr_len = 3
        if regen > max_block_size:
            raise Error("BlockSizeTooLarge block_size=" + String(regen) + " max_block_size=" + String(max_block_size))
        if lit_type == 0:
            var end = hdr_len + regen
            if end > n:
                raise Error("InvalidLiterals")
            for i in range(hdr_len, end):
                literals.append(block[i])
            return end
        if hdr_len >= n:
            raise Error("InvalidLiterals")
        var byte = block[hdr_len]
        for _ in range(regen):
            literals.append(byte)
        return hdr_len + 1

    var single_stream: Bool
    var regen: Int
    var comp: Int
    var hdr_len: Int
    if size_fmt == 0 or size_fmt == 1:
        if n < 3:
            raise Error("InvalidLiterals")
        var v = (Int(block[0]) | (Int(block[1]) << 8) | (Int(block[2]) << 16)) >> 4
        single_stream = size_fmt == 0
        regen = v & 0x3FF
        comp = (v >> 10) & 0x3FF
        hdr_len = 3
    elif size_fmt == 2:
        if n < 4:
            raise Error("InvalidLiterals")
        var v = (Int(block[0]) | (Int(block[1]) << 8) | (Int(block[2]) << 16) | (Int(block[3]) << 24)) >> 4
        single_stream = False
        regen = v & 0x3FFF
        comp = (v >> 14) & 0x3FFF
        hdr_len = 4
    else:
        if n < 5:
            raise Error("InvalidLiterals")
        var v = (
            Int(block[0])
            | (Int(block[1]) << 8)
            | (Int(block[2]) << 16)
            | (Int(block[3]) << 24)
            | (Int(block[4]) << 32)
        ) >> 4
        single_stream = False
        regen = v & 0x03FFFF
        comp = (v >> 18) & 0x03FFFF
        hdr_len = 5
    if regen > max_block_size:
        raise Error("BlockSizeTooLarge block_size=" + String(regen) + " max_block_size=" + String(max_block_size))
    var end = hdr_len + comp
    if end > n:
        raise Error("InvalidLiterals")
    var payload = _sub(block, hdr_len, end)
    var stream_start: Int
    if lit_type == 2:
        stream_start = huff.read_into(payload)
    else:
        if huff.is_empty():
            raise Error("MissingHuffmanTable")
        stream_start = 0
    if stream_start > len(payload):
        raise Error("InvalidHuffmanTable")
    var streams = _sub(payload, stream_start, len(payload))
    if single_stream:
        huff.decode_stream(streams, literals, regen, fast)
    else:
        huff.decode_four_streams(streams, literals, regen, fast)
    return end


def _load_seq_table(
    mode: Int,
    section: List[UInt8],
    pos: Int,
    mut slot: SeqSlot,
    kind: Int,
    tables: CodeTables,
    predef_t: List[SeqDecEntry],
    predef_log: Int,
) raises -> Int:
    if mode == 0:
        slot.table.clear()
        for i in range(len(predef_t)):
            slot.table.append(predef_t[i])
        slot.active = ACTIVE_PREDEF
        slot.log = predef_log
        return 0
    if mode == 1:
        if pos >= len(section):
            raise Error("InvalidSequences")
        var symbol = Int(section[pos])
        var e = _bake(tables, kind, FseEntry(symbol, 0, 0))
        slot.table.clear()
        slot.table.append(e)
        slot.log = 0
        slot.active = ACTIVE_RLE
        return 1
    if mode == 2:
        var max_sym: Int
        var max_log: Int
        if kind == KIND_LL:
            max_sym = MAX_LL_SYM
            max_log = MAX_LL_LOG
        elif kind == KIND_OF:
            max_sym = MAX_OF_SYM
            max_log = MAX_OF_LOG
        else:
            max_sym = MAX_ML_SYM
            max_log = MAX_ML_LOG
        var rd = fse_read(_sub(section, pos, len(section)), max_sym, max_log)
        var log = rd.accuracy_log
        var size = 1 << log
        for i in range(size):
            var e = rd.entries[i]
            if e.symbol > max_sym or e.nb_bits > log or e.baseline + (1 << e.nb_bits) > size:
                raise Error("InvalidFseTable")
        slot.table.clear()
        for i in range(size):
            slot.table.append(_bake(tables, kind, rd.entries[i]))
        slot.log = log
        slot.active = ACTIVE_CUSTOM
        return rd.consumed
    if slot.active == ACTIVE_NONE:
        raise Error("MissingSequenceTable")
    return 0


def _resolve_offset(mut state: FrameState, of_val: Int, lit_len: Int) raises -> Int:
    """RFC 8878 3.1.1.5 repeat-offset rules."""
    if of_val > 3:
        var off = of_val - 3
        state.rep2 = state.rep1
        state.rep1 = state.rep0
        state.rep0 = off
        return off
    var idx = (of_val - 1) + (1 if lit_len == 0 else 0)
    if idx == 3:
        var off = state.rep0 - 1
        if off <= 0:
            raise Error("InvalidOffset")
        state.rep2 = state.rep1
        state.rep1 = state.rep0
        state.rep0 = off
        return off
    var off: Int
    if idx == 0:
        off = state.rep0
    elif idx == 1:
        off = state.rep1
        var t = state.rep0
        state.rep0 = state.rep1
        state.rep1 = t
    else:
        off = state.rep2
        var r0 = state.rep0
        var r1 = state.rep1
        state.rep0 = state.rep2
        state.rep1 = r0
        state.rep2 = r1
    return off


def _decode_sequences(
    block: List[UInt8],
    start: Int,
    literals: List[UInt8],
    mut state: FrameState,
    frame_start: Int,
    window_size: Int,
    max_block_size: Int,
    prior_total: Int,
    max_output_bytes: Int,
    mut out: List[UInt8],
) raises -> Int:
    var section = _sub(block, start, len(block))
    if start > len(block):
        raise Error("InvalidLiterals")
    var slen = len(section)
    if slen == 0:
        raise Error("InvalidSequences")
    var b0 = Int(section[0])
    var num_seq: Int
    var pos: Int
    if b0 == 0:
        num_seq = 0
        pos = 1
    elif b0 < 128:
        num_seq = b0
        pos = 1
    elif b0 < 255:
        if slen < 2:
            raise Error("InvalidSequences")
        num_seq = ((b0 - 128) << 8) + Int(section[1])
        pos = 2
    else:
        if slen < 3:
            raise Error("InvalidSequences")
        num_seq = Int(section[1]) + (Int(section[2]) << 8) + 0x7F00
        pos = 3
    if num_seq == 0:
        if slen != 1:
            raise Error("InvalidSequences")
        _ = reserve_emit(0, len(literals), max_block_size, prior_total, max_output_bytes)
        for i in range(len(literals)):
            out.append(literals[i])
        return len(literals)

    if pos >= slen:
        raise Error("InvalidSequences")
    var modes = Int(section[pos])
    pos += 1
    if (modes & 3) != 0:
        raise Error("InvalidSequences")
    pos += _load_seq_table((modes >> 6) & 3, section, pos, state.ll, KIND_LL, state.tables, state.predef_ll_t, PREDEF_LL_LOG
    )
    pos += _load_seq_table((modes >> 4) & 3, section, pos, state.of, KIND_OF, state.tables, state.predef_of_t, PREDEF_OF_LOG
    )
    pos += _load_seq_table((modes >> 2) & 3, section, pos, state.ml, KIND_ML, state.tables, state.predef_ml_t, PREDEF_ML_LOG
    )
    if state.ll.active == ACTIVE_NONE or state.of.active == ACTIVE_NONE or state.ml.active == ACTIVE_NONE:
        raise Error("MissingSequenceTable")
    var ll_log = state.ll.log
    var of_log = state.of.log
    var ml_log = state.ml.log

    if pos > slen:
        raise Error("InvalidSequences")
    var fast = state.fast
    var br = RevBitReader(_sub(section, pos, slen), fast)
    var ll_s = br.read_bits(ll_log)
    var of_s = br.read_bits(of_log)
    var ml_s = br.read_bits(ml_log)
    var lit_pos = 0
    var block_emitted = 0
    var nlit = len(literals)
    # ll_log + ml_log + of_log <= 26, so max_fast_ext is in 31..=57.
    var max_fast_ext = 57 - (ll_log + ml_log + of_log)
    var ll_tbl = state.ll.table.copy()
    var of_tbl = state.of.table.copy()
    var ml_tbl = state.ml.table.copy()
    var ll_p = ll_tbl.unsafe_ptr()
    var of_p = of_tbl.unsafe_ptr()
    var ml_p = ml_tbl.unsafe_ptr()

    for i in range(num_seq):
        var ll_e = ll_tbl[ll_s]
        var of_e = of_tbl[of_s]
        var ml_e = ml_tbl[ml_s]
        if fast:
            ll_e = ll_p.unsafe_offset(ll_s)[]
            of_e = of_p.unsafe_offset(of_s)[]
            ml_e = ml_p.unsafe_offset(ml_s)[]
        var ext_bits = of_e.ext_bits + ml_e.ext_bits + ll_e.ext_bits
        var of_x: Int
        var ml_x: Int
        var ll_x: Int
        if fast and br.can_fast_refill() and ext_bits <= max_fast_ext:
            br.refill_56()
            of_x = br.read_buffered(of_e.ext_bits)
            ml_x = br.read_buffered(ml_e.ext_bits)
            ll_x = br.read_buffered(ll_e.ext_bits)
            if i + 1 < num_seq:
                ll_s = ll_e.next_base + br.read_buffered(ll_e.nb_bits)
                ml_s = ml_e.next_base + br.read_buffered(ml_e.nb_bits)
                of_s = of_e.next_base + br.read_buffered(of_e.nb_bits)
        else:
            of_x = br.read_bits(of_e.ext_bits)
            ml_x = br.read_bits(ml_e.ext_bits)
            ll_x = br.read_bits(ll_e.ext_bits)
            if i + 1 < num_seq:
                ll_s = ll_e.next_base + br.read_bits(ll_e.nb_bits)
                ml_s = ml_e.next_base + br.read_bits(ml_e.nb_bits)
                of_s = of_e.next_base + br.read_bits(of_e.nb_bits)
        var lit_len = ll_e.val_base + ll_x
        var match_len = ml_e.val_base + ml_x
        var of_val = of_e.val_base + of_x
        var offset = _resolve_offset(state, of_val, lit_len)

        var lit_end = lit_pos + lit_len
        if lit_end > nlit:
            raise Error("InvalidSequences")
        var step_emit = lit_len + match_len
        block_emitted = reserve_emit(block_emitted, step_emit, max_block_size, prior_total, max_output_bytes)
        if fast:
            var old = len(out)
            out.resize(old + lit_len, 0)
            _copy_bytes(out, old, literals, lit_pos, lit_len)
            lit_pos = lit_end
            if offset == 0 or offset > len(out) - frame_start or offset > window_size:
                raise Error("InvalidOffset")
            var cur = len(out)
            out.resize(cur + match_len, 0)
            _copy_match(out, cur, cur - offset, offset, match_len)
        else:
            for k in range(lit_pos, lit_end):
                out.append(literals[k])
            lit_pos = lit_end
            if offset == 0 or offset > len(out) - frame_start or offset > window_size:
                raise Error("InvalidOffset")
            var match_start = len(out) - offset
            for k in range(match_len):
                out.append(out[match_start + k])
    if not br.is_empty():
        raise Error("TrailingBitstream")
    var rem = nlit - lit_pos
    if rem > 0:
        block_emitted = reserve_emit(block_emitted, rem, max_block_size, prior_total, max_output_bytes)
        for k in range(lit_pos, nlit):
            out.append(literals[k])
    return block_emitted


@always_inline
def _copy_bytes(mut dst: List[UInt8], d_off: Int, src: List[UInt8], s_off: Int, n: Int):
    """Non-overlapping copy of n bytes, 8 at a time."""
    var i = 0
    var dw = dst.unsafe_ptr().unsafe_offset(d_off)
    var sw = src.unsafe_ptr().unsafe_offset(s_off)
    while i + 8 <= n:
        var v = sw.unsafe_offset(i).unsafe_bitcast[UInt64]().unsafe_load[alignment=1]()
        dw.unsafe_offset(i).unsafe_bitcast[UInt64]().unsafe_store[alignment=1](v)
        i += 8
    while i < n:
        dw.unsafe_offset(i)[] = sw.unsafe_offset(i)[]
        i += 1


@always_inline
def _copy_match(mut buf: List[UInt8], dst: Int, src: Int, offset: Int, n: Int):
    """Forward LZ77 copy (dst > src) of n bytes; overlapping when offset < n."""
    var p = buf.unsafe_ptr()
    var d = p.unsafe_offset(dst)
    var s = p.unsafe_offset(src)
    var i = 0
    if offset >= 8:
        while i + 8 <= n:
            var v = s.unsafe_offset(i).unsafe_bitcast[UInt64]().unsafe_load[alignment=1]()
            d.unsafe_offset(i).unsafe_bitcast[UInt64]().unsafe_store[alignment=1](v)
            i += 8
    elif offset == 1:
        var b = s[]
        while i < n:
            d.unsafe_offset(i)[] = b
            i += 1
        return
    while i < n:
        d.unsafe_offset(i)[] = s.unsafe_offset(i)[]
        i += 1
