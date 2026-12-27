from std.math import inf, nan
from std.memory import bitcast
from std.testing import assert_equal, assert_false, assert_raises, assert_true, TestSuite
from rune_window.dpi import LogicalPosition, LogicalSize, PhysicalPosition, PhysicalSize, Position, Size
from rune_window.dpi import pixel_from_f64, validate_scale_factor


def test_validate_scale_factor() raises:
    assert_true(validate_scale_factor(1.0))
    assert_true(validate_scale_factor(1.25))
    assert_true(validate_scale_factor(2.0))
    assert_true(validate_scale_factor(bitcast[DType.float64](UInt64(0x0010_0000_0000_0000))))
    assert_false(validate_scale_factor(0.0))
    assert_false(validate_scale_factor(-1.0))
    assert_false(validate_scale_factor(nan[DType.float64]()))
    assert_false(validate_scale_factor(inf[DType.float64]()))
    assert_false(validate_scale_factor(-inf[DType.float64]()))
    assert_false(validate_scale_factor(bitcast[DType.float64](UInt64(0x000f_ffff_ffff_ffff))))


def test_logical_and_physical_position() raises:
    var logical = LogicalPosition[DType.float64](100.0, 50.5)
    var physical = logical.to_physical[DType.int32](2.0)
    assert_true(physical == PhysicalPosition[DType.int32](200, 101))
    assert_true(LogicalPosition[DType.float64].from_physical(physical, 2.0) == logical)

    var first = PhysicalPosition[DType.int32](10, 20)
    var second = PhysicalPosition[DType.int32](-3, 5)
    var combined = first + second
    assert_true(combined == PhysicalPosition[DType.int32](7, 25))
    assert_true(combined - PhysicalPosition[DType.int32](7, 5) == PhysicalPosition[DType.int32](0, 20))
    assert_true(combined.cast[DType.float32]() == PhysicalPosition[DType.float32](7, 25))


def test_logical_and_physical_size() raises:
    var logical = LogicalSize[DType.float64](800.0, 600.0)
    var physical = logical.to_physical[DType.uint32](1.5)
    assert_true(physical == PhysicalSize[DType.uint32](1200, 900))
    assert_true(physical.to_logical[DType.float32](1.5) == LogicalSize[DType.float32](800.0, 600.0))

    var clamped = PhysicalSize[DType.uint32](300, 2000).clamp(
        PhysicalSize[DType.uint32](400, 300), PhysicalSize[DType.uint32](1000, 1200),
    )
    assert_true(clamped == PhysicalSize[DType.uint32](400, 1200))
    var clamped_size = Size.clamp(
        Size(LogicalSize[DType.float64](100.0, 900.0)),
        Size(LogicalSize[DType.float64](200.0, 150.0)),
        Size(PhysicalSize[DType.uint32](1000, 1000)),
        2.0,
    )
    assert_true(clamped_size == Size(PhysicalSize[DType.uint32](400, 1000)))


def test_size_clamp_preserves_fractional_bounds_and_handles_nan() raises:
    var fractional = Size.clamp(
        Size(LogicalSize[DType.float64](1.4, 1.49)),
        Size(LogicalSize[DType.float64](1.6, 0.4)),
        Size(LogicalSize[DType.float64](2.4, 1.4)),
        1.0,
    )
    assert_true(fractional == Size(PhysicalSize[DType.uint32](2, 1)))

    var quiet_nan = nan[DType.float64]()
    var clamped = Size.clamp(
        Size(LogicalSize[DType.float64](quiet_nan, quiet_nan)),
        Size(LogicalSize[DType.float64](100.0, 50.0)),
        Size(LogicalSize[DType.float64](800.0, 600.0)),
        2.0,
    )
    assert_true(clamped == Size(PhysicalSize[DType.uint32](200, 100)))


def test_dynamic_position_and_size() raises:
    var logical = Position(LogicalPosition[DType.float64](10.0, -20.0))
    assert_true(logical.to_physical[DType.int32](2.0) == PhysicalPosition[DType.int32](20, -40))
    assert_true(logical.to_logical[DType.float32](0.0) == LogicalPosition[DType.float32](10.0, -20.0))

    var physical = Position(PhysicalPosition[DType.int32](30, 45))
    assert_true(physical.to_logical[DType.float64](1.5) == LogicalPosition[DType.float64](20.0, 30.0))

    var size = Size(LogicalSize[DType.float64](320.0, 240.0))
    assert_true(size.to_physical[DType.uint32](2.0) == PhysicalSize[DType.uint32](640, 480))


def test_invalid_scale_raises() raises:
    with assert_raises():
        _ = LogicalSize[DType.float64](10.0, 10.0).to_physical[DType.uint32](0.0)
    with assert_raises():
        _ = PhysicalPosition[DType.int32](10, 10).to_logical[DType.float64](0.0)


def test_integer_rounding_and_saturation() raises:
    assert_equal(pixel_from_f64[DType.int32](-1.5), -2)
    assert_equal(pixel_from_f64[DType.int32](0.49999999999999994), 0)
    assert_equal(pixel_from_f64[DType.uint32](-1.5), 0)
    assert_equal(pixel_from_f64[DType.int64](-inf[DType.float64]()), Int64(-9223372036854775808))
    assert_equal(pixel_from_f64[DType.uint64](inf[DType.float64]()), UInt64(18446744073709551615))
    assert_equal(pixel_from_f64[DType.int8](nan[DType.float64]()), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
