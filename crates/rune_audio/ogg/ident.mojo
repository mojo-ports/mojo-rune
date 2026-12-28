# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/ogg/ident.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ogg stream identification and BOS identification-header parsing for Opus, Vorbis and FLAC.

`OggStreamInfo.sample_rate`, `channels` and `bits_per_sample` are -1 when the Rust value is `None`.
"""

from rune_audio.error import DecodeLimits
from rune_audio.flac.mod import FlacStreamInfo, parse_stream_info
from rune_audio.ogg.mod import (
    MAX_OGG_STREAMS,
    OggPacketReader,
    OggPage,
    parse_page_at,
)


enum OggCodec(Copyable, ImplicitlyCopyable, Equatable):
    case Opus
    case Vorbis
    case Flac
    case Unknown


@fieldwise_init
struct OpusHead(Copyable):
    var version: Int
    var channels: Int
    var pre_skip: Int
    var input_sample_rate: Int
    var output_gain: Int  # i16
    var channel_mapping_family: Int


@fieldwise_init
struct VorbisHead(Copyable):
    var channels: Int
    var sample_rate: Int
    var bitrate_maximum: Int  # i32
    var bitrate_nominal: Int  # i32
    var bitrate_minimum: Int  # i32
    var blocksize_0: Int
    var blocksize_1: Int


@fieldwise_init
struct OggStreamInfo(Copyable):
    var serial: Int
    var codec: OggCodec
    var sample_rate: Int
    var channels: Int
    var bits_per_sample: Int
    var opus: Optional[OpusHead]
    var vorbis: Optional[VorbisHead]
    var flac: Optional[FlacStreamInfo]


def _starts_with(b: List[UInt8], s: StaticString) -> Bool:
    var t = s.as_bytes()
    if len(b) < len(t):
        return False
    for i in range(len(t)):
        if b[i] != t[i]:
            return False
    return True


def _u(b: List[UInt8], i: Int) -> Int:
    return Int(b[i])


def _le(b: List[UInt8], off: Int, n: Int) -> Int:
    var v = 0
    for i in range(n):
        v |= Int(b[off + i]) << (8 * i)
    return v


def _signed32(v: Int) -> Int:
    if v >= 0x8000_0000:
        return v - 0x1_0000_0000
    return v


def identify_packet(packet: List[UInt8]) -> OggCodec:
    if _starts_with(packet, "OpusHead"):
        return OggCodec.Opus
    if _starts_with(packet, "\x01vorbis"):
        return OggCodec.Vorbis
    if _starts_with(packet, "\x7fFLAC"):
        return OggCodec.Flac
    return OggCodec.Unknown


def parse_opus_head(packet: List[UInt8]) raises -> OpusHead:
    """RFC 7845 section 5.1 `OpusHead`."""
    if len(packet) < 19:
        raise Error("InvalidHeader")
    if not _starts_with(packet, "OpusHead"):
        raise Error("InvalidSignature")
    var version = _u(packet, 8)
    if version == 0 or (version & 0xF0) != 0:
        raise Error("UnsupportedFormat")
    var channels = _u(packet, 9)
    var family = _u(packet, 18)
    if channels == 0:
        raise Error("InvalidHeader")
    if family == 0:
        if channels > 2:
            raise Error("InvalidHeader")
    else:
        if family == 1 and channels > 8:
            raise Error("InvalidHeader")
        if len(packet) < 21 + channels:
            raise Error("InvalidHeader")
        var stream_count = _u(packet, 19)
        var coupled_count = _u(packet, 20)
        var total_decoded = stream_count + coupled_count
        if stream_count == 0 or coupled_count > stream_count or total_decoded > 255:
            raise Error("InvalidHeader")
        for i in range(channels):
            var index = _u(packet, 21 + i)
            if index != 255 and index >= total_decoded:
                raise Error("InvalidHeader")
    var gain = _le(packet, 16, 2)
    if gain >= 0x8000:
        gain -= 0x1_0000
    return OpusHead(
        version,
        channels,
        _le(packet, 10, 2),
        _le(packet, 12, 4),
        gain,
        family,
    )


def parse_vorbis_head(packet: List[UInt8]) raises -> VorbisHead:
    """Vorbis I section 4.2.2 identification header."""
    if len(packet) != 30:
        raise Error("InvalidHeader")
    if not _starts_with(packet, "\x01vorbis"):
        raise Error("InvalidSignature")
    var version = _le(packet, 7, 4)
    if version != 0:
        raise Error("UnsupportedFormat")
    var channels = _u(packet, 11)
    var sample_rate = _le(packet, 12, 4)
    var bs0_exp = _u(packet, 28) & 0x0F
    var bs1_exp = _u(packet, 28) >> 4
    if (
        channels == 0
        or sample_rate == 0
        or bs0_exp < 6
        or bs0_exp > 13
        or bs1_exp < 6
        or bs1_exp > 13
        or bs0_exp > bs1_exp
        or (_u(packet, 29) & 0x01) == 0
    ):
        raise Error("InvalidHeader")
    return VorbisHead(
        channels,
        sample_rate,
        _signed32(_le(packet, 16, 4)),
        _signed32(_le(packet, 20, 4)),
        _signed32(_le(packet, 24, 4)),
        1 << bs0_exp,
        1 << bs1_exp,
    )


def parse_ogg_flac_head(packet: List[UInt8]) raises -> FlacStreamInfo:
    if len(packet) < 51:
        raise Error("InvalidHeader")
    if not _starts_with(packet, "\x7fFLAC") or _u(packet, 5) != 1 or not _starts_with_at(packet, 9, "fLaC"):
        raise Error("InvalidHeader")
    var block_type = _u(packet, 13) & 0x7F
    var length = (_u(packet, 14) << 16) | (_u(packet, 15) << 8) | _u(packet, 16)
    if block_type != 0 or length != 34:
        raise Error("InvalidHeader")
    return parse_stream_info(packet, 17, 34)


def _starts_with_at(b: List[UInt8], off: Int, s: StaticString) -> Bool:
    var t = s.as_bytes()
    for i in range(len(t)):
        if b[off + i] != t[i]:
            return False
    return True


def _parse_bos_info(serial: Int, packet: List[UInt8]) raises -> OggStreamInfo:
    var codec = identify_packet(packet)
    var info = OggStreamInfo(
        serial,
        codec,
        -1,
        -1,
        -1,
        Optional[OpusHead](),
        Optional[VorbisHead](),
        Optional[FlacStreamInfo](),
    )
    if codec == OggCodec.Opus:
        var head = parse_opus_head(packet)
        info.sample_rate = 48_000
        info.channels = head.channels
        info.opus = Optional[OpusHead](head.copy())
    elif codec == OggCodec.Vorbis:
        var head = parse_vorbis_head(packet)
        info.sample_rate = head.sample_rate
        info.channels = head.channels
        info.vorbis = Optional[VorbisHead](head.copy())
    elif codec == OggCodec.Flac:
        var flac = parse_ogg_flac_head(packet)
        info.sample_rate = flac.sample_rate
        info.channels = flac.channels
        info.bits_per_sample = flac.bits_per_sample
        info.flac = Optional[FlacStreamInfo](flac.copy())
    return info^


def _try_page(b: List[UInt8], pos: Int) -> Tuple[Bool, OggPage, Int]:
    """`parse_page_at` as an `OggPageIter` step: a failure ends the scan without an error."""
    var empty = List[UInt8]()
    try:
        var r = parse_page_at(b, pos)
        return (True, r[0].copy(), r[1])
    except:
        return (False, OggPage(0, 0, 0, 0, 0, 0, empty.copy(), empty.copy()), 0)


def probe_ogg(bytes: List[UInt8]) raises -> OggStreamInfo:
    return probe_ogg_with_limits(bytes, DecodeLimits.default())


def probe_ogg_with_limits(bytes: List[UInt8], limits: DecodeLimits) raises -> OggStreamInfo:
    """Probes the first supported audio logical bitstream (Opus, Vorbis or FLAC) in BOS-page
    order, falling back to the first BOS stream when none carries a recognized codec."""
    if len(bytes) == 0:
        raise Error("MissingData")
    var first = parse_page_at(bytes, 0)
    var first_page = first[0].copy()
    var first_len = first[1]
    if not first_page.is_bos():
        raise Error("InvalidChunk")

    # Leading BOS serials in page-appearance order (RFC 3533 section 4).
    var bos_order = List[Int]()
    bos_order.append(first_page.serial)
    var pos = first_len
    while pos < len(bytes):
        var got = _try_page(bytes, pos)
        if not got[0]:
            break
        var page = got[1].copy()
        if not page.is_bos():
            break
        var seen = False
        for s in bos_order:
            if s == page.serial:
                seen = True
        if not seen:
            if len(bos_order) >= MAX_OGG_STREAMS:
                break
            bos_order.append(page.serial)
        pos += got[2]
    var bos_len = len(bos_order)

    var reader = OggPacketReader(bytes.copy(), limits)
    var seen_mask = 0
    var seen_count = 0
    var best_idx = -1
    var best_info = Optional[OggStreamInfo]()
    var first_unknown = Optional[OggStreamInfo]()

    while seen_count < bos_len:
        var maybe = reader.next_packet()
        if not maybe:
            break
        var pkt = maybe.value().copy()
        if not pkt.is_bos:
            continue
        var idx = -1
        for i in range(bos_len):
            if bos_order[i] == pkt.serial:
                idx = i
                break
        if idx < 0:
            continue
        var bit = 1 << idx
        if (seen_mask & bit) != 0:
            continue
        seen_mask |= bit
        seen_count += 1

        var info = _parse_bos_info(pkt.serial, pkt.data)
        if info.codec == OggCodec.Unknown:
            if idx == 0:
                first_unknown = Optional[OggStreamInfo](info.copy())
        elif best_idx < 0 or idx < best_idx:
            best_idx = idx
            best_info = Optional[OggStreamInfo](info.copy())
            if idx == 0:
                break

    if best_info:
        return best_info.value().copy()
    if first_unknown:
        return first_unknown.value().copy()
    raise Error("MissingData")
