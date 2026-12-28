# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/mp4.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MP4/M4A demuxer tests: silence fixture, synthetic box trees, table limits and error paths.

Deviations from upstream `tests/mp4.rs`:
- Rust `Mp4Error` variants are raised as `Error("<variant>")`; the `err_of_*` helpers return the
  message text and tests compare it with the variant name.
- `Mp4Codec` payloads are copied byte lists. `kind` is a CODEC_* value and `other` the fourcc.
- `Mp4AudioReader` takes the input bytes in `next_sample(file)`. `Iterator` and `Mp4Sample` borrow
  checks are replaced by `collect_samples` and field-by-field comparisons.
- `Mp4Error` Display/Debug/`core::error::Error` checks are not ported: Mojo `Error` carries only the
  variant text, so the test checks that the nine variant names are distinct and non-empty.
- Fixtures are read from `upstream/src/crates/rune/tests/fixtures/` relative to the repository root.
"""

from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_audio.mp4.boxes import (
    CODEC_ALAC,
    CODEC_AAC,
    CODEC_FLAC,
    CODEC_OPUS,
    CODEC_OTHER,
    MAX_BOX_DEPTH,
    MAX_SAMPLES,
    MAX_TABLE_ENTRIES,
    fcc,
)
from rune_audio.mp4.mod import (
    Mp4AudioInfo,
    Mp4AudioReader,
    Mp4Codec,
    Mp4Sample,
    Mp4Trim,
    new_mp4_reader,
    probe_mp4,
)

comptime SILENCE_M4A_PATH: String = "upstream/src/crates/rune/tests/fixtures/silence.m4a"
comptime RGBW_MP4_PATH: String = "upstream/src/crates/rune/tests/fixtures/rgbw.mp4"


# ---- byte builders (the Rust test helpers) ----


def ascii(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def bytes_of(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v & 0xFF))
    return out^


def zeros(n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(0)
    return out^


def filled(n: Int, v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(UInt8(v))
    return out^


def be(v: Int, n: Int) -> List[UInt8]:
    """Big-endian `n` bytes of `v` (two's complement for negative values)."""
    var out = List[UInt8]()
    var i = n - 1
    while i >= 0:
        out.append(UInt8((v >> (8 * i)) & 0xFF))
        i -= 1
    return out^


def cat(*parts: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for p in parts:
        for x in p:
            out.append(x)
    return out^


def atom(k: StaticString, p: List[UInt8]) -> List[UInt8]:
    return cat(be(8 + len(p), 4), ascii(String(k)), p)


def fa(k: StaticString, v: Int, body: List[UInt8]) -> List[UInt8]:
    return atom(k, cat(bytes_of([v, 0, 0, 0]), body))


def ftyp(brand: StaticString) -> List[UInt8]:
    return atom("ftyp", cat(ascii(String(brand)), zeros(4)))


def hv0(k: StaticString, ts: Int, dur: Int) -> List[UInt8]:
    return fa(k, 0, cat(zeros(8), be(ts, 4), be(dur, 4)))


def hv1(k: StaticString, ts: Int, dur: Int) -> List[UInt8]:
    return fa(k, 1, cat(zeros(16), be(ts, 4), be(dur, 8)))


def hdlr(h: StaticString) -> List[UInt8]:
    return fa("hdlr", 0, cat(zeros(4), ascii(String(h)), zeros(4)))


def ae0(cc: StaticString, ch: Int, bits: Int, sr: Int, kids: List[UInt8]) -> List[UInt8]:
    return atom(
        cc,
        cat(
            zeros(6),
            be(1, 2),
            zeros(8),
            be(ch, 2),
            be(bits, 2),
            zeros(4),
            be(sr << 16, 4),
            kids,
        ),
    )


def sd_n(v: Int, n: Int, entries: List[UInt8]) -> List[UInt8]:
    return fa("stsd", v, cat(be(n, 4), entries))


def sd1(v: Int, entry: List[UInt8]) -> List[UInt8]:
    return sd_n(v, 1, entry)


def u32t(k: StaticString, cnt: Int, vals: List[Int]) -> List[UInt8]:
    var body = be(cnt, 4)
    for v in vals:
        body = cat(body, be(v, 4))
    return fa(k, 0, body)


def stts(e: List[Tuple[Int, Int]]) -> List[UInt8]:
    var vals = List[Int]()
    for t in e:
        vals.append(t[0])
        vals.append(t[1])
    return u32t("stts", len(e), vals)


def stsc(e: List[Tuple[Int, Int, Int]]) -> List[UInt8]:
    var vals = List[Int]()
    for t in e:
        vals.append(t[0])
        vals.append(t[1])
        vals.append(t[2])
    return u32t("stsc", len(e), vals)


def stsz(fixed: Int, cnt: Int, sizes: List[Int]) -> List[UInt8]:
    var vals = List[Int]()
    vals.append(fixed)
    vals.append(cnt)
    for s in sizes:
        vals.append(s)
    return fa("stsz", 0, _u32_body(vals))


def _u32_body(vals: List[Int]) -> List[UInt8]:
    var body = List[UInt8]()
    for v in vals:
        body = cat(body, be(v, 4))
    return body^


def stz2(fs: Int, cnt: Int, packed: List[Int]) -> List[UInt8]:
    return fa("stz2", 0, cat(bytes_of([0, 0, 0, fs]), be(cnt, 4), bytes_of(packed)))


def stco(offs: List[Int]) -> List[UInt8]:
    return u32t("stco", len(offs), offs)


def elst0(e: List[Tuple[Int, Int, Int]]) -> List[UInt8]:
    var body = be(len(e), 4)
    for t in e:
        body = cat(body, be(t[0], 4), be(t[1], 4), be(t[2], 2), zeros(2))
    return fa("elst", 0, body)


def itun(has_mean: Bool, mean: String, val: String) -> List[UInt8]:
    var m = zeros(0)
    if has_mean:
        m = fa("mean", 0, ascii(mean))
    var n = fa("name", 0, ascii("iTunSMPB"))
    var d = atom("data", cat(bytes_of([0, 0, 0, 1, 0, 0, 0, 0]), ascii(val)))
    var ilst = atom("ilst", atom("----", cat(m, n, d)))
    return atom("udta", fa("meta", 0, ilst))


def esds_full(oti: Int, st: Int, has_asc: Bool, asc: List[UInt8], flags: Int, url: String) -> List[UInt8]:
    var dcd = zeros(13)
    dcd[0] = UInt8(oti)
    dcd[1] = UInt8(st)
    if has_asc:
        dcd = cat(dcd, bytes_of([0x05, len(asc)]), asc)
    var es = bytes_of([0, 1, flags])
    if (flags & 0x80) != 0:
        es = cat(es, be(7, 2))
    if (flags & 0x40) != 0:
        es = cat(es, bytes_of([url.byte_length()]), ascii(url))
    if (flags & 0x20) != 0:
        es = cat(es, be(9, 2))
    es = cat(es, bytes_of([0x04, len(dcd)]), dcd)
    return fa("esds", 0, cat(bytes_of([0x03, len(es)]), es))


def esds(asc: List[UInt8]) -> List[UInt8]:
    return esds_full(0x40, 0x15, True, asc, 0, "")


def valid_si() -> List[UInt8]:
    var si = zeros(38)
    si[0] = 0x80  # last=1, type=0 (STREAMINFO)
    si[3] = 34
    return si^


def trak(mdhd: List[UInt8], stbl: List[UInt8], edts: List[UInt8]) -> List[UInt8]:
    var minf = atom("minf", atom("stbl", stbl))
    var mdia = atom("mdia", cat(mdhd, hdlr("soun"), minf))
    return atom("trak", cat(edts, mdia))


def mk_mp4(mvhd: List[UInt8], mdhd: List[UInt8], stbl: List[UInt8], edts: List[UInt8], extra: List[UInt8]) -> List[UInt8]:
    var t = trak(mdhd, stbl, edts)
    return cat(ftyp("M4A "), atom("moov", cat(mvhd, t, extra)))


def mdat_moov(mvhd: List[UInt8], mdhd: List[UInt8], pre: List[UInt8], o: Int) -> List[UInt8]:
    return atom("moov", cat(mvhd, trak(mdhd, cat(pre, stco([o])), zeros(0))))


def with_mdat(mvhd: List[UInt8], mdhd: List[UInt8], pre: List[UInt8], data: List[UInt8]) -> List[UInt8]:
    var head = ftyp("isom")
    var off = len(head) + len(mdat_moov(mvhd, mdhd, pre, 0)) + 8
    return cat(head, mdat_moov(mvhd, mdhd, pre, off), atom("mdat", data))


# ---- helpers ----


def prefix(d: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(d[i])
    return out^


def bytes_range(d: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(lo, hi):
        out.append(d[i])
    return out^


def sample_bytes(file: List[UInt8], s: Mp4Sample) -> List[UInt8]:
    return bytes_range(file, s.lo, s.hi)


def assert_bytes(a: List[UInt8], b: List[UInt8]) raises:
    assert_equal(len(a), len(b))
    for i in range(len(a)):
        assert_equal(Int(a[i]), Int(b[i]))


def expect_codec(c: Mp4Codec, kind: Int, payload: List[UInt8]) raises:
    assert_equal(c.kind, kind)
    assert_bytes(c.payload, payload)


def collect_samples(mut r: Mp4AudioReader, file: List[UInt8]) raises -> List[Mp4Sample]:
    var out = List[Mp4Sample]()
    while True:
        var s = r.next_sample(file)
        if not s.has:
            break
        out.append(s)
    return out^


def assert_samples_eq(a: List[Mp4Sample], b: List[Mp4Sample]) raises:
    assert_equal(len(a), len(b))
    for i in range(len(a)):
        assert_equal(a[i].lo, b[i].lo)
        assert_equal(a[i].hi, b[i].hi)
        assert_equal(a[i].duration, b[i].duration)
        assert_equal(a[i].pts, b[i].pts)


def err_of_probe(file: List[UInt8]) -> String:
    try:
        _ = probe_mp4(file)
    except e:
        return String(e)
    return String("")


def err_of_reader(file: List[UInt8]) -> String:
    try:
        _ = new_mp4_reader(file)
    except e:
        return String(e)
    return String("")


def mv_md_1024() -> List[UInt8]:
    return hv0("mvhd", 48000, 1024)


def chk_stbl(stbl: List[UInt8], want: String) raises:
    """Reader over a single-track file whose `stbl` is `stbl` (mvhd and mdhd fixed at 48 kHz, 1024)."""
    var mv = hv0("mvhd", 48000, 1024)
    var md = hv0("mdhd", 48000, 1024)
    assert_equal(err_of_reader(mk_mp4(mv, md, stbl, zeros(0), zeros(0))), want)


def sd0(cc: StaticString, kids: List[UInt8]) -> List[UInt8]:
    return sd1(0, ae0(cc, 2, 16, 48000, kids))


def opus_co64(
    mv: List[UInt8],
    md: List[UInt8],
    sd: List[UInt8],
    ts: List[UInt8],
    sc: List[UInt8],
    sz: List[UInt8],
    edts: List[UInt8],
    o0: Int,
    o1: Int,
    o2: Int,
) -> List[UInt8]:
    var cb = cat(be(3, 4), be(o0, 8), be(o1, 8), be(o2, 8))
    var co = fa("co64", 0, cb)
    return atom("moov", cat(mv, trak(md, cat(sd, ts, sc, sz, co), edts)))


def check_flac_stz2(
    sd: List[UInt8],
    si: List[UInt8],
    mv: List[UInt8],
    md: List[UInt8],
    mdat: List[UInt8],
    fs: Int,
    cnt: Int,
    packed: List[Int],
    want: List[Int],
) raises:
    var ts = stts([(cnt, 4096)])
    var sc = stsc([(1, cnt, 1)])
    var z = stz2(fs, cnt, packed)
    var file = with_mdat(mv, md, cat(sd, ts, sc, z), mdat)
    var r = new_mp4_reader(file)
    expect_codec(r.info.codec, CODEC_FLAC, si)
    assert_equal(r.info.sample_rate, 96000)
    var samples = collect_samples(r, file)
    assert_equal(len(samples), len(want))
    for i in range(len(want)):
        assert_equal(samples[i].hi - samples[i].lo, want[i])


# ---- tests ----


def test_parses_and_streams_silence_m4a_fixture() raises:
    var file = Path(SILENCE_M4A_PATH).read_bytes()
    assert_equal(len(file), 1005)
    var asc = bytes_of([0x13, 0x88, 0x56, 0xE5, 0x00])
    var info = probe_mp4(file)
    assert_equal(info.major_brand, fcc("M4A "))
    assert_equal(info.movie_timescale, 22050)
    assert_equal(info.movie_duration, 22050)
    assert_equal(info.media_timescale, 22050)
    assert_equal(info.media_duration, 23074)
    expect_codec(info.codec, CODEC_AAC, asc)
    assert_equal(info.sample_rate, 22050)
    assert_equal(info.channels, 1)
    assert_equal(info.sample_size, 16)
    assert_equal(info.sample_count, 23)
    assert_equal(info.trim.encoder_delay, 0)
    assert_equal(info.trim.encoder_padding, 0)
    assert_false(info.trim.total_set)
    assert_true(info.trim.elst_set)
    assert_equal(info.trim.elst_media_time, 1024)
    assert_equal(info.trim.elst_segment_duration, 22050)
    assert_true(not info.trim.is_empty() and not info.trim.has_itunsmpb())

    var r = new_mp4_reader(file)
    assert_equal(r.info.sample_count, 23)
    assert_equal(r.sample_index_now(), 0)
    var samples = collect_samples(r, file)
    assert_equal(len(samples), 23)
    assert_equal(r.sample_index_now(), 23)
    assert_false(r.next_sample(file).has)

    var first = bytes_range(file, 898, 917)
    var rest = bytes_of([0x01, 0x18, 0x20, 0x07])
    var total_bytes = 0
    var ticks = 0
    for idx in range(len(samples)):
        var s = samples[idx]
        assert_equal(s.duration, 1024 if idx < 22 else 546)
        assert_equal(s.pts, idx * 1024)
        var d = sample_bytes(file, s)
        if idx == 0:
            assert_bytes(d, first)
        else:
            assert_bytes(d, rest)
        total_bytes += len(d)
        ticks += s.duration
    assert_equal(total_bytes, 107)
    assert_equal(ticks, 23074)

    r.reset()
    assert_equal(r.sample_index, 0)
    var again = collect_samples(r, file)
    assert_samples_eq(again, samples)
    assert_false(r.next_sample(file).has)


def test_rejects_video_only_rgbw_and_selects_first_audio_track() raises:
    var rgbw = Path(RGBW_MP4_PATH).read_bytes()
    assert_equal(err_of_probe(rgbw), "NoAudioTrack")
    assert_equal(err_of_reader(rgbw), "NoAudioTrack")

    var asc1 = bytes_of([0x12, 0x10])
    var asc2 = bytes_of([0x11, 0x90])
    var vide = atom("trak", atom("mdia", hdlr("vide")))
    var emp = cat(stts([]), stsc([]), stsz(0, 0, []), stco([]))
    var s1 = sd1(0, ae0("mp4a", 2, 16, 44100, esds(asc1)))
    var s2 = sd1(0, ae0("mp4a", 1, 16, 48000, esds(asc2)))
    var t1 = trak(hv0("mdhd", 44100, 0), cat(s1, emp), zeros(0))
    var t2 = trak(hv0("mdhd", 48000, 0), cat(s2, emp), zeros(0))
    var moov = atom("moov", cat(hv0("mvhd", 44100, 0), vide, t1, t2))
    var file = cat(ftyp("mp42"), moov)
    var info = probe_mp4(file)
    assert_equal(info.sample_rate, 44100)
    assert_equal(info.channels, 2)
    assert_equal(info.sample_count, 0)
    expect_codec(info.codec, CODEC_AAC, asc1)
    var r = new_mp4_reader(file)
    assert_false(r.next_sample(file).has)


def test_parses_opus_dops_v1_headers_and_co64_multichunk() raises:
    var dops = bytes_of([0, 2, 0x01, 0x38, 0, 0, 0xBB, 0x80, 0, 0, 0])
    var sd = sd1(0, ae0("Opus", 0, 16, 48000, atom("dOps", dops)))
    var ts = stts([(0, 999), (2, 960), (2, 480)])
    var sc = stsc([(1, 2, 1), (2, 1, 1)])
    var sz = stsz(0, 4, [2, 3, 1, 2])
    var mv = hv1("mvhd", 48000, 5000000000)
    var md = hv1("mdhd", 48000, 5000000312)
    var eb = cat(be(1, 4), be(5000000000, 8), be(312, 8), bytes_of([0, 1, 0, 0]))
    var edts = atom("edts", fa("elst", 1, eb))
    var head = ftyp("isom")
    var mdat = bytes_of([0x10, 0x11, 0x20, 0x21, 0x22, 0x30, 0x40, 0x41])
    var base = len(head) + len(opus_co64(mv, md, sd, ts, sc, sz, edts, 0, 0, 0)) + 8
    var file = cat(
        head,
        opus_co64(mv, md, sd, ts, sc, sz, edts, base, base + 5, base + 6),
        atom("mdat", mdat),
    )

    var r = new_mp4_reader(file)
    var i = r.info.copy()
    expect_codec(i.codec, CODEC_OPUS, dops)
    assert_equal(i.channels, 2)
    assert_equal(i.movie_duration, 5000000000)
    assert_equal(i.media_duration, 5000000312)
    assert_equal(i.trim.elst_media_time, 312)
    assert_equal(i.trim.elst_segment_duration, 5000000000)
    var samples = collect_samples(r, file)
    assert_equal(len(samples), 4)
    var want_data = List[List[UInt8]]()
    want_data.append(bytes_of([0x10, 0x11]))
    want_data.append(bytes_of([0x20, 0x21, 0x22]))
    want_data.append(bytes_of([0x30]))
    want_data.append(bytes_of([0x40, 0x41]))
    var want_dur = List[Int]()
    want_dur.append(960)
    want_dur.append(960)
    want_dur.append(480)
    want_dur.append(480)
    var want_pts = List[Int]()
    want_pts.append(0)
    want_pts.append(960)
    want_pts.append(1920)
    want_pts.append(2400)
    for k in range(4):
        assert_bytes(sample_bytes(file, samples[k]), want_data[k])
        assert_equal(samples[k].duration, want_dur[k])
        assert_equal(samples[k].pts, want_pts[k])

    var dops51 = zeros(19)
    dops51[1] = 6
    dops51[10] = 1
    var sd51 = sd1(0, ae0("Opus", 0, 16, 48000, atom("dOps", dops51)))
    var f51 = mk_mp4(mv, md, cat(sd51, stsz(0, 0, [])), zeros(0), zeros(0))
    var i51 = probe_mp4(f51)
    expect_codec(i51.codec, CODEC_OPUS, dops51)
    assert_equal(i51.channels, 6)


def test_parses_flac_dfla_and_stz2_4_8_16_bit() raises:
    var si = valid_si()
    var sd = sd1(0, ae0("fLaC", 2, 24, 0, fa("dfLa", 0, si)))
    var mv = hv0("mvhd", 96000, 12288)
    var md = hv0("mdhd", 96000, 12288)
    var mdat = bytes_of([1, 2, 3, 4, 5, 6])
    check_flac_stz2(sd, si, mv, md, mdat, 4, 3, [0x12, 0x30], [1, 2, 3])
    check_flac_stz2(sd, si, mv, md, mdat, 8, 3, [2, 1, 3], [2, 1, 3])
    check_flac_stz2(sd, si, mv, md, mdat, 16, 2, [0, 2, 0, 4], [2, 4])


def test_parses_alac_v1_other_v2_srat_desc_idx_and_esds_oti() raises:
    var magic = filled(24, 0xAA)
    var alac_p = cat(
        zeros(8),
        be(1, 2),
        zeros(6),
        be(2, 2),
        be(16, 2),
        zeros(4),
        be(44100 << 16, 4),
        zeros(16),
        atom("wave", fa("alac", 0, magic)),
    )
    var head = ftyp("M4A ")
    var payload = bytes_of([0x11, 0x22, 0x33, 0x44, 0x55, 0x66])
    var mdat_lg = cat(be(1, 4), ascii("mdat"), be(22, 8), payload)
    var sd_a = sd1(0, atom("alac", alac_p))
    var co_a = stco([len(head) + 16])
    var ts_a = stts([(2, 4096)])
    var sc_a = stsc([(1, 2, 1)])
    var sz_a = stsz(3, 2, [])
    var md_a = hv0("mdhd", 44100, 8192)
    var moov_a = atom(
        "moov",
        cat(
            hv0("mvhd", 44100, 8192),
            trak(md_a, cat(sd_a, ts_a, sc_a, sz_a, co_a), zeros(0)),
        ),
    )
    var file = cat(head, mdat_lg, moov_a)
    var r = new_mp4_reader(file)
    expect_codec(r.info.codec, CODEC_ALAC, magic)
    var s = collect_samples(r, file)
    assert_equal(len(s), 2)
    assert_bytes(sample_bytes(file, s[0]), bytes_of([0x11, 0x22, 0x33]))
    assert_bytes(sample_bytes(file, s[1]), bytes_of([0x44, 0x55, 0x66]))

    # v2 sample entry: srat (f64 96000.0 = 0x40F7700000000000) gives 96 kHz, 6 channels, 24 bits.
    var v2 = cat(
        zeros(8),
        be(2, 2),
        zeros(18),
        be(72, 4),
        be(0x40F7700000000000, 8),
        be(6, 4),
        zeros(4),
        be(24, 4),
        zeros(12),
    )
    var mv = hv0("mvhd", 48000, 1536)
    var md = hv0("mdhd", 48000, 1536)
    var sd_v2 = sd1(0, atom("ac-3", v2))
    var ac3 = bytes_of([0x0B, 0x77])
    var ts_v = stts([(1, 1536)])
    var sc_v = stsc([(1, 1, 1)])
    var sz_v = stsz(2, 1, [])
    var f2 = with_mdat(mv, md, cat(sd_v2, ts_v, sc_v, sz_v), ac3)
    var mdat_pos = len(f2) - 10
    for k in range(4):
        f2[mdat_pos + k] = 0  # to-EOF `mdat`
    var r2 = new_mp4_reader(f2)
    var i2 = r2.info.copy()
    assert_equal(i2.codec.kind, CODEC_OTHER)
    assert_equal(i2.codec.other, fcc("ac-3"))
    assert_equal(i2.sample_rate, 96000)
    assert_equal(i2.channels, 6)
    assert_equal(i2.sample_size, 24)
    var s2 = r2.next_sample(f2)
    assert_true(s2.has)
    assert_bytes(sample_bytes(f2, s2), ac3)

    # ISO v1: `srat` overrides 0; absent `srat` with sr=0 stays 0 (does not substitute `mdhd`).
    var iso = cat(zeros(8), be(1, 2), zeros(6), be(2, 2), zeros(10), fa("alac", 0, magic))
    var sz0 = stsz(0, 0, [])
    var f_no = mk_mp4(mv, md, cat(sd1(1, atom("alac", iso)), sz0), zeros(0), zeros(0))
    assert_equal(probe_mp4(f_no).sample_rate, 0)
    var iso_sr = cat(iso, fa("srat", 0, be(192000, 4)))
    var f_sr = mk_mp4(mv, md, cat(sd1(1, atom("alac", iso_sr)), sz0), zeros(0), zeros(0))
    var i_sr = probe_mp4(f_sr)
    expect_codec(i_sr.codec, CODEC_ALAC, magic)
    assert_equal(i_sr.sample_rate, 192000)

    # `sample_description_index = 2` picks entry 2; `esds` OTI checks (0x67 AAC, 0x6B Other).
    var asc = bytes_of([0x12, 0x10])
    var dops = bytes_of([0, 2, 0x01, 0x38, 0, 0, 0xBB, 0x80, 0, 0, 0])
    var e1 = ae0("mp4a", 2, 16, 48000, esds(asc))
    var e2 = ae0("Opus", 2, 16, 48000, atom("dOps", dops))
    var multi = sd_n(0, 2, cat(e1, e2))
    var ts1 = stts([(1, 960)])
    var sc2 = stsc([(1, 1, 2)])
    var sz1 = stsz(0, 1, [2])
    var co1 = stco([0])
    var fi2 = mk_mp4(mv, md, cat(multi, ts1, sc2, sz1, co1), zeros(0), zeros(0))
    expect_codec(probe_mp4(fi2).codec, CODEC_OPUS, dops)
    expect_codec(new_mp4_reader(fi2).info.codec, CODEC_OPUS, dops)

    var mp2 = esds_full(0x67, 0x15, True, asc, 0, "")
    var mp3 = esds_full(0x6B, 0x15, False, zeros(0), 0, "")
    var sd_mp2 = sd1(0, ae0("mp4a", 2, 16, 48000, mp2))
    var sd_mp3 = sd1(0, ae0("mp4a", 2, 16, 48000, mp3))
    var f_mp2 = mk_mp4(mv, md, cat(sd_mp2, sz0), zeros(0), zeros(0))
    var f_mp3 = mk_mp4(mv, md, cat(sd_mp3, sz0), zeros(0), zeros(0))
    expect_codec(probe_mp4(f_mp2).codec, CODEC_AAC, asc)
    assert_equal(probe_mp4(f_mp3).codec.kind, CODEC_OTHER)
    assert_equal(probe_mp4(f_mp3).codec.other, fcc("mp4a"))


def test_parses_esds_optional_flags_itunsmpb_and_elst_edge_cases() raises:
    var empty_trim = Mp4Trim(0, 0, 0, False, False, 0, 0)
    assert_true(empty_trim.is_empty() and not empty_trim.has_itunsmpb())
    var asc = bytes_of([0x12, 0x10])
    var e_flags = esds_full(0x40, 0x15, True, asc, 0xE0, "https://example.com")
    var sd = sd1(0, ae0("mp4a", 2, 16, 44100, e_flags))
    var sz0 = stsz(0, 0, [])
    var mv = hv0("mvhd", 24000, 48000)
    var md = hv0("mdhd", 24000, 48000)
    var edts = atom("edts", elst0([(500, -1, 1), (12000, 512, 1)]))
    var foreign = itun(True, "com.other.vendor", " 00000000 00000001 00000002 00000003")
    var valid = itun(True, "com.apple.iTunes", " 00000000 00000840 000001C0 0000000000001000")
    var file = mk_mp4(mv, md, cat(sd, sz0), edts, cat(foreign, valid))
    var info = probe_mp4(file)
    expect_codec(info.codec, CODEC_AAC, asc)
    assert_true(info.trim.has_itunsmpb() and not info.trim.is_empty())
    assert_equal(info.trim.encoder_delay, 0x840)
    assert_equal(info.trim.encoder_padding, 0x1C0)
    assert_true(info.trim.total_set)
    assert_equal(info.trim.total_samples, 0x1000)
    assert_equal(info.trim.elst_media_time, 512)
    assert_equal(info.trim.elst_segment_duration, 12000)

    var zero = itun(True, "com.apple.iTunes", " 00000000 00000000 00000000 00000000")
    var ignored1 = atom("edts", elst0([(500, -1, 1)]))
    var ignored2 = atom("edts", elst0([(1000, 0, 1), (1000, 1000, 1)]))
    var ignored3 = atom("edts", elst0([(1000, 0, 2)]))
    assert_true(probe_mp4(mk_mp4(mv, md, cat(sd, sz0), ignored1, zero)).trim.is_empty())
    assert_true(probe_mp4(mk_mp4(mv, md, cat(sd, sz0), ignored2, zero)).trim.is_empty())
    assert_true(probe_mp4(mk_mp4(mv, md, cat(sd, sz0), ignored3, zero)).trim.is_empty())

    var nc = itun(False, "", " 00000000 00000010 00000008 0000000000000000")
    var t = probe_mp4(mk_mp4(mv, md, cat(sd, sz0), zeros(0), nc)).trim
    assert_equal(t.encoder_delay, 0x10)
    assert_equal(t.encoder_padding, 0x08)
    assert_false(t.total_set)


def test_rejects_malformed_truncated_oversized_and_deeply_nested_inputs() raises:
    var inv = "InvalidBox"
    var eof = "UnexpectedEof"
    var miss = "MissingBox"
    var unsup = "Unsupported"
    var lim = "LimitExceeded"
    var empty = zeros(0)
    var short = bytes_of([0, 0, 0, 8])
    var wrong = atom("free", zeros(8))
    var tiny = bytes_of([0, 0, 0, 7, 0x66, 0x74, 0x79, 0x70])
    var s_ftyp = atom("ftyp", ascii("M4A "))
    var e_ftyp = cat(be(0, 4), ascii("ftyp"), ascii("M4A "), zeros(4))
    var lg_sm = bytes_of([0, 0, 0, 1, 0x66, 0x74, 0x79, 0x70, 0, 0, 0, 0, 0, 0, 0, 12])
    var lg_tr = bytes_of([0, 0, 0, 1, 0x66, 0x74, 0x79, 0x70, 0, 0, 0, 0])
    var lg_mx = cat(bytes_of([0, 0, 0, 1]), ascii("ftyp"), filled(8, 255))
    var bad_uuid = cat(ftyp("M4A "), atom("uuid", zeros(8)))
    assert_equal(err_of_probe(empty), eof)
    assert_equal(err_of_probe(short), eof)
    assert_equal(err_of_probe(wrong), "InvalidSignature")
    assert_equal(err_of_probe(tiny), inv)
    assert_equal(err_of_probe(s_ftyp), inv)
    assert_equal(err_of_probe(e_ftyp), miss)
    assert_equal(err_of_probe(lg_sm), inv)
    assert_equal(err_of_probe(lg_tr), eof)
    assert_equal(err_of_probe(lg_mx), eof)
    assert_equal(err_of_probe(bad_uuid), inv)

    var silence = Path(SILENCE_M4A_PATH).read_bytes()
    var cuts = List[Int]()
    cuts.append(1)
    cuts.append(7)
    cuts.append(15)
    cuts.append(27)
    cuts.append(35)
    cuts.append(143)
    cuts.append(432)
    cuts.append(710)
    cuts.append(881)
    cuts.append(889)
    cuts.append(897)
    cuts.append(950)
    cuts.append(1004)
    for cut in cuts:
        assert_true(err_of_reader(prefix(silence, cut)) != "")
    var r_eof = new_mp4_reader(prefix(silence, 890))
    var first_err = String("")
    try:
        _ = r_eof.next_sample(prefix(silence, 890))
    except e:
        first_err = String(e)
    assert_equal(first_err, eof)
    assert_false(r_eof.next_sample(prefix(silence, 890)).has)

    var mv = mv_md_1024()
    var md = hv0("mdhd", 48000, 1024)
    var sd = sd0("mp4a", esds(bytes_of([0x11, 0x90])))
    var ts = stts([(1, 1024)])
    var sc = stsc([(1, 1, 1)])
    var sz = stsz(0, 1, [4])
    var co = stco([0])
    var co2 = stco([0, 0])
    var ts0 = stts([])
    var sc0 = stsc([])
    var sz0 = stsz(0, 0, [])
    var co0 = stco([])
    var dops_ch3 = bytes_of([0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    var dops_sh = zeros(18)
    dops_sh[1] = 6
    dops_sh[10] = 1
    var si_ok = valid_si()
    var si_ty = valid_si()
    si_ty[0] = 0x84
    var si_ln = valid_si()
    si_ln[3] = 33
    var iso0 = cat(zeros(8), be(1, 2), zeros(18), fa("srat", 0, zeros(4)))
    var bad_st = esds_full(0x40, 0x11, True, bytes_of([0x12, 0x10]), 0, "")
    var ts2 = stts([(2, 1)])
    var sz2 = stsz(0, 2, [1, 1])
    var over_t = be(MAX_TABLE_ENTRIES + 1, 4)
    var over_s = MAX_SAMPLES + 1

    chk_stbl(sd0("mp4a", fa("esds", 0, bytes_of([3, 0x80, 0x80, 0x80, 0x80, 1]))), inv)
    chk_stbl(sd0("mp4a", bad_st), inv)
    chk_stbl(sd0("mp4a", zeros(0)), miss)
    chk_stbl(cat(sd, ts, sc, sz), miss)
    chk_stbl(cat(sd, ts0, sc, sz, co), inv)
    chk_stbl(cat(sd, ts2, sc, sz, co), inv)
    chk_stbl(cat(sd, ts, stsc([(1, 2, 1)]), sz, co), inv)
    chk_stbl(cat(sd, ts2, sc, sz2, co), inv)
    chk_stbl(cat(sd, ts, sc0, sz0, co0), inv)
    chk_stbl(cat(sd, ts0, sc, sz0, co0), inv)
    chk_stbl(cat(sd, ts0, sc0, sz0, co), inv)
    chk_stbl(cat(sd, ts, stsc([(1, 1, 0)]), sz, co), inv)
    chk_stbl(cat(sd, ts, stsc([(1, 1, 2)]), sz, co), inv)
    chk_stbl(cat(sd, ts2, stsc([(1, 1, 1), (2, 1, 2)]), sz2, co2), unsup)
    chk_stbl(cat(sd, ts, stsc([(0, 1, 1)]), sz, co), inv)
    chk_stbl(cat(sd, ts, stsc([(1, 0, 1)]), sz, co), inv)
    chk_stbl(cat(sd, ts, stsc([(2, 1, 1)]), sz, co2), inv)
    chk_stbl(cat(sd, ts, stsc([(1, 1, 1), (1, 1, 1)]), sz, co2), inv)
    chk_stbl(cat(sd, ts, stsc([(1, 1, 1), (3, 1, 1)]), sz, co2), inv)
    chk_stbl(cat(sd, ts, sc, stz2(7, 1, [1]), co), inv)
    chk_stbl(sd1(1, atom("ac-3", iso0)), inv)
    chk_stbl(sd0("Opus", atom("dOps", zeros(11))), inv)
    chk_stbl(sd0("Opus", atom("dOps", dops_ch3)), inv)
    chk_stbl(sd0("Opus", atom("dOps", dops_sh)), inv)
    var dops_f1_0 = bytes_of([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0])
    chk_stbl(sd0("Opus", atom("dOps", dops_f1_0)), inv)
    chk_stbl(sd0("fLaC", ap_dfla(si_ok)), inv)
    chk_stbl(sd0("fLaC", fa("dfLa", 0, si_ty)), inv)
    chk_stbl(sd0("fLaC", fa("dfLa", 0, si_ln)), inv)
    chk_stbl(sd0("alac", fa("alac", 0, zeros(10))), inv)
    chk_stbl(cat(sd, fa("stts", 1, zeros(4)), sc, sz, co), unsup)
    chk_stbl(cat(sd, fa("stts", 0, over_t), sc, sz, co), lim)
    chk_stbl(cat(sd, ts, sc, sz, fa("co64", 0, over_t)), lim)
    chk_stbl(cat(sd, ts, sc, stsz(4, over_s, []), co), lim)

    var bad_e = atom("edts", fa("elst", 2, zeros(4)))
    var bad_ef = mk_mp4(mv, md, cat(sd, sz), bad_e, zeros(0))
    var bad_mf = cat(ftyp("M4A "), atom("moov", fa("mvhd", 2, zeros(28))))
    assert_equal(err_of_probe(bad_ef), unsup)
    assert_equal(err_of_probe(bad_mf), unsup)

    assert_equal(MAX_BOX_DEPTH, 16)
    var nested = zeros(0)
    for _ in range(MAX_BOX_DEPTH):
        nested = atom("moov", nested)
    var at_lim = cat(ftyp("M4A "), nested)
    var over_lim = cat(ftyp("M4A "), atom("moov", nested))
    assert_equal(err_of_probe(at_lim), miss)
    assert_equal(err_of_probe(over_lim), "NestingTooDeep")
    var wave = zeros(0)
    for _ in range(12):
        wave = atom("wave", wave)
    chk_stbl(sd0("mp4a", wave), "NestingTooDeep")


def ap_dfla(si: List[UInt8]) -> List[UInt8]:
    """`dfLa` with a non-zero version field in the full-box header (the Rust `ap(b"dfLa", ...)` case)."""
    return atom("dfLa", cat(bytes_of([0, 0, 0, 1]), si))


def test_error_variants_are_distinct_and_nonempty() raises:
    var all = List[String]()
    all.append("UnexpectedEof")
    all.append("InvalidSignature")
    all.append("InvalidBox")
    all.append("MissingBox")
    all.append("NoAudioTrack")
    all.append("Unsupported")
    all.append("NestingTooDeep")
    all.append("LimitExceeded")
    all.append("OutOfMemory")
    for i in range(len(all)):
        assert_true(all[i].byte_length() > 0)
        for j in range(len(all)):
            assert_equal(i == j, all[i] == all[j])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
