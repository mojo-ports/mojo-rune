# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WebP decode errors, limits and budgets.

Errors are raised as `Error("<Rust Debug text>")`, e.g. `Error("UnexpectedEof")` or
`Error("DimensionsExceeded { width: 5, height: 6 }")`: the message is exactly Rust's `{:?}` of `WebpError`.
Deviations: `u64`/`usize` limits are `Int` (64-bit signed), so `DecodeLimits.unlimited()` uses `Int.MAX`
instead of `u64::MAX`; `OutOfMemory` is never raised; the `try_reserve*` helpers are not ported
(every allocation is first covered by a `check_*`/`ByteBudget` that raises the same errors).
"""

comptime DEFAULT_MAX_DIMENSION: Int = 16384
comptime DEFAULT_MAX_PIXELS: Int = 8192 * 8192
comptime DEFAULT_MAX_BYTES: Int = 256 * 1024 * 1024
comptime DEFAULT_MAX_CHUNKS: Int = 65536
comptime MAX_METADATA_BYTES: Int = 16 * 1024 * 1024
comptime ISIZE_MAX: Int = 0x7FFFFFFFFFFFFFFF


def err_invalid_buffer_length(expected: Int, actual: Int) -> Error:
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


def err_pixels_exceeded(pixels: Int, mx: Int) -> Error:
    return Error("PixelsExceeded { pixels: " + String(pixels) + ", max: " + String(mx) + " }")


def err_too_many_chunks(mx: Int) -> Error:
    return Error("TooManyChunks { max: " + String(mx) + " }")


def err_memory_limit(needed: Int, has_needed: Bool, mx: Int) -> Error:
    if has_needed:
        return Error(
            "MemoryLimitExceeded { needed: Some("
            + String(needed)
            + "), max: "
            + String(mx)
            + " }"
        )
    return Error("MemoryLimitExceeded { needed: None, max: " + String(mx) + " }")


@fieldwise_init
struct DecodeLimits(Copyable, ImplicitlyCopyable):
    var max_width: Int
    var max_height: Int
    var max_pixels: Int
    var max_bytes: Int
    var max_chunks: Int

    @staticmethod
    def default() -> DecodeLimits:
        return DecodeLimits(
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_PIXELS,
            DEFAULT_MAX_BYTES,
            DEFAULT_MAX_CHUNKS,
        )

    @staticmethod
    def new(max_width: Int, max_height: Int, max_pixels: Int, max_bytes: Int) -> DecodeLimits:
        return DecodeLimits(max_width, max_height, max_pixels, max_bytes, DEFAULT_MAX_CHUNKS)

    def with_max_chunks(self, max_chunks: Int) -> DecodeLimits:
        return DecodeLimits(
            self.max_width, self.max_height, self.max_pixels, self.max_bytes, max_chunks
        )

    @staticmethod
    def unlimited() -> DecodeLimits:
        return DecodeLimits(0xFFFFFFFF, 0xFFFFFFFF, ISIZE_MAX, ISIZE_MAX, 0xFFFFFFFF)

    def check_dimensions(self, width: Int, height: Int) raises -> Int:
        if width == 0 or height == 0:
            raise Error("InvalidDimensions")
        if width > self.max_width or height > self.max_height:
            raise err_dimensions_exceeded(width, height)
        var pixels = width * height
        if pixels > self.max_pixels:
            raise err_pixels_exceeded(pixels, self.max_pixels)
        return pixels

    def check_bytes(self, nbytes: Int) raises -> Int:
        if nbytes > self.max_bytes:
            raise err_memory_limit(nbytes, True, self.max_bytes)
        return nbytes

    def check_image_bytes(self, width: Int, height: Int, bytes_per_pixel: Int) raises -> Int:
        var pixels = self.check_dimensions(width, height)
        return self.check_bytes(pixels * bytes_per_pixel)

    def max_metadata_bytes(self) -> Int:
        if self.max_bytes < MAX_METADATA_BYTES:
            return self.max_bytes
        return MAX_METADATA_BYTES


@fieldwise_init
struct ByteBudget(Copyable, ImplicitlyCopyable):
    var remaining: Int
    var mx: Int

    @staticmethod
    def new(mx: Int) -> ByteBudget:
        return ByteBudget(mx, mx)

    def charge(mut self, nbytes: Int) raises:
        if nbytes > self.remaining:
            raise err_memory_limit((self.mx - self.remaining) + nbytes, True, self.mx)
        self.remaining -= nbytes

    def max(self) -> Int:
        return self.mx


@fieldwise_init
struct ChunkBudget(Copyable, ImplicitlyCopyable):
    var remaining: Int
    var mx: Int

    @staticmethod
    def new(mx: Int) -> ChunkBudget:
        return ChunkBudget(mx, mx)

    def take(mut self) raises:
        if self.remaining == 0:
            raise err_too_many_chunks(self.mx)
        self.remaining -= 1
