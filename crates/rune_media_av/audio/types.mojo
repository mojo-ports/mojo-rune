# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public value types, events, and error types for the audio output.

Deviations: the Rust `pub use crate::clock::AudioPosition` re-export is not ported here because
`AudioPosition` lives in `rune_media_surface.clock.rational` (see `clock/mod.mojo`); callers
import it from there. Rust `#[non_exhaustive]` enums with payloads become a `kind` tag plus
payload fields. Rust `Display` becomes `to_string()`.
"""


@fieldwise_init
struct SampleFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `SampleFormat`: interleaved `I16` (code 0) or `F32` (code 1) little-endian PCM."""

    var code: Int

    @staticmethod
    def i16() -> SampleFormat:
        return SampleFormat(0)

    @staticmethod
    def f32() -> SampleFormat:
        return SampleFormat(1)

    def bytes_per_sample(self) -> Int:
        return 2 if self.code == 0 else 4

    def __eq__(self, other: SampleFormat) -> Bool:
        return self.code == other.code

    def __ne__(self, other: SampleFormat) -> Bool:
        return self.code != other.code


comptime BACKEND_PULSE_AUDIO: Int = 0
comptime BACKEND_ALSA: Int = 1
comptime BACKEND_WASAPI: Int = 2
comptime BACKEND_CORE_AUDIO: Int = 3
comptime BACKEND_SILENT: Int = 4


@fieldwise_init
struct AudioBackend(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `AudioBackend`: which platform audio backend drives an output."""

    var code: Int

    def __eq__(self, other: AudioBackend) -> Bool:
        return self.code == other.code

    def __ne__(self, other: AudioBackend) -> Bool:
        return self.code != other.code


comptime OUTPUT_STATE_PAUSED: Int = 0
comptime OUTPUT_STATE_PLAYING: Int = 1
comptime OUTPUT_STATE_DRAINING: Int = 2
comptime OUTPUT_STATE_INTERRUPTED: Int = 3
comptime OUTPUT_STATE_ENDED: Int = 4
comptime OUTPUT_STATE_DEVICE_LOST: Int = 5


@fieldwise_init
struct AudioOutputState(Copyable, ImplicitlyCopyable):
    """Rust `AudioOutputState`. `message` is only meaningful for `DEVICE_LOST`."""

    var kind: Int
    var message: String

    @staticmethod
    def paused() -> AudioOutputState:
        return AudioOutputState(OUTPUT_STATE_PAUSED, "")

    @staticmethod
    def playing() -> AudioOutputState:
        return AudioOutputState(OUTPUT_STATE_PLAYING, "")

    @staticmethod
    def draining() -> AudioOutputState:
        return AudioOutputState(OUTPUT_STATE_DRAINING, "")

    @staticmethod
    def interrupted() -> AudioOutputState:
        return AudioOutputState(OUTPUT_STATE_INTERRUPTED, "")

    @staticmethod
    def ended() -> AudioOutputState:
        return AudioOutputState(OUTPUT_STATE_ENDED, "")

    @staticmethod
    def device_lost(msg: String) -> AudioOutputState:
        return AudioOutputState(OUTPUT_STATE_DEVICE_LOST, msg)


comptime EVENT_UNDERRUN: Int = 0
comptime EVENT_DEVICE_CHANGED: Int = 1
comptime EVENT_INTERRUPTED: Int = 2
comptime EVENT_RESUMED: Int = 3
comptime EVENT_ENDED: Int = 4
comptime EVENT_DEVICE_LOST: Int = 5


@fieldwise_init
struct AudioEvent(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `AudioEvent`. Payload fields are used only by the kinds noted in comments:
    `sample_rate`/`channels` for `DEVICE_CHANGED`, `message` for `DEVICE_LOST`."""

    var kind: Int
    var sample_rate: UInt32
    var channels: UInt16
    var message: String

    @staticmethod
    def underrun() -> AudioEvent:
        return AudioEvent(EVENT_UNDERRUN, 0, 0, "")

    @staticmethod
    def device_changed(sample_rate: UInt32, channels: UInt16) -> AudioEvent:
        return AudioEvent(EVENT_DEVICE_CHANGED, sample_rate, channels, "")

    @staticmethod
    def interrupted() -> AudioEvent:
        return AudioEvent(EVENT_INTERRUPTED, 0, 0, "")

    @staticmethod
    def resumed() -> AudioEvent:
        return AudioEvent(EVENT_RESUMED, 0, 0, "")

    @staticmethod
    def ended() -> AudioEvent:
        return AudioEvent(EVENT_ENDED, 0, 0, "")

    @staticmethod
    def device_lost(msg: String) -> AudioEvent:
        return AudioEvent(EVENT_DEVICE_LOST, 0, 0, msg)

    def __eq__(self, other: AudioEvent) -> Bool:
        return (
            self.kind == other.kind
            and self.sample_rate == other.sample_rate
            and self.channels == other.channels
            and self.message == other.message
        )

    def __ne__(self, other: AudioEvent) -> Bool:
        return not (self == other)


comptime OUTPUT_ERR_INVALID_SPEC: Int = 0
comptime OUTPUT_ERR_DEVICE_NOT_FOUND: Int = 1
comptime OUTPUT_ERR_UNSUPPORTED: Int = 2
comptime OUTPUT_ERR_OPEN_FAILED: Int = 3


@fieldwise_init
struct AudioOutputError(Copyable, ImplicitlyCopyable):
    """Rust `AudioOutputError`. `message` is empty for `Unsupported`."""

    var kind: Int
    var message: String

    @staticmethod
    def invalid_spec(msg: String) -> AudioOutputError:
        return AudioOutputError(OUTPUT_ERR_INVALID_SPEC, msg)

    @staticmethod
    def device_not_found(msg: String) -> AudioOutputError:
        return AudioOutputError(OUTPUT_ERR_DEVICE_NOT_FOUND, msg)

    @staticmethod
    def unsupported() -> AudioOutputError:
        return AudioOutputError(OUTPUT_ERR_UNSUPPORTED, "")

    @staticmethod
    def open_failed(msg: String) -> AudioOutputError:
        return AudioOutputError(OUTPUT_ERR_OPEN_FAILED, msg)

    def to_string(self) -> String:
        """Rust `Display` text for each variant."""
        if self.kind == OUTPUT_ERR_INVALID_SPEC:
            return "invalid audio output spec: " + self.message
        if self.kind == OUTPUT_ERR_DEVICE_NOT_FOUND:
            return "audio output device not found: " + self.message
        if self.kind == OUTPUT_ERR_UNSUPPORTED:
            return "audio output isn't supported on this platform yet"
        return "couldn't open audio output: " + self.message

    def to_error(self) -> Error:
        return Error(self.to_string())


comptime PUSH_ERR_FULL: Int = 0
comptime PUSH_ERR_DRAINING: Int = 1
comptime PUSH_ERR_DEVICE_LOST: Int = 2
comptime PUSH_ERR_FORMAT_MISMATCH: Int = 3
comptime PUSH_ERR_UNALIGNED: Int = 4
comptime PUSH_ERR_PULL_MODE: Int = 5


@fieldwise_init
struct AudioPushError(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `AudioPushError`: why a push accepted no frames."""

    var kind: Int

    def __eq__(self, other: AudioPushError) -> Bool:
        return self.kind == other.kind

    def __ne__(self, other: AudioPushError) -> Bool:
        return self.kind != other.kind

    def to_string(self) -> String:
        if self.kind == PUSH_ERR_FULL:
            return "audio output buffer is full"
        if self.kind == PUSH_ERR_DRAINING:
            return "audio output is draining or ended"
        if self.kind == PUSH_ERR_DEVICE_LOST:
            return "audio output device was lost"
        if self.kind == PUSH_ERR_FORMAT_MISMATCH:
            return "sample format mismatch"
        if self.kind == PUSH_ERR_UNALIGNED:
            return "PCM slice length is not aligned to whole frames"
        return "cannot push PCM into a pull-mode audio output stream"

    def to_error(self) -> Error:
        return Error(self.to_string())
