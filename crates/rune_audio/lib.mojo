# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Format-dispatching `probe_info` and `decode_into` for the ported decoders.

Dispatch covers WAV, AIFF, native FLAC and Ogg (FLAC-in-Ogg decodes; Ogg Opus and Vorbis raise
until their decoders land), MP3, ADTS AAC-LC, and MP4/M4A (AAC and FLAC; Opus raises). Other formats raise `Error("not yet ported")`; this is not the
upstream behaviour for those formats.
"""

from rune_audio.error import DecodeLimits
from rune_audio.info import AudioInfo, DecodedAudio
from rune_audio.probe import AudioFormat, probe
from rune_audio.wav import decode_wav_into
from rune_audio.aiff import decode_aiff_into
from rune_audio.flac.mod import decode_flac_into, probe_flac
from rune_audio.ogg.ident import probe_ogg
from rune_audio.container.ogg import decode_ogg
from rune_audio.mp3.mod import probe_mp3, decode_mp3_into
from rune_audio.container.aac import probe_aac_info, decode_aac_adts
from rune_audio.container.mp4 import probe_mp4_info, decode_mp4


def probe_info(b: List[UInt8]) raises -> AudioInfo:
    """Probes container metadata without decoding sample frames (`probe_info` in lib.rs)."""
    var fmt = probe(b)
    if fmt == AudioFormat.Flac:
        return probe_flac(b).to_audio_info()
    if fmt == AudioFormat.Ogg:
        var ogg = probe_ogg(b)
        if ogg.sample_rate < 0 or ogg.channels < 0:
            raise Error("UnsupportedFormat")
        var total = -1
        if ogg.flac:
            var f = ogg.flac.value().copy()
            if f.total_samples != 0:
                total = f.total_samples
        return AudioInfo(AudioFormat.Ogg, ogg.sample_rate, ogg.channels, ogg.bits_per_sample, total)
    if fmt == AudioFormat.Mp3:
        var m = probe_mp3(b)
        var tf = m.total_frames if m.has_total else -1
        return AudioInfo(AudioFormat.Mp3, m.sample_rate, m.channels, -1, tf)
    if fmt == AudioFormat.Aac:
        return probe_aac_info(b)
    if fmt == AudioFormat.Mp4:
        return probe_mp4_info(b)
    if fmt == AudioFormat.Unknown:
        raise Error("UnsupportedFormat")
    raise Error("not yet ported")


def decode_into(
    b: List[UInt8], limits: DecodeLimits, mut out: List[Float32]
) raises -> AudioInfo:
    """Detects the format and decodes into `out`."""
    var fmt = probe(b)
    if fmt == AudioFormat.Wav:
        var w = decode_wav_into(b, limits, out)
        return w.to_audio_info()
    if fmt == AudioFormat.Aiff:
        var a = decode_aiff_into(b, limits, out)
        return a.to_audio_info()
    if fmt == AudioFormat.Flac:
        var f = decode_flac_into(b, limits, out)
        var info = f.to_audio_info()
        info.total_frames = len(out) // f.channels
        return info^
    if fmt == AudioFormat.Ogg:
        var r = decode_ogg(b, limits, False, False, out)
        return r[0]
    if fmt == AudioFormat.Mp3:
        var m = decode_mp3_into(b, limits, out)
        var ch = m.channels
        return AudioInfo(AudioFormat.Mp3, m.sample_rate, ch, -1, len(out) // ch)
    if fmt == AudioFormat.Aac:
        return decode_aac_adts(b, limits, False, out)
    if fmt == AudioFormat.Mp4:
        var r = decode_mp4(b, limits, False, False, out)
        return r[0].copy()
    if fmt == AudioFormat.Unknown:
        raise Error("UnsupportedFormat")
    raise Error("not yet ported")


def decode(b: List[UInt8]) raises -> DecodedAudio:
    return decode_with_limits(b, DecodeLimits.default())


def decode_with_limits(b: List[UInt8], limits: DecodeLimits) raises -> DecodedAudio:
    var samples = List[Float32]()
    var info = decode_into(b, limits, samples)
    return DecodedAudio(info, samples^)
