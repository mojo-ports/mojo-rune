# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/compare.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `compare`: the strict per-channel gate between the CPU oracle's frame and a GPU readback.

from rune_ref.lib import Frame, Scene


struct PixelBlame(Copyable, Movable):
    var x: UInt32
    var y: UInt32
    var expected: SIMD[DType.uint8, 4]
    var actual: SIMD[DType.uint8, 4]
    var node: Optional[UInt32]
    var source: Optional[String]

    def __init__(
        out self,
        x: UInt32,
        y: UInt32,
        expected: SIMD[DType.uint8, 4],
        actual: SIMD[DType.uint8, 4],
        var node: Optional[UInt32],
        var source: Optional[String],
    ):
        self.x = x
        self.y = y
        self.expected = expected
        self.actual = actual
        self.node = node^
        self.source = source^


struct Difference(Copyable, Movable):
    var max_channel: UInt8
    var outlier_pixels: Int
    var first: Optional[PixelBlame]

    def __init__(out self, max_channel: UInt8, outlier_pixels: Int, var first: Optional[PixelBlame]):
        self.max_channel = max_channel
        self.outlier_pixels = outlier_pixels
        self.first = first^


def _abs_diff(a: UInt8, b: UInt8) -> UInt8:
    """Rust `u8::abs_diff`."""
    if a > b:
        return a - b
    return b - a


def compare(scene: Scene, cpu: Frame, gpu: List[UInt8], tolerance: UInt8) raises -> Difference:
    """Strict per-channel gate; no outlier allowance, no average that hides a bad edge."""
    if len(cpu.rgba) != len(gpu):
        raise Error("compare: cpu and gpu frames differ in length")
    var max_channel: UInt8 = 0
    var outliers = 0
    var first: Optional[PixelBlame] = None
    var pixels = len(cpu.rgba) // 4
    for at in range(pixels):
        var expected = SIMD[DType.uint8, 4](0)
        var actual = SIMD[DType.uint8, 4](0)
        var d: UInt8 = 0
        for c in range(4):
            expected[c] = cpu.rgba[at * 4 + c]
            actual[c] = gpu[at * 4 + c]
            d = max(d, _abs_diff(expected[c], actual[c]))
        max_channel = max(max_channel, d)
        if d <= tolerance:
            continue
        outliers += 1
        if not first:
            var x = UInt32(at) % cpu.width
            var y = UInt32(at) // cpu.width
            var hit = cpu.blame(scene, x, y)
            var node: Optional[UInt32] = None
            var source: Optional[String] = None
            if hit:
                ref prim = scene.primitives[hit.value()]
                node = prim.node
                source = prim.source.copy()
            first = PixelBlame(x, y, expected, actual, node, source)
    return Difference(max_channel, outliers, first^)
