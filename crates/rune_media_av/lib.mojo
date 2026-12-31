# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate-root re-exports for the recorder items ported so far (step 154.12).

Deviation: Mojo has no `pub use`, so the crate root is represented by the names below, imported
from their ported modules. Only the recorder items are present. The Rust root also declares and
re-exports the audio, camera, clock, frame, grade, remote, screen, thumbnail, video and voice
modules, which are not ported here, and `native_surface` (`pub use rune_media_surface::native_surface`),
which is owned by the rune-media-surface port (steps 112.x), not this crate.
"""

from rune_media_av.recorder.error import (
    RECORDER_ERR_BACKEND,
    RECORDER_ERR_DEVICE_LOST,
    RECORDER_ERR_DEVICE_NOT_FOUND,
    RECORDER_ERR_INVALID_CONFIG,
    RECORDER_ERR_IO,
    RECORDER_ERR_PERMISSION_DENIED,
    RECORDER_ERR_UNSUPPORTED,
    RecorderError,
)
from rune_media_av.recorder.format import (
    DEFAULT_RECORD_CHANNELS,
    DEFAULT_RECORD_SAMPLE_RATE,
    FORMAT_AAC,
    FORMAT_OPUS_WEBM,
    FORMAT_WAV,
    MAX_RECORD_CHANNELS,
    MAX_RECORD_SAMPLE_RATE,
    MIN_RECORD_SAMPLE_RATE,
    NANOS_PER_SEC,
    RecordFormat,
    RecorderConfig,
    clean_device_id,
    max_frames_for,
)
from rune_media_av.recorder.meter import FLOOR_DB, Level, Meter
