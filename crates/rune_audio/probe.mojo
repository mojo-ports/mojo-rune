# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/probe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Container and codec format detection from leading magic bytes.

"""

from rune_audio.aac.adts import ADTS_HEADER_LEN, AdtsHeader


enum AudioFormat(Copyable, ImplicitlyCopyable, Equatable):
    case Wav
    case Aiff
    case Flac
    case Ogg
    case Ebml
    case Mp3
    case Mp4
    case Aac
    case Unknown


def _b(b: List[UInt8], i: Int) -> Int:
    return Int(b[i])


def _is_tag(b: List[UInt8], off: Int, s: StaticString) -> Bool:
    var t = s.as_bytes()
    for i in range(len(t)):
        if b[off + i] != t[i]:
            return False
    return True


def is_wav(b: List[UInt8]) -> Bool:
    return (
        len(b) >= 12
        and (_is_tag(b, 0, "RIFF") or _is_tag(b, 0, "RF64"))
        and _is_tag(b, 8, "WAVE")
    )


def is_aiff(b: List[UInt8]) -> Bool:
    return (
        len(b) >= 12
        and _is_tag(b, 0, "FORM")
        and (_is_tag(b, 8, "AIFF") or _is_tag(b, 8, "AIFC"))
    )


def is_mp4(b: List[UInt8]) -> Bool:
    if len(b) < 12 or not _is_tag(b, 4, "ftyp"):
        return False
    var size = (_b(b, 0) << 24) | (_b(b, 1) << 16) | (_b(b, 2) << 8) | _b(b, 3)
    return size == 0 or size == 1 or size >= 12


def is_mp3(b: List[UInt8]) -> Bool:
    if len(b) >= 3 and _is_tag(b, 0, "ID3"):
        return True
    if len(b) < 2:
        return False
    var b0 = _b(b, 0)
    var b1 = _b(b, 1)
    if b0 != 0xFF or (b1 & 0xE0) != 0xE0 or (b1 & 0x18) == 0x08 or (b1 & 0x06) != 0x02:
        return False
    if len(b) >= 3:
        var b2 = _b(b, 2)
        if (b2 & 0xF0) == 0xF0 or (b2 & 0x0C) == 0x0C:
            return False
    return True


def is_adts(b: List[UInt8]) -> Bool:
    if len(b) < ADTS_HEADER_LEN or b[0] != 0xFF or (Int(b[1]) & 0xF6) != 0xF0:
        return False
    try:
        _ = AdtsHeader.parse(b)
        return True
    except:
        return False


def probe(b: List[UInt8]) -> AudioFormat:
    """Detects the format from leading magic bytes. Order matches probe.rs."""
    if is_wav(b):
        return AudioFormat.Wav
    if is_aiff(b):
        return AudioFormat.Aiff
    if len(b) >= 4 and _is_tag(b, 0, "fLaC"):
        return AudioFormat.Flac
    if len(b) >= 4 and _is_tag(b, 0, "OggS"):
        return AudioFormat.Ogg
    if len(b) >= 4 and _b(b, 0) == 0x1A and _b(b, 1) == 0x45 and _b(b, 2) == 0xDF and _b(b, 3) == 0xA3:
        return AudioFormat.Ebml
    if is_mp4(b):
        return AudioFormat.Mp4
    if is_mp3(b):
        return AudioFormat.Mp3
    if is_adts(b):
        return AudioFormat.Aac
    return AudioFormat.Unknown
