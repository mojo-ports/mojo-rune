# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/audio.rs (Ogg cases)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ogg tests: CRC-32, page parsing, multi-page packet reassembly, multiplexed streams, codec
identification (Opus, Vorbis, FLAC-in-Ogg) and truncation or limit failures.

Covers the Ogg parts of upstream `tests/audio.rs`: `probe_detects_supported_and_unknown_magic`
(the Ogg magic line), `ogg_verifies_crc32_reassembles_multipage_and_identifies_codecs`, and the Ogg
negative cases of `truncation_malformed_and_limit_checks_fail_cleanly`. The WAV and FLAC sections
of those upstream tests are not ported here; test_wav.mojo and test_flac.mojo own those formats.

Deviations from upstream:
- `OggPacketReader::new(&b)` is `OggPacketReader(b, DecodeLimits.default())`, and `with_limits` takes
  the limits as the second constructor argument.
- `parse_page(&b)` is `parse_page_at(b, 0)`, which returns `(page, bytes_used)`.
- Rust `Option` results are `Optional`; `None` is an empty Optional, and `granule_position == None`
  is `has_granule() == False`. Rust `OggCodec` is `OggCodec`; absent sample rate or channels are -1.
- `try_reserve_exact` and the `std::io::Error` conversion have no Mojo counterpart (there is no
  fallible allocation path in the Mojo port), so those two checks are not ported.
- Rust `AudioError` values are raised as `Error("<variant text>")`; `assert_raises(contains=...)`
  checks the variant name, and the memory-limit check also pins the `needed` and `max` numbers.
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from rune_audio.error import DecodeLimits
from rune_audio.lib import probe_info
from rune_audio.ogg.ident import OggCodec, identify_packet, probe_ogg
from rune_audio.ogg.mod import OggPacket, OggPacketReader, crc32, parse_page_at, slice_bytes
from rune_audio.probe import AudioFormat, probe


comptime U64_MAX_BITS: UInt64 = 0xFFFF_FFFF_FFFF_FFFF


def ascii(s: StaticString) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def push_le(mut out: List[UInt8], value: Int, nbytes: Int):
    """Appends `value` as an unsigned little-endian integer of `nbytes` bytes."""
    var v = value
    for _ in range(nbytes):
        out.append(UInt8(v & 0xFF))
        v >>= 8


def push_le64(mut out: List[UInt8], value: UInt64):
    var v = value
    for _ in range(8):
        out.append(UInt8(Int(v & 0xFF)))
        v >>= 8


def ogg_crc32_ref(data: List[UInt8]) -> UInt32:
    """Bit-serial reference for the Ogg CRC-32 (polynomial 0x04C11DB7, no reflection)."""
    var crc = UInt32(0)
    for b in data:
        crc ^= UInt32(b) << 24
        for _ in range(8):
            if (crc & 0x8000_0000) != 0:
                crc = (crc << 1) ^ 0x04C1_1DB7
            else:
                crc = crc << 1
    return crc


def make_streaminfo_payload(sample_rate: Int, channels: Int, bps: Int, total_samples: Int) -> List[UInt8]:
    """34-byte FLAC STREAMINFO body: 16 and 4096 block bounds (big-endian), zero frame sizes, then the
    packed rate, channel, bit depth and total sample fields at bytes 10..18."""
    var out = List[UInt8]()
    push_be(out, 16, 2)
    push_be(out, 4096, 2)
    for _ in range(6):
        out.append(0)
    var packed = (UInt64(sample_rate) & 0xF_FFFF) << 44
    packed |= (UInt64(channels - 1) & 0x07) << 41
    packed |= (UInt64(bps - 1) & 0x1F) << 36
    packed |= UInt64(total_samples) & 0x0F_FFFF_FFFF
    for i in range(8):
        out.append(UInt8(Int((packed >> UInt64(56 - 8 * i)) & 0xFF)))
    while len(out) < 34:
        out.append(0)
    return out^


def push_be(mut out: List[UInt8], value: Int, nbytes: Int):
    for i in range(nbytes):
        out.append(UInt8((value >> (8 * (nbytes - 1 - i))) & 0xFF))


def build_ogg_page(
    header_type: Int,
    granule: UInt64,
    serial: Int,
    seqno: Int,
    segments: List[Int],
    body: List[UInt8],
) raises -> List[UInt8]:
    var total = 0
    for s in segments:
        total += s
    assert_equal(total, len(body))
    var page = List[UInt8]()
    for b in ascii("OggS"):
        page.append(b)
    page.append(0)
    page.append(UInt8(header_type))
    push_le64(page, granule)
    push_le(page, serial, 4)
    push_le(page, seqno, 4)
    for _ in range(4):
        page.append(0)
    page.append(UInt8(len(segments)))
    for s in segments:
        page.append(UInt8(s))
    for b in body:
        page.append(b)
    var crc = ogg_crc32_ref(page)
    for i in range(4):
        page[22 + i] = UInt8(Int((crc >> UInt32(8 * i)) & 0xFF))
    return page^


def concat(parts: List[List[UInt8]]) -> List[UInt8]:
    var out = List[UInt8]()
    for p in parts:
        for b in p:
            out.append(b)
    return out^


def has_packet(opt: Optional[OggPacket]) -> Bool:
    return Bool(opt)


def mk_range(n: Int, mult: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((i * mult) & 0xFF))
    return out^


def filled(n: Int, value: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(UInt8(value))
    return out^


def test_probe_detects_ogg_magic() raises:
    var magic = List[UInt8]()
    for b in ascii("OggS"):
        magic.append(b)
    magic.append(0)
    magic.append(2)
    assert_true(probe(magic) == AudioFormat.Ogg)


def test_ogg_verifies_crc32_reassembles_multipage_and_identifies_codecs() raises:
    var check = ascii("123456789")
    assert_equal(crc32(check), ogg_crc32_ref(check))

    # Multi-page packet (510 + 255 + 10 = 775 bytes) + exact 255-byte packet + empty packet.
    var big = mk_range(775, 31)
    var exact255 = filled(255, 0x5A)
    var big_head = List[UInt8]()
    for i in range(510):
        big_head.append(big[i])
    var big_mid = List[UInt8]()
    for i in range(510, 765):
        big_mid.append(big[i])
    var p0 = build_ogg_page(0x02, U64_MAX_BITS, 42, 0, [255, 255], big_head)
    var p1 = build_ogg_page(0x01, U64_MAX_BITS, 42, 1, [255], big_mid)
    var p2_body = List[UInt8]()
    for i in range(765, 775):
        p2_body.append(big[i])
    for b in exact255:
        p2_body.append(b)
    var p2 = build_ogg_page(0x05, 9600, 42, 2, [10, 255, 0, 0], p2_body)

    var parsed0 = parse_page_at(p0, 0)
    assert_equal(parsed0[1], len(p0))
    assert_true(parsed0[0].is_bos())
    assert_false(parsed0[0].is_continued())
    assert_false(parsed0[0].has_granule())

    var bad_crc = p0.copy()
    bad_crc[28] = bad_crc[28] ^ 0xFF
    with assert_raises(contains="ChecksumMismatch"):
        _ = parse_page_at(bad_crc, 0)

    var stream = concat([p0.copy(), p1.copy(), p2.copy()])
    var reader = OggPacketReader(stream^, DecodeLimits.default())
    var pkt0 = reader.next_packet().value().copy()
    assert_equal(len(pkt0.data), 775)
    for i in range(775):
        assert_equal(pkt0.data[i], big[i])
    assert_true(pkt0.is_bos)
    assert_false(pkt0.is_eos)
    assert_false(pkt0.has_granule)

    var pkt1 = reader.next_packet().value().copy()
    assert_equal(len(pkt1.data), 255)
    for i in range(255):
        assert_equal(pkt1.data[i], 0x5A)
    assert_false(pkt1.is_bos)
    assert_false(pkt1.is_eos)
    assert_false(pkt1.has_granule)

    var pkt2 = reader.next_packet().value().copy()
    assert_equal(len(pkt2.data), 0)
    assert_true(pkt2.is_eos)
    assert_true(pkt2.has_granule)
    assert_equal(Int(pkt2.granule_position), 9600)
    assert_false(has_packet(reader.next_packet()))

    # Multiplexed 2-stream Ogg (serial 10 spans pages around serial 20).
    var mux = concat(
        [
            build_ogg_page(0x02, U64_MAX_BITS, 10, 0, [255], filled(255, 1)),
            build_ogg_page(0x06, 100, 20, 0, [3], ascii("abc")),
            build_ogg_page(0x05, 200, 10, 1, [2], filled(2, 2)),
        ]
    )
    var mux_reader = OggPacketReader(mux^, DecodeLimits.default())
    var first = mux_reader.next_packet().value().copy()
    assert_equal(first.serial, 20)
    assert_equal(len(first.data), 3)
    assert_equal(first.data[0], UInt8(ord("a")))
    assert_equal(first.data[2], UInt8(ord("c")))
    var second = mux_reader.next_packet().value().copy()
    assert_equal(second.serial, 10)
    assert_equal(len(second.data), 257)
    assert_true(second.is_bos and second.is_eos)

    # Codec identification: Opus, Vorbis, FLAC-in-Ogg, Unknown.
    var opus_head = ascii("OpusHead")
    opus_head.append(1)
    opus_head.append(2)
    push_le(opus_head, 312, 2)
    push_le(opus_head, 44100, 4)
    push_le(opus_head, 0, 2)
    opus_head.append(0)
    var opus_ogg = build_ogg_page(0x06, 0, 1, 0, [len(opus_head)], opus_head)
    var opus_info = probe_ogg(opus_ogg)
    assert_true(opus_info.codec == OggCodec.Opus)
    assert_equal(opus_info.sample_rate, 48000)
    assert_equal(opus_info.channels, 2)
    assert_equal(opus_info.opus.value().pre_skip, 312)

    var vorbis_head = List[UInt8]()
    vorbis_head.append(1)
    for b in ascii("vorbis"):
        vorbis_head.append(b)
    push_le(vorbis_head, 0, 4)
    vorbis_head.append(2)
    push_le(vorbis_head, 22050, 4)
    push_le(vorbis_head, 0, 4)
    push_le(vorbis_head, 64000, 4)
    push_le(vorbis_head, 0, 4)
    vorbis_head.append(0xBB)
    vorbis_head.append(0x01)
    var vorbis_ogg = build_ogg_page(0x06, 0, 2, 0, [len(vorbis_head)], vorbis_head)
    var vorbis_info = probe_info(vorbis_ogg)
    assert_true(vorbis_info.format == AudioFormat.Ogg)
    assert_equal(vorbis_info.sample_rate, 22050)
    assert_equal(vorbis_info.channels, 2)

    var oflac_head = List[UInt8]()
    for b in [0x7F, 0x46, 0x4C, 0x41, 0x43, 0x01, 0x00, 0x00, 0x01, 0x66, 0x4C, 0x61, 0x43, 0x00, 0x00, 0x00, 0x22]:
        oflac_head.append(UInt8(b))
    for b in make_streaminfo_payload(44100, 1, 16, 1000):
        oflac_head.append(b)
    var oflac_ogg = build_ogg_page(0x06, 0, 3, 0, [len(oflac_head)], oflac_head)
    var oflac_info = probe_info(oflac_ogg)
    assert_equal(oflac_info.sample_rate, 44100)
    assert_equal(oflac_info.channels, 1)
    assert_equal(oflac_info.bits_per_sample, 16)
    assert_equal(oflac_info.total_frames, 1000)

    assert_true(identify_packet(ascii("Speex   ")) == OggCodec.Unknown)


def test_truncation_and_limit_checks_fail_cleanly() raises:
    var unfinished = build_ogg_page(0x02, U64_MAX_BITS, 1, 0, [255], filled(255, 7))
    var head26 = List[UInt8]()
    for i in range(26):
        head26.append(unfinished[i])
    with assert_raises(contains="UnexpectedEof"):
        _ = parse_page_at(head26, 0)
    var almost = List[UInt8]()
    for i in range(len(unfinished) - 1):
        almost.append(unfinished[i])
    with assert_raises(contains="UnexpectedEof"):
        _ = parse_page_at(almost, 0)

    var reader = OggPacketReader(unfinished.copy(), DecodeLimits.default())
    with assert_raises(contains="UnexpectedEof"):
        _ = reader.next_packet()
    assert_false(has_packet(reader.next_packet()))

    var bad_bos_cont = build_ogg_page(0x03, 0, 1, 0, [1], [0])
    var bad_reader = OggPacketReader(bad_bos_cont^, DecodeLimits.default())
    with assert_raises(contains="InvalidHeader"):
        _ = bad_reader.next_packet()

    var small = DecodeLimits.default()
    small.max_bytes = 100
    var limited = OggPacketReader(unfinished^, small)
    with assert_raises(contains="MemoryLimitExceeded { needed: Some(255), max: 100 }"):
        _ = limited.next_packet()


def same_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def take_packet(mut r: OggPacketReader) raises -> OggPacket:
    var pkt = r.next_packet()
    if not has_packet(pkt):
        raise Error("expected a packet")
    return pkt.value().copy()


def test_single_page_and_multipage_packets() raises:
    # Ported from src/ogg.rs `single_page_borrows_and_multipage_reuses_buffer` (owned API only;
    # the borrowed-parity and buffer-pointer checks are not ported: no buffer reuse in Mojo).
    var single = build_ogg_page(0x06, 42, 1, 0, [3, 0, 2], ascii("abcde"))
    var r = OggPacketReader(single.copy(), DecodeLimits.default())
    var a = take_packet(r)
    assert_true(same_bytes(a.data, ascii("abc")))
    assert_false(a.has_granule)
    assert_true(a.is_bos)
    assert_false(a.is_eos)
    var b = take_packet(r)
    assert_equal(len(b.data), 0)
    assert_false(b.is_bos)
    assert_false(b.is_eos)
    var c = take_packet(r)
    assert_true(same_bytes(c.data, ascii("de")))
    assert_true(c.has_granule)
    assert_equal(c.granule_position, UInt64(42))
    assert_false(c.is_bos)
    assert_true(c.is_eos)
    assert_false(has_packet(r.next_packet()))

    var multi = concat([
        build_ogg_page(0x02, U64_MAX_BITS, 7, 0, [255], filled(255, 1)),
        build_ogg_page(0x01, U64_MAX_BITS, 7, 1, [255], filled(255, 2)),
        build_ogg_page(0x01, 100, 7, 2, [20], filled(20, 3)),
        build_ogg_page(0x00, U64_MAX_BITS, 7, 3, [255], filled(255, 4)),
        build_ogg_page(0x05, 200, 7, 4, [10], filled(10, 5)),
        build_ogg_page(0x06, 300, 7, 0, [3], ascii("end")),
    ])
    var m = OggPacketReader(multi.copy(), DecodeLimits.default())
    var p1 = take_packet(m)
    assert_equal(len(p1.data), 530)
    assert_true(p1.is_bos)
    assert_false(p1.is_eos)
    assert_equal(p1.granule_position, UInt64(100))
    var p2 = take_packet(m)
    assert_equal(len(p2.data), 265)
    assert_false(p2.is_bos)
    assert_true(p2.is_eos)
    assert_equal(p2.granule_position, UInt64(200))
    var p3 = take_packet(m)
    assert_true(same_bytes(p3.data, ascii("end")))
    assert_equal(p3.granule_position, UInt64(300))
    assert_false(has_packet(m.next_packet()))


def test_mux_limits_eof_eos_and_spike() raises:
    # Ported from src/ogg.rs `mux_limits_eof_eos_and_spike_shrink`. Deferred: the
    # `buf.capacity()` checks (no buffer reuse or shrink in the Mojo port).
    var mux = concat([
        build_ogg_page(0x02, U64_MAX_BITS, 10, 0, [255], filled(255, 9)),
        build_ogg_page(0x06, 50, 20, 0, [0], List[UInt8]()),
        build_ogg_page(0x05, 99, 10, 1, [2, 255, 0], tail_257()),
    ])
    var mr = OggPacketReader(mux.copy(), DecodeLimits.default())
    var serial10 = mr.next_packet_matching_serial(10)
    assert_true(has_packet(serial10))
    assert_equal(len(serial10.value().data), 257)
    var last = take_packet(mr)
    assert_equal(len(last.data), 255)
    assert_true(last.is_eos)
    assert_equal(last.granule_position, UInt64(99))
    assert_false(has_packet(mr.next_packet()))

    var lim100 = DecodeLimits.default()
    lim100.max_bytes = 100
    var two = build_ogg_page(0x06, 1, 3, 0, [60, 60], filled(120, 7))
    var two_r = OggPacketReader(two^, lim100)
    with assert_raises(contains="MemoryLimitExceeded { needed: Some(120), max: 100 }"):
        _ = two_r.next_packet()

    var bad_eos = build_ogg_page(0x06, 1, 4, 0, [4, 255], filled(259, 1))
    var bad_r = OggPacketReader(bad_eos^, DecodeLimits.default())
    with assert_raises(contains="InvalidChunk"):
        _ = bad_r.next_packet()

    var eof = OggPacketReader(slice_bytes(mux, 0, 27 + 1 + 255), DecodeLimits.default())
    with assert_raises(contains="UnexpectedEof"):
        _ = eof.next_packet()
    assert_false(has_packet(eof.next_packet()))


    var full = filled(65025, 0)
    var spike = build_ogg_page(0x02, U64_MAX_BITS, 9, 0, seg255(255), full.copy())
    for seq in range(1, 4):
        append_all(spike, build_ogg_page(0x01, U64_MAX_BITS, 9, seq, seg255(255), full.copy()))
    var end_segs = seg255(10)
    end_segs.append(1)
    append_all(spike, build_ogg_page(0x01, 1, 9, 4, end_segs, slice_bytes(full, 0, 2551)))
    append_all(spike, build_ogg_page(0x00, 2, 9, 5, [1], [UInt8(7)]))
    var sr = OggPacketReader(spike^, DecodeLimits.default())
    var huge = take_packet(sr)
    assert_equal(len(huge.data), 262651)
    var small = take_packet(sr)
    assert_true(same_bytes(small.data, [UInt8(7)]))


def append_all(mut out: List[UInt8], page: List[UInt8]):
    for b in page:
        out.append(b)


def seg255(n: Int) -> List[Int]:
    var out = List[Int]()
    for _ in range(n):
        out.append(255)
    return out^


def tail_257() -> List[UInt8]:
    var t = filled(257, 6)
    t[0] = 8
    t[1] = 8
    return t^


def test_next_packet_matching_skips_multipage_eos_and_releases_mid_page() raises:
    # Ported from src/ogg.rs `next_packet_matching_skips_multipage_eos_and_releases_mid_page`.
    # Deferred: the `retained_capacity()` and `release_idle_buffers()` checks (no buffer reuse).
    var chained = concat([
        build_ogg_page(0x02, U64_MAX_BITS, 7, 0, [255], filled(255, 1)),
        build_ogg_page(0x05, 100, 7, 1, [10], filled(10, 2)),
        build_ogg_page(0x02, U64_MAX_BITS, 7, 0, [255], filled(255, 3)),
        build_ogg_page(0x05, 200, 7, 1, [10], filled(10, 4)),
    ])
    var lim265 = DecodeLimits.default()
    lim265.max_bytes = 265
    var r = OggPacketReader(chained^, lim265)
    var second = r.next_packet_matching_granule(UInt64(200))
    assert_true(has_packet(second))
    var s = second.value().copy()
    assert_equal(s.serial, 7)
    assert_equal(len(s.data), 265)
    assert_true(s.is_bos)
    assert_true(s.is_eos)
    assert_true(same_bytes(slice_bytes(s.data, 0, 255), filled(255, 3)))
    assert_true(same_bytes(slice_bytes(s.data, 255, 265), filled(10, 4)))
    assert_equal(r.buffered_bytes, 0)
    assert_equal(len(r.streams), 0)
    assert_false(has_packet(r.next_packet()))

    var mid = concat([
        build_ogg_page(0x02, U64_MAX_BITS, 5, 0, [255], filled(255, 9)),
        build_ogg_page(0x05, 10, 5, 1, [5, 2], [UInt8(8), 8, 8, 8, 8, 7, 6]),
    ])
    var mr = OggPacketReader(mid^, DecodeLimits.default())
    var big = take_packet(mr)
    assert_equal(len(big.data), 260)
    var tail = take_packet(mr)
    assert_true(same_bytes(tail.data, [UInt8(7), 6]))
    assert_false(has_packet(mr.next_packet()))



def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
