# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/deflate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded RFC 1951 raw DEFLATE decompressor and IEEE 802.3 CRC-32 for `.lottie` ZIP extraction.

Delegates decoding and CRC-32 to `rune_deflate`, keeping the `DeflateError` contract and the
block caps (4096 + max_out/256 blocks, 64 empty blocks consecutive and cumulative).

Ported here (78.9): `MIN_RATIO_CHECK_BYTES`, `crc32`, `DeflateError`, `inflate_raw_stream`,
`inflate_raw_bounded`, and the archive error constructors (`archive_invalid`, `archive_path`,
`archive_entries`, `archive_size`, `archive_ratio`) that zip.mojo and manifest.mojo share.

Deviation in `inflate_raw_bounded`: `DeflateError.needed` is always `NO_NEEDED`. A limit hit maps to
`ArchiveCompressionRatioExceeded` when the ratio ceiling was the binding cap (exact with upstream),
and otherwise to `ArchiveSizeLimitExceeded` with `bytes` = `Int` max (Rust `usize::MAX`). Upstream can
also pick the ratio error when the entry cap binds, using the exact `need`; that case is size here.

Deviations: Rust `Result<usize, DeflateError>` is `InflateOutcome` (`ok`, `end`, `error`). The
`rune_deflate` port raises `OutputLimitExceeded` with no `needed` payload, so
`DeflateError.needed` is always `NO_NEEDED` (-1, Rust `None`) in this port. `OutOfMemory` is never
raised by the Mojo port. Any other inflate error maps to `malformed`, as upstream does.
"""

from rune_deflate.checksum import crc32 as rune_crc32
from rune_deflate.inflate import (
    InflateLimits,
    InflateScratch,
    inflate_raw_stream_with_limits,
)

from rune_vector.lottie.dotlottie.mod import DotLottieLimits
from rune_vector.lottie.limits import (
    ERR_ARCHIVE_COMPRESSION_RATIO_EXCEEDED,
    ERR_ARCHIVE_ENTRY_LIMIT_EXCEEDED,
    ERR_ARCHIVE_PATH_TRAVERSAL,
    ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED,
    ERR_INVALID_ARCHIVE,
    LottieError,
)

comptime MIN_RATIO_CHECK_BYTES: Int = 1024
"""Entries at most this large skip the compression-ratio check."""

comptime MAX_EMPTY_BLOCKS: Int = 64
"""Maximum cumulative (and consecutive) blocks in one DEFLATE stream that emit zero bytes."""

comptime MAX_BLOCKS_BASE: Int = 4096
"""Baseline block count cap before scaling linearly with `max_out_bytes`."""

comptime NO_NEEDED: Int = -1
"""Rust `needed: None`."""


def crc32(bytes: List[UInt8]) -> UInt32:
    """Computes IEEE 802.3 CRC-32."""
    return rune_crc32(bytes)


@fieldwise_init
struct DeflateError(Copyable, ImplicitlyCopyable):
    """Failure while inflating a bounded RFC 1951 raw DEFLATE stream.

    `malformed` true is Rust `DeflateError::Malformed`. Otherwise it is
    `LimitExceeded { needed }`, with `needed` set to `NO_NEEDED` (see module docstring).
    """

    var malformed: Bool
    var needed: Int

    @staticmethod
    def malformed_error() -> DeflateError:
        return DeflateError(True, NO_NEEDED)

    @staticmethod
    def limit_exceeded(needed: Int) -> DeflateError:
        return DeflateError(False, needed)


@fieldwise_init
struct InflateOutcome(Copyable, ImplicitlyCopyable):
    """Rust `Result<usize, DeflateError>`: `ok` means `end` is valid; otherwise `error` is set."""

    var ok: Bool
    var end: Int
    var error: DeflateError


def inflate_raw_stream(
    src: List[UInt8],
    start_pos: Int,
    mut out: List[UInt8],
    max_out_bytes: Int,
) -> InflateOutcome:
    """Inflates one RFC 1951 raw DEFLATE stream from `src[start_pos:]` into `out`.

    Caps `out` at `max_out_bytes`. On success `end` is the byte offset in `src` right after the
    byte-aligned end of the stream.
    """
    var limits = InflateLimits.new(max_out_bytes)
    limits.max_blocks = MAX_BLOCKS_BASE + max_out_bytes // 256
    limits.max_consecutive_empty_blocks = MAX_EMPTY_BLOCKS
    limits.max_total_empty_blocks = MAX_EMPTY_BLOCKS
    var scratch = InflateScratch()
    try:
        var end = inflate_raw_stream_with_limits(src, start_pos, out, limits, scratch)
        return InflateOutcome(True, end, DeflateError.malformed_error())
    except e:
        var msg = String(e)
        if msg == "OutputLimitExceeded":
            return InflateOutcome(False, 0, DeflateError.limit_exceeded(NO_NEEDED))
        return InflateOutcome(False, 0, DeflateError.malformed_error())


def archive_invalid(msg: String) -> LottieError:
    """Rust `LottieError::InvalidArchive(msg)`."""
    return LottieError(ERR_INVALID_ARCHIVE, "invalid .lottie archive: " + msg)


def archive_path(msg: String) -> LottieError:
    """Rust `LottieError::ArchivePathTraversal(msg)`."""
    return LottieError(ERR_ARCHIVE_PATH_TRAVERSAL, "unsafe .lottie path: " + msg)


def archive_entries(count: Int, max: Int) -> LottieError:
    """Rust `LottieError::ArchiveEntryLimitExceeded { count, max }`."""
    return LottieError(
        ERR_ARCHIVE_ENTRY_LIMIT_EXCEEDED,
        ".lottie archive entry count (" + String(count) + ") exceeded limit (" + String(max) + ")",
    )


def archive_size(bytes: Int, max: Int) -> LottieError:
    """Rust `LottieError::ArchiveSizeLimitExceeded { bytes, max }`."""
    return LottieError(
        ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED,
        ".lottie archive size (" + String(bytes) + " bytes) exceeded limit (" + String(max) + ")",
    )


def archive_ratio(compressed: Int, decompressed: Int, max_ratio: Int) -> LottieError:
    """Rust `LottieError::ArchiveCompressionRatioExceeded { .. }`."""
    return LottieError(
        ERR_ARCHIVE_COMPRESSION_RATIO_EXCEEDED,
        ".lottie entry inflation ratio (" + String(decompressed) + "/" + String(compressed)
        + ") exceeded max " + String(max_ratio) + "x",
    )


def inflate_raw_bounded(
    src: List[UInt8],
    hard_cap: Int,
    compressed_len: Int,
    limits: DotLottieLimits,
    mut err: LottieError,
) -> Optional[List[UInt8]]:
    """Inflates one zip entry payload under `hard_cap`; on failure returns None and sets `err`."""
    var out = List[UInt8]()
    var outcome = inflate_raw_stream(src, 0, out, hard_cap)
    if outcome.ok:
        return out^
    if outcome.error.malformed:
        err = archive_invalid("malformed DEFLATE stream in zip entry")
    elif limits.max_compression_ratio > 0 and hard_cap >= compressed_len * limits.max_compression_ratio:
        # The ratio ceiling was the binding cap (the caller passes `min(entry cap, ratio cap)`), so
        # the stream needs more than `hard_cap` > `compressed_len * max_ratio` bytes: upstream's
        # `Some(need)` ratio branch. `decompressed` is only the lower bound `hard_cap + 1`.
        err = archive_ratio(compressed_len, hard_cap + 1, limits.max_compression_ratio)
    else:
        # The entry byte cap was binding. The `rune_deflate` port carries no `needed` payload, so
        # upstream's `Some(need)` ratio check cannot be re-run here; this is the `needed: None` size error.
        err = archive_size(Int.max, limits.max_entry_bytes)
    return None
