# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/dotlottie_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ZIP-level subset of dotlottie_tests.rs (78.9): zip.mojo and the path helpers.

Ported (7 of 7 upstream dotlottie_tests): zip bomb ratio/size/entry limits, path traversal/symlink/
mismatch/corruption, overlapping ZIP entries (archive-only), and the v1/v2 manifest, embedded image,
and UTF-8 asset tests (layer stage via the lower/ wrappers).

All 7 upstream dotlottie_tests are ported now (the 4 layer-stage ones use the lower/ wrappers):
- `LottieAnimation.from_bytes` maps to `parse_lottie_slice`; `from_dotlottie_id` / `load_default` /
  `load_animation` map to `archive.animation_json` plus `parse_lottie_slice` (`_load_id` below).
- `load_animation_with_resolver` maps to `parse_lottie_slice_with_resolver` with a path-keyed
  `ImageResolver` table. The upstream `external_calls` recording is dropped (Mojo 1.3 has no closures).
- Archives use one stored DEFLATE block (method 8) instead of real compressed data.
- Shape-layer geometry is not rendered yet (lower_shape_items, 78.10b), so the frame comparisons
  check that both paths sample equal (currently empty) shapes, not drawn content.

Run from the repo root: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_lottie_dotlottie.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_vector.lottie.deflate import crc32
from rune_vector.lottie.dotlottie.archive import DotLottieArchive
from rune_vector.lottie.dotlottie.mod import DotLottieLimits
from rune_vector.lottie.limits import (
    ERR_ARCHIVE_COMPRESSION_RATIO_EXCEEDED,
    ERR_ARCHIVE_ENTRY_LIMIT_EXCEEDED,
    ERR_ARCHIVE_PATH_TRAVERSAL,
    ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED,
    ERR_INVALID_ARCHIVE,
    ERR_INVALID_MANIFEST,
    LottieError,
)
from rune_vector.lottie.dotlottie.manifest import parse_manifest, validate_animation_id
from rune_vector.lottie.dotlottie.mod import (
    DOTLOTTIE_V1,
    DOTLOTTIE_V2,
    DotLottieManifest,
    is_dotlottie_bytes,
)
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.limits import ERR_ANIMATION_NOT_FOUND, ERR_IMAGE_ASSET_LIMIT_EXCEEDED, LottieLimits
from rune_vector.lottie.lower.mod import (
    ImageResolver,
    parse_lottie_slice,
    parse_lottie_slice_inner,
    parse_lottie_slice_with_resolver,
)
from rune_vector.lottie.dotlottie.data_uri import decode_data_uri_image
from rune_vector.lottie.zip import (
    ZipEntries,
    normalize_archive_path,
    read_zip_archive,
    validate_relative_path,
)


def _u16(mut out: List[UInt8], v: Int):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))


def _u32(mut out: List[UInt8], v: Int):
    _u16(out, v & 0xFFFF)
    _u16(out, (v >> 16) & 0xFFFF)


def _zip_entry(
    name: String, payload: List[UInt8], method: Int, data: List[UInt8], crc_override: Int
) -> List[UInt8]:
    """One entry (`method` 0 stored or 8 deflate) whose payload inflates to `data`, with a local
    header and a central directory record. `crc_override` >= 0 replaces the CRC of `data`."""
    var nb = name.as_bytes()
    var name_bytes = List[UInt8]()
    for c in nb:
        name_bytes.append(c)
    var crc = Int(crc32(data))
    if crc_override >= 0:
        crc = crc_override
    var out = List[UInt8]()
    # Local file header.
    _u32(out, 0x0403_4B50)
    _u16(out, 20)
    _u16(out, 0)
    _u16(out, method)
    _u16(out, 0)
    _u16(out, 0)
    _u32(out, crc)
    _u32(out, len(payload))
    _u32(out, len(data))
    _u16(out, len(name_bytes))
    _u16(out, 0)
    for b in name_bytes:
        out.append(b)
    for b in payload:
        out.append(b)
    var cd_start = len(out)
    # Central directory record.
    _u32(out, 0x0201_4B50)
    _u16(out, 20)
    _u16(out, 20)
    _u16(out, 0)
    _u16(out, method)
    _u16(out, 0)
    _u16(out, 0)
    _u32(out, crc)
    _u32(out, len(payload))
    _u32(out, len(data))
    _u16(out, len(name_bytes))
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u32(out, 0)
    _u32(out, 0)
    for b in name_bytes:
        out.append(b)
    var cd_size = len(out) - cd_start
    # End of central directory.
    _u32(out, 0x0605_4B50)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 1)
    _u16(out, 1)
    _u32(out, cd_size)
    _u32(out, cd_start)
    _u16(out, 0)
    return out^


def _stored_zip(name: String, data: List[UInt8], crc_override: Int) -> List[UInt8]:
    return _zip_entry(name, data, 0, data, crc_override)


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _deflate_stored_block(data: List[UInt8]) -> List[UInt8]:
    """One final RFC 1951 stored block (BTYPE 00) holding `data` (length below 65536)."""
    var out = List[UInt8]()
    out.append(0x01)
    var n = len(data)
    out.append(UInt8(n & 0xFF))
    out.append(UInt8((n >> 8) & 0xFF))
    var nn = (~n) & 0xFFFF
    out.append(UInt8(nn & 0xFF))
    out.append(UInt8((nn >> 8) & 0xFF))
    for b in data:
        out.append(b)
    return out^


def test_deflated_entry_roundtrip() raises:
    var data = _bytes("{}")
    var zip = _zip_entry("a.json", _deflate_stored_block(data), 8, data, -1)
    var err = LottieError(0, "")
    var got = read_zip_archive(zip, DotLottieLimits.default(), err)
    assert_true(Bool(got))
    var entries = got.value().copy()
    assert_equal(entries.total_decompressed_bytes, 2)
    assert_equal(entries.files["a.json"][0], UInt8(0x7B))


def test_malformed_deflate_rejected() raises:
    # BTYPE 11 is reserved and invalid in RFC 1951.
    var payload = List[UInt8]()
    payload.append(0x07)
    var zip = _zip_entry("a.json", payload, 8, _bytes("{}"), -1)
    var err = LottieError(0, "")
    var got = read_zip_archive(zip, DotLottieLimits.default(), err)
    assert_false(Bool(got))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)


def test_stored_entry_roundtrip() raises:
    var zip = _stored_zip("a.json", _bytes("{}"), -1)
    var err = LottieError(0, "")
    var got = read_zip_archive(zip, DotLottieLimits.default(), err)
    assert_true(Bool(got))
    var entries = got.value().copy()
    assert_equal(len(entries.order), 1)
    assert_equal(entries.order[0], "a.json")
    assert_equal(entries.total_decompressed_bytes, 2)
    assert_equal(len(entries.files["a.json"]), 2)


def test_crc_mismatch_rejected() raises:
    var zip = _stored_zip("a.json", _bytes("{}"), 0x1234_5678)
    var err = LottieError(0, "")
    var got = read_zip_archive(zip, DotLottieLimits.default(), err)
    assert_false(Bool(got))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)


def test_traversal_entry_rejected() raises:
    var zip = _stored_zip("../evil.json", _bytes("{}"), -1)
    var err = LottieError(0, "")
    var got = read_zip_archive(zip, DotLottieLimits.default(), err)
    assert_false(Bool(got))
    assert_equal(err.kind, ERR_ARCHIVE_PATH_TRAVERSAL)


def test_normalize_path_rules() raises:
    var err = LottieError(0, "")
    var ok = normalize_archive_path("a/b.json", err)
    assert_true(Bool(ok))
    assert_false(ok.value().is_dir)
    var dir = normalize_archive_path("a/", err)
    assert_true(Bool(dir))
    assert_true(dir.value().is_dir)
    assert_false(Bool(normalize_archive_path("/abs", err)))
    assert_false(Bool(normalize_archive_path("a\\b", err)))
    assert_false(Bool(normalize_archive_path("a//b", err)))
    assert_false(Bool(normalize_archive_path("C:x", err)))


def test_validate_relative_path() raises:
    var err = LottieError(0, "")
    var p = validate_relative_path("./images/x.png", err)
    assert_true(Bool(p))
    assert_equal(p.value(), "images/x.png")
    assert_false(Bool(validate_relative_path("images/", err)))
    assert_false(Bool(validate_relative_path("   ", err)))


def test_manifest_v2_selection() raises:
    var json = _bytes(
        "{\"version\":\"2\",\"generator\":\" gen \",\"initial\":{\"animation\":\"b\"},"
        + "\"animations\":[{\"id\":\"a\",\"speed\":2,\"loop\":true,\"direction\":-1},"
        + "{\"id\":\"b\",\"speed\":0,\"themes\":[\" t1 \",\"\"]}]}"
    )
    var entries = ZipEntries(Dict[String, List[UInt8]](), List[String](), 0)
    var err = LottieError(0, "")
    var got = parse_manifest(json, entries, DotLottieLimits.default(), err)
    assert_true(Bool(got))
    var m = got.value().copy()
    assert_equal(m.version.code, DOTLOTTIE_V2)
    assert_equal(m.generator.value(), "gen")
    assert_equal(len(m.animations), 2)
    assert_equal(m.animations[0].speed.value(), 2.0)
    assert_true(m.animations[0].loop_animation.value())
    assert_equal(m.animations[0].direction.value(), -1)
    assert_false(Bool(m.animations[1].speed))
    assert_equal(m.animations[1].themes[0], "t1")
    assert_equal(len(m.animations[1].themes), 1)
    assert_equal(m.default_animation_id().value(), "b")


def test_manifest_v1_and_errors() raises:
    var entries = ZipEntries(Dict[String, List[UInt8]](), List[String](), 0)
    var err = LottieError(0, "")
    var got = parse_manifest(_bytes("{\"animations\":[{\"id\":\"a\"}]}"), entries, DotLottieLimits.default(), err)
    assert_true(Bool(got))
    assert_equal(got.value().version.code, DOTLOTTIE_V1)
    assert_false(Bool(parse_manifest(_bytes("{\"animations\":[]}"), entries, DotLottieLimits.default(), err)))
    assert_false(Bool(parse_manifest(_bytes("[1]"), entries, DotLottieLimits.default(), err)))
    assert_false(Bool(validate_animation_id("../x", err)))
    assert_equal(validate_animation_id(" ok ", err).value(), "ok")


@fieldwise_init
struct _Spec(Copyable, Movable):
    """One ZIP entry to serialize. Header fields are settable so tests can corrupt them."""

    var name: List[UInt8]
    var lfh_name: List[UInt8]
    var method: Int
    var flags: Int
    var version_made: Int
    var ext_attr: Int
    var raw: List[UInt8]
    var uncomp_size: Int
    var crc: Int


def _spec(name: List[UInt8], raw: List[UInt8], method: Int, uncomp: Int, crc: Int) -> _Spec:
    return _Spec(name.copy(), List[UInt8](), method, 0, 20, 0, raw.copy(), uncomp, crc)


def _stored(name: List[UInt8], data: List[UInt8]) -> _Spec:
    return _spec(name, data, 0, len(data), Int(crc32(data)))


def _build_zip(specs: List[_Spec]) -> List[UInt8]:
    """Serializes entries with local headers, a central directory and an end record."""
    var out = List[UInt8]()
    var offsets = List[Int]()
    for s in specs:
        offsets.append(len(out))
        var lname = s.lfh_name.copy() if len(s.lfh_name) > 0 else s.name.copy()
        _u32(out, 0x0403_4B50)
        _u16(out, 20)
        _u16(out, s.flags)
        _u16(out, s.method)
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, s.crc)
        _u32(out, len(s.raw))
        _u32(out, s.uncomp_size)
        _u16(out, len(lname))
        _u16(out, 0)
        for b in lname:
            out.append(b)
        for b in s.raw:
            out.append(b)
    var cd_offset = len(out)
    for i in range(len(specs)):
        var s = specs[i].copy()
        _u32(out, 0x0201_4B50)
        _u16(out, s.version_made)
        _u16(out, 20)
        _u16(out, s.flags)
        _u16(out, s.method)
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, s.crc)
        _u32(out, len(s.raw))
        _u32(out, s.uncomp_size)
        _u16(out, len(s.name))
        _u16(out, 0)
        _u16(out, 0)
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, s.ext_attr)
        _u32(out, offsets[i])
        for b in s.name:
            out.append(b)
    var cd_size = len(out) - cd_offset
    _u32(out, 0x0605_4B50)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, len(specs))
    _u16(out, len(specs))
    _u32(out, cd_size)
    _u32(out, cd_offset)
    _u16(out, 0)
    return out^


struct _BitWriter(Movable):
    """LSB-first bit sink for hand-built RFC 1951 streams."""

    var bytes_out: List[UInt8]
    var buf: Int
    var nbits: Int

    def __init__(out self):
        self.bytes_out = List[UInt8]()
        self.buf = 0
        self.nbits = 0

    def write_lsb(mut self, val: Int, bits: Int):
        self.buf = self.buf | (val << self.nbits)
        self.nbits += bits
        while self.nbits >= 8:
            self.bytes_out.append(UInt8(self.buf & 0xFF))
            self.buf = self.buf >> 8
            self.nbits -= 8

    def write_msb(mut self, code: Int, bits: Int):
        for i in range(bits - 1, -1, -1):
            self.write_lsb((code >> i) & 1, 1)

    def finish(mut self) -> List[UInt8]:
        if self.nbits > 0:
            self.bytes_out.append(UInt8(self.buf & 0xFF))
            self.nbits = 0
        return self.bytes_out.copy()


def _zero_bomb(repeats: Int) -> Tuple[List[UInt8], Int]:
    """Fixed-Huffman DEFLATE stream of one zero byte plus `repeats` length-258 back-references.
    Returns the stream and its inflated length."""
    var w = _BitWriter()
    w.write_lsb(1, 1)
    w.write_lsb(1, 2)
    w.write_msb(0x30, 8)
    for _ in range(repeats):
        w.write_msb(0xC5, 8)
        w.write_msb(0, 5)
    w.write_msb(0, 7)
    return (w.finish(), 1 + repeats * 258)


def _lfh_record(mut out: List[UInt8], name: List[UInt8], data: List[UInt8], crc: Int):
    _u32(out, 0x0403_4B50)
    _u16(out, 20)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u32(out, crc)
    _u32(out, len(data))
    _u32(out, len(data))
    _u16(out, len(name))
    _u16(out, 0)
    for b in name:
        out.append(b)
    for b in data:
        out.append(b)


def _cd_record(mut out: List[UInt8], name: List[UInt8], size: Int, crc: Int, lfh_off: Int):
    _u32(out, 0x0201_4B50)
    _u16(out, 20)
    _u16(out, 20)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u32(out, crc)
    _u32(out, size)
    _u32(out, size)
    _u16(out, len(name))
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 0)
    _u32(out, 0)
    _u32(out, lfh_off)
    for b in name:
        out.append(b)


def test_security_zip_bomb_ratio_size_and_entry_limits_rejected() raises:
    var manifest = _bytes("{\"version\":\"2\",\"animations\":[{\"id\":\"bomb\"}]}")
    var mani = _stored(_bytes("manifest.json"), manifest)
    # 1. High-ratio DEFLATE bomb: 25,801 zero bytes from about 165 bytes of stream.
    var bomb = _zero_bomb(100)
    var bomb_raw = bomb[0].copy()
    var bomb_uncomp = bomb[1]
    var zeros = List[UInt8](length=bomb_uncomp, fill=0)
    var bomb_crc = Int(crc32(zeros))
    var ratio_zip = _build_zip(
        [mani.copy(), _spec(_bytes("a/bomb.json"), bomb_raw, 8, bomb_uncomp, bomb_crc)]
    )
    var err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(ratio_zip, err)))
    assert_equal(err.kind, ERR_ARCHIVE_COMPRESSION_RATIO_EXCEEDED)

    # 2. Header lies about the uncompressed size (claims 100, inflates to 25,801).
    var lying_zip = _build_zip(
        [mani.copy(), _spec(_bytes("a/bomb.json"), bomb_raw, 8, 100, bomb_crc)]
    )
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(lying_zip, err)))
    assert_equal(err.kind, ERR_ARCHIVE_COMPRESSION_RATIO_EXCEEDED)

    # 3. Per-entry byte cap enforced mid-stream when the ratio check is disabled.
    var size_capped = DotLottieLimits.default()
    size_capped.max_entry_bytes = 2048
    size_capped.max_compression_ratio = 0
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open_with_limits(lying_zip, size_capped, err)))
    assert_equal(err.kind, ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED)

    # 4. Total decompressed bytes across entries.
    var multi_zip = _build_zip(
        [
            mani.copy(),
            _stored(_bytes("a/bomb.json"), _bytes("{\"v\":1}")),
            _stored(_bytes("i/a.bin"), List[UInt8](length=600, fill=1)),
            _stored(_bytes("i/b.bin"), List[UInt8](length=600, fill=2)),
        ]
    )
    var tight_total = DotLottieLimits.default()
    tight_total.max_total_decompressed_bytes = 1024
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open_with_limits(multi_zip, tight_total, err)))
    assert_equal(err.kind, ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED)

    # 5. Entry count is checked before unpacking.
    var tight_entries = DotLottieLimits.default()
    tight_entries.max_entries = 2
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open_with_limits(multi_zip, tight_entries, err)))
    assert_equal(err.kind, ERR_ARCHIVE_ENTRY_LIMIT_EXCEEDED)

    # 6. Archive byte size is checked up front.
    var tight_archive = DotLottieLimits.default()
    tight_archive.max_archive_bytes = 64
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open_with_limits(multi_zip, tight_archive, err)))
    assert_equal(err.kind, ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED)


def test_security_path_traversal_symlink_mismatch_and_corruption_rejected() raises:
    var manifest = _bytes("{\"version\":\"1\",\"animations\":[{\"id\":\"a\"}]}")
    var mani = _stored(_bytes("manifest.json"), manifest)
    var body = _bytes("{}")

    var bad = List[List[UInt8]]()
    bad.append(_bytes("../evil.json"))
    bad.append(_bytes("animations/../../etc/passwd"))
    bad.append(_bytes("/abs/path.json"))
    bad.append(_bytes("animations\\evil.json"))
    bad.append(_bytes("C:/Windows/win.ini"))
    bad.append(_bytes("animations/./a.json"))
    bad.append(_bytes("animations//a.json"))
    var nul = _bytes("animations/a")
    nul.append(0)
    nul.append(UInt8(ord(".")))
    for c in _bytes("json"):
        nul.append(c)
    bad.append(nul^)
    var bell = _bytes("animations/")
    bell.append(7)
    for c in _bytes("bell.json"):
        bell.append(c)
    bad.append(bell^)
    for name in bad:
        var zip = _build_zip([mani.copy(), _stored(name.copy(), body)])
        var err = LottieError(0, "")
        assert_false(Bool(DotLottieArchive.open(zip, err)))
        assert_equal(err.kind, ERR_ARCHIVE_PATH_TRAVERSAL)

    # Unix (3) and Darwin (19) symlink external attributes: S_IFLNK 0o120000 << 16, mode 0o777.
    for host_os in [3, 19]:
        var link = _stored(_bytes("animations/a.json"), _bytes("/etc/passwd"))
        link.version_made = (host_os << 8) | 20
        link.ext_attr = 41471 << 16
        var zip = _build_zip([mani.copy(), link^])
        var err = LottieError(0, "")
        assert_false(Bool(DotLottieArchive.open(zip, err)))
        assert_equal(err.kind, ERR_ARCHIVE_PATH_TRAVERSAL)

    # Local and central directory names disagree.
    var smuggled = _stored(_bytes("animations/a.json"), body)
    smuggled.lfh_name = _bytes("animations/b.json")
    var err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(_build_zip([mani.copy(), smuggled^]), err)))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)

    # Encrypted entry flag.
    var encrypted = _stored(_bytes("animations/a.json"), body)
    encrypted.flags = 1
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(_build_zip([mani.copy(), encrypted^]), err)))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)

    # CRC-32 corruption.
    var bad_crc = _stored(_bytes("animations/a.json"), body)
    bad_crc.crc = bad_crc.crc ^ 0xDEAD_BEEF
    err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(_build_zip([mani.copy(), bad_crc^]), err)))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)

    # Duplicate entry path.
    err = LottieError(0, "")
    var dup = _build_zip(
        [
            mani.copy(),
            _stored(_bytes("animations/a.json"), body),
            _stored(_bytes("animations/a.json"), _bytes("{\"v\":2}")),
        ]
    )
    assert_false(Bool(DotLottieArchive.open(dup, err)))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)

    # Missing manifest.json.
    err = LottieError(0, "")
    var no_manifest = _build_zip([_stored(_bytes("animations/a.json"), body)])
    assert_false(Bool(DotLottieArchive.open(no_manifest, err)))
    assert_equal(err.kind, ERR_INVALID_MANIFEST)


def test_security_overlapping_zip_entries_rejected() raises:
    # `a/outer.bin` stores a complete local record for `a/inner.json`, so both entries pass alone
    # but their byte ranges overlap in the archive.
    var manifest = _bytes("{\"version\":\"2\",\"animations\":[{\"id\":\"a\"}]}")
    var inner_name = _bytes("a/inner.json")
    var inner_data = _bytes("{\"v\":1}")
    var inner_crc = Int(crc32(inner_data))
    var inner_record = List[UInt8]()
    _lfh_record(inner_record, inner_name, inner_data, inner_crc)

    var out = List[UInt8]()
    var manifest_crc = Int(crc32(manifest))
    var manifest_off = len(out)
    _lfh_record(out, _bytes("manifest.json"), manifest, manifest_crc)
    var outer_name = _bytes("a/outer.bin")
    var outer_crc = Int(crc32(inner_record))
    var outer_off = len(out)
    _lfh_record(out, outer_name, inner_record, outer_crc)
    var inner_off = outer_off + 30 + len(outer_name)

    var cd_offset = len(out)
    _cd_record(out, _bytes("manifest.json"), len(manifest), manifest_crc, manifest_off)
    _cd_record(out, outer_name, len(inner_record), outer_crc, outer_off)
    _cd_record(out, inner_name, len(inner_data), inner_crc, inner_off)
    var cd_size = len(out) - cd_offset
    _u32(out, 0x0605_4B50)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, 3)
    _u16(out, 3)
    _u32(out, cd_size)
    _u32(out, cd_offset)
    _u16(out, 0)

    var err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(out, err)))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)


def _string_from_bytes(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(b))


def _b64(data: List[UInt8]) -> String:
    """Standard base64 with padding (test-only encoder for data: URIs)."""
    var tb = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".as_bytes()
    var out = List[UInt8]()
    var n = len(data)
    var i = 0
    while i < n:
        var b1 = Int(data[i + 1]) if i + 1 < n else 0
        var b2 = Int(data[i + 2]) if i + 2 < n else 0
        var v = (Int(data[i]) << 16) | (b1 << 8) | b2
        out.append(tb[(v >> 18) & 63])
        out.append(tb[(v >> 12) & 63])
        if i + 1 < n:
            out.append(tb[(v >> 6) & 63])
        else:
            out.append(UInt8(ord("=")))
        if i + 2 < n:
            out.append(tb[v & 63])
        else:
            out.append(UInt8(ord("=")))
        i += 3
    return _string_from_bytes(out)


def _tiny_png() -> List[UInt8]:
    """Minimal valid 1x1 red PNG (67 bytes)."""
    var raw: List[Int] = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
        0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
        0x44, 0xAE, 0x42, 0x60, 0x82,
    ]
    var out = List[UInt8]()
    for v in raw:
        out.append(UInt8(v))
    return out^


def _same_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _anim_a() -> String:
    return String(
        '{"v":"5.12.2","nm":"Anim A","fr":60,"ip":0,"op":60,"w":100,"h":100,"layers":['
        '{"ind":1,"ty":4,"ip":0,"op":60,"ks":{"p":{"a":1,"k":[{"t":0,"s":[10,50]},{"t":60,"s":[90,50]}]},'
        '"a":{"a":0,"k":[0,0]},"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}},'
        '"shapes":[{"ty":"rc","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[20,20]},"r":{"a":0,"k":0}},'
        '{"ty":"fl","c":{"a":0,"k":[1,0,0,1]},"o":{"a":0,"k":100}}]}]}'
    )


def _anim_b() -> String:
    return String(
        '{"v":"5.12.2","nm":"Anim B","fr":30,"ip":0,"op":30,"w":200,"h":120,"layers":['
        '{"ind":1,"ty":4,"ip":0,"op":30,"ks":{"p":{"a":0,"k":[100,60]},"a":{"a":0,"k":[0,0]},'
        '"s":{"a":0,"k":[100,100]},"r":{"a":0,"k":0},"o":{"a":0,"k":100}},'
        '"shapes":[{"ty":"el","p":{"a":0,"k":[0,0]},"s":{"a":0,"k":[40,40]}},'
        '{"ty":"fl","c":{"a":0,"k":[0,0,1,1]},"o":{"a":0,"k":100}}]}]}'
    )


def _archive(names: List[String], methods: List[Int], datas: List[List[UInt8]]) -> List[UInt8]:
    """Multi-entry ZIP. Method 0 stores `datas[i]`; method 8 wraps it in one final stored DEFLATE block."""
    var out = List[UInt8]()
    var offsets = List[Int]()
    var crcs = List[Int]()
    var psizes = List[Int]()
    for i in range(len(names)):
        var payload = _deflate_stored_block(datas[i]) if methods[i] == 8 else datas[i].copy()
        crcs.append(Int(crc32(datas[i])))
        psizes.append(len(payload))
        offsets.append(len(out))
        var nb = names[i].as_bytes()
        _u32(out, 0x0403_4B50)
        _u16(out, 20)
        _u16(out, 0)
        _u16(out, methods[i])
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, crcs[i])
        _u32(out, psizes[i])
        _u32(out, len(datas[i]))
        _u16(out, len(nb))
        _u16(out, 0)
        for c in nb:
            out.append(c)
        for b in payload:
            out.append(b)
    var cd_start = len(out)
    for i in range(len(names)):
        var nb = names[i].as_bytes()
        _u32(out, 0x0201_4B50)
        _u16(out, 20)
        _u16(out, 20)
        _u16(out, 0)
        _u16(out, methods[i])
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, crcs[i])
        _u32(out, psizes[i])
        _u32(out, len(datas[i]))
        _u16(out, len(nb))
        _u16(out, 0)
        _u16(out, 0)
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, 0)
        _u32(out, offsets[i])
        for c in nb:
            out.append(c)
    var cd_size = len(out) - cd_start
    _u32(out, 0x0605_4B50)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, len(names))
    _u16(out, len(names))
    _u32(out, cd_size)
    _u32(out, cd_start)
    _u16(out, 0)
    return out^


def _must(o: Optional[LottieAnimation], what: String) raises -> LottieAnimation:
    assert_true(o.__bool__(), what)
    return o.value().copy()


def _load_id(zip: List[UInt8], id: String, mut err: LottieError) -> Optional[LottieAnimation]:
    """Stands in for upstream `from_dotlottie_id` / `load_animation`: archive entry, then lowering."""
    var arc_o = DotLottieArchive.open(zip, err)
    if not arc_o:
        return None
    var arc = arc_o.value().copy()
    var json_o = arc.animation_json(id, err)
    if not json_o:
        return None
    return parse_lottie_slice(json_o.value().copy(), LottieLimits.default(), err)


def test_dotlottie_v1_and_json_produce_identical_frames_and_support_deflate() raises:
    var err = LottieError.invalid_document("unset")
    var ja = _bytes(_anim_a())
    var manifest = _bytes('{"version":"1.0","generator":"test","animations":[{"id":"hero","speed":1.0,"loop":true}]}')
    var zip = _archive(["manifest.json", "animations/hero.json"], [0, 8], [manifest.copy(), ja.copy()])
    assert_true(is_dotlottie_bytes(zip))
    assert_false(is_dotlottie_bytes(ja))

    var from_json = _must(parse_lottie_slice(ja.copy(), LottieLimits.default(), err), "json parses")
    var from_zip = _must(_load_id(zip, "hero", err), "dotlottie v1 parses")
    assert_equal(from_json.name.value(), from_zip.name.value())
    assert_equal(from_json.frame_rate, from_zip.frame_rate)
    var times: List[Float64] = [0.0, 0.25, 0.5, 1.0]
    for t in times:
        assert_true(from_json.sample_shape(t) == from_zip.sample_shape(t), "frames must match at t")

    # UTF-8 BOM prefixed JSON also parses cleanly.
    var bom = List[UInt8]()
    bom.append(UInt8(0xEF))
    bom.append(UInt8(0xBB))
    bom.append(UInt8(0xBF))
    for b in ja:
        bom.append(b)
    var from_bom = _must(parse_lottie_slice(bom, LottieLimits.default(), err), "utf-8 bom json")
    assert_true(from_bom.sample_shape(0.5) == from_json.sample_shape(0.5))


def test_dotlottie_v2_manifest_selection_initial_and_multi_animation() raises:
    var err = LottieError.invalid_document("unset")
    var manifest = _bytes(
        '{"version":"2","generator":"rune-test","initial":{"animation":"second","stateMachine":"sm1"},'
        '"animations":[{"id":"first","name":"First Anim","themes":["light"]},'
        '{"id":"second","name":"Second Anim","initialTheme":"dark"}],'
        '"themes":[{"id":"light"},{"id":"dark"}],"stateMachines":[{"id":"sm1"}]}'
    )
    var zip = _archive(
        ["manifest.json", "a/first.json", "a/second.json"],
        [8, 8, 8],
        [manifest.copy(), _bytes(_anim_a()), _bytes(_anim_b())],
    )
    var archive_o = DotLottieArchive.open(zip, err)
    assert_true(archive_o.__bool__(), "open v2 archive")
    var archive = archive_o.value().copy()
    assert_equal(archive.manifest.version.code, DOTLOTTIE_V2)
    var ids = archive.animation_ids()
    assert_equal(len(ids), 2)
    assert_equal(ids[0], "first")
    assert_equal(ids[1], "second")
    assert_equal(archive.default_animation_id().value(), "second")
    assert_equal(len(archive.manifest.themes), 2)
    assert_equal(archive.manifest.themes[0], "light")
    assert_equal(archive.manifest.themes[1], "dark")
    assert_equal(len(archive.manifest.state_machines), 1)
    assert_equal(archive.manifest.state_machines[0], "sm1")

    # Default uses v2 `initial.animation` ("second").
    var default_anim = _must(_load_id(zip, archive.default_animation_id().value(), err), "default anim")
    assert_equal(default_anim.name.value(), "Anim B")
    assert_equal(default_anim.size()[0], 200.0)
    assert_equal(default_anim.size()[1], 120.0)

    # Explicit id loads "first".
    var first_anim = _must(_load_id(zip, "first", err), "first anim")
    assert_equal(first_anim.name.value(), "Anim A")
    assert_equal(first_anim.size()[0], 100.0)
    assert_equal(first_anim.size()[1], 100.0)

    # Missing id and traversal in the requested id are rejected.
    var e1 = LottieError.invalid_document("unset")
    assert_false(archive.animation_json("does-not-exist", e1).__bool__())
    assert_equal(e1.kind, ERR_ANIMATION_NOT_FOUND)
    var e2 = LottieError.invalid_document("unset")
    assert_false(archive.animation_json("../secret", e2).__bool__())
    assert_equal(e2.kind, ERR_ARCHIVE_PATH_TRAVERSAL)


def test_embedded_archive_inline_data_uri_and_external_image_assets_resolve() raises:
    var err = LottieError.invalid_document("unset")
    var tiny = _tiny_png()
    var json_with_assets = String(
        '{"v":"5.12.2","nm":"Images","fr":60,"ip":0,"op":30,"w":64,"h":64,"assets":['
        '{"id":"inline_0","w":1,"h":1,"u":"","p":"data:image/png;base64,'
        + _b64(tiny)
        + '","e":1},'
        '{"id":"packed_1","w":1,"h":1,"u":"i/","p":"badge.png","e":0},'
        '{"id":"ext_2","w":1,"h":1,"u":"remote/","p":"avatar.png","e":0}],"layers":[]}'
    )
    var manifest = _bytes('{"version":"2","animations":[{"id":"img"}]}')
    var zip = _archive(
        ["manifest.json", "a/img.json", "i/badge.png"],
        [0, 8, 0],
        [manifest.copy(), _bytes(json_with_assets), tiny.copy()],
    )

    var archive_o = DotLottieArchive.open(zip, err)
    assert_true(archive_o.__bool__(), "open archive")
    var archive = archive_o.value().copy()
    var paths = archive.image_paths()
    assert_equal(len(paths), 1)
    assert_equal(paths[0], "i/badge.png")
    var badge_o = archive.image_bytes("badge.png", err)
    assert_true(badge_o.__bool__(), "badge lookup")
    assert_true(_same_bytes(badge_o.value().copy(), tiny))

    # Packed and external assets are resolved from a path table (upstream: a closure).
    var resolver = ImageResolver.none()
    resolver.by_path["badge.png"] = tiny.copy()
    resolver.by_path["avatar.png"] = tiny.copy()
    var anim = _must(
        parse_lottie_slice_with_resolver(_bytes(json_with_assets), LottieLimits.default(), resolver, err),
        "load with resolver",
    )
    assert_equal(len(anim.image_assets), 3)
    var inline = anim.image_asset("inline_0").value().copy()
    assert_true(inline.embedded)
    assert_equal(inline.mime.value(), "image/png")
    assert_true(_same_bytes(inline.bytes.value().copy(), tiny))
    var packed = anim.image_asset("packed_1").value().copy()
    assert_true(_same_bytes(packed.bytes.value().copy(), tiny))
    var ext = anim.image_asset("ext_2").value().copy()
    assert_true(_same_bytes(ext.bytes.value().copy(), tiny))
    assert_true(anim.estimated_bytes >= 3 * len(tiny))

    # Oversized inline base64 image rejected by max_image_bytes.
    var d = DotLottieLimits.default()
    d.max_image_bytes = 16
    var e2 = LottieError.invalid_document("unset")
    var tiny_o = parse_lottie_slice_inner(
        _bytes(json_with_assets),
        LottieLimits.default(),
        d.max_image_assets,
        d.max_image_bytes,
        d.max_total_decompressed_bytes,
        ImageResolver.none(),
        e2,
    )
    assert_false(tiny_o.__bool__())
    assert_equal(e2.kind, ERR_IMAGE_ASSET_LIMIT_EXCEEDED)


def test_multibyte_utf8_asset_path_does_not_panic() raises:
    # Multi-byte UTF-8 asset string "ééé" must never panic when checking for a `data:` prefix.
    var err = LottieError.invalid_document("unset")
    var none1 = decode_data_uri_image("ééé", 1024, err)
    assert_false(none1.__bool__())
    var none2 = decode_data_uri_image("  ééé,payload", 1024, err)
    assert_false(none2.__bool__())

    var tiny = _tiny_png()
    var json = String(
        '{"v":"5.12.2","nm":"Utf8 Assets","fr":60,"ip":0,"op":10,"w":32,"h":32,"assets":['
        '{"id":"utf8_0","w":1,"h":1,"u":"","p":"ééé","e":0},'
        '{"id":"utf8_1","w":1,"h":1,"u":"","p":"ééé,abc","e":1},'
        '{"id":"upper_data","w":1,"h":1,"u":"","p":"DATA:image/png;base64,'
        + _b64(tiny)
        + '","e":1}],"layers":[]}'
    )
    var anim = _must(parse_lottie_slice(_bytes(json), LottieLimits.default(), err), "parse utf-8 asset paths")
    assert_equal(len(anim.image_assets), 3)

    var utf8_0 = anim.image_asset("utf8_0").value().copy()
    assert_false(utf8_0.embedded)
    assert_false(utf8_0.bytes.__bool__())
    assert_equal(utf8_0.path, "ééé")

    var utf8_1 = anim.image_asset("utf8_1").value().copy()
    assert_true(utf8_1.embedded)
    assert_false(utf8_1.bytes.__bool__())

    var upper = anim.image_asset("upper_data").value().copy()
    assert_true(upper.embedded)
    assert_equal(upper.mime.value(), "image/png")
    assert_true(_same_bytes(upper.bytes.value().copy(), tiny))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
