# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SFNT (TTF/OTF) and TrueType Collection (`ttcf`) table materialization and assembly for decoded
WOFF2 streams.

Deviations from Rust: tag arrays `[u8; 4]` are big-endian `Int`s (so `a.tag < b.tag` is the same
lexicographic order); `Rc<[u8]>` shared blobs are entries of `ReconstructionCache.blobs` addressed by
id; `Option` is `-1`; the HashMaps are `Dict`s keyed by packed ints/strings; slices of the decompressed
stream are (offset, length) pairs in `TableSet`.
"""

from std.collections import Dict

from rune_text_fonts.woff2_cursor import (
    error_kind,
    invalid_collection,
    invalid_header,
    invalid_transform,
    round4,
    size_limit,
)
from rune_text_fonts.woff2_glyf import (
    append_bytes,
    ReconstructedGlyf,
    extract_untransformed_xmins,
    reconstruct_glyf_and_loca,
    reconstruct_hmtx,
)

comptime HEAD_CHECKSUM_MAGIC: Int = 0xB1B0_AFBA
comptime TTC_V2: Int = 0x0002_0000

comptime TAG_GLYF: Int = 0x676C7966
comptime TAG_LOCA: Int = 0x6C6F6361
comptime TAG_HMTX: Int = 0x686D7478
comptime TAG_HHEA: Int = 0x68686561
comptime TAG_MAXP: Int = 0x6D617870
comptime TAG_HEAD: Int = 0x68656164


struct TableSet(Movable):
    """Parsed WOFF2 table directory plus the decompressed stream the tables are sliced from.

    `tag[i]`, `orig_len[i]`, `transform_len[i]`, `transformed[i]` are the `TableEntry` fields;
    `raw_off[i]`/`raw_len[i]` locate `raw_slices[i]` inside `decompressed`."""

    var tag: List[Int]
    var orig_len: List[Int]
    var transform_len: List[Int]
    var transformed: List[Bool]
    var raw_off: List[Int]
    var raw_len: List[Int]
    var decompressed: List[UInt8]

    def __init__(out self):
        self.tag = List[Int]()
        self.orig_len = List[Int]()
        self.transform_len = List[Int]()
        self.transformed = List[Bool]()
        self.raw_off = List[Int]()
        self.raw_len = List[Int]()
        self.decompressed = List[UInt8]()

    def count(self) -> Int:
        return len(self.tag)


struct CollectionFont(Copyable, Movable):
    var flavor: Int
    var table_indices: List[Int]

    def __init__(out self, flavor: Int, var table_indices: List[Int]):
        self.flavor = flavor
        self.table_indices = table_indices^


struct CollectionDirectory(Movable):
    var version: Int
    var fonts: List[CollectionFont]

    def __init__(out self, version: Int):
        self.version = version
        self.fonts = List[CollectionFont]()


# Payload kinds of a materialized table.
comptime PAYLOAD_BORROWED: Int = 0
comptime PAYLOAD_SHARED: Int = 1


@fieldwise_init
struct MaterializedTable(Copyable, Movable):
    var entry_index: Int
    var tag: Int
    var kind: Int
    var blob_id: Int

    @always_inline
    def payload_key(self) -> Int:
        """`PayloadKey::Entry(i)` -> `i`, `PayloadKey::Shared(id)` -> `1 << 40 | id`."""
        if self.kind == PAYLOAD_BORROWED:
            return self.entry_index
        return (1 << 40) | self.blob_id


struct ReconstructionCache(Movable):
    """Caches reconstructed transformed tables (and patched `head` tables) across fonts in a WOFF2
    collection and enforces a strict cumulative reconstructed-bytes budget `<= max_bytes`."""

    var blobs: List[List[UInt8]]
    var xmins_store: List[List[Int]]
    # glyf cache: key (glyf_idx << 16 | loca_idx) -> index into the cg_* lists.
    var glyf: Dict[Int, Int]
    var cg_glyf: List[Int]
    var cg_loca: List[Int]
    var cg_index_format: List[Int]
    var cg_xmins: List[Int]
    var hmtx: Dict[String, Int]
    var head: Dict[Int, Int]
    var charged_raw: List[Bool]
    var used_bytes: Int
    var max_bytes: Int

    def __init__(out self, num_entries: Int, max_bytes: Int):
        self.blobs = List[List[UInt8]]()
        self.xmins_store = List[List[Int]]()
        self.glyf = Dict[Int, Int]()
        self.cg_glyf = List[Int]()
        self.cg_loca = List[Int]()
        self.cg_index_format = List[Int]()
        self.cg_xmins = List[Int]()
        self.hmtx = Dict[String, Int]()
        self.head = Dict[Int, Int]()
        self.charged_raw = List[Bool](length=num_entries, fill=False)
        self.used_bytes = 0
        self.max_bytes = max_bytes

    @always_inline
    def remaining(self) -> Int:
        return max(self.max_bytes - self.used_bytes, 0)

    def charge(mut self, nbytes: Int) raises:
        var nxt = self.used_bytes + nbytes
        if nxt > self.max_bytes:
            raise size_limit(self.max_bytes)
        self.used_bytes = nxt

    def charge_untransformed(mut self, entry_idx: Int, length: Int) raises:
        if not self.charged_raw[entry_idx]:
            self.charge(round4(length))
            self.charged_raw[entry_idx] = True

    def store_shared(mut self, var bytes: List[UInt8]) -> Int:
        var id = len(self.blobs)
        self.blobs.append(bytes^)
        return id

    def get_or_reconstruct_glyf(
        mut self, ts: TableSet, glyf_idx: Int, loca_idx: Int, loca_orig_len: Int
    ) raises -> Int:
        """Returns the index of the cached glyf entry (`cg_*` lists)."""
        var key = (glyf_idx << 16) | loca_idx
        var hit = self.glyf.get(key)
        if hit:
            return hit.value()
        var remaining = self.remaining()
        var max_bytes = self.max_bytes
        var rg: ReconstructedGlyf
        try:
            rg = reconstruct_glyf_and_loca(
                ts.decompressed, ts.raw_off[glyf_idx], ts.raw_len[glyf_idx], loca_orig_len, remaining
            )
        except e:
            raise _map_size_limit(e, max_bytes)
        var glyf_padded = round4(len(rg.glyf))
        var loca_padded = round4(len(rg.loca))
        self.charge(glyf_padded + loca_padded)
        var index_format = rg.index_format
        var gid = self.store_shared(rg.take_glyf())
        var lid = self.store_shared(rg.take_loca())
        var xid = len(self.xmins_store)
        self.xmins_store.append(rg.take_x_mins())
        var ci = len(self.cg_glyf)
        self.cg_glyf.append(gid)
        self.cg_loca.append(lid)
        self.cg_index_format.append(index_format)
        self.cg_xmins.append(xid)
        self.glyf[key] = ci
        return ci

    def get_or_reconstruct_hmtx(
        mut self,
        ts: TableSet,
        hmtx_idx: Int,
        hhea_idx: Int,
        maxp_idx: Int,
        glyf_idx: Int,
        loca_idx: Int,
        head_idx: Int,
        cached_glyf: Int,
    ) raises -> Int:
        """`head_idx` is -1 when `glyf` is transformed (key's `head_idx: None`). Returns a blob id."""
        var key = (
            String(hmtx_idx) + "," + String(hhea_idx) + "," + String(maxp_idx) + "," + String(glyf_idx) + ","
            + String(loca_idx) + "," + String(head_idx)
        )
        var hit = self.hmtx.get(key)
        if hit:
            return hit.value()
        var dec = ts.decompressed.unsafe_ptr()
        var x_mins: List[Int]
        if cached_glyf >= 0:
            x_mins = self.xmins_store[self.cg_xmins[cached_glyf]].copy()
        else:
            if head_idx < 0:
                raise invalid_transform("transformed hmtx requires head")
            var h_off = ts.raw_off[head_idx]
            var h_len = ts.raw_len[head_idx]
            var m_off = ts.raw_off[maxp_idx]
            var m_len = ts.raw_len[maxp_idx]
            if h_len < 54 or m_len < 6:
                raise invalid_transform("head or maxp too short for hmtx")
            var num_glyphs = (Int(dec[unsafe_offset=m_off + 4]) << 8) | Int(dec[unsafe_offset=m_off + 5])
            var idx_fmt = (Int(dec[unsafe_offset=h_off + 50]) << 8) | Int(dec[unsafe_offset=h_off + 51])
            x_mins = extract_untransformed_xmins(
                _slice_copy(ts, glyf_idx), _slice_copy(ts, loca_idx), num_glyphs, idx_fmt
            )
        var remaining = self.remaining()
        var max_bytes = self.max_bytes
        var hmtx: List[UInt8]
        try:
            hmtx = reconstruct_hmtx(
                ts.decompressed,
                ts.raw_off[hmtx_idx],
                ts.raw_len[hmtx_idx],
                ts.decompressed,
                ts.raw_off[hhea_idx],
                ts.raw_len[hhea_idx],
                ts.decompressed,
                ts.raw_off[maxp_idx],
                ts.raw_len[maxp_idx],
                x_mins,
                remaining,
            )
        except e:
            raise _map_size_limit(e, max_bytes)
        var padded = round4(len(hmtx))
        self.charge(padded)
        var id = self.store_shared(hmtx^)
        self.hmtx[key] = id
        return id

    def get_or_build_head(
        mut self, ts: TableSet, head_idx: Int, glyf_index_format: Int
    ) raises -> Int:
        """`glyf_index_format` is -1 for `None`. Returns a blob id."""
        var raw_len = ts.raw_len[head_idx]
        if raw_len < 54:
            raise invalid_header("head table shorter than 54 bytes")
        var key = head_idx * 100000 + (glyf_index_format + 1)
        var hit = self.head.get(key)
        if hit:
            return hit.value()
        var padded = round4(raw_len)
        self.charge(padded)
        var head = _slice_copy(ts, head_idx)
        for i in range(8, 12):
            head[i] = 0
        if glyf_index_format >= 0:
            head[50] = UInt8((glyf_index_format >> 8) & 0xFF)
            head[51] = UInt8(glyf_index_format & 0xFF)
        var id = self.store_shared(head^)
        self.head[key] = id
        return id


def _slice_copy(ts: TableSet, idx: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=ts.raw_len[idx])
    var off = ts.raw_off[idx]
    for i in range(ts.raw_len[idx]):
        out.append(ts.decompressed[off + i])
    return out^


def _map_size_limit(err: Error, max_bytes: Int) -> Error:
    if error_kind(err) == "SizeLimitExceeded":
        return size_limit(max_bytes)
    return err.copy()


def _find_tag(indices: List[Int], ts: TableSet, tag: Int) -> Int:
    for k in range(len(indices)):
        if ts.tag[indices[k]] == tag:
            return indices[k]
    return -1


def materialize_font_tables(
    indices: List[Int], ts: TableSet, mut cache: ReconstructionCache
) raises -> List[MaterializedTable]:
    var glyf_idx = _find_tag(indices, ts, TAG_GLYF)
    var loca_idx = _find_tag(indices, ts, TAG_LOCA)
    var hmtx_idx = _find_tag(indices, ts, TAG_HMTX)
    var hhea_idx = _find_tag(indices, ts, TAG_HHEA)
    var maxp_idx = _find_tag(indices, ts, TAG_MAXP)
    var head_idx = _find_tag(indices, ts, TAG_HEAD)

    var glyf_transformed = glyf_idx >= 0 and ts.transformed[glyf_idx]
    var loca_transformed = loca_idx >= 0 and ts.transformed[loca_idx]
    if glyf_transformed != loca_transformed:
        raise invalid_transform("glyf and loca transform flags must match")

    var cached_glyf = -1
    if glyf_transformed:
        if glyf_idx < 0:
            raise invalid_transform("missing glyf table")
        if loca_idx < 0:
            raise invalid_transform("missing loca table")
        cached_glyf = cache.get_or_reconstruct_glyf(ts, glyf_idx, loca_idx, ts.orig_len[loca_idx])

    var cached_hmtx = -1
    if hmtx_idx >= 0 and ts.transformed[hmtx_idx]:
        if hhea_idx < 0:
            raise invalid_transform("transformed hmtx requires hhea")
        if maxp_idx < 0:
            raise invalid_transform("transformed hmtx requires maxp")
        if glyf_idx < 0:
            raise invalid_transform("transformed hmtx requires glyf")
        if loca_idx < 0:
            raise invalid_transform("transformed hmtx requires loca")
        var head_for_key = -1
        if cached_glyf < 0:
            if head_idx < 0:
                raise invalid_transform("transformed hmtx requires head")
            head_for_key = head_idx
        cached_hmtx = cache.get_or_reconstruct_hmtx(
            ts, hmtx_idx, hhea_idx, maxp_idx, glyf_idx, loca_idx, head_for_key, cached_glyf
        )

    var glyf_index_format = -1
    var glyf_slot = -1
    var loca_slot = -1
    if cached_glyf >= 0:
        glyf_index_format = cache.cg_index_format[cached_glyf]
        glyf_slot = cache.cg_glyf[cached_glyf]
        loca_slot = cache.cg_loca[cached_glyf]
    var hmtx_slot = cached_hmtx

    var out = List[MaterializedTable](capacity=len(indices))
    for k in range(len(indices)):
        var idx = indices[k]
        var tag = ts.tag[idx]
        var kind = PAYLOAD_BORROWED
        var blob_id = 0
        if idx == glyf_idx and glyf_slot >= 0:
            kind = PAYLOAD_SHARED
            blob_id = glyf_slot
            glyf_slot = -1
        elif idx == loca_idx and loca_slot >= 0:
            kind = PAYLOAD_SHARED
            blob_id = loca_slot
            loca_slot = -1
        elif idx == hmtx_idx and hmtx_slot >= 0:
            kind = PAYLOAD_SHARED
            blob_id = hmtx_slot
            hmtx_slot = -1
        elif idx == head_idx:
            kind = PAYLOAD_SHARED
            blob_id = cache.get_or_build_head(ts, idx, glyf_index_format)
        out.append(MaterializedTable(idx, tag, kind, blob_id))
    # Tags are unique per font, so any sort by tag matches Rust's unstable sort (insertion sort here).
    for i in range(1, len(out)):
        var key = out[i].copy()
        var j = i - 1
        while j >= 0 and key.tag < out[j].tag:
            out[j + 1] = out[j].copy()
            j -= 1
        out[j + 1] = key^
    return out^


@always_inline
def _table_len(t: MaterializedTable, ts: TableSet, cache: ReconstructionCache) -> Int:
    if t.kind == PAYLOAD_BORROWED:
        return ts.raw_len[t.entry_index]
    return len(cache.blobs[t.blob_id])


def _table_checksum(t: MaterializedTable, ts: TableSet, cache: ReconstructionCache) -> Int:
    if t.kind == PAYLOAD_BORROWED:
        return opentype_checksum(ts.decompressed, ts.raw_off[t.entry_index], ts.raw_len[t.entry_index])
    return opentype_checksum(cache.blobs[t.blob_id], 0, len(cache.blobs[t.blob_id]))


def _append_table(mut out: List[UInt8], t: MaterializedTable, ts: TableSet, cache: ReconstructionCache):
    if t.kind == PAYLOAD_BORROWED:
        var off = ts.raw_off[t.entry_index]
        var n = ts.raw_len[t.entry_index]
        var p = ts.decompressed.unsafe_ptr()
        for i in range(n):
            out.append(p[unsafe_offset=off + i])
    else:
        append_bytes(out, cache.blobs[t.blob_id])
    var pad = (4 - (_table_len(t, ts, cache) & 3)) & 3
    for _ in range(pad):
        out.append(0)


def assemble_single(flavor: Int, ts: TableSet, max_bytes: Int) raises -> List[UInt8]:
    var header_len = 12 + ts.count() * 16
    var cache = ReconstructionCache(ts.count(), max_bytes)
    cache.charge(header_len)
    for idx in range(ts.count()):
        if (not ts.transformed[idx]) and ts.tag[idx] != TAG_HEAD:
            cache.charge_untransformed(idx, ts.raw_len[idx])
    var all_indices = List[Int](capacity=ts.count())
    for i in range(ts.count()):
        all_indices.append(i)
    var tables = materialize_font_tables(all_indices, ts, cache)
    return assemble_sfnt(flavor, tables, ts, cache, max_bytes)


@always_inline
def _push_u32(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


@always_inline
def _push_u16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def assemble_sfnt(
    flavor: Int,
    tables: List[MaterializedTable],
    ts: TableSet,
    cache: ReconstructionCache,
    max_bytes: Int,
) raises -> List[UInt8]:
    if len(tables) > 0xFFFF:
        raise invalid_header("too many SFNT tables")
    var num_tables = len(tables)
    var header_len = 12 + num_tables * 16
    var total_len = header_len
    for k in range(num_tables):
        var padded = round4(_table_len(tables[k], ts, cache))
        total_len += padded
        if total_len > max_bytes:
            raise size_limit(max_bytes)

    var out = List[UInt8](capacity=total_len)
    write_sfnt_header(out, flavor, num_tables)

    var offset = header_len
    var head_offset = -1
    var tables_checksum = 0
    for k in range(num_tables):
        var t = tables[k].copy()
        var n = _table_len(t, ts, cache)
        if t.tag == TAG_HEAD:
            head_offset = offset
        var checksum = _table_checksum(t, ts, cache)
        tables_checksum = (tables_checksum + checksum) & 0xFFFF_FFFF
        if offset > 0xFFFF_FFFF:
            raise size_limit(max_bytes)
        if n > 0xFFFF_FFFF:
            raise size_limit(max_bytes)
        _push_u32(out, t.tag)
        _push_u32(out, checksum)
        _push_u32(out, offset)
        _push_u32(out, n)
        offset += round4(n)

    for k in range(num_tables):
        _append_table(out, tables[k], ts, cache)

    if head_offset >= 0 and head_offset + 12 <= len(out):
        # header_len and every emitted table slice are 4-byte aligned, so summing the header
        # checksum with `tables_checksum` matches scanning the entire `out` buffer.
        var whole = (opentype_checksum(out, 0, header_len) + tables_checksum) & 0xFFFF_FFFF
        var adj = (HEAD_CHECKSUM_MAGIC - whole) & 0xFFFF_FFFF
        out[head_offset + 8] = UInt8((adj >> 24) & 0xFF)
        out[head_offset + 9] = UInt8((adj >> 16) & 0xFF)
        out[head_offset + 10] = UInt8((adj >> 8) & 0xFF)
        out[head_offset + 11] = UInt8(adj & 0xFF)
    return out^


def assemble_collection(
    coll: CollectionDirectory, ts: TableSet, max_bytes: Int
) raises -> List[UInt8]:
    var ttc_header_len = 12 + len(coll.fonts) * 4 + (12 if coll.version == TTC_V2 else 0)
    var font_offsets = List[Int](capacity=len(coll.fonts))
    var cursor_off = ttc_header_len
    for f in range(len(coll.fonts)):
        font_offsets.append(cursor_off)
        var dir_len = 12 + len(coll.fonts[f].table_indices) * 16
        cursor_off += dir_len
        if cursor_off > max_bytes:
            raise size_limit(max_bytes)

    var cache = ReconstructionCache(ts.count(), max_bytes)
    cache.charge(cursor_off)
    for f in range(len(coll.fonts)):
        for k in range(len(coll.fonts[f].table_indices)):
            var idx = coll.fonts[f].table_indices[k]
            if (not ts.transformed[idx]) and ts.tag[idx] != TAG_HEAD:
                cache.charge_untransformed(idx, ts.raw_len[idx])

    var per_font = List[List[MaterializedTable]]()
    for f in range(len(coll.fonts)):
        per_font.append(materialize_font_tables(coll.fonts[f].table_indices, ts, cache))

    # Deduplicate identical table payloads across fonts in the collection.
    var shared_slot = Dict[Int, Int]()  # payload key -> index into sh_* lists
    var sh_off = List[Int]()
    var sh_checksum = List[Int]()
    var sh_len = List[Int]()
    var payloads = List[MaterializedTable]()
    var payload_off = cursor_off
    for f in range(len(per_font)):
        for k in range(len(per_font[f])):
            var t = per_font[f][k].copy()
            var pk = t.payload_key()
            if pk in shared_slot:
                continue
            var n = _table_len(t, ts, cache)
            var padded = round4(n)
            var next_off = payload_off + padded
            if next_off > max_bytes:
                raise size_limit(max_bytes)
            shared_slot[pk] = len(sh_off)
            sh_off.append(payload_off)
            sh_checksum.append(_table_checksum(t, ts, cache))
            sh_len.append(n)
            payloads.append(t^)
            payload_off = next_off

    var out = List[UInt8](capacity=payload_off)
    out.append(0x74)  # "ttcf"
    out.append(0x74)
    out.append(0x63)
    out.append(0x66)
    _push_u32(out, coll.version)
    _push_u32(out, len(coll.fonts))
    for i in range(len(font_offsets)):
        if font_offsets[i] > 0xFFFF_FFFF:
            raise size_limit(max_bytes)
        _push_u32(out, font_offsets[i])
    if coll.version == TTC_V2:
        for _ in range(12):
            out.append(0)

    for f in range(len(coll.fonts)):
        if len(per_font[f]) > 0xFFFF:
            raise invalid_collection("too many tables in collection font")
        write_sfnt_header(out, coll.fonts[f].flavor, len(per_font[f]))
        for k in range(len(per_font[f])):
            var t = per_font[f][k].copy()
            var slot = shared_slot.get(t.payload_key())
            if not slot:
                raise invalid_collection("missing deduplicated table offset")
            var si = slot.value()
            if sh_off[si] > 0xFFFF_FFFF or sh_len[si] > 0xFFFF_FFFF:
                raise size_limit(max_bytes)
            _push_u32(out, t.tag)
            _push_u32(out, sh_checksum[si])
            _push_u32(out, sh_off[si])
            _push_u32(out, sh_len[si])

    for k in range(len(payloads)):
        _append_table(out, payloads[k], ts, cache)
    return out^


def write_sfnt_header(mut out: List[UInt8], flavor: Int, num_tables: Int):
    var max_pow2 = 1
    var log2 = 0
    while max_pow2 * 2 <= num_tables:
        max_pow2 *= 2
        log2 += 1
    var search_range = max_pow2 * 16
    var entry_selector = log2
    var range_shift = num_tables * 16 - search_range
    _push_u32(out, flavor)
    _push_u16(out, num_tables)
    _push_u16(out, search_range)
    _push_u16(out, entry_selector)
    _push_u16(out, range_shift)


def opentype_checksum(data: List[UInt8], off: Int, length: Int) -> Int:
    """Standard OpenType big-endian 32-bit wrapping checksum over 4-byte zero-padded
    `data[off .. off + length]`."""
    var p = data.unsafe_ptr()
    var sum = 0
    var i = 0
    var end4 = length & ~3
    while i < end4:
        var q = p.unsafe_offset(off + i)
        sum += (
            (Int(q[unsafe_offset=0]) << 24)
            | (Int(q[unsafe_offset=1]) << 16)
            | (Int(q[unsafe_offset=2]) << 8)
            | Int(q[unsafe_offset=3])
        )
        i += 4
    if i < length:
        var tail = 0
        var sh = 24
        while i < length:
            tail |= Int(p[unsafe_offset=off + i]) << sh
            sh -= 8
            i += 1
        sum += tail
    return sum & 0xFFFF_FFFF
