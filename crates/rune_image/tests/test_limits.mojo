# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/limits_tests.rs (pure tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports `image_limits_clamps_above_global_caps_and_computes_avif_limit` and
`image_limits_source_limits_opt_in_commutativity_and_cache_keys`. The two ImageCache tests and
the first-frame / encoded-bytes tests need the runtime cache and are not ported here.
Run with `pixi run mojo run --Werror -I crates -I port` on this file."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_image.limits import with_max_encoded_bytes, for_web_scaled_preflight, for_probe

from rune_image.lib import MAX_ALLOC, MAX_PIXELS, MAX_SIDE
from rune_image.limits import (
    ImageLimits,
    avif_frame_size_limit,
    for_source_decode,
    fits,
    is_default,
    limits_new,
    max_source_alloc,
    max_source_pixels,
    max_source_side,
    source_fits_alloc,
    source_fits_dimensions,
    with_first_frame_only,
    with_gpu_only,
    with_max_alloc,
    with_max_pixels,
    with_max_side,
    with_max_source_alloc,
    with_max_source_pixels,
    with_max_source_side,
    with_mips,
    with_stream_animations_over,
)


def test_image_limits_clamps_above_global_caps_and_computes_avif_limit() raises:
    var d = limits_new()
    assert_equal(d.max_side, MAX_SIDE)
    assert_equal(d.max_pixels, MAX_PIXELS)
    assert_equal(d.max_alloc, MAX_ALLOC)
    assert_equal(d.max_encoded_bytes, MAX_ALLOC)
    assert_false(d.has_stream_animations_over)
    assert_false(d.first_frame_only)
    assert_true(d.mips)
    assert_false(d.gpu_only)
    assert_true(is_default(d))

    var first_only = with_first_frame_only(limits_new(), True)
    assert_true(first_only.first_frame_only)
    assert_false(is_default(first_only))
    assert_true(for_source_decode(first_only).first_frame_only)
    assert_true(is_default(with_first_frame_only(first_only, False)))

    var no_mips = with_mips(limits_new(), False)
    assert_false(no_mips.mips)
    assert_false(is_default(no_mips))
    assert_true(is_default(with_mips(no_mips, True)))

    var gpu_only = with_gpu_only(limits_new(), True)
    assert_true(gpu_only.gpu_only)
    assert_true(is_default(with_gpu_only(gpu_only, False)))

    var stream_zero = with_stream_animations_over(limits_new(), 0)
    assert_true(stream_zero.has_stream_animations_over)
    assert_equal(stream_zero.stream_animations_over_v, 0)
    assert_false(is_default(stream_zero))
    var stream_max = with_stream_animations_over(limits_new(), 9223372036854775807)
    assert_equal(stream_max.stream_animations_over_v, MAX_ALLOC)
    assert_equal(avif_frame_size_limit(d).value(), MAX_SIDE * MAX_SIDE)

    # Values above global caps clamp down.
    var clamped = with_max_encoded_bytes_clamp(limits_new())
    assert_equal(clamped.max_side, MAX_SIDE)
    assert_equal(clamped.max_pixels, MAX_PIXELS)
    assert_equal(clamped.max_alloc, MAX_ALLOC)
    assert_equal(clamped.max_encoded_bytes, MAX_ALLOC)
    assert_true(is_default(clamped))

    # Effective pixel budget is the minimum of max_pixels, max_side^2, and max_alloc / 4.
    assert_equal(avif_frame_size_limit(with_max_side(limits_new(), 100)).value(), 10000)
    assert_equal(avif_frame_size_limit(with_max_pixels(limits_new(), 500)).value(), 500)
    assert_equal(avif_frame_size_limit(with_max_alloc(limits_new(), 1000)).value(), 250)

    # Zero effective budget returns None.
    assert_false(avif_frame_size_limit(with_max_side(limits_new(), 0)))
    assert_false(avif_frame_size_limit(with_max_pixels(limits_new(), 0)))
    assert_false(avif_frame_size_limit(with_max_alloc(limits_new(), 3)))
    assert_equal(avif_frame_size_limit(with_max_alloc(limits_new(), 4)).value(), 1)


def with_max_encoded_bytes_clamp(l: ImageLimits) -> ImageLimits:
    from rune_image.limits import with_max_encoded_bytes

    var a = with_max_side(l, 4294967295)
    a = with_max_pixels(a, 9223372036854775807)
    a = with_max_alloc(a, 9223372036854775807)
    return with_max_encoded_bytes(a, 9223372036854775807)


def test_image_limits_source_limits_opt_in_commutativity_and_cache_keys() raises:
    var d = limits_new()
    assert_equal(max_source_side(d), MAX_SIDE)
    assert_equal(max_source_pixels(d), MAX_PIXELS)
    assert_equal(max_source_alloc(d), MAX_ALLOC)
    assert_true(is_default(d))

    # Tightening output limits lowers inherited source limits when unset.
    var tight = with_max_alloc(with_max_pixels(with_max_side(limits_new(), 1024), 500000), 1000000)
    assert_equal(max_source_side(tight), 1024)
    assert_equal(max_source_pixels(tight), 500000)
    assert_equal(max_source_alloc(tight), 1000000)
    assert_false(is_default(tight))

    # Opt-in source limits commute with output setters.
    var a = with_max_source_side(with_max_side(limits_new(), 1024), 16384)
    var b = with_max_side(with_max_source_side(limits_new(), 16384), 1024)
    assert_equal(a.max_side, b.max_side)
    assert_equal(max_source_side(a), max_source_side(b))
    assert_equal(a.max_side, 1024)
    assert_equal(max_source_side(a), 16384)
    assert_false(is_default(a))

    # Source limits set to Rune's defaults still count as default.
    var same = with_max_source_alloc(with_max_source_pixels(with_max_source_side(limits_new(), MAX_SIDE), MAX_PIXELS), MAX_ALLOC)
    assert_true(is_default(same))

    # source_fits_dimensions vs source_fits_alloc.
    var huge = with_max_source_pixels(with_max_source_side(limits_new(), 20000), 200000000)
    assert_true(source_fits_dimensions(huge, 16000, 10000))
    assert_false(source_fits_alloc(huge, 16000, 10000, 4))
    assert_true(source_fits_alloc(with_max_source_alloc(huge, 700 * 1024 * 1024), 16000, 10000, 4))

    # avif_frame_size_limit saturates at u32::MAX.
    var huge_src = for_source_decode(with_max_source_alloc(with_max_source_pixels(with_max_source_side(limits_new(), 100000), 10000000000), 9223372036854775807))
    assert_equal(avif_frame_size_limit(huge_src).value(), 4294967295)


def test_image_limits_max_encoded_bytes_default_clamp() raises:
    """`image_limits_max_encoded_bytes_default_clamp_and_hash_eq` without the blake3 key-hash lines
    (blake3 `hash_limits` is not ported; equality and the clamp are checked)."""
    var d = limits_new()
    assert_equal(d.max_encoded_bytes, MAX_ALLOC)
    assert_true(is_default(d))

    var capped = with_max_encoded_bytes(limits_new(), 128)
    assert_equal(capped.max_encoded_bytes, 128)
    assert_false(is_default(capped))
    assert_equal(for_source_decode(capped).max_encoded_bytes, 128)
    assert_equal(for_probe(capped).max_encoded_bytes, 128)
    assert_equal(for_web_scaled_preflight(capped).max_encoded_bytes, 128)
    assert_false(capped.max_encoded_bytes == d.max_encoded_bytes)

    var same_capped = with_max_encoded_bytes(limits_new(), 128)
    assert_true(capped.max_encoded_bytes == same_capped.max_encoded_bytes)

    var zero = with_max_encoded_bytes(limits_new(), 0)
    assert_equal(zero.max_encoded_bytes, 0)
    assert_false(is_default(zero))

    # Values at or above MAX_ALLOC clamp to MAX_ALLOC and match default.
    var at_max = with_max_encoded_bytes(capped, MAX_ALLOC)
    var over_max = with_max_encoded_bytes(limits_new(), MAX_ALLOC + 1)
    assert_equal(at_max.max_encoded_bytes, MAX_ALLOC)
    assert_equal(over_max.max_encoded_bytes, MAX_ALLOC)
    assert_true(is_default(at_max))
    assert_true(is_default(over_max))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
