# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/drift.rs and drift_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The hand-over's drift: how many pixels the GPU's first frame changed from the CPU frame it replaced.

Part 75.2. Deviations from upstream:
- `LAST: Mutex<Option<Drift>>` is a `DriftLog` the caller owns and passes to `drift`. Mojo 1.3 has no
  threads, so the thread rule replaces the lock and the process-wide static with an explicit value.
- `drift_wanted` reads `RUNE_CPU_BOOT_DRIFT` on each call; upstream caches the first read in a `OnceLock`.
- `Pixels` strides are `UInt64` so the overflow checks of `bgra_at` see the same values as upstream's
  `usize` (a `usize::MAX` stride is representable).
"""
from std.sys import stderr
from rune_core.env import var_os


comptime DRIFT_ENV: String = "RUNE_CPU_BOOT_DRIFT"


struct Drift(Copyable, ImplicitlyCopyable, Equatable):
    """What the GPU's frame changed: pixels compared, pixels with any channel different, pixels with
    a channel more than 2 apart, and the largest channel difference."""

    var pixels: UInt64
    var differ: UInt64
    var over_two: UInt64
    var max: UInt8

    def __init__(out self):
        self.pixels = 0
        self.differ = 0
        self.over_two = 0
        self.max = 0

    def __init__(out self, pixels: UInt64, differ: UInt64, over_two: UInt64, max: UInt8):
        self.pixels = pixels
        self.differ = differ
        self.over_two = over_two
        self.max = max

    def __eq__(self, other: Drift) -> Bool:
        return (
            self.pixels == other.pixels
            and self.differ == other.differ
            and self.over_two == other.over_two
            and self.max == other.max
        )


struct DriftLog(Movable):
    """Holds the last measured drift (upstream's process-wide `LAST`)."""

    var last: Optional[Drift]

    def __init__(out self):
        self.last = None


struct Pixels[o: ImmOrigin](Copyable, ImplicitlyCopyable):
    """A frame's pixels: `width x height`, `stride` bytes a row, four bytes a pixel in memory order
    B, G, R, A (the swap chain's and `paint`'s) or R, G, B, A (an offscreen readback's)."""

    var data: Span[UInt8, Self.o]
    var width: UInt32
    var height: UInt32
    var stride: UInt64
    var is_rgba: Bool

    def __init__(out self, data: Span[UInt8, Self.o], width: UInt32, height: UInt32, stride: UInt64, is_rgba: Bool):
        self.data = data
        self.width = width
        self.height = height
        self.stride = stride
        self.is_rgba = is_rgba

    @staticmethod
    def bgra(data: Span[UInt8, Self.o], width: UInt32, height: UInt32, stride: UInt64) -> Self:
        return Self(data, width, height, stride, False)

    @staticmethod
    def rgba(data: Span[UInt8, Self.o], width: UInt32, height: UInt32, stride: UInt64) -> Self:
        return Self(data, width, height, stride, True)

    def bgra_at(self, x: UInt32, y: UInt32) -> SIMD[DType.uint8, 4]:
        """Pixel `(x, y)` as B, G, R, A; zeros where `data` holds no such pixel."""
        var zero = SIMD[DType.uint8, 4](0)
        # `y * stride` and `x * 4` are checked as upstream's checked_mul / checked_add are.
        if y != 0 and self.stride > UInt64.max // UInt64(y):
            return zero
        var row = UInt64(y) * self.stride
        var col = UInt64(x) * 4
        if row > UInt64.max - col:
            return zero
        var at = row + col
        if at > UInt64.max - 4:
            return zero
        var end = at + 4
        if end > UInt64(len(self.data)):
            return zero
        var i = Int(at)
        var p = SIMD[DType.uint8, 4](self.data[i], self.data[i + 1], self.data[i + 2], self.data[i + 3])
        if self.is_rgba:
            return SIMD[DType.uint8, 4](p[2], p[1], p[0], p[3])
        return p


def drift_wanted() -> Bool:
    """Whether the hand-over should measure its drift (`RUNE_CPU_BOOT_DRIFT` set and not `0`)."""
    var v = var_os(DRIFT_ENV)
    if not v:
        return False
    return v.value() != "0"


def drift[o1: ImmOrigin, o2: ImmOrigin](
    cpu: Pixels[o1], gpu: Pixels[o2], mut log: DriftLog
) -> Drift:
    """Compares the CPU frame with the GPU frame that replaced it over their common area, keeps the
    result in `log` and logs it to stderr."""
    var w = min(cpu.width, gpu.width)
    var h = min(cpu.height, gpu.height)
    var d = Drift()
    d.pixels = UInt64(w) * UInt64(h)
    for y in range(h):
        for x in range(w):
            var a = cpu.bgra_at(x, y)
            var b = gpu.bgra_at(x, y)
            var m: UInt8 = 0
            for c in range(4):
                var lo = min(a[c], b[c])
                var hi = max(a[c], b[c])
                var diff = hi - lo
                if diff > m:
                    m = diff
            if m > 0:
                d.differ += 1
            if m > 2:
                d.over_two += 1
            if m > d.max:
                d.max = m
    log.last = d
    print(
        "rune: cpu boot drift: " + String(d.differ) + " of " + String(d.pixels)
        + " px differ from the GPU's first frame, " + String(d.over_two)
        + " by more than 2 (max " + String(d.max) + ")",
        file=stderr,
    )
    return d
