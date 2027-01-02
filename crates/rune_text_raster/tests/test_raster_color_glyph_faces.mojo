# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/color_glyph/faces_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_port_rt.`fn` import fn0
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_raster.raster.color_glyph.faces import Faces, MAX_FACES
from rune_text_raster.raster.color_glyph.mod import unpremultiply_rgba


def _open_10() -> Optional[Int]:
    return Optional[Int](10)


def _open_20() -> Optional[Int]:
    return Optional[Int](20)


def _open_none() -> Optional[Int]:
    return None


def test_a_face_is_opened_once() raises:
    var faces = Faces[Int]()
    var first = fn0(_open_10)
    var second = fn0(_open_20)
    assert_equal(faces.get((UInt64(7), UInt32(0)), first).value(), 10)
    assert_equal(faces.get((UInt64(7), UInt32(0)), second).value(), 10)
    assert_equal(faces.len(), 1)


def test_a_blob_and_an_index_are_one_face() raises:
    var faces = Faces[Int]()
    assert_equal(faces.get((UInt64(7), UInt32(0)), fn0(_open_10)).value(), 10)
    assert_equal(faces.get((UInt64(7), UInt32(1)), fn0(_open_20)).value(), 20)
    assert_equal(faces.get((UInt64(8), UInt32(0)), fn0(_open_20)).value(), 20)
    assert_equal(faces.len(), 3)


def test_no_more_than_the_bound_is_kept() raises:
    var faces = Faces[Int]()
    for blob in range(3 * MAX_FACES):
        _ = faces.get((UInt64(blob), UInt32(0)), fn0(_open_10))
        assert_true(faces.len() <= MAX_FACES)
    assert_equal(faces.len(), MAX_FACES)


def test_the_face_used_longest_ago_leaves_first() raises:
    var faces = Faces[Int]()
    for blob in range(MAX_FACES):
        _ = faces.get((UInt64(blob), UInt32(0)), fn0(_open_10))
    assert_equal(faces.get((UInt64(0), UInt32(0)), fn0(_open_20)).value(), 10)
    _ = faces.get((UInt64(100), UInt32(0)), fn0(_open_20))
    assert_equal(faces.get((UInt64(0), UInt32(0)), fn0(_open_20)).value(), 10)
    assert_equal(faces.get((UInt64(1), UInt32(0)), fn0(_open_20)).value(), 20)
    assert_equal(faces.len(), MAX_FACES)


def test_a_face_that_fails_to_open_is_cached() raises:
    var faces = Faces[Int]()
    assert_true(not faces.get((UInt64(7), UInt32(0)), fn0(_open_none)))
    assert_true(not faces.get((UInt64(7), UInt32(0)), fn0(_open_20)))
    assert_equal(faces.len(), 1)


def test_unpremultiply_converts_partial_alpha_and_leaves_edges_alone() raises:
    var pixels: List[UInt8] = [
        0,
        0,
        0,
        0,
        120,
        60,
        30,
        255,
        64,
        32,
        16,
        128,
        200,
        100,
        50,
        100,
    ]
    unpremultiply_rgba(pixels)
    assert_equal(
        pixels,
        [0, 0, 0, 0, 120, 60, 30, 255, 128, 64, 32, 128, 255, 255, 128, 100],
    )


def test_clear_releases_cached_faces() raises:
    var faces = Faces[Int]()
    _ = faces.get((UInt64(7), UInt32(0)), fn0(_open_10))
    assert_true(faces.heap_bytes() > 0)
    faces.clear()
    assert_equal(faces.len(), 0)
    assert_equal(faces.heap_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
