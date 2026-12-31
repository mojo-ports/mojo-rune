# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/app/frame_sink.rs,
# overlay.rs, overlay/display_id.rs. Upstream has no tests for these items; these cover the
# values the ported items return.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_gpu.gpu_format import TextureFormat
from rune_image.color_info import Matrix, Transfer, SDR_REFERENCE_WHITE_NITS
from rune_image.lib import ColorGamut
from rune_image.place import Align
from rune_host.shared_types_116_3 import (
    CaptureEncode,
    DisplayId,
    DisplayTarget,
    NativeDisplayId,
    Placement,
    ScreenEdge,
    capture_color_info,
)


def test_capture_encode_native_default() raises:
    var e = CaptureEncode.native()
    assert_false(e.is_hdr())
    var ci = e.color_info(TextureFormat.Rgba8UnormSrgb(), True)
    assert_true(ci.transfer == Transfer.Srgb)
    assert_true(ci.matrix == Matrix.Bt709)
    assert_true(ci.gamut == ColorGamut.Srgb)


def test_capture_color_info_transfer_by_format() raises:
    # sRGB targets are always sRGB-encoded.
    assert_true(capture_color_info(TextureFormat.Bgra8UnormSrgb(), False).transfer == Transfer.Srgb)
    # Non-sRGB integer targets follow srgb_blend.
    assert_true(capture_color_info(TextureFormat.Rgba8Unorm(), True).transfer == Transfer.Srgb)
    assert_true(capture_color_info(TextureFormat.Rgba8Unorm(), False).transfer == Transfer.Linear)
    assert_true(capture_color_info(TextureFormat.Rgb10a2Unorm(), True).transfer == Transfer.Srgb)
    # Float targets stay linear.
    assert_true(capture_color_info(TextureFormat.Rgba16Float(), True).transfer == Transfer.Linear)


def test_capture_encode_pq_and_hlg() raises:
    var pq = CaptureEncode.pq(Float32(1000.0))
    assert_true(pq.is_hdr())
    assert_equal(pq.sdr_white_nits, SDR_REFERENCE_WHITE_NITS)
    assert_equal(pq.peak_nits, Float32(1000.0))
    var ci = pq.color_info(TextureFormat.Rgba8Unorm(), True)
    assert_true(ci.matrix == Matrix.Bt2020)
    assert_true(ci.transfer == Transfer.Pq)
    assert_true(ci.gamut == ColorGamut.Bt2020)

    var custom = CaptureEncode.pq_with_sdr_white(Float32(100.0), Float32(4000.0))
    assert_equal(custom.sdr_white_nits, Float32(100.0))

    var hlg = CaptureEncode.hlg()
    assert_true(hlg.is_hdr())
    var hci = hlg.color_info(TextureFormat.Rgba8Unorm(), True)
    assert_true(hci.transfer == Transfer.Hlg)
    assert_true(hci.matrix == Matrix.Bt2020)


def test_screen_edge_and_placement() raises:
    var p = Placement(Float32(300.0), Float32(40.0), ScreenEdge.Bottom, Float32(8.0), Align.End, Float32(2.0))
    assert_true(p.edge == ScreenEdge.Bottom)
    assert_true(p.align == Align.End)
    assert_equal(p.width, Float32(300.0))
    assert_equal(p.height, Float32(40.0))
    assert_equal(p.margin, Float32(8.0))
    assert_equal(p.inset, Float32(2.0))


def test_display_id_synthetic() raises:
    var a = DisplayId.from_raw(UInt64(7))
    var b = DisplayId.from_raw(UInt64(7))
    var c = DisplayId.from_raw(UInt64(8))
    assert_true(a == b)
    assert_false(a == c)
    var raw = a.raw()
    assert_true(raw[0])
    assert_equal(raw[1], UInt64(7))
    var syn = a.synthetic_id()
    assert_true(syn[0])
    assert_equal(syn[1], UInt64(7))
    assert_false(a.native_id()[0])
    var v = a.virtual_id()
    assert_true(v[0])
    assert_equal(v[1], Int64(7))


def test_display_id_virtual_id_overflow() raises:
    var big = DisplayId.from_raw(UInt64(9223372036854775808))
    assert_false(big.virtual_id()[0])


def test_native_display_id() raises:
    var m = NativeDisplayId.macos(UInt32(3))
    assert_equal(m.raw_u64(), UInt64(3))
    assert_equal(m.virtual_id(), Int64(3))
    assert_true(m == NativeDisplayId.macos(UInt32(3)))
    assert_false(m == NativeDisplayId.x11_crtc(UInt32(3)))
    var w = NativeDisplayId.windows(Int64(-5))
    assert_equal(w.virtual_id(), Int64(-5))


def test_display_target_kinds() raises:
    assert_equal(DisplayTarget.primary().kind, 0)
    assert_equal(DisplayTarget.under_pointer().kind, 1)
    var by_id = DisplayTarget.by_id(DisplayId.from_raw(UInt64(4)))
    assert_equal(by_id.kind, 2)
    assert_true(by_id.id == DisplayId.from_raw(UInt64(4)))
    var by_native = DisplayTarget.by_native(NativeDisplayId.wayland(UInt32(9)))
    assert_equal(by_native.kind, 3)
    assert_true(by_native.native == NativeDisplayId.wayland(UInt32(9)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
