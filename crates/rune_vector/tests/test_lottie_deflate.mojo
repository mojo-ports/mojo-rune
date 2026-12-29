# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/deflate_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inflate part of `security_empty_deflate_block_flood_and_total_image_bytes_rejected` (steps 1 to 3b).

Step 4 (empty-block flood inside a `.lottie` ZIP, through `DotLottieArchive.open`) is ported below.
Step 5 (cumulative resolved image bytes) is `test_security_total_image_bytes_rejected`, run through
`parse_lottie_slice_inner` with an explicit image budget and a path-keyed `ImageResolver` (Mojo 1.3 has no closures).
All 5 steps are ported.

Run from the repo root: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_lottie_deflate.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_vector.lottie.deflate import DeflateError, MIN_RATIO_CHECK_BYTES, crc32, inflate_raw_stream
from rune_vector.lottie.dotlottie.archive import DotLottieArchive
from rune_vector.lottie.dotlottie.mod import DotLottieLimits
from rune_vector.lottie.limits import ERR_IMAGE_ASSET_LIMIT_EXCEEDED, ERR_INVALID_ARCHIVE, LottieError, LottieLimits
from rune_vector.lottie.lower.mod import ImageResolver, parse_lottie_slice_inner


def _pack_empty_fixed_blocks(count: Int) -> List[UInt8]:
    """Packs `count` empty fixed-Huffman blocks (10 bits each: bfinal=0, btype=01, EOB) and one
    final empty fixed block (bfinal=1)."""
    var out = List[UInt8]()
    var bitbuf: UInt64 = 0
    var nbits: Int = 0

    for i in range(count + 1):
        var val: UInt64 = 0b010 if i < count else 0b011
        bitbuf = bitbuf | (val << UInt64(nbits))
        nbits += 10
        while nbits >= 8:
            out.append(UInt8(bitbuf & 0xFF))
            bitbuf = bitbuf >> 8
            nbits -= 8
    if nbits > 0:
        out.append(UInt8(bitbuf & 0xFF))
    return out^


def _pack_interleaved(empties: Int) -> List[UInt8]:
    var s = List[UInt8]()
    for _ in range(empties):
        s.extend([UInt8(0x00), UInt8(0x00), UInt8(0x00), UInt8(0xFF), UInt8(0xFF)])
        s.extend([UInt8(0x00), UInt8(0x01), UInt8(0x00), UInt8(0xFE), UInt8(0xFF), UInt8(ord("x"))])
    s.extend([UInt8(0x01), UInt8(0x01), UInt8(0x00), UInt8(0xFE), UInt8(0xFF), UInt8(ord("y"))])
    return s^


def test_single_empty_fixed_block_is_ok() raises:
    var src = _pack_empty_fixed_blocks(0)
    var out = List[UInt8]()
    var res = inflate_raw_stream(src, 0, out, 1024)
    assert_true(res.ok)
    assert_equal(len(out), 0)


def test_fixed_block_flood_is_malformed() raises:
    var src = _pack_empty_fixed_blocks(256)
    var out = List[UInt8]()
    var res = inflate_raw_stream(src, 0, out, 1024)
    assert_false(res.ok)
    assert_true(res.error.malformed)


def test_stored_block_flood_is_malformed() raises:
    var src = List[UInt8]()
    for _ in range(256):
        src.extend([UInt8(0x00), UInt8(0x00), UInt8(0x00), UInt8(0xFF), UInt8(0xFF)])
    src.extend([UInt8(0x01), UInt8(0x00), UInt8(0x00), UInt8(0xFF), UInt8(0xFF)])
    var out = List[UInt8]()
    var res = inflate_raw_stream(src, 0, out, 1024)
    assert_false(res.ok)
    assert_true(res.error.malformed)


def test_interleaved_empty_stored_blocks_cap_at_64() raises:
    var out = List[UInt8]()
    var ok_res = inflate_raw_stream(_pack_interleaved(64), 0, out, 1024)
    assert_true(ok_res.ok)
    assert_equal(len(out), 65)

    var out2 = List[UInt8]()
    var bad = inflate_raw_stream(_pack_interleaved(65), 0, out2, 1024)
    assert_false(bad.ok)
    assert_true(bad.error.malformed)


def test_min_ratio_check_bytes_constant() raises:
    assert_equal(MIN_RATIO_CHECK_BYTES, 1024)


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def _u16(mut out: List[UInt8], v: Int):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))


def _u32(mut out: List[UInt8], v: Int):
    _u16(out, v & 0xFFFF)
    _u16(out, (v >> 16) & 0xFFFF)


def _build_zip(
    names: List[String],
    methods: List[Int],
    payloads: List[List[UInt8]],
    crcs: List[Int],
    uncomps: List[Int],
) -> List[UInt8]:
    """Local headers, central directory and end record for parallel entry lists."""
    var out = List[UInt8]()
    var offsets = List[Int]()
    for i in range(len(names)):
        offsets.append(len(out))
        _u32(out, 0x0403_4B50)
        _u16(out, 20)
        _u16(out, 0)
        _u16(out, methods[i])
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, crcs[i])
        _u32(out, len(payloads[i]))
        _u32(out, uncomps[i])
        _u16(out, len(names[i].as_bytes()))
        _u16(out, 0)
        for c in names[i].as_bytes():
            out.append(c)
        for b in payloads[i]:
            out.append(b)
    var cd_offset = len(out)
    for i in range(len(names)):
        _u32(out, 0x0201_4B50)
        _u16(out, 20)
        _u16(out, 20)
        _u16(out, 0)
        _u16(out, methods[i])
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, crcs[i])
        _u32(out, len(payloads[i]))
        _u32(out, uncomps[i])
        _u16(out, len(names[i].as_bytes()))
        _u16(out, 0)
        _u16(out, 0)
        _u16(out, 0)
        _u16(out, 0)
        _u32(out, 0)
        _u32(out, offsets[i])
        for c in names[i].as_bytes():
            out.append(c)
    var cd_size = len(out) - cd_offset
    _u32(out, 0x0605_4B50)
    _u16(out, 0)
    _u16(out, 0)
    _u16(out, len(names))
    _u16(out, len(names))
    _u32(out, cd_size)
    _u32(out, cd_offset)
    _u16(out, 0)
    return out^


def test_security_empty_flood_in_archive_entry_rejected() raises:
    """Upstream deflate_tests step 4: an empty fixed-block flood as a DEFLATE entry (declared size 0,
    CRC 0) inside a `.lottie` archive is rejected by `DotLottieArchive.open`."""
    var manifest = _bytes("{\"version\":\"2\",\"animations\":[{\"id\":\"a\"}]}")
    var anim = _bytes("{}")
    var flood = _pack_empty_fixed_blocks(256)
    var zip = _build_zip(
        ["manifest.json", "a/a.json", "i/bomb.bin"],
        [0, 0, 8],
        [manifest.copy(), anim.copy(), flood^],
        [
            Int(crc32(manifest)),
            Int(crc32(anim)),
            0,
        ],
        [len(manifest), len(anim), 0],
    )
    var err = LottieError(0, "")
    assert_false(Bool(DotLottieArchive.open(zip, err)))
    assert_equal(err.kind, ERR_INVALID_ARCHIVE)


def test_security_total_image_bytes_rejected() raises:
    """Upstream deflate_tests step 5: three 100-byte images under max_image_bytes 200 and a total cap of 250."""
    var text = String(
        '{"w":64,"h":64,"fr":30,"ip":0,"op":10,"assets":['
        '{"id":"a","u":"i/","p":"a.png","e":0},'
        '{"id":"b","u":"i/","p":"b.png","e":0},'
        '{"id":"c","u":"i/","p":"c.png","e":0}],"layers":[]}'
    )
    var json_bytes = List[UInt8]()
    for c in text.as_bytes():
        json_bytes.append(c)
    var blob = List[UInt8]()
    for _ in range(100):
        blob.append(UInt8(0))
    var resolver = ImageResolver.none()
    resolver.by_path["a.png"] = blob.copy()
    resolver.by_path["b.png"] = blob.copy()
    resolver.by_path["c.png"] = blob.copy()
    var d = DotLottieLimits.default()
    d.max_image_bytes = 200
    d.max_total_decompressed_bytes = 250
    var err = LottieError.invalid_document("unset")
    var parts = parse_lottie_slice_inner(
        json_bytes,
        LottieLimits.default(),
        d.max_image_assets,
        d.max_image_bytes,
        d.max_total_decompressed_bytes,
        resolver,
        err,
    )
    assert_false(parts.__bool__())
    assert_equal(err.kind, ERR_IMAGE_ASSET_LIMIT_EXCEEDED)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
