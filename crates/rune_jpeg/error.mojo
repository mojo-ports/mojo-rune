# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode budget enforcement.

`JpegError` values are raised as `Error(<Rust Debug text of the variant>)`, for example
`Error("UnexpectedEof")` or `Error("MissingHuffmanTable { is_ac: true, index: 1 }")`.
`u64`/`usize` quantities are `Int` (64-bit signed).
"""

comptime DEFAULT_MAX_DIMENSION: Int = 16384
comptime DEFAULT_MAX_PIXELS: Int = 8192 * 8192
comptime DEFAULT_MAX_BYTES: Int = 256 * 1024 * 1024
comptime DEFAULT_MAX_SCANS: Int = 256
comptime MAX_METADATA_BYTES: Int = 16 * 1024 * 1024
comptime ISIZE_MAX: Int = 9223372036854775807


def err_dimensions_exceeded(width: Int, height: Int) -> Error:
    return Error(
        "DimensionsExceeded { width: "
        + String(width)
        + ", height: "
        + String(height)
        + " }"
    )


def err_memory(needed: Int, max_bytes: Int) -> Error:
    """`needed < 0` means `None`."""
    if needed < 0:
        return Error(
            "MemoryLimitExceeded { needed: None, max: " + String(max_bytes) + " }"
        )
    return Error(
        "MemoryLimitExceeded { needed: Some("
        + String(needed)
        + "), max: "
        + String(max_bytes)
        + " }"
    )


def err_missing_huffman(is_ac: Bool, index: Int) -> Error:
    var kind = "true" if is_ac else "false"
    return Error(
        "MissingHuffmanTable { is_ac: " + kind + ", index: " + String(index) + " }"
    )


def err_restart(expected: Int, found: Int) -> Error:
    """`found < 0` means `None`."""
    if found < 0:
        return Error(
            "InvalidRestartMarker { expected: " + String(expected) + ", found: None }"
        )
    return Error(
        "InvalidRestartMarker { expected: "
        + String(expected)
        + ", found: Some("
        + String(found)
        + ") }"
    )


@fieldwise_init
struct DecodeLimits(Copyable, ImplicitlyCopyable):
    var max_width: Int
    var max_height: Int
    var max_pixels: Int
    var max_bytes: Int
    var max_scans: Int

    @staticmethod
    def default() -> Self:
        return Self(
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_PIXELS,
            DEFAULT_MAX_BYTES,
            DEFAULT_MAX_SCANS,
        )

    @staticmethod
    def new(max_width: Int, max_height: Int, max_pixels: Int, max_bytes: Int) -> Self:
        return Self(max_width, max_height, max_pixels, max_bytes, DEFAULT_MAX_SCANS)

    def with_max_scans(self, max_scans: Int) -> Self:
        var c = self
        c.max_scans = max_scans
        return c

    @staticmethod
    def unlimited() -> Self:
        # Rust uses u32::MAX / u64::MAX / isize::MAX; Int has no larger value.
        return Self(4294967295, 4294967295, ISIZE_MAX, ISIZE_MAX, 4294967295)

    def check_dimensions(self, width: Int, height: Int) raises -> Int:
        if width == 0 or height == 0:
            raise Error("InvalidDimensions")
        if width > self.max_width or height > self.max_height:
            raise err_dimensions_exceeded(width, height)
        var pixels = width * height
        if pixels > self.max_pixels:
            raise Error(
                "PixelsExceeded { pixels: "
                + String(pixels)
                + ", max: "
                + String(self.max_pixels)
                + " }"
            )
        return pixels

    def check_bytes(self, nbytes: Int) raises -> Int:
        if nbytes > self.max_bytes:
            raise err_memory(nbytes, self.max_bytes)
        return nbytes

    def check_image_bytes(self, width: Int, height: Int, bytes_per_pixel: Int) raises -> Int:
        var pixels = self.check_dimensions(width, height)
        return self.check_bytes(pixels * bytes_per_pixel)

    def max_metadata_bytes(self) -> Int:
        if self.max_bytes < MAX_METADATA_BYTES:
            return self.max_bytes
        return MAX_METADATA_BYTES
