# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/container/ogg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ogg container audio decoding: routing by the BOS codec to the per-codec decoders.

Routing (the simplest one that matches Rust): `decode_ogg` probes the stream (`ogg/ident.mojo`),
takes the first BOS packet of the chosen serial, and dispatches on the codec.
- FLAC-in-Ogg: header packets are skipped with the BOS count (or scanned to the last metadata
  block), then each audio packet goes to `decode_flac_frame` (`flac/mod.mojo`).
- Vorbis: `decode_ogg_vorbis` (ported). Opus: `decode_ogg_opus` (OpusHead, OpusTags, pre-skip and
  end-granule trimming, skip-corrupt on InvalidData/UnexpectedEof).

Trimming (`apply_trim`) truncates the tail by the last granule position (FLAC, Vorbis, Opus) and
the Opus leading `pre_skip` is applied by the decoder.
"""

from rune_audio.error import DecodeLimits
from rune_audio.info import AudioInfo
from rune_audio.probe import AudioFormat
from rune_audio.flac.mod import decode_flac_frame
from rune_audio.vorbis.mod import VorbisDecoder, parse_comment, vorbis_from_headers
from rune_audio.ogg.mod import OggPacket, OggPacketReader
from rune_audio.ogg.ident import OggCodec, OpusHead, parse_ogg_flac_head, parse_opus_head, probe_ogg_with_limits
from rune_audio.opus.decoder import (
    is_skippable_opus_msg,
    opus_decoder_from_head,
    opus_packet_frames,
    opus_scratch_bytes,
)


def _skippable_flac_packet_err(msg: String) -> Bool:
    return (
        msg == "InvalidData"
        or msg == "ChecksumMismatch"
        or msg == "InvalidHeader"
        or msg == "InvalidSignature"
        or msg == "UnexpectedEof"
    )


def _validate_ogg_flac_meta(packet: List[UInt8]) raises -> Bool:
    if len(packet) == 0:
        raise Error("InvalidHeader")
    var head = Int(packet[0])
    var block_type = head & 0x7F
    if block_type == 0 or block_type == 127:
        raise Error("InvalidHeader")
    return (head & 0x80) != 0


def _truncate_end_granule(
    mut out: List[Float32], ch: Int, apply_trim: Bool, has_gran: Bool, gran: UInt64
) -> Int:
    if apply_trim and has_gran:
        var kept = len(out) // ch
        if gran > 0 and gran < UInt64(kept):
            var end_granule = Int(gran)
            var keep_samples = end_granule * ch
            while len(out) > keep_samples:
                _ = out.pop()
            return kept - end_granule
    return 0


def _decode_ogg_flac(
    mut reader: OggPacketReader,
    serial: Int,
    bos: List[UInt8],
    bos_is_eos: Bool,
    limits: DecodeLimits,
    apply_trim: Bool,
    skip_corrupt: Bool,
    mut out: List[Float32],
) raises -> Tuple[AudioInfo, Int, Int]:
    var flac_info = parse_ogg_flac_head(bos)
    var ch = flac_info.channels
    limits.validate_stream(flac_info.sample_rate, flac_info.channels)
    var skip_headers = (Int(bos[7]) << 8) | Int(bos[8])
    var scan_until_last = skip_headers == 0 and (Int(bos[13]) & 0x80) == 0
    var has_gran = False
    var last_gran = UInt64(0)

    var stream_ended = bos_is_eos
    while not stream_ended and (skip_headers > 0 or scan_until_last):
        var maybe = reader.next_packet()
        if not maybe:
            raise Error("MissingData")
        var pkt = maybe.value().copy()
        if pkt.serial != serial:
            continue
        var is_last = _validate_ogg_flac_meta(pkt.data)
        if skip_headers > 0:
            skip_headers -= 1
        elif is_last:
            scan_until_last = False
        stream_ended = pkt.is_eos
    if skip_headers > 0 or scan_until_last:
        raise Error("MissingData")

    if not stream_ended:
        while True:
            var maybe = reader.next_packet()
            if not maybe:
                break
            var pkt = maybe.value().copy()
            if pkt.serial != serial:
                continue
            try:
                _ = decode_flac_frame(pkt.data.copy(), flac_info, limits, out)
            except e:
                if not (skip_corrupt and _skippable_flac_packet_err(String(e))):
                    raise e^
            if pkt.has_granule:
                has_gran = True
                last_gran = pkt.granule_position
            if pkt.is_eos:
                break

    var trailing = _truncate_end_granule(out, ch, apply_trim, has_gran, last_gran)
    var info = AudioInfo(
        AudioFormat.Ogg,
        flac_info.sample_rate,
        ch,
        flac_info.bits_per_sample,
        len(out) // ch,
    )
    return (info^, 0, trailing)


def decode_ogg(
    b: List[UInt8],
    limits: DecodeLimits,
    apply_trim: Bool,
    skip_corrupt: Bool,
    mut out: List[Float32],
) raises -> Tuple[AudioInfo, Int, Int]:
    var probed = probe_ogg_with_limits(b, limits)
    if probed.codec == OggCodec.Unknown:
        raise Error("UnsupportedFormat")
    var reader = OggPacketReader(b.copy(), limits)
    var bos = List[UInt8]()
    var bos_is_eos = False
    var found = False
    while True:
        var maybe = reader.next_packet()
        if not maybe:
            break
        var pkt = maybe.value().copy()
        if pkt.is_bos and pkt.serial == probed.serial:
            bos = pkt.data.copy()
            bos_is_eos = pkt.is_eos
            found = True
            break
    if not found:
        raise Error("MissingData")
    out.clear()
    if probed.codec == OggCodec.Flac:
        return _decode_ogg_flac(reader, probed.serial, bos, bos_is_eos, limits, apply_trim, skip_corrupt, out)
    if probed.codec == OggCodec.Opus:
        return decode_ogg_opus(reader, probed.serial, bos, bos_is_eos, limits, apply_trim, skip_corrupt, out)
    return decode_ogg_vorbis(reader, probed.serial, bos, bos_is_eos, limits, apply_trim, skip_corrupt, out)


def _read_opus_tags(mut reader: OggPacketReader, serial: Int) raises -> Bool:
    """Reads the OpusTags packet of `serial` and returns whether it was the last page packet."""
    while True:
        var maybe = reader.next_packet()
        if not maybe:
            raise Error("MissingData")
        var pkt = maybe.value().copy()
        if pkt.serial != serial:
            continue
        var is_tags = len(pkt.data) >= 8
        if is_tags:
            var tag = [79, 112, 117, 115, 84, 97, 103, 115]
            for k in range(8):
                if Int(pkt.data[k]) != tag[k]:
                    is_tags = False
                    break
        if not is_tags:
            raise Error("InvalidHeader")
        return pkt.is_eos


def decode_ogg_opus(
    mut reader: OggPacketReader,
    serial: Int,
    bos: List[UInt8],
    bos_is_eos: Bool,
    limits: DecodeLimits,
    apply_trim: Bool,
    skip_corrupt: Bool,
    mut out: List[Float32],
) raises -> Tuple[AudioInfo, Int, Int]:
    """`decode_ogg_opus`: OpusHead, then the OpusTags packet, then audio with granule trimming."""
    var head = parse_opus_head(bos)
    var ch = head.channels
    limits.validate_stream(48000, ch)
    var scratch_bytes = opus_scratch_bytes(ch)
    limits.check_bytes(scratch_bytes)
    var dec = opus_decoder_from_head(head)
    if bos_is_eos:
        raise Error("MissingData")
    var max_samples = limits.max_bytes // 4
    var by_frames = limits.max_frames * ch
    if by_frames < max_samples:
        max_samples = by_frames

    var tags_eos = _read_opus_tags(reader, serial)

    var decoded_frames = 0
    var leading_trimmed = 0
    var has_initial = False
    var initial_off = 0
    var has_last = False
    var last_gran = UInt64(0)

    if not tags_eos:
        while True:
            var maybe2 = reader.next_packet()
            if not maybe2:
                break
            var pkt = maybe2.value().copy()
            if pkt.serial != serial:
                continue
            var decoded_ok = False
            try:
                var pkt_frames = opus_packet_frames(pkt.data, dec.last_frame_size)
                var next_decoded = decoded_frames + pkt_frames
                if next_decoded > limits.max_frames:
                    raise Error(
                        "FramesExceeded { frames: " + String(next_decoded) + ", max: " + String(limits.max_frames) + " }"
                    )
                var write_frames = pkt_frames
                if apply_trim:
                    write_frames = pkt_frames - dec.skip_remaining
                    if write_frames < 0:
                        write_frames = 0
                var add_samples = write_frames * ch
                var needed = len(out) + add_samples
                if needed > max_samples or needed * 4 + scratch_bytes > limits.max_bytes:
                    raise Error("MemoryLimitExceeded { needed: None, max: " + String(limits.max_bytes) + " }")
                var skipped = 0
                if apply_trim:
                    var r = dec.decode_packet_with_skip(pkt.data, out)
                    skipped = r[1]
                else:
                    _ = dec.decode_packet(pkt.data, out)
                decoded_ok = True
                decoded_frames = next_decoded
                leading_trimmed += skipped
            except e:
                var msg = String(e)
                if not (skip_corrupt and is_skippable_opus_msg(msg)):
                    raise Error(msg)
            if pkt.has_granule:
                if decoded_ok and not has_initial:
                    # RFC 7845 4.5: account for streams starting at a nonzero granule offset.
                    has_initial = True
                    var g = Int(pkt.granule_position)
                    initial_off = g - decoded_frames
                    if initial_off < 0:
                        initial_off = 0
                has_last = True
                last_gran = pkt.granule_position
            if pkt.is_eos:
                break

    var trailing = 0
    if apply_trim and has_last:
        var start_offset = initial_off if has_initial else 0
        var span = Int(last_gran) - start_offset
        if span < 0:
            span = 0
        var keep = span - head.pre_skip
        if keep < 0:
            keep = 0
        var kept = len(out) // ch
        if keep < kept:
            trailing = kept - keep
            while len(out) > keep * ch:
                _ = out.pop()
    var info = AudioInfo(AudioFormat.Ogg, 48000, ch, -1, len(out) // ch)
    return (info^, leading_trimmed, trailing)


def _parse_vorbis_head(p: List[UInt8]) raises -> Tuple[Int, Int, Int, Int]:
    """`parse_vorbis_head` (ogg/ident.rs): returns (channels, sample_rate, blocksize_0, blocksize_1)."""
    if len(p) != 30:
        raise Error("InvalidHeader")
    if not (p[0] == 1 and p[1] == 118 and p[2] == 111 and p[3] == 114 and p[4] == 98 and p[5] == 105 and p[6] == 115):
        raise Error("InvalidSignature")
    var version = Int(p[7]) | (Int(p[8]) << 8) | (Int(p[9]) << 16) | (Int(p[10]) << 24)
    if version != 0:
        raise Error("UnsupportedFormat")
    var channels = Int(p[11])
    var sample_rate = Int(p[12]) | (Int(p[13]) << 8) | (Int(p[14]) << 16) | (Int(p[15]) << 24)
    var bs0_exp = Int(p[28]) & 0x0F
    var bs1_exp = Int(p[28]) >> 4
    if (
        channels == 0
        or sample_rate == 0
        or bs0_exp < 6
        or bs0_exp > 13
        or bs1_exp < 6
        or bs1_exp > 13
        or bs0_exp > bs1_exp
        or (Int(p[29]) & 1) == 0
    ):
        raise Error("InvalidHeader")
    return (channels, sample_rate, 1 << bs0_exp, 1 << bs1_exp)


def _map_vorbis_err(msg: String, max_bytes: Int) -> Error:
    """`map_vorbis_err`: VorbisError names to AudioError (LimitExceeded uses `max_bytes`)."""
    if msg == "UnexpectedEof":
        return Error("UnexpectedEof")
    if msg == "InvalidSignature":
        return Error("InvalidSignature")
    if msg == "InvalidHeader" or msg == "InvalidCodebook":
        return Error("InvalidHeader")
    if msg == "InvalidPacket":
        return Error("InvalidData")
    if msg == "Unsupported":
        return Error("UnsupportedFormat")
    if msg == "LimitExceeded":
        return Error("MemoryLimitExceeded { needed: None, max: " + String(max_bytes) + " }")
    if msg == "OutOfMemory":
        return Error("OutOfMemory")
    return Error(msg)


def _is_skippable_vorbis_err(msg: String) -> Bool:
    return msg == "InvalidPacket" or msg == "UnexpectedEof"


def decode_ogg_vorbis(
    mut reader: OggPacketReader,
    serial: Int,
    ident: List[UInt8],
    bos_is_eos: Bool,
    limits: DecodeLimits,
    apply_trim: Bool,
    skip_corrupt: Bool,
    mut out: List[Float32],
) raises -> Tuple[AudioInfo, Int, Int]:
    """`decode_ogg_vorbis`: header packets (comment validated after setup is read), then audio."""
    var head = _parse_vorbis_head(ident)
    var ch = head[0]
    var sr = head[1]
    var bs0 = head[2]
    var bs1 = head[3]
    limits.validate_stream(sr, ch)
    var min_pkt_frames = bs0 // 2
    var max_pkt_samples = (bs1 // 2) * ch
    limits.check_bytes(max_pkt_samples * 4)
    if bos_is_eos:
        raise Error("MissingData")

    var header_bytes = len(ident)
    limits.check_bytes(header_bytes)
    var comment_err = False
    var comment_msg = String()
    while True:
        var maybe = reader.next_packet()
        if not maybe:
            raise Error("MissingData")
        var pkt = maybe.value().copy()
        if pkt.serial != serial:
            continue
        header_bytes += len(pkt.data)
        limits.check_bytes(header_bytes)
        if pkt.is_eos:
            raise Error("MissingData")
        try:
            parse_comment(pkt.data)
        except e:
            comment_err = True
            comment_msg = String(e)
        break

    var setup = OggPacket(0, List[UInt8](), False, 0, False, False)
    var found_setup = False
    while True:
        var maybe2 = reader.next_packet()
        if not maybe2:
            break
        var p2 = maybe2.value().copy()
        if p2.serial == serial:
            setup = p2^
            found_setup = True
            break
    if not found_setup:
        raise Error("MissingData")
    header_bytes += len(setup.data)
    limits.check_bytes(header_bytes)
    if comment_err:
        raise Error(_map_vorbis_err(comment_msg, limits.max_bytes))
    var headers_ended = setup.is_eos
    var dec_budget = limits.max_bytes - len(setup.data)
    var dec: VorbisDecoder
    var empty_comment = List[UInt8]()
    for c in [0x03, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01]:
        empty_comment.append(UInt8(c))
    try:
        dec = vorbis_from_headers(ident, empty_comment, setup.data)
    except e:
        raise _map_vorbis_err(String(e), dec_budget)

    var decoded_frames = 0
    var primed = False
    var has_last = False
    var last_granule = UInt64(0)
    if not headers_ended:
        while True:
            var maybe3 = reader.next_packet()
            if not maybe3:
                break
            var pkt = maybe3.value().copy()
            if pkt.serial != serial:
                continue
            if primed:
                if decoded_frames + min_pkt_frames > limits.max_frames:
                    raise Error(
                        "FramesExceeded { frames: "
                        + String(decoded_frames + min_pkt_frames)
                        + ", max: "
                        + String(limits.max_frames)
                        + " }"
                    )
            var pkt_out = List[Float32]()
            try:
                var frames = dec.decode_packet(pkt.data, pkt_out)
                primed = True
                var next_frames = decoded_frames + frames
                if next_frames > limits.max_frames:
                    raise Error(
                        "FramesExceeded { frames: "
                        + String(next_frames)
                        + ", max: "
                        + String(limits.max_frames)
                        + " }"
                    )
                decoded_frames = next_frames
                if len(pkt_out) > 0:
                    limits.check_bytes((len(out) + len(pkt_out)) * 4)
                    for v in pkt_out:
                        out.append(v)
            except e:
                var msg = String(e)
                if skip_corrupt and _is_skippable_vorbis_err(msg):
                    pass
                else:
                    raise _map_vorbis_err(msg, limits.max_bytes)
            if pkt.has_granule:
                has_last = True
                last_granule = pkt.granule_position
            if pkt.is_eos:
                break

    var trailing = _truncate_end_granule(out, ch, apply_trim, has_last, last_granule)
    var info = AudioInfo(AudioFormat.Ogg, sr, ch, -1, len(out) // ch)
    return (info^, 0, trailing)
