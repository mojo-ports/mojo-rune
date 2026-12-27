# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure WOFF2 to SFNT (TTF/OTF/TTC) decoder with strict decompression and output size bounds
(W3C WOFF File Format 2.0). Always built as if the Rust `woff2` feature were enabled.

Deviations: `normalize_static_font` (needs `FontBlob`) is not ported; `decode_if_woff2` takes and returns
a `List[UInt8]` (`Optional` when rejected); `decode_woff2_for_registration` returns an `Optional`.
"""

from rune_brotli.brotli_decode import decompress_limit
from rune_brotli.brotli_error import error_kind as brotli_error_kind
from rune_text_fonts.woff2_cursor import (
    Cursor,
    error_kind,
    invalid_collection,
    invalid_header,
    invalid_table_directory,
    round4,
    size_limit,
)
from rune_text_fonts.woff2_sfnt import (
    CollectionDirectory,
    CollectionFont,
    TableSet,
    assemble_collection,
    assemble_single,
)

# Four-byte big-endian WOFF2 file signature ("wOF2").
comptime WOFF2_SIGNATURE: Int = 0x774F_4632
# Default maximum decoded SFNT / decompressed payload size (64 MiB, `full_faces::MAX_FONT_BYTES`).
comptime MAX_WOFF2_DECOMPRESSED_BYTES: Int = 64 * 1024 * 1024

comptime FLAVOR_TRUETYPE: Int = 0x0001_0000
comptime FLAVOR_CFF: Int = 0x4F54_544F  # "OTTO"
comptime FLAVOR_APPLE_TRUE: Int = 0x7472_7565  # "true"
comptime FLAVOR_COLLECTION: Int = 0x7474_6366  # "ttcf"

comptime TTC_V1: Int = 0x0001_0000
comptime TTC_V2: Int = 0x0002_0000

comptime MAX_WOFF2_TABLES: Int = 512
comptime MAX_COLLECTION_FONTS: Int = 256
comptime WOFF2_HEADER_LEN: Int = 48


def known_tags() -> List[String]:
    """Known OpenType table tags indexed by WOFF2 table-directory flags bits 0..=5 (Table 1)."""
    return [
        "cmap", "head", "hhea", "hmtx", "maxp", "name", "OS/2", "post",
        "cvt ", "fpgm", "glyf", "loca", "prep", "CFF ", "VORG", "EBDT",
        "EBLC", "gasp", "hdmx", "kern", "LTSH", "PCLT", "VDMX", "vhea",
        "vmtx", "BASE", "GDEF", "GPOS", "GSUB", "EBSC", "JSTF", "MATH",
        "CBDT", "CBLC", "COLR", "CPAL", "SVG ", "sbix", "acnt", "avar",
        "bdat", "bloc", "bsln", "cvar", "fdsc", "feat", "fmtx", "fvar",
        "gvar", "hsty", "just", "lcar", "mort", "morx", "opbd", "prop",
        "trak", "Zapf", "Silf", "Glat", "Gloc", "Feat", "Sill",
    ]


def tag_int(s: String) -> Int:
    var b = s.as_bytes()
    return (Int(b[0]) << 24) | (Int(b[1]) << 16) | (Int(b[2]) << 8) | Int(b[3])


@always_inline
def is_woff2(bytes: List[UInt8]) -> Bool:
    """True when `bytes` begins with the 4-byte WOFF2 magic signature (`"wOF2"`)."""
    return len(bytes) >= 4 and bytes[0] == 0x77 and bytes[1] == 0x4F and bytes[2] == 0x46 and bytes[3] == 0x32


def decode_woff2(bytes: List[UInt8]) raises -> List[UInt8]:
    """Decodes a WOFF2 font container into raw SFNT bytes with the default 64 MiB limit."""
    return decode_woff2_with_limit(bytes, MAX_WOFF2_DECOMPRESSED_BYTES)


@always_inline
def _is_single_flavor(flavor: Int) -> Bool:
    return flavor == FLAVOR_TRUETYPE or flavor == FLAVOR_CFF or flavor == FLAVOR_APPLE_TRUE


struct Woff2Header(Movable):
    var flavor: Int
    var num_tables: Int
    var total_compressed_size: Int
    var meta_offset: Int
    var meta_length: Int
    var priv_offset: Int
    var priv_length: Int

    def __init__(out self):
        self.flavor = 0
        self.num_tables = 0
        self.total_compressed_size = 0
        self.meta_offset = 0
        self.meta_length = 0
        self.priv_offset = 0
        self.priv_length = 0


def decode_woff2_with_limit(bytes: List[UInt8], max_bytes: Int) raises -> List[UInt8]:
    """Decodes a WOFF2 container into raw SFNT bytes, rejecting any input, declared SFNT size,
    Brotli stream expansion, or reconstructed output exceeding `max_bytes`."""
    if len(bytes) < 4 or not is_woff2(bytes):
        raise Error("InvalidSignature")
    if len(bytes) > max_bytes:
        raise size_limit(max_bytes)
    if len(bytes) < WOFF2_HEADER_LEN:
        raise Error("TruncatedInput")

    var cur = Cursor(bytes, 0, len(bytes))
    var header = _parse_header(cur, len(bytes), max_bytes)
    var ts = TableSet()
    _parse_table_directory(cur, header.num_tables, max_bytes, ts)

    var is_collection = header.flavor == FLAVOR_COLLECTION
    var collection = CollectionDirectory(0)
    if is_collection:
        collection = _parse_collection_directory(cur, ts)
    else:
        _check_unique_tags(ts)

    var comp_start = cur.pos
    var comp_end = comp_start + header.total_compressed_size
    if comp_end > len(bytes):
        raise Error("TruncatedInput")
    var comp_padded_end = round4(comp_end)
    if comp_padded_end > len(bytes):
        raise invalid_header("compressed stream exceeds file length")
    _validate_trailing_blocks(header, comp_padded_end, len(bytes))

    var expected_uncompressed = 0
    for i in range(ts.count()):
        expected_uncompressed += ts.transform_len[i]
        if expected_uncompressed > max_bytes:
            raise size_limit(max_bytes)

    ts.decompressed = _decompress_bounded(bytes, comp_start, comp_end, expected_uncompressed, max_bytes)

    var off = 0
    for i in range(ts.count()):
        ts.raw_off.append(off)
        ts.raw_len.append(ts.transform_len[i])
        off += ts.transform_len[i]

    if is_collection:
        return assemble_collection(collection, ts, max_bytes)
    return assemble_single(header.flavor, ts, max_bytes)


def decode_woff2_for_registration(bytes: List[UInt8], max_bytes: Int) -> Optional[List[UInt8]]:
    """Decodes a WOFF2 font for registration; `None` when decoding fails."""
    try:
        return decode_woff2_with_limit(bytes, max_bytes)
    except:
        return None


def decode_if_woff2(var bytes: List[UInt8], max_bytes: Int) -> Optional[List[UInt8]]:
    """Passes raw SFNT bytes through untouched and decodes WOFF2 containers within `max_bytes`.
    Returns `None` on empty, oversized, or corrupt WOFF2 input."""
    if len(bytes) == 0 or len(bytes) > max_bytes:
        return None
    if is_woff2(bytes):
        return decode_woff2_for_registration(bytes, max_bytes)
    return bytes^


def _parse_header(mut cur: Cursor, input_len: Int, max_bytes: Int) raises -> Woff2Header:
    var signature = cur.read_u32()
    if signature != WOFF2_SIGNATURE:
        raise Error("InvalidSignature")
    var h = Woff2Header()
    h.flavor = cur.read_u32()
    if (not _is_single_flavor(h.flavor)) and h.flavor != FLAVOR_COLLECTION:
        raise invalid_header("unsupported sfnt flavor")
    var length = cur.read_u32()
    if length != input_len:
        raise invalid_header("length field does not match input size")
    h.num_tables = cur.read_u16()
    if h.num_tables == 0 or h.num_tables > MAX_WOFF2_TABLES:
        raise invalid_header("invalid numTables")
    var reserved = cur.read_u16()
    if reserved != 0:
        raise invalid_header("reserved field must be zero")
    var total_sfnt_size = cur.read_u32()
    if total_sfnt_size < 12:
        raise invalid_header("totalSfntSize too small")
    if total_sfnt_size > max_bytes:
        raise size_limit(max_bytes)
    h.total_compressed_size = cur.read_u32()
    if h.total_compressed_size == 0 or h.total_compressed_size > input_len:
        raise invalid_header("invalid totalCompressedSize")
    _ = cur.read_u16()  # major
    _ = cur.read_u16()  # minor
    h.meta_offset = cur.read_u32()
    h.meta_length = cur.read_u32()
    _ = cur.read_u32()  # metaOrigLength
    h.priv_offset = cur.read_u32()
    h.priv_length = cur.read_u32()
    return h^


def _validate_trailing_blocks(header: Woff2Header, comp_padded_end: Int, input_len: Int) raises:
    if header.meta_length > 0:
        var meta_end = header.meta_offset + header.meta_length
        if header.meta_offset < comp_padded_end or meta_end > input_len:
            raise invalid_header("metadata block out of bounds")
    if header.priv_length > 0:
        var priv_end = header.priv_offset + header.priv_length
        if header.priv_offset < comp_padded_end or priv_end > input_len:
            raise invalid_header("private block out of bounds")


def _parse_table_directory(mut cur: Cursor, num_tables: Int, max_bytes: Int, mut ts: TableSet) raises:
    var known = known_tags()
    var t_glyf = tag_int("glyf")
    var t_loca = tag_int("loca")
    var t_hmtx = tag_int("hmtx")
    for _ in range(num_tables):
        var flags = cur.read_u8()
        var tag_idx = flags & 0x3F
        var transform_ver = (flags >> 6) & 0x03
        var tag: Int
        if tag_idx == 63:
            var s = cur.read_bytes(4)
            var p = cur.data
            tag = (
                (Int(p[unsafe_offset=s]) << 24)
                | (Int(p[unsafe_offset=s + 1]) << 16)
                | (Int(p[unsafe_offset=s + 2]) << 8)
                | Int(p[unsafe_offset=s + 3])
            )
        else:
            tag = tag_int(known[tag_idx])

        var orig_len = cur.read_base128()
        if orig_len > max_bytes:
            raise size_limit(max_bytes)

        var transformed: Bool
        if tag == t_glyf or tag == t_loca:
            if transform_ver == 0:
                transformed = True
            elif transform_ver == 3:
                transformed = False
            else:
                raise invalid_table_directory("invalid glyf/loca transform version")
        elif tag == t_hmtx:
            if transform_ver == 0:
                transformed = False
            elif transform_ver == 1:
                transformed = True
            else:
                raise invalid_table_directory("invalid hmtx transform version")
        else:
            if transform_ver == 0:
                transformed = False
            else:
                raise invalid_table_directory("unsupported table transform version")

        var transform_len: Int
        if transformed:
            transform_len = cur.read_base128()
            if transform_len > max_bytes:
                raise size_limit(max_bytes)
        else:
            transform_len = orig_len

        if tag == t_loca and transformed and transform_len != 0:
            raise invalid_table_directory("transformed loca must have zero transformLength")

        ts.tag.append(tag)
        ts.orig_len.append(orig_len)
        ts.transform_len.append(transform_len)
        ts.transformed.append(transformed)


def _check_unique_tags(ts: TableSet) raises:
    for i in range(ts.count()):
        for j in range(i + 1, ts.count()):
            if ts.tag[i] == ts.tag[j]:
                raise invalid_table_directory("duplicate table tag")


def _parse_collection_directory(mut cur: Cursor, ts: TableSet) raises -> CollectionDirectory:
    var total_tables = ts.count()
    var version = cur.read_u32()
    if version != TTC_V1 and version != TTC_V2:
        raise invalid_collection("unsupported TTC version")
    var num_fonts = cur.read_255_u16()
    if num_fonts == 0 or num_fonts > MAX_COLLECTION_FONTS:
        raise invalid_collection("invalid collection numFonts")
    var dir = CollectionDirectory(version)
    for _ in range(num_fonts):
        var num_tables = cur.read_255_u16()
        if num_tables == 0 or num_tables > MAX_WOFF2_TABLES:
            raise invalid_collection("invalid collection font numTables")
        var flavor = cur.read_u32()
        if not _is_single_flavor(flavor):
            raise invalid_collection("unsupported collection font flavor")
        var indices = List[Int](capacity=num_tables)
        for _ in range(num_tables):
            var idx = cur.read_255_u16()
            if idx >= total_tables:
                raise invalid_collection("table index out of bounds")
            for k in range(len(indices)):
                if ts.tag[indices[k]] == ts.tag[idx]:
                    raise invalid_collection("duplicate table tag in collection font")
            indices.append(idx)
        dir.fonts.append(CollectionFont(flavor, indices^))
    return dir^


def _decompress_bounded(
    bytes: List[UInt8], comp_start: Int, comp_end: Int, expected: Int, max_bytes: Int
) raises -> List[UInt8]:
    """Decompresses a Brotli stream with strict output bounds so zip-bomb inputs abort before
    allocating or expanding beyond `min(expected, max_bytes)`."""
    if expected > max_bytes:
        raise size_limit(max_bytes)
    var compressed = List[UInt8](capacity=comp_end - comp_start)
    for i in range(comp_start, comp_end):
        compressed.append(bytes[i])
    var out: List[UInt8]
    try:
        out = decompress_limit(compressed, expected)
    except e:
        var s = String(e)
        if brotli_error_kind(e) == "OutputLimitExceeded":
            var parts = s.split("needed=")
            var needed = -1
            if len(parts) > 1 and String(parts[1]) != "none":
                needed = Int(String(parts[1]))
            if needed >= 0 and needed <= max_bytes:
                raise Error(
                    "DecompressedSizeMismatch expected=" + String(expected) + " actual=" + String(needed)
                )
            raise size_limit(max_bytes)
        raise Error("BrotliDecompressFailed")
    if len(out) != expected:
        raise Error("DecompressedSizeMismatch expected=" + String(expected) + " actual=" + String(len(out)))
    return out^
