# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/coreaudio_hal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS CoreAudio HAL property selectors and the property-address value (the pure parts of
`coreaudio_hal.rs`).

Not ported (platform FFI, needs a native binding layer, not reachable from this part's no-thread,
no-platform-codec scope): the `CoreFoundation` and `CoreAudio` `extern` declarations, the
`AudioObjectGetPropertyData*` and `AudioObjectAddPropertyListener` wrappers, `default_device_id`,
`is_device_alive`, `read_nominal_sample_rate`, `read_stream_channels`, the timing readers
(`read_output_device_timing`, `read_first_output_stream_latency`), the CFString conversions,
`enumerate_audio_device_ids`, `find_device_id_by_uid`, `set_queue_current_device`,
`bind_output_queue_device`, and the default-output and device-alive listener registration with
their `catch_unwind` callbacks. Those belong to a later macOS platform part.
"""


comptime K_AUDIO_OBJECT_SYSTEM_OBJECT: UInt32 = 1
comptime K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL: UInt32 = 0x676C6F62
"""Four-character code `glob`."""
comptime K_AUDIO_OBJECT_PROPERTY_SCOPE_INPUT: UInt32 = 0x696E7074
"""Four-character code `inpt`."""
comptime K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT: UInt32 = 0x6F757470
"""Four-character code `outp`."""
comptime K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN: UInt32 = 0
comptime K_AUDIO_HARDWARE_PROPERTY_DEFAULT_INPUT_DEVICE: UInt32 = 0x64496E20
"""Four-character code `dIn `."""
comptime K_AUDIO_HARDWARE_PROPERTY_DEFAULT_OUTPUT_DEVICE: UInt32 = 0x644F7574
"""Four-character code `dOut`."""
comptime K_AUDIO_HARDWARE_PROPERTY_DEVICES: UInt32 = 0x64657623
"""Four-character code `dev#`."""
comptime K_AUDIO_DEVICE_PROPERTY_DEVICE_UID: UInt32 = 0x75696420
"""Four-character code `uid `."""
comptime K_AUDIO_OBJECT_PROPERTY_NAME: UInt32 = 0x6C6E616D
"""Four-character code `lnam`."""
comptime K_AUDIO_DEVICE_PROPERTY_DEVICE_IS_ALIVE: UInt32 = 0x6C69766E
"""Four-character code `livn`."""
comptime K_AUDIO_QUEUE_PROPERTY_CURRENT_DEVICE: UInt32 = 0x61716364
"""Four-character code `aqcd`."""
comptime K_AUDIO_DEVICE_PROPERTY_NOMINAL_SAMPLE_RATE: UInt32 = 0x6E737274
"""Four-character code `nsrt`."""
comptime K_AUDIO_DEVICE_PROPERTY_STREAM_CONFIGURATION: UInt32 = 0x736C6179
"""Four-character code `slay`."""
comptime K_AUDIO_DEVICE_PROPERTY_LATENCY: UInt32 = 0x6C746E63
"""Four-character code `ltnc`."""
comptime K_AUDIO_DEVICE_PROPERTY_BUFFER_FRAME_SIZE: UInt32 = 0x6673697A
"""Four-character code `fsiz`."""
comptime K_AUDIO_DEVICE_PROPERTY_SAFETY_OFFSET: UInt32 = 0x73616674
"""Four-character code `saft`."""
comptime K_AUDIO_DEVICE_PROPERTY_STREAMS: UInt32 = 0x73746D23
"""Four-character code `stm#`."""
comptime K_AUDIO_STREAM_PROPERTY_LATENCY: UInt32 = 0x6C746E63
"""Four-character code `ltnc`."""
comptime K_CF_STRING_ENCODING_UTF8: UInt32 = 0x0800_0100


@fieldwise_init
struct AudioObjectPropertyAddress(Copyable, ImplicitlyCopyable):
    """Rust `AudioObjectPropertyAddress` (`#[repr(C)]`: selector, scope, element)."""

    var selector: UInt32
    var scope: UInt32
    var element: UInt32

    @staticmethod
    def global_address(selector: UInt32) -> AudioObjectPropertyAddress:
        """Rust `AudioObjectPropertyAddress::global`."""
        return AudioObjectPropertyAddress.scoped(selector, K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL)

    @staticmethod
    def scoped(selector: UInt32, scope: UInt32) -> AudioObjectPropertyAddress:
        """Rust `AudioObjectPropertyAddress::scoped`, with the main element."""
        return AudioObjectPropertyAddress(selector, scope, K_AUDIO_OBJECT_PROPERTY_ELEMENT_MAIN)
