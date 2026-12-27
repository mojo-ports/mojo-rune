# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode budget limits and error constructors.

Errors are raised as `Error("<ExrError variant>")`; payload variants as `Error("Name(a,b)")`.
Deviation: `Deflate(err)` carries the deflate variant name; `OutputLimitExceeded` from the Mojo
deflate has no `needed` payload, so it maps to `MemoryLimitExceeded(None,max)`.
"""

comptime DEFAULT_MAX_DIMENSION: Int = 16384
comptime DEFAULT_MAX_PIXELS: Int = 8192 * 8192
comptime DEFAULT_MAX_BYTES: Int = 256 * 1024 * 1024
comptime DEFAULT_MAX_CHANNELS: Int = 256
comptime DEFAULT_MAX_HEADER_BYTES: Int = 2 * 1024 * 1024
comptime ISIZE_MAX: Int = 9223372036854775807
comptime U32_MAX: Int = 4294967295
comptime NEEDED_NONE: Int = -1


def mem_limit_error(needed: Int, max_bytes: Int) -> Error:
    """`needed == NEEDED_NONE` means `needed: None`."""
    if needed == NEEDED_NONE:
        return Error("MemoryLimitExceeded(None," + String(max_bytes) + ")")
    return Error("MemoryLimitExceeded(" + String(needed) + "," + String(max_bytes) + ")")


def map_deflate_err(msg: String, max_bytes: Int) -> Error:
    if msg == "OutputLimitExceeded":
        return mem_limit_error(NEEDED_NONE, max_bytes)
    if msg == "UnexpectedEof" or msg == "OutOfMemory" or msg == "TrailingData":
        return Error(msg)
    return Error("Deflate(" + msg + ")")


@fieldwise_init
struct ExrLimits(Copyable, ImplicitlyCopyable):
    var max_width: Int
    var max_height: Int
    var max_pixels: Int
    var max_bytes: Int
    var max_channels: Int
    var max_header_bytes: Int

    @staticmethod
    def default() -> ExrLimits:
        return ExrLimits(
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_PIXELS,
            DEFAULT_MAX_BYTES,
            DEFAULT_MAX_CHANNELS,
            DEFAULT_MAX_HEADER_BYTES,
        )

    @staticmethod
    def unlimited() -> ExrLimits:
        return ExrLimits(U32_MAX, U32_MAX, ISIZE_MAX, ISIZE_MAX, ISIZE_MAX, ISIZE_MAX)

    def check_dimensions(self, width: Int, height: Int) raises -> Int:
        if width == 0 or height == 0:
            raise Error("InvalidDimensions")
        if width > self.max_width or height > self.max_height:
            raise Error("DimensionsExceeded(" + String(width) + "," + String(height) + ")")
        var p64 = UInt64(width) * UInt64(height)
        if p64 > UInt64(self.max_pixels):
            raise Error("PixelsExceeded(" + String(p64) + "," + String(self.max_pixels) + ")")
        if p64 > UInt64(ISIZE_MAX):
            return ISIZE_MAX
        return Int(p64)

    def check_bytes(self, bytes: Int) raises -> Int:
        if bytes > self.max_bytes:
            raise mem_limit_error(bytes, self.max_bytes)
        return bytes

    def check_image_bytes(self, width: Int, height: Int, bytes_per_pixel: Int) raises -> Int:
        var pixels = self.check_dimensions(width, height)
        # pixels <= 2^53 range in practice; max_pixels bounds it (unlimited is checked below)
        if pixels > ISIZE_MAX // bytes_per_pixel:
            raise mem_limit_error(NEEDED_NONE, self.max_bytes)
        return self.check_bytes(pixels * bytes_per_pixel)
