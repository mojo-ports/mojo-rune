# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/{error,lib}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Codec error text, decode budget enforcement, alpha helpers.

`CodecError` values are raised as `Error(<Rust Debug text of the variant>)`, for example
`Error("UnexpectedEof")`, `Error("InvalidFilter(7)")` or
`Error("MemoryLimitExceeded { needed: Some(10), max: 5 }")`.
Deviation: a `DeflateError::OutputLimitExceeded` carries no `needed` in the Mojo deflate port, so
the mapped error prints `needed: Some(?)`.
`u64`/`usize` quantities are `Int` (64-bit signed); `u32` dimensions are `Int`.
"""

comptime DEFAULT_MAX_DIMENSION: Int = 16384
comptime DEFAULT_MAX_PIXELS: Int = 8192 * 8192
comptime DEFAULT_MAX_BYTES: Int = 256 * 1024 * 1024
comptime ISIZE_MAX: Int = 9223372036854775807
comptime MAX_PNG_U31: Int = 2147483647


def kind_debug(kind: UInt32) -> String:
    return (
        "["
        + String(Int((kind >> 24) & 255))
        + ", "
        + String(Int((kind >> 16) & 255))
        + ", "
        + String(Int((kind >> 8) & 255))
        + ", "
        + String(Int(kind & 255))
        + "]"
    )


def err_crc(kind: UInt32, expected: UInt32, actual: UInt32) -> Error:
    return Error(
        "CrcMismatch { chunk: "
        + kind_debug(kind)
        + ", expected: "
        + String(Int(expected))
        + ", actual: "
        + String(Int(actual))
        + " }"
    )


def err_critical(kind: UInt32) -> Error:
    return Error("UnsupportedCriticalChunk(" + kind_debug(kind) + ")")


def err_filter(b: Int) -> Error:
    return Error("InvalidFilter(" + String(b) + ")")


def err_buffer_length(expected: Int, actual: Int) -> Error:
    return Error(
        "InvalidBufferLength { expected: "
        + String(expected)
        + ", actual: "
        + String(actual)
        + " }"
    )


def err_dimensions_exceeded(width: Int, height: Int) -> Error:
    return Error(
        "DimensionsExceeded { width: " + String(width) + ", height: " + String(height) + " }"
    )


def err_memory(needed: Int, max_bytes: Int) -> Error:
    """`needed < 0` means `None`, `needed == -2` prints `Some(?)` (deflate-origin)."""
    if needed == -1:
        return Error("MemoryLimitExceeded { needed: None, max: " + String(max_bytes) + " }")
    if needed == -2:
        return Error("MemoryLimitExceeded { needed: Some(?), max: " + String(max_bytes) + " }")
    return Error(
        "MemoryLimitExceeded { needed: Some(" + String(needed) + "), max: " + String(max_bytes) + " }"
    )


def map_deflate_err(err: Error, max_bytes: Int) -> Error:
    """`CodecError::from(DeflateError)` plus the `OutputLimitExceeded` mapping."""
    var s = String(err)
    if s == "OutputLimitExceeded":
        return err_memory(-2, max_bytes)
    if s == "UnexpectedEof" or s == "OutOfMemory" or s == "TrailingData":
        return Error(s)
    return Error("Deflate(" + s + ")")


def error_is(err: Error, variant: String) -> Bool:
    return String(err) == variant


@fieldwise_init
struct DecodeLimits(Copyable, ImplicitlyCopyable):
    var max_width: Int
    var max_height: Int
    var max_pixels: Int
    var max_bytes: Int

    @staticmethod
    def default() -> Self:
        return Self(
            DEFAULT_MAX_DIMENSION, DEFAULT_MAX_DIMENSION, DEFAULT_MAX_PIXELS, DEFAULT_MAX_BYTES
        )

    @staticmethod
    def unlimited() -> Self:
        return Self(4294967295, 4294967295, ISIZE_MAX, ISIZE_MAX)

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
        """`nbytes < 0` stands for a value that overflowed `isize`."""
        if nbytes < 0:
            raise err_memory(-1, self.max_bytes)
        if nbytes > self.max_bytes:
            raise err_memory(nbytes, self.max_bytes)
        return nbytes

    def check_image_bytes(self, width: Int, height: Int, bytes_per_pixel: Int) raises -> Int:
        var pixels = self.check_dimensions(width, height)
        if pixels > ISIZE_MAX // bytes_per_pixel:
            raise err_memory(-1, self.max_bytes)
        return self.check_bytes(pixels * bytes_per_pixel)


def checked_mul(a: Int, b: Int) -> Int:
    """`a * b` for non-negative operands, or `-1` when it overflows `isize`."""
    if a == 0 or b == 0:
        return 0
    if a > ISIZE_MAX // b:
        return -1
    return a * b


def checked_add(a: Int, b: Int) -> Int:
    if a < 0 or b < 0 or a > ISIZE_MAX - b:
        return -1
    return a + b


enum AlphaMode(Copyable, ImplicitlyCopyable, Equatable):
    case Straight
    case Premultiplied

    def is_premultiplied(self) -> Bool:
        match self:
            case AlphaMode.Straight:
                return False
            case AlphaMode.Premultiplied:
                return True


@always_inline
def premultiply_channel(c: UInt8, a: UInt8) -> UInt8:
    var t = UInt32(c) * UInt32(a) + 128
    return UInt8(((t + (t >> 8)) >> 8) & 255)


def premultiply_rgba8(mut rgba: List[UInt8]):
    var n = len(rgba) // 4
    for i in range(n):
        var o = i * 4
        var a = rgba[o + 3]
        if a == 0:
            rgba[o] = 0
            rgba[o + 1] = 0
            rgba[o + 2] = 0
        elif a != 255:
            rgba[o] = premultiply_channel(rgba[o], a)
            rgba[o + 1] = premultiply_channel(rgba[o + 1], a)
            rgba[o + 2] = premultiply_channel(rgba[o + 2], a)
