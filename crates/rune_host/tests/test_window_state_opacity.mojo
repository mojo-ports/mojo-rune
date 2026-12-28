# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/window/opacity.rs
# Upstream opacity_tests.rs covers the live binding too; this covers the pure set/step/land core.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.spring import Spring
from rune_host.window.state.opacity import (
    OpacityRequest,
    WindowOpacity,
    clamp_opacity,
    decode_opacity_xor,
    encode_opacity_xor,
    opacity_to_alpha_u8,
    resolve_tx_opacity_spring,
    should_land_opacity_on_occlude,
)


def test_clamp_maps_nan_and_infinity_to_the_bounds() raises:
    assert_equal(clamp_opacity(0.5), 0.5)
    assert_equal(clamp_opacity(-1.0), 0.0)
    assert_equal(clamp_opacity(2.0), 1.0)
    assert_equal(clamp_opacity(0.0 / 0.0), 1.0)


def test_alpha_byte_rounds() raises:
    assert_equal(Int(opacity_to_alpha_u8(1.0)), 255)
    assert_equal(Int(opacity_to_alpha_u8(0.0)), 0)
    assert_equal(Int(opacity_to_alpha_u8(0.5)), 128)


def test_xor_encoding_makes_opaque_zero() raises:
    assert_equal(encode_opacity_xor(1.0), 0)
    assert_equal(decode_opacity_xor(0), 1.0)
    assert_equal(decode_opacity_xor(encode_opacity_xor(0.25)), 0.25)


def test_tx_spring_resolution() raises:
    assert_false(resolve_tx_opacity_spring(True, False, None, None))
    assert_false(resolve_tx_opacity_spring(False, True, None, None))
    assert_false(resolve_tx_opacity_spring(False, False, Optional[Spring](Spring.NONE()), None))
    assert_true(resolve_tx_opacity_spring(False, False, None, None))


def test_landing_on_occlusion_keeps_upward_fade_from_zero() raises:
    assert_true(should_land_opacity_on_occlude(0.5, 0.0, True))
    assert_false(should_land_opacity_on_occlude(0.0, 1.0, True))
    assert_false(should_land_opacity_on_occlude(0.5, 0.0, False))


def test_snap_without_spring_is_immediate() raises:
    var o = WindowOpacity()
    o.set(OpacityRequest(0.25, None), 1.0, False, True)
    assert_equal(o.value(), 0.25)
    assert_false(o.is_animating())
    assert_equal(o.target(), 0.25)


def test_spring_fade_settles_on_the_target() raises:
    var o = WindowOpacity()
    o.set(OpacityRequest(0.0, None), 0.0, False, True)
    o.set(OpacityRequest(1.0, Optional[Spring](Spring.smooth())), 1.0, False, True)
    assert_true(o.is_animating())
    assert_equal(o.target(), 1.0)
    var mid = o.step(1.05, False, True)
    assert_true(mid)
    assert_true(mid.value() > 0.0 and mid.value() < 1.0)
    _ = o.step(100.0, False, True)
    assert_false(o.is_animating())
    assert_equal(o.value(), 1.0)


def test_reduced_motion_snaps_the_fade() raises:
    var o = WindowOpacity()
    o.set(OpacityRequest(0.0, None), 0.0, False, True)
    o.set(OpacityRequest(1.0, Optional[Spring](Spring.smooth())), 1.0, True, True)
    assert_false(o.is_animating())
    assert_equal(o.value(), 1.0)


def test_land_snaps_an_in_flight_track() raises:
    var o = WindowOpacity()
    o.set(OpacityRequest(0.0, None), 0.0, False, True)
    o.set(OpacityRequest(1.0, Optional[Spring](Spring.smooth())), 1.0, False, True)
    var landed = o.land()
    assert_true(landed)
    assert_equal(landed.value(), 1.0)
    assert_false(o.is_animating())


def test_step_before_touch_is_a_no_op() raises:
    var o = WindowOpacity()
    assert_false(o.step(1.0, False, True))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
