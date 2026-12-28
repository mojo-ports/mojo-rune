# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/container.rs (AAC/ADTS)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ADTS (AAC-LC) probe and decode loop (container.rs `probe_aac_info` and `decode_aac_adts`)."""

from rune_audio.error import DecodeLimits
from rune_audio.info import AudioInfo
from rune_audio.probe import AudioFormat
from rune_audio.aac.adts import AdtsHeader
from rune_audio.aac.mod import (
    AOT_AAC_LC,
    MAX_CHANNELS,
    SAMPLES_PER_FRAME,
    AacDecoder,
    new_adts_decoder,
    multi_block_temp_bytes,
    scratch_bytes,
)


def probe_aac_info(b: List[UInt8]) raises -> AudioInfo:
    var hdr = AdtsHeader.parse(b)
    if hdr.object_type != AOT_AAC_LC:
        raise Error("UnsupportedFormat")
    var ch = hdr.channels()
    if ch < 0:
        raise Error("UnsupportedFormat")
    if ch > MAX_CHANNELS:
        raise Error("UnsupportedFormat")
    return AudioInfo(AudioFormat.Aac, hdr.sample_rate, ch, -1, -1)


def _is_skippable_aac_err(msg: String) -> Bool:
    return msg == "InvalidData" or msg == "UnexpectedEof"


def _is_all_zero(b: List[UInt8], start: Int) -> Bool:
    for i in range(start, len(b)):
        if b[i] != 0:
            return False
    return True


def _is_tag_trailer(b: List[UInt8], start: Int) -> Bool:
    if len(b) - start != 128:
        return False
    return b[start] == 0x54 and b[start + 1] == 0x41 and b[start + 2] == 0x47


def decode_aac_adts(
    b: List[UInt8], limits: DecodeLimits, skip_corrupt: Bool, mut out: List[Float32]
) raises -> AudioInfo:
    var first = probe_aac_info(b)
    limits.validate_stream(first.sample_rate, first.channels)
    var aac_scratch = scratch_bytes(first.channels)
    limits.check_bytes(aac_scratch)
    var ch = first.channels
    out.clear()
    var dec = new_adts_decoder()
    var decoded_frames = 0
    var offset = 0
    while offset < len(b):
        if _is_tag_trailer(b, offset) or _is_all_zero(b, offset):
            break
        # The header never needs more than 16 bytes (7 + 2 * 4 CRC words + slack).
        var window = List[UInt8]()
        var stop = offset + 16
        if stop > len(b):
            stop = len(b)
        for i in range(offset, stop):
            window.append(b[i])
        var header: AdtsHeader
        try:
            header = AdtsHeader.parse(window)
        except e:
            var msg = String(e)
            if msg == "UnexpectedEof":
                if b[offset] != 0xFF or (len(b) - offset >= 2 and (Int(b[offset + 1]) & 0xF0) != 0xF0):
                    raise Error("InvalidData")
                raise Error("UnexpectedEof")
            if msg == "InvalidSync":
                raise Error("InvalidData")
            raise e^
        if header.object_type != AOT_AAC_LC:
            raise Error("UnsupportedFormat")
        var frame_ch = header.channels()
        if frame_ch < 0 or frame_ch > MAX_CHANNELS or header.sample_rate != first.sample_rate or frame_ch != first.channels:
            raise Error("UnsupportedFormat")
        var frame_len = header.frame_len
        var end = offset + frame_len
        if end > len(b):
            raise Error("UnexpectedEof")
        var expected = header.raw_data_blocks * SAMPLES_PER_FRAME
        var next_frames = decoded_frames + expected
        if next_frames > limits.max_frames:
            raise Error(
                "FramesExceeded { frames: " + String(next_frames) + ", max: " + String(limits.max_frames) + " }"
            )
        var add_samples = expected * ch
        var temp_bytes = multi_block_temp_bytes(frame_ch, header.raw_data_blocks)
        var overhead_bytes = aac_scratch + temp_bytes
        var needed_bytes = (len(out) + add_samples) * 4 + overhead_bytes
        limits.check_bytes(needed_bytes)
        var frame = List[UInt8]()
        for i in range(offset, end):
            frame.append(b[i])
        var ok = True
        try:
            _ = dec.decode_frame(frame, out)
        except e:
            if skip_corrupt and _is_skippable_aac_err(String(e)):
                ok = False
            else:
                raise e^
        if ok:
            decoded_frames = next_frames
        offset = end
    if decoded_frames == 0:
        raise Error("UnexpectedEof")
    return AudioInfo(AudioFormat.Aac, dec.sample_rate(), dec.channels(), -1, decoded_frames)
