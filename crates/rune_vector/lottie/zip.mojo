# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/zip.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hardened ZIP reader for `.lottie` (dotLottie) archives, from zip.rs.

Enforces the anti-ZIP-bomb and anti-path-traversal invariants before and during extraction: archive
byte ceiling, entry count, per-entry and cumulative decompressed caps (declared and mid-stream),
compression ratio, strict relative path validation, symlink/encryption/ZIP64 rejection, overlapping
entry ranges, local-vs-central header agreement, and exact CRC-32 per entry.

Ported here (78.9): `normalize_archive_path`, `validate_relative_path`, `ZipEntries`,
`read_zip_archive`.

Deviations:
- Rust `Result<T, LottieError>` is `Optional[T]` with an out-param `mut err: LottieError`, as in parse.mojo.
- Rust `HashMap<String, Arc<[u8]>>` is `Dict[String, List[UInt8]]` (copied, not shared).
- Rust `HashSet` of seen paths is `Set[String]`; the overlap sort is an insertion sort over
  `(start, end)` (the entry count is capped at 65535 and typically small).
- Rust `read_u16`/`read_u32` `?` errors are `_u16`/`_u32` returning -1 when out of bounds; every
  caller maps -1 to the same `InvalidArchive` message upstream uses.
"""

from std.collections import Dict, Set

from rune_vector.lottie.deflate import (
    MIN_RATIO_CHECK_BYTES,
    archive_entries,
    archive_invalid,
    archive_path,
    archive_ratio,
    archive_size,
    crc32,
    inflate_raw_bounded,
)
from rune_vector.lottie.dotlottie.mod import DotLottieLimits
from rune_vector.lottie.limits import LottieError
from rune_vector.lottie.parse import _utf8_valid

comptime SIG_LFH: Int = 0x0403_4B50
comptime SIG_CD: Int = 0x0201_4B50
comptime SIG_EOCD: Int = 0x0605_4B50

comptime METHOD_STORE: Int = 0
comptime METHOD_DEFLATE: Int = 8

comptime MAX_ENTRY_NAME_BYTES: Int = 512


@fieldwise_init
struct ArchivePath(Copyable, ImplicitlyCopyable, Movable):
    """Result of `normalize_archive_path` for a valid entry: a file path or a directory entry."""

    var is_dir: Bool
    var path: String


@fieldwise_init
struct ZipEntries(Copyable, Movable):
    """Validated and extracted file entries of a ZIP archive (Rust `ZipEntries`)."""

    var files: Dict[String, List[UInt8]]
    var order: List[String]
    var total_decompressed_bytes: Int


@fieldwise_init
struct _Interval(Copyable, ImplicitlyCopyable, Movable):
    var start: Int
    var end: Int


@fieldwise_init
struct _Pending(Copyable, Movable):
    var clean_path: String
    var method: Int
    var expected_crc: Int
    var comp_size: Int
    var uncomp_size: Int
    var data_start: Int
    var data_end: Int


def _u16(b: List[UInt8], off: Int) -> Int:
    """Little-endian u16 at `off`, or -1 when out of bounds."""
    if off < 0 or off + 2 > len(b):
        return -1
    return Int(b[off]) + (Int(b[off + 1]) << 8)


def _u32(b: List[UInt8], off: Int) -> Int:
    """Little-endian u32 at `off`, or -1 when out of bounds."""
    if off < 0 or off + 4 > len(b):
        return -1
    return (
        Int(b[off])
        + (Int(b[off + 1]) << 8)
        + (Int(b[off + 2]) << 16)
        + (Int(b[off + 3]) << 24)
    )


def _slice(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(b[i])
    return out^


def _string_from_bytes(b: List[UInt8]) -> String:
    """UTF-8 text from bytes the caller has already validated."""
    return String(unsafe_from_utf8=Span(b))


def _check_ratio(
    compressed: Int, decompressed: Int, max_ratio: Int, mut err: LottieError
) -> Bool:
    if decompressed == 0:
        return True
    if compressed == 0:
        err = archive_ratio(compressed, decompressed, max_ratio)
        return False
    if decompressed > MIN_RATIO_CHECK_BYTES and max_ratio > 0 and decompressed > compressed * max_ratio:
        err = archive_ratio(compressed, decompressed, max_ratio)
        return False
    return True


def normalize_archive_path(raw: String, mut err: LottieError) -> Optional[ArchivePath]:
    """Validates and normalizes an archive-relative path.

    Returns a directory entry for a trailing `/`, a file path otherwise, or None with `err` set for an
    unsafe path (traversal, absolute, backslash, drive letter, NUL or control characters, empty
    segments)."""
    var rb = List[UInt8]()
    for c in raw.as_bytes():
        rb.append(c)
    var n = len(rb)
    if n == 0 or n > MAX_ENTRY_NAME_BYTES:
        err = archive_path("archive entry path is empty or exceeds 512 bytes")
        return None
    for i in range(n):
        var b = rb[i]
        if b == 0 or b < 0x20 or b == 0x7F or b == 0x5C:
            err = archive_path("archive entry path contains forbidden characters: " + raw)
            return None
    if rb[0] == 0x2F:
        err = archive_path("absolute archive entry path is forbidden: " + raw)
        return None
    for i in range(n):
        if rb[i] == 0x3A:
            err = archive_path("drive or scheme prefix is forbidden in archive path: " + raw)
            return None

    var is_dir = rb[n - 1] == 0x2F
    var tn = n - 1 if is_dir else n
    if tn == 0:
        err = archive_path("root directory entry is forbidden")
        return None

    # Segments of rb[0:tn] split on '/'.
    var seg_start = 0
    for i in range(tn + 1):
        if i == tn or rb[i] == 0x2F:
            var seg_len = i - seg_start
            var bad = seg_len == 0
            if seg_len == 1 and rb[seg_start] == 0x2E:
                bad = True
            if seg_len == 2 and rb[seg_start] == 0x2E and rb[seg_start + 1] == 0x2E:
                bad = True
            if bad:
                err = archive_path("unsafe path segment in archive entry: " + raw)
                return None
            seg_start = i + 1

    if is_dir:
        return ArchivePath(True, String(""))
    return ArchivePath(False, _string_from_bytes(_slice(rb, 0, tn)))


def validate_relative_path(raw: String, mut err: LottieError) -> Optional[String]:
    """Validates an untrusted relative asset path (Bodymovin `u + p` or a manifest id)."""
    var trimmed = String(raw.strip())
    if len(trimmed.as_bytes()) == 0:
        err = archive_path("empty relative path")
        return None
    var stripped = trimmed
    if trimmed.startswith("./"):
        stripped = String(trimmed[byte=2:])
    var norm = normalize_archive_path(stripped, err)
    if not norm:
        return None
    var ap = norm.value().copy()
    if ap.is_dir:
        err = archive_path("expected file path, found directory: " + raw)
        return None
    return ap.path


def _find_eocd(bytes: List[UInt8], mut err: LottieError) -> Int:
    """Position of the end-of-central-directory record, or -1 with `err` set."""
    var n = len(bytes)
    var min_start = n - 22 - 65535
    if min_start < 0:
        min_start = 0
    var pos = n - 22
    while True:
        if _u32(bytes, pos) == SIG_EOCD:
            var comment_len = _u16(bytes, pos + 20)
            if pos + 22 + comment_len == n:
                return pos
        if pos == min_start:
            break
        pos -= 1
    err = archive_invalid("missing ZIP end-of-central-directory record")
    return -1


def _validate_lfh_and_slice(
    bytes: List[UInt8],
    lfh_offset: Int,
    cd_start: Int,
    cd_raw_name: List[UInt8],
    cd_method: Int,
    cd_crc: Int,
    cd_comp: Int,
    cd_uncomp: Int,
    mut err: LottieError,
) -> Optional[_Interval]:
    """Checks the local file header against the central directory. Returns the payload range."""
    if lfh_offset + 30 > cd_start:
        err = archive_invalid("local file header out of bounds")
        return None
    if _u32(bytes, lfh_offset) != SIG_LFH:
        err = archive_invalid("invalid local file header signature")
        return None
    var lfh_flags = _u16(bytes, lfh_offset + 6)
    if lfh_flags & 0x01 != 0:
        err = archive_invalid("encrypted zip local entry is not supported")
        return None
    var lfh_method = _u16(bytes, lfh_offset + 8)
    if lfh_method != cd_method:
        err = archive_invalid("local and central directory compression methods differ")
        return None
    if lfh_flags & 0x08 == 0:
        var lfh_crc = _u32(bytes, lfh_offset + 14)
        var lfh_comp = _u32(bytes, lfh_offset + 18)
        var lfh_uncomp = _u32(bytes, lfh_offset + 22)
        if lfh_crc != cd_crc or lfh_comp != cd_comp or lfh_uncomp != cd_uncomp:
            err = archive_invalid("local and central directory entry metadata differ")
            return None
    var lfh_name_len = _u16(bytes, lfh_offset + 26)
    var lfh_extra_len = _u16(bytes, lfh_offset + 28)
    var name_start = lfh_offset + 30
    var name_end = name_start + lfh_name_len
    if name_end > cd_start:
        err = archive_invalid("local filename out of bounds")
        return None
    var same = len(cd_raw_name) == lfh_name_len
    if same:
        for i in range(lfh_name_len):
            if bytes[name_start + i] != cd_raw_name[i]:
                same = False
                break
    if not same:
        err = archive_invalid("local and central directory filenames differ")
        return None
    var data_start = name_end + lfh_extra_len
    if data_start > cd_start:
        err = archive_invalid("local extra field out of bounds")
        return None
    var data_end = data_start + cd_comp
    if data_end > cd_start:
        err = archive_invalid("zip entry payload out of bounds")
        return None
    return _Interval(data_start, data_end)


def read_zip_archive(
    bytes: List[UInt8], limits: DotLottieLimits, mut err: LottieError
) -> Optional[ZipEntries]:
    """Parses and inflates all file entries of a ZIP archive under strict `DotLottieLimits`."""
    if len(bytes) > limits.max_archive_bytes:
        err = archive_size(len(bytes), limits.max_archive_bytes)
        return None
    if len(bytes) < 22:
        err = archive_invalid("zip archive truncated (< 22 bytes)")
        return None

    var eocd_pos = _find_eocd(bytes, err)
    if eocd_pos < 0:
        return None
    var disk_num = _u16(bytes, eocd_pos + 4)
    var cd_disk = _u16(bytes, eocd_pos + 6)
    var entries_disk = _u16(bytes, eocd_pos + 8)
    var total_entries = _u16(bytes, eocd_pos + 10)
    var cd_size = _u32(bytes, eocd_pos + 12)
    var cd_offset = _u32(bytes, eocd_pos + 16)

    if disk_num != 0 or cd_disk != 0 or entries_disk != total_entries:
        err = archive_invalid("multi-disk zip archives are not supported")
        return None
    if total_entries == 0xFFFF or cd_size == 0xFFFF_FFFF or cd_offset == 0xFFFF_FFFF:
        err = archive_invalid("ZIP64 archives are not supported")
        return None
    var entry_count = total_entries
    if entry_count > limits.max_entries:
        err = archive_entries(entry_count, limits.max_entries)
        return None

    var cd_start = cd_offset
    var cd_end = cd_start + cd_size
    if cd_end > eocd_pos:
        err = archive_invalid("central directory out of bounds")
        return None

    var pending = List[_Pending]()
    var seen = Set[String]()
    var intervals = List[_Interval]()
    var pos = cd_start
    var total_declared = 0

    for _ in range(entry_count):
        if pos + 46 > cd_end:
            err = archive_invalid("truncated central directory entry")
            return None
        if _u32(bytes, pos) != SIG_CD:
            err = archive_invalid("invalid central directory signature")
            return None

        var version_made = _u16(bytes, pos + 4)
        var flags = _u16(bytes, pos + 8)
        var method = _u16(bytes, pos + 10)
        var expected_crc = _u32(bytes, pos + 16)
        var comp_size = _u32(bytes, pos + 20)
        var uncomp_size = _u32(bytes, pos + 24)
        var name_len = _u16(bytes, pos + 28)
        var extra_len = _u16(bytes, pos + 30)
        var comment_len = _u16(bytes, pos + 32)
        var ext_attr = _u32(bytes, pos + 38)
        var lfh_offset = _u32(bytes, pos + 42)

        if flags & 0x01 != 0:
            err = archive_invalid("encrypted zip entries are not supported")
            return None
        if comp_size == 0xFFFF_FFFF or uncomp_size == 0xFFFF_FFFF or lfh_offset == 0xFFFF_FFFF:
            err = archive_invalid("ZIP64 entry sizes are not supported")
            return None
        if method != METHOD_STORE and method != METHOD_DEFLATE:
            err = archive_invalid("unsupported zip compression method: " + String(method))
            return None
        # Unix (3) and Darwin (19) symlinks: S_IFLNK in the upper 16 bits of external attributes.
        var host = version_made >> 8
        if (host == 3 or host == 19) and ((ext_attr >> 16) & 0o170000) == 0o120000:
            err = archive_path("symbolic link entries are forbidden in .lottie archives")
            return None

        var name_start = pos + 46
        var name_end = name_start + name_len
        if name_end > cd_end:
            err = archive_invalid("central directory filename out of bounds")
            return None
        var next_pos = name_end + extra_len + comment_len
        if next_pos > cd_end:
            err = archive_invalid("central directory extra/comment out of bounds")
            return None

        var raw_name_bytes = _slice(bytes, name_start, name_end)
        if not _utf8_valid(raw_name_bytes):
            err = archive_path("non-UTF-8 archive entry path")
            return None
        var raw_name = _string_from_bytes(raw_name_bytes)
        var normalized = normalize_archive_path(raw_name, err)
        if not normalized:
            return None
        var ap = normalized.value().copy()

        if uncomp_size > limits.max_entry_bytes:
            err = archive_size(uncomp_size, limits.max_entry_bytes)
            return None
        total_declared += uncomp_size
        if total_declared > limits.max_total_decompressed_bytes:
            err = archive_size(total_declared, limits.max_total_decompressed_bytes)
            return None
        if not _check_ratio(comp_size, uncomp_size, limits.max_compression_ratio, err):
            return None

        var range_opt = _validate_lfh_and_slice(
            bytes, lfh_offset, cd_start, raw_name_bytes, method, expected_crc,
            comp_size, uncomp_size, err,
        )
        if not range_opt:
            return None
        var rng = range_opt.value().copy()
        intervals.append(_Interval(lfh_offset, rng.end))

        if not ap.is_dir:
            if ap.path in seen:
                err = archive_invalid("duplicate zip archive entry: " + ap.path)
                return None
            seen.add(ap.path)
            pending.append(
                _Pending(ap.path, method, expected_crc, comp_size, uncomp_size, rng.start, rng.end)
            )

        pos = next_pos

    if pos != cd_end:
        err = archive_invalid("central directory length mismatch")
        return None

    # Overlapping-entry ZIP bombs are rejected before any payload is inflated.
    for i in range(1, len(intervals)):
        var j = i
        while j > 0:
            var a = intervals[j - 1]
            var b = intervals[j]
            if a.start < b.start or (a.start == b.start and a.end <= b.end):
                break
            intervals[j - 1] = b
            intervals[j] = a
            j -= 1
    for i in range(1, len(intervals)):
        if intervals[i - 1].end > intervals[i].start:
            err = archive_invalid("overlapping zip archive entries are forbidden")
            return None

    var files = Dict[String, List[UInt8]]()
    var order = List[String]()
    var total_decompressed = 0

    for k in range(len(pending)):
        var entry = pending[k].copy()
        var remaining_budget = limits.max_total_decompressed_bytes - total_decompressed
        if remaining_budget < 0:
            remaining_budget = 0
        var entry_cap = limits.max_entry_bytes
        if remaining_budget < entry_cap:
            entry_cap = remaining_budget

        var inflated = List[UInt8]()
        var payload_len = entry.data_end - entry.data_start
        if entry.method == METHOD_STORE:
            if entry.comp_size != entry.uncomp_size:
                err = archive_invalid("stored zip entry size mismatch")
                return None
            if payload_len > entry_cap:
                err = archive_size(payload_len, entry_cap)
                return None
            inflated.extend(_slice(bytes, entry.data_start, entry.data_end))
        else:
            var ratio_cap = Int.max
            if limits.max_compression_ratio > 0:
                ratio_cap = entry.comp_size * limits.max_compression_ratio
                if ratio_cap < MIN_RATIO_CHECK_BYTES:
                    ratio_cap = MIN_RATIO_CHECK_BYTES
            var hard_cap = entry_cap
            if ratio_cap < hard_cap:
                hard_cap = ratio_cap
            var src = _slice(bytes, entry.data_start, entry.data_end)
            var out_opt = inflate_raw_bounded(src, hard_cap, entry.comp_size, limits, err)
            if not out_opt:
                return None
            inflated = out_opt.value().copy()
            if len(inflated) != entry.uncomp_size:
                err = archive_invalid(
                    "zip entry " + entry.clean_path + " decompressed size mismatch"
                )
                return None

        if not _check_ratio(entry.comp_size, len(inflated), limits.max_compression_ratio, err):
            return None
        if Int(crc32(inflated)) != entry.expected_crc:
            err = archive_invalid("CRC-32 mismatch for zip entry: " + entry.clean_path)
            return None

        total_decompressed += len(inflated)
        if total_decompressed > limits.max_total_decompressed_bytes:
            err = archive_size(total_decompressed, limits.max_total_decompressed_bytes)
            return None

        order.append(entry.clean_path)
        files[entry.clean_path] = inflated^

    return ZipEntries(files^, order^, total_decompressed)
