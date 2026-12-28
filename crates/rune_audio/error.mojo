# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode budget enforcement.

`AudioError` values are raised as `Error(<Rust Debug text of the variant>)`, for example
`Error("UnexpectedEof")` or `Error("SampleRateExceeded { sample_rate: 1000000, max: 768000 }")`.
`u64`/`usize` quantities are `Int` (64-bit signed).
"""

comptime DEFAULT_MAX_FRAMES: Int = 64 * 1024 * 1024
comptime DEFAULT_MAX_CHANNELS: Int = 32
comptime DEFAULT_MAX_SAMPLE_RATE: Int = 768000
comptime DEFAULT_MAX_BYTES: Int = 256 * 1024 * 1024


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


@fieldwise_init
struct DecodeLimits(Copyable, ImplicitlyCopyable):
    var max_frames: Int
    var max_channels: Int
    var max_sample_rate: Int
    var max_bytes: Int

    @staticmethod
    def default() -> Self:
        return Self(
            DEFAULT_MAX_FRAMES,
            DEFAULT_MAX_CHANNELS,
            DEFAULT_MAX_SAMPLE_RATE,
            DEFAULT_MAX_BYTES,
        )

    def validate_stream(self, sample_rate: Int, channels: Int) raises:
        """Validates `sample_rate` and `channels` against non-zero minimums and bounds."""
        if sample_rate == 0 or channels == 0:
            raise Error("InvalidHeader")
        if sample_rate > self.max_sample_rate:
            raise Error(
                "SampleRateExceeded { sample_rate: "
                + String(sample_rate)
                + ", max: "
                + String(self.max_sample_rate)
                + " }"
            )
        if channels > self.max_channels:
            raise Error(
                "ChannelsExceeded { channels: "
                + String(channels)
                + ", max: "
                + String(self.max_channels)
                + " }"
            )

    def checked_sample_count(self, frames: Int, channels: Int) raises -> Int:
        """Validates `frames` and returns the interleaved `f32` sample count if within limits."""
        if frames > self.max_frames:
            raise Error(
                "FramesExceeded { frames: "
                + String(frames)
                + ", max: "
                + String(self.max_frames)
                + " }"
            )
        var samples = frames * channels
        var bytes = samples * 4
        self.check_bytes(bytes)
        return samples

    def check_bytes(self, bytes: Int) raises:
        """Ensures `bytes` does not exceed `max_bytes`."""
        if bytes > self.max_bytes:
            raise err_memory(bytes, self.max_bytes)
