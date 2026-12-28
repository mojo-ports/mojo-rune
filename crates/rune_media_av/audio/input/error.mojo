# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/input/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Audio input error and lifecycle state values.

Deviations: Rust `#[non_exhaustive]` enums with `String` payloads become a `kind` tag plus a
`message` field. `Display` becomes `to_string()`. Rust `std::error::Error` is represented by
`to_error()`, which returns a Mojo `Error` carrying the Rust `Display` text.
"""


comptime INPUT_ERR_INVALID_CONFIG: Int = 0
comptime INPUT_ERR_DEVICE_NOT_FOUND: Int = 1
comptime INPUT_ERR_PERMISSION_DENIED: Int = 2
comptime INPUT_ERR_UNSUPPORTED: Int = 3
comptime INPUT_ERR_OPEN_FAILED: Int = 4


@fieldwise_init
struct AudioInputError(Copyable, ImplicitlyCopyable):
    """Rust `AudioInputError`. `message` is empty for `Unsupported`."""

    var kind: Int
    var message: String

    @staticmethod
    def invalid_config(msg: String) -> AudioInputError:
        return AudioInputError(INPUT_ERR_INVALID_CONFIG, msg)

    @staticmethod
    def device_not_found(msg: String) -> AudioInputError:
        return AudioInputError(INPUT_ERR_DEVICE_NOT_FOUND, msg)

    @staticmethod
    def permission_denied(msg: String) -> AudioInputError:
        return AudioInputError(INPUT_ERR_PERMISSION_DENIED, msg)

    @staticmethod
    def unsupported() -> AudioInputError:
        return AudioInputError(INPUT_ERR_UNSUPPORTED, "")

    @staticmethod
    def open_failed(msg: String) -> AudioInputError:
        return AudioInputError(INPUT_ERR_OPEN_FAILED, msg)

    def to_string(self) -> String:
        """Rust `Display` text for each variant."""
        if self.kind == INPUT_ERR_INVALID_CONFIG:
            return "invalid audio input config: " + self.message
        if self.kind == INPUT_ERR_DEVICE_NOT_FOUND:
            return "audio input device not found: " + self.message
        if self.kind == INPUT_ERR_PERMISSION_DENIED:
            return "microphone permission denied: " + self.message
        if self.kind == INPUT_ERR_UNSUPPORTED:
            return "live audio input isn't supported on this platform yet"
        return "couldn't open audio input: " + self.message

    def to_error(self) -> Error:
        return Error(self.to_string())


comptime INPUT_STATE_RUNNING: Int = 0
comptime INPUT_STATE_STOPPED: Int = 1
comptime INPUT_STATE_DEVICE_LOST: Int = 2


@fieldwise_init
struct AudioInputState(Copyable, ImplicitlyCopyable):
    """Rust `AudioInputState`. `message` is only meaningful for `DEVICE_LOST`."""

    var kind: Int
    var message: String

    @staticmethod
    def running() -> AudioInputState:
        return AudioInputState(INPUT_STATE_RUNNING, "")

    @staticmethod
    def stopped() -> AudioInputState:
        return AudioInputState(INPUT_STATE_STOPPED, "")

    @staticmethod
    def device_lost(msg: String) -> AudioInputState:
        return AudioInputState(INPUT_STATE_DEVICE_LOST, msg)
