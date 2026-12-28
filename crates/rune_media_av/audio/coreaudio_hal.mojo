# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/coreaudio_hal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS CoreAudio HAL property selectors (the pure constants from `coreaudio_hal.rs`).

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
comptime K_CF_STRING_ENCODING_UTF8: UInt32 = 0x0800_0100
