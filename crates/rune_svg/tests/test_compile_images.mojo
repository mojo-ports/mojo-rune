# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/tests.rs
# standalone_jpeg_and_webp_header_probes_reject_oversized_embedded_images. The Rust test base64-encodes
# the bytes; this port percent-encodes them (data:image/...,%XX), which takes the same decode path.
# The canvas output over 1000 data: <image> bodies is checked by golden/compile_images (Rust printer vs Mojo
# driver, diff 0). The embedded-raster decode callback is not reachable from the public Rust API, so the
# golden runs with default options. Only the Rust canvas.rs rule (DrawImage gives no Canvas 2D plan) is
# asserted here, in test_draw_image_canvas_plan_is_none. The probe test accepts any compile error, not
# Rust's exact error.
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_svg.compile_canvas import build_canvas_icon_plan
from rune_svg.compile_ir import CMD_DRAW_IMAGE, CompiledSvg, IconPlan
from rune_svg.compile_mod import compile_svg
from rune_svg.limits import SvgOptions

# 1x1 opaque red PNG, base64 (generated for this test).
comptime PNG_1X1_B64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"


def _svg_with_png() -> List[UInt8]:
    var doc = (
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<image width=\"16\" height=\"16\" href=\"data:image/png;base64," + PNG_1X1_B64 + "\"/></svg>"
    )
    var b = List[UInt8]()
    for c in doc.as_bytes():
        b.append(c)
    return b^


def _count_draw_images(c: CompiledSvg) -> Int:
    var n = 0
    for cmd in c.cmds:
        if cmd.kind == CMD_DRAW_IMAGE:
            n += 1
    return n


def _hex2(v: UInt8) -> String:
    var digits = "0123456789ABCDEF"
    var d = digits.as_bytes()
    return String(unsafe_from_utf8=d[Int(v >> 4) : Int(v >> 4) + 1]) + String(unsafe_from_utf8=d[Int(v & 15) : Int(v & 15) + 1])


def _pct(bytes: List[UInt8]) -> String:
    var out = String("")
    for b in bytes:
        out += "%" + _hex2(b)
    return out


def _svg_with_image(mime: String, bytes: List[UInt8]) -> String:
    return (
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
        + "<image width=\"16\" height=\"16\" href=\"data:" + mime + "," + _pct(bytes) + "\"/></svg>"
    )


def _refused(doc: String) -> Bool:
    try:
        var b = List[UInt8]()
        for c in doc.as_bytes():
            b.append(c)
        _ = compile_svg(b, SvgOptions.default())
        return False
    except:
        return True


def _jpeg_20000() -> List[UInt8]:
    # SOI, SOF0 declaring 20000x20000, EOI.
    return [
        0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x4E, 0x20, 0x4E, 0x20, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xD9,
    ]


def _webp_20000() -> List[UInt8]:
    # RIFF/WEBP VP8X chunk; width and height stored as 19999 in 24-bit little endian.
    var b = List[UInt8]()
    for c in "RIFF".as_bytes():
        b.append(c)
    b.extend([22, 0, 0, 0])
    for c in "WEBPVP8X".as_bytes():
        b.append(c)
    b.extend([10, 0, 0, 0, 0, 0, 0, 0])
    b.extend([0x9F, 0x4E, 0x00, 0x9F, 0x4E, 0x00])
    return b^


def test_oversized_jpeg_probe_is_refused() raises:
    assert_true(_refused(_svg_with_image("image/jpeg", _jpeg_20000())), "oversized embedded JPEG must be refused")


def test_oversized_webp_probe_is_refused() raises:
    assert_true(_refused(_svg_with_image("image/webp", _webp_20000())), "oversized embedded WebP must be refused")


def test_png_emits_draw_image_when_decode_enabled() raises:
    var c = compile_svg(_svg_with_png(), SvgOptions.with_raster_decode())
    assert_equal(_count_draw_images(c), 1)


def test_png_draws_nothing_by_default() raises:
    var c = compile_svg(_svg_with_png(), SvgOptions.default())
    assert_equal(_count_draw_images(c), 0)


def test_draw_image_canvas_plan_is_none() raises:
    # Rust canvas.rs returns None for DrawImage; the Canvas 2D plan is absent.
    var c = compile_svg(_svg_with_png(), SvgOptions.with_raster_decode())
    var plan = IconPlan(c^, 16, SIMD[DType.uint8, 4](0, 0, 0, 255), 1.0)
    assert_false(build_canvas_icon_plan(plan))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
