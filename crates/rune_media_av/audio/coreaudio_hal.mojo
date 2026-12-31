# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/coreaudio_hal.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS CoreAudio HAL property selectors, the property-address value and the property readers
(`coreaudio_hal.rs`).

Platform FFI goes through `dlsym` and typed C function pointers, as in `rune_objc.runtime`, so
the CoreAudio and CoreFoundation symbols resolve under `mojo run` (JIT) too. Out-parameters and
inputs live in `calloc` / `box_value` memory, so the compiler cannot fold them away.

Ported readers: `default_device_id`, `is_device_alive`, `read_nominal_sample_rate`,
`read_stream_channels`, `read_output_device_timing` (with `CoreAudioOutputTiming`, defined here
because `coreaudio.rs` is not ported yet), `read_cfstring_property`, `enumerate_audio_device_ids`,
`find_device_id_by_uid`.

Queue setters (AudioQueue FFI): `set_queue_current_device` and `bind_output_queue_device`, with
`_create_cfstring` for the temporary UID string.

Not ported in this part: the default-output and device-alive listener registration with their
`catch_unwind` callbacks (they need `QueueSignal`). Those belong to a later macOS platform part.
"""

from std.collections import Optional
from std.ffi import external_call
from std.math import isfinite, round
from std.os import abort

from rune_media_av.audio.types import AudioOutputError
from rune_objc.runtime.mod import (
    RTLD_DEFAULT,
    as_fn,
    box_value,
    calloc,
    cstr,
    free,
    load_framework,
    peek,
    poke,
    read_cstr,
)


comptime CORE_AUDIO_FRAMEWORK = "/System/Library/Frameworks/CoreAudio.framework/CoreAudio"
comptime CORE_FOUNDATION_FRAMEWORK = (
    "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"
)
comptime AUDIO_BUFFER_LIST_BUFFERS_OFFSET: Int = 8
"""Byte offset of `AudioBufferList.buffers` on 64-bit Apple targets."""
comptime AUDIO_BUFFER_BYTES: Int = 16
"""`sizeof(AudioBuffer)` on 64-bit Apple targets (two `UInt32` fields and a pointer)."""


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


@fieldwise_init
struct CoreAudioOutputTiming(Copyable, Equatable, ImplicitlyCopyable):
    """Rust `CoreAudioOutputTiming`: output timing properties from the HAL (or iOS session).
    `zero()` is the Rust `Default`."""

    var nominal_sample_rate: UInt32
    var buffer_frame_size: UInt32
    var safety_offset_frames: UInt32
    var device_latency_frames: UInt32
    var stream_latency_frames: UInt32

    @staticmethod
    def zero() -> CoreAudioOutputTiming:
        """Rust `CoreAudioOutputTiming::default()`: every field is `0`."""
        return CoreAudioOutputTiming(0, 0, 0, 0, 0)


# --- Platform FFI (dlsym, typed C function pointers) -----------------------------------------


def _symbol(name: String) -> Int:
    """`dlsym(RTLD_DEFAULT, name)`; loads CoreFoundation and CoreAudio once on a miss, aborts if
    the symbol is still missing."""
    var c = cstr(name)
    var p = external_call["dlsym", Int](Int(RTLD_DEFAULT), c.unsafe_ptr())
    if p == 0:
        load_framework(CORE_FOUNDATION_FRAMEWORK)
        load_framework(CORE_AUDIO_FRAMEWORK)
        p = external_call["dlsym", Int](Int(RTLD_DEFAULT), c.unsafe_ptr())
    _ = len(c)
    if p == 0:
        abort("rune_media_av: CoreAudio symbol not found: " + name)
    return p


def _get_property_size(object: UInt32, address: AudioObjectPropertyAddress) -> Tuple[Int32, UInt32]:
    """`AudioObjectGetPropertyDataSize`: `(OSStatus, byte size)`."""
    var a = box_value(address)
    var buf = calloc(1, 8)
    var status = as_fn[def(UInt32, Int, UInt32, Int, Int) thin abi("C") -> Int32](
        _symbol("AudioObjectGetPropertyDataSize")
    )(object, a, 0, 0, buf)
    var size = peek[UInt32](buf)
    free(buf)
    free(a)
    return (status, size)


def _get_property_data(
    object: UInt32, address: AudioObjectPropertyAddress, buf: Int, capacity: UInt32
) -> Tuple[Int32, UInt32]:
    """`AudioObjectGetPropertyData` into the caller's `buf` buffer of `capacity` bytes:
    `(OSStatus, bytes written)`. The caller owns `buf`."""
    var a = box_value(address)
    var io_size = calloc(1, 8)
    poke[UInt32](io_size, capacity)
    var status = as_fn[def(UInt32, Int, UInt32, Int, Int, Int) thin abi("C") -> Int32](
        _symbol("AudioObjectGetPropertyData")
    )(object, a, 0, 0, io_size, buf)
    var written = peek[UInt32](io_size)
    free(io_size)
    free(a)
    return (status, written)


def _read_u32_property(object: UInt32, selector: UInt32, scope: UInt32) -> Optional[UInt32]:
    """Rust `read_u32_property`: the `u32` property, or `None` on error or short data."""
    var buf = calloc(1, 8)
    var r = _get_property_data(object, AudioObjectPropertyAddress.scoped(selector, scope), buf, 4)
    var value = peek[UInt32](buf)
    free(buf)
    if r[0] == 0 and r[1] >= 4:
        return Optional[UInt32](value)
    return None


def _cfstring_to_string_and_release(cf: Int) -> Optional[String]:
    """Rust `cfstring_to_rust_and_release`: copies the UTF-8 text, then releases `cf`."""
    if cf == 0:
        return None
    var c_len = as_fn[def(Int) thin abi("C") -> Int](_symbol("CFStringGetLength"))(cf)
    var max_bytes = (
        as_fn[def(Int, UInt32) thin abi("C") -> Int](_symbol("CFStringGetMaximumSizeForEncoding"))(
            c_len, K_CF_STRING_ENCODING_UTF8
        )
        + 1
    )
    var result = Optional[String](None)
    if max_bytes > 0:
        var buf = calloc(1, max_bytes)
        var ok = as_fn[def(Int, Int, Int, UInt32) thin abi("C") -> UInt8](
            _symbol("CFStringGetCString")
        )(cf, buf, max_bytes, K_CF_STRING_ENCODING_UTF8)
        if ok != 0:
            result = Optional[String](read_cstr(buf))
        free(buf)
    as_fn[def(Int) thin abi("C") -> None](_symbol("CFRelease"))(cf)
    return result


def _create_cfstring(s: String) -> Int:
    """Rust `CFStringCreateWithBytes` over the UTF-8 bytes of `s` (default allocator): a new
    `CFStringRef` the caller releases, or `0` on failure."""
    var c = cstr(s)
    var n = len(c) - 1
    var r = as_fn[def(Int, Int, Int, UInt32, UInt8) thin abi("C") -> Int](
        _symbol("CFStringCreateWithBytes")
    )(0, Int(c.unsafe_ptr()), n, K_CF_STRING_ENCODING_UTF8, 0)
    _ = len(c)
    return r


def _total_channels(list_addr: Int, byte_len: Int) -> UInt16:
    """Rust `audio_buffer_list_total_channels`: sums `number_channels` over the buffers of an
    `AudioBufferList` of `byte_len` bytes, saturating to `UInt16.MAX`; `0` if invalid."""
    if byte_len < AUDIO_BUFFER_LIST_BUFFERS_OFFSET:
        return 0
    var count = Int(peek[UInt32](list_addr))
    if AUDIO_BUFFER_LIST_BUFFERS_OFFSET + count * AUDIO_BUFFER_BYTES > byte_len:
        return 0
    var total: UInt64 = 0
    for i in range(count):
        var buf = list_addr + AUDIO_BUFFER_LIST_BUFFERS_OFFSET + i * AUDIO_BUFFER_BYTES
        total += UInt64(peek[UInt32](buf))
    if total > UInt64(65535):
        return 65535
    return UInt16(total)


# --- Readers ----------------------------------------------------------------------------------


def default_device_id(selector: UInt32) -> Optional[UInt32]:
    """Rust `default_device_id`: the default `AudioDeviceID` on the system object, if non-zero."""
    var buf = calloc(1, 8)
    var r = _get_property_data(
        K_AUDIO_OBJECT_SYSTEM_OBJECT,
        AudioObjectPropertyAddress.global_address(selector),
        buf,
        4,
    )
    var device = peek[UInt32](buf)
    free(buf)
    if r[0] == 0 and device != 0:
        return Optional[UInt32](device)
    return None


def is_device_alive(device: UInt32) -> Bool:
    """Rust `is_device_alive`: `kAudioDevicePropertyDeviceIsAlive` is non-zero."""
    var v = _read_u32_property(
        device, K_AUDIO_DEVICE_PROPERTY_DEVICE_IS_ALIVE, K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL
    )
    return v.or_else(0) != 0


def read_nominal_sample_rate(device: UInt32) -> UInt32:
    """Rust `read_nominal_sample_rate`: the rounded nominal rate in Hz, or `0`."""
    var buf = calloc(1, 8)
    var r = _get_property_data(
        device,
        AudioObjectPropertyAddress.global_address(K_AUDIO_DEVICE_PROPERTY_NOMINAL_SAMPLE_RATE),
        buf,
        8,
    )
    var rate = peek[Float64](buf)
    free(buf)
    if r[0] == 0 and isfinite(rate) and rate > 0.0:
        return UInt32(Int(round(rate)))
    return 0


def read_stream_channels(device: UInt32, scope: UInt32) -> UInt16:
    """Rust `read_stream_channels`: total channels of the device's stream configuration for
    `scope`, or `0`."""
    var address = AudioObjectPropertyAddress.scoped(K_AUDIO_DEVICE_PROPERTY_STREAM_CONFIGURATION, scope)
    var sized = _get_property_size(device, address)
    var alloc_bytes = Int(sized[1])
    if sized[0] != 0 or alloc_bytes < AUDIO_BUFFER_LIST_BUFFERS_OFFSET:
        return 0
    var storage = calloc(1, alloc_bytes)
    var r = _get_property_data(device, address, storage, UInt32(alloc_bytes))
    var written = Int(r[1])
    var channels: UInt16 = 0
    if r[0] == 0 and written <= alloc_bytes:
        channels = _total_channels(storage, written)
    free(storage)
    return channels


def _read_device_buffer_frame_size(device: UInt32) -> UInt32:
    var buf_scope = _read_u32_property(
        device, K_AUDIO_DEVICE_PROPERTY_BUFFER_FRAME_SIZE, K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT
    )
    if buf_scope and buf_scope.value() > 0:
        return buf_scope.value()
    var global_scope = _read_u32_property(
        device, K_AUDIO_DEVICE_PROPERTY_BUFFER_FRAME_SIZE, K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL
    )
    if global_scope and global_scope.value() > 0:
        return global_scope.value()
    return 0


def _read_first_output_stream_latency(device: UInt32) -> UInt32:
    var address = AudioObjectPropertyAddress.scoped(
        K_AUDIO_DEVICE_PROPERTY_STREAMS, K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT
    )
    var sized = _get_property_size(device, address)
    var byte_len = Int(sized[1])
    if sized[0] != 0 or byte_len < 4:
        return 0
    var count = byte_len // 4
    var streams = calloc(1, count * 4)
    var r = _get_property_data(device, address, streams, UInt32(count * 4))
    var written_items = min(Int(r[1]), count * 4) // 4
    var first: UInt32 = 0
    if r[0] == 0 and written_items > 0:
        first = peek[UInt32](streams)
    free(streams)
    if first == 0:
        return 0
    return _read_u32_property(
        first, K_AUDIO_STREAM_PROPERTY_LATENCY, K_AUDIO_OBJECT_PROPERTY_SCOPE_GLOBAL
    ).or_else(0)


def read_cfstring_property(object: UInt32, selector: UInt32) -> Optional[String]:
    """Rust `read_cfstring_property`: the global CFString property as UTF-8, or `None`."""
    var buf = calloc(1, 8)
    var r = _get_property_data(
        object, AudioObjectPropertyAddress.global_address(selector), buf, 8
    )
    var cf = peek[Int](buf)
    free(buf)
    if r[0] != 0:
        return None
    return _cfstring_to_string_and_release(cf)


def enumerate_audio_device_ids() -> List[UInt32]:
    """Rust `enumerate_audio_device_ids`: every `AudioDeviceID` on the system object."""
    var address = AudioObjectPropertyAddress.global_address(K_AUDIO_HARDWARE_PROPERTY_DEVICES)
    var sized = _get_property_size(K_AUDIO_OBJECT_SYSTEM_OBJECT, address)
    var found = List[UInt32]()
    var byte_len = Int(sized[1])
    if sized[0] != 0 or byte_len == 0:
        return found^
    var ids = calloc(1, byte_len)
    var r = _get_property_data(K_AUDIO_OBJECT_SYSTEM_OBJECT, address, ids, UInt32(byte_len))
    if r[0] == 0:
        var n = min(Int(r[1]), byte_len) // 4
        for i in range(n):
            found.append(peek[UInt32](ids + 4 * i))
    free(ids)
    return found^


def find_device_id_by_uid(uid: String, scope: UInt32) -> Optional[UInt32]:
    """Rust `find_device_id_by_uid`: the first device with `scope` channels and UID `uid`."""
    for dev in enumerate_audio_device_ids():
        if read_stream_channels(dev, scope) == 0:
            continue
        var device_uid = read_cfstring_property(dev, K_AUDIO_DEVICE_PROPERTY_DEVICE_UID)
        if device_uid and device_uid.value() == uid:
            return Optional[UInt32](dev)
    return None


def read_output_device_timing(device: UInt32) -> CoreAudioOutputTiming:
    """Rust `read_output_device_timing`: the output timing of `device`; unreadable fields are `0`."""
    return CoreAudioOutputTiming(
        read_nominal_sample_rate(device),
        _read_device_buffer_frame_size(device),
        _read_u32_property(
            device, K_AUDIO_DEVICE_PROPERTY_SAFETY_OFFSET, K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT
        ).or_else(0),
        _read_u32_property(
            device, K_AUDIO_DEVICE_PROPERTY_LATENCY, K_AUDIO_OBJECT_PROPERTY_SCOPE_OUTPUT
        ).or_else(0),
        _read_first_output_stream_latency(device),
    )


def set_queue_current_device(queue: Int, uid: String) -> Tuple[Bool, Int32]:
    """Rust `set_queue_current_device`: `(created, status)`. `created` is False when the temporary
    CFString for `uid` could not be made; otherwise `status` is the OSStatus of
    `AudioQueueSetProperty` (`0` on success). The caller owns `queue`."""
    var cf_uid = _create_cfstring(uid)
    if cf_uid == 0:
        return (False, Int32(0))
    var p = box_value(cf_uid)
    var status = as_fn[def(Int, UInt32, Int, UInt32) thin abi("C") -> Int32](
        _symbol("AudioQueueSetProperty")
    )(queue, K_AUDIO_QUEUE_PROPERTY_CURRENT_DEVICE, p, UInt32(8))
    free(p)
    as_fn[def(Int) thin abi("C") -> None](_symbol("CFRelease"))(cf_uid)
    return (True, status)


def bind_output_queue_device(queue: Int, uid: String) -> Optional[AudioOutputError]:
    """Rust `bind_output_queue_device`: assigns the queue's current device to `uid`. `None` on
    success; otherwise the error Rust maps to `OpenFailed` (no CFString) or `DeviceNotFound`
    (non-zero OSStatus)."""
    var r = set_queue_current_device(queue, uid)
    if not r[0]:
        return Optional[AudioOutputError](
            AudioOutputError.open_failed("couldn't allocate CoreFoundation device UID")
        )
    if r[1] != 0:
        return Optional[AudioOutputError](
            AudioOutputError.device_not_found(
                "couldn't bind audio queue to device '" + uid + "' (OSStatus " + String(r[1]) + ")"
            )
        )
    return None
