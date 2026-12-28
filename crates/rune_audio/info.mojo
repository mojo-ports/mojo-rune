# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/lib.rs (AudioInfo, DecodedAudio)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Format-neutral audio metadata and decoded PCM. Kept apart from `lib.mojo` to avoid an import cycle."""

from rune_audio.probe import AudioFormat


@fieldwise_init
struct AudioInfo(Copyable, ImplicitlyCopyable):
    var format: AudioFormat
    var sample_rate: Int
    var channels: Int
    var bits_per_sample: Int  # -1 means None
    var total_frames: Int  # -1 means None

    def total_samples(self) -> Int:
        """Interleaved sample count (`total_frames * channels`), or -1 if unknown."""
        if self.total_frames < 0:
            return -1
        return self.total_frames * self.channels


struct DecodedAudio(Copyable):
    var info: AudioInfo
    var samples: List[Float32]

    def __init__(out self, info: AudioInfo, var samples: List[Float32]):
        self.info = info
        self.samples = samples^

    def frame_count(self) -> Int:
        if self.info.channels == 0:
            return 0
        return len(self.samples) // self.info.channels
