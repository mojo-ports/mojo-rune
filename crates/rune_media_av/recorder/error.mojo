# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/recorder/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Structured error type for recorder failures and interruptions.

Deviations: the Rust `#[non_exhaustive]` enum with `String` payloads becomes a `kind` tag plus a
`message` field, as in `audio/input/error.mojo`. `Display` becomes `to_string()`, and
`std::error::Error` becomes `to_error()`. Rust `AudioInputError::Unsupported` carries no message,
so its recorder message is fixed text. `From<AudioInputError>` is `from_input` with no device ID.
"""

from std.collections import Optional

from rune_media_av.audio.input.error import (
    AudioInputError,
    INPUT_ERR_DEVICE_NOT_FOUND,
    INPUT_ERR_INVALID_CONFIG,
    INPUT_ERR_OPEN_FAILED,
    INPUT_ERR_PERMISSION_DENIED,
    INPUT_ERR_UNSUPPORTED,
)


comptime RECORDER_ERR_INVALID_CONFIG: Int = 0
comptime RECORDER_ERR_PERMISSION_DENIED: Int = 1
comptime RECORDER_ERR_DEVICE_NOT_FOUND: Int = 2
comptime RECORDER_ERR_DEVICE_LOST: Int = 3
comptime RECORDER_ERR_IO: Int = 4
comptime RECORDER_ERR_UNSUPPORTED: Int = 5
comptime RECORDER_ERR_BACKEND: Int = 6


def _contains(haystack: String, needle: String) -> Bool:
    return needle in haystack


def _trim(s: String) -> String:
    return String(s.strip())


@fieldwise_init
struct RecorderError(Copyable, ImplicitlyCopyable):
    """Typed cause of a recorder failure or interruption. Rust `RecorderError`.

    `message` is lowercase with no trailing period, matching `RecorderState`."""

    var kind: Int
    var message: String

    @staticmethod
    def invalid_config(msg: String) -> RecorderError:
        """Sample rate, channel count, device ID, or duration cap is invalid."""
        return RecorderError(RECORDER_ERR_INVALID_CONFIG, msg)

    @staticmethod
    def permission_denied(msg: String) -> RecorderError:
        """Microphone access was denied or restricted, or the bundle lacks its usage description."""
        return RecorderError(RECORDER_ERR_PERMISSION_DENIED, msg)

    @staticmethod
    def device_not_found(msg: String) -> RecorderError:
        """No input device is connected, or the requested device ID was not found."""
        return RecorderError(RECORDER_ERR_DEVICE_NOT_FOUND, msg)

    @staticmethod
    def device_lost(msg: String) -> RecorderError:
        """The input device disconnected or changed while recording."""
        return RecorderError(RECORDER_ERR_DEVICE_LOST, msg)

    @staticmethod
    def io(msg: String) -> RecorderError:
        """Reading, creating, writing, or finalizing a recording file or container failed."""
        return RecorderError(RECORDER_ERR_IO, msg)

    @staticmethod
    def unsupported(msg: String) -> RecorderError:
        """The format or target isn't supported on this platform."""
        return RecorderError(RECORDER_ERR_UNSUPPORTED, msg)

    @staticmethod
    def backend(msg: String) -> RecorderError:
        """Opening, starting, encoding, or stopping the platform recorder failed."""
        return RecorderError(RECORDER_ERR_BACKEND, msg)

    def __eq__(self, other: RecorderError) -> Bool:
        return self.kind == other.kind and self.message == other.message

    def to_string(self) -> String:
        """The diagnostic message without a trailing period (Rust `Display`)."""
        return self.message

    def to_error(self) -> Error:
        return Error(self.message)

    @staticmethod
    def from_input(err: AudioInputError, device_id: Optional[String]) -> RecorderError:
        """Maps an `AudioInputError` into a typed `RecorderError`, keeping the lowercase wording
        used by `RecorderState`. `device_id` is the requested input device, if any."""
        if err.kind == INPUT_ERR_DEVICE_NOT_FOUND:
            if device_id:
                return RecorderError.device_not_found(
                    "input device '" + device_id.value() + "' was not found"
                )
            if _contains(err.message, "no default"):
                return RecorderError.device_not_found("no microphone is connected")
            return RecorderError.device_not_found("no microphone is connected: " + err.message)
        if err.kind == INPUT_ERR_PERMISSION_DENIED:
            var detail = _trim(err.message)
            if detail.byte_length() == 0:
                return RecorderError.permission_denied("microphone access is denied")
            return RecorderError.permission_denied("microphone access is denied: " + detail)
        if err.kind == INPUT_ERR_INVALID_CONFIG:
            return RecorderError.invalid_config("invalid recording settings: " + err.message)
        if err.kind == INPUT_ERR_UNSUPPORTED:
            return RecorderError.unsupported("recording isn't supported on this platform")
        if err.kind == INPUT_ERR_OPEN_FAILED:
            return RecorderError.backend(
                "couldn't start recording from the microphone: " + err.message
            )
        return RecorderError.backend("couldn't start recording from the microphone: " + err.message)

    @staticmethod
    def from_audio_input(err: AudioInputError) -> RecorderError:
        return RecorderError.from_input(err, Optional[String]())
