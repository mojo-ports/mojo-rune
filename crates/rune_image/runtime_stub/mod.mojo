# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/runtime_stub.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lightweight API-identical stubs for the build without rune-image's `runtime` feature (step 72.7).

Ported: the `animated::AnimationControl` stub state, the `app_icon`, `contain`, `cover`,
`freedesktop`, `probe` and `mips` stub functions (all raise the runtime-disabled `ImageError`),
`mip_chain_bytes`, `scaled_dimensions`, `mip_dimensions`, `decode::RgbaImage` and `RgbaPixel`.
The `blocks`, `readback` and `probe` types reuse the already-ported `blocks.mojo`, `readback.mojo`
and `probe.mojo` definitions (same shapes); they are not redefined here.

Deviations:
- Rust `Arc<StubControlState>` with atomics becomes `ArcPointer[AnimationState]` with plain fields;
  Mojo is single-threaded (no threads, no atomics), and clones still share one state.
- Rust `u32` and `usize` sizes are `Int`; the saturating arithmetic of `mip_chain_bytes` keeps the
  same results for every size a `u32` pair can reach on 64-bit targets.
- `RgbaImage::get_pixel` panics in Rust; here it raises `Error`. `pixels()` and `pixels_mut()`
  are iterators; they are replaced by `pixel_at(index)` and `set_pixel_at(index, px)`.
- `from_url::font_file` needs `url_path::file_path` (`from_url/path.rs`), which is not ported yet:
  it raises NotPorted.
- DEFERRED: `blocks::BlockPageMeta` (procwatch leases, steps 72 and 79).
- Rust `ImageError(String)` errors are raised as `Error(message)`: the message is the same text.
- The `Send + Sync` compile-time assertions are dropped: Mojo has no threads.
"""

from std.memory import ArcPointer
from std.math import floor

from rune_image.lib import RasterFormat, not_ported
from rune_image.limits import ImageLimits
from rune_image.probe import RasterInfo

comptime RUNTIME_DISABLED_MSG: String = "image runtime requires rune-image's `runtime` feature"
comptime MIN_RATE: Float32 = 0.01
comptime MAX_RATE: Float32 = 64.0


def runtime_disabled_error() -> Error:
    """Rust `runtime_disabled_error()`: `ImageError(RUNTIME_DISABLED_MSG)`; the Mojo `Error` carries the message."""
    return Error(RUNTIME_DISABLED_MSG)


def _round_half_away(v: Float64) -> Float64:
    """Rust `f64::round`: half away from zero (inputs here are non-negative)."""
    var a = v if v >= 0.0 else -v
    var f = floor(a)
    var r = f + 1.0 if a - f >= 0.5 else f
    return r if v >= 0.0 else -r


# --- animated ----------------------------------------------------------------------------------


@fieldwise_init
struct AnimationState(Copyable, Movable):
    """Rust `StubControlState`. Atomics are plain fields (single-threaded port)."""

    var playing: Bool
    var looping: Bool
    var rate: Float32


struct AnimationControl(Copyable, Movable):
    """Rust `AnimationControl`: a shared handle; clones point at the same state (Rust `Arc`)."""

    var inner: ArcPointer[AnimationState]

    def __init__(out self):
        """Rust `AnimationControl::new()`: playing, looping, rate 1.0."""
        self.inner = ArcPointer(AnimationState(True, True, Float32(1.0)))

    def play(self):
        self.inner[].playing = True

    def pause(self):
        self.inner[].playing = False

    def is_playing(self) -> Bool:
        return self.inner[].playing

    def set_rate(self, rate: Float32):
        """Non-finite or non-positive rates are ignored; the rest is clamped to [0.01, 64]."""
        if not (rate == rate) or rate - rate != 0.0 or rate <= 0.0:
            return
        var clamped = rate
        if clamped < MIN_RATE:
            clamped = MIN_RATE
        if clamped > MAX_RATE:
            clamped = MAX_RATE
        self.inner[].rate = clamped

    def rate(self) -> Float32:
        return self.inner[].rate

    def set_looping(self, looping: Bool):
        self.inner[].looping = looping

    def looping(self) -> Bool:
        return self.inner[].looping

    def seek(self, secs: Float64):
        pass

    def seek_frame(self, index: Int):
        pass

    def step(self, delta: Int):
        self.inner[].playing = False

    def time(self) -> Float64:
        return 0.0

    def current_frame(self) -> Int:
        return 0


# --- app_icon, contain, cover, freedesktop, probe, mips (stubs) --------------------------------


def app_icon_rgba(path: String, px: Int) raises -> Tuple[Int, Int, List[UInt8]]:
    raise runtime_disabled_error()


def raster_rgba_contain(
    bytes: List[UInt8], max_width: Int, max_height: Int, limits: ImageLimits
) raises -> Tuple[Int, Int, List[UInt8]]:
    raise runtime_disabled_error()


def raster_rgba_cover(bytes: List[UInt8], px: Int, limits: ImageLimits) raises -> List[UInt8]:
    raise runtime_disabled_error()


def themed_icon_rgba(
    names: List[String], theme: Optional[String], px: Int, scale: Int
) raises -> Optional[Tuple[Int, Int, List[UInt8]]]:
    raise runtime_disabled_error()


def probe_raster(bytes: List[UInt8], limits: ImageLimits) raises -> RasterInfo:
    raise runtime_disabled_error()


def probe_raster_with_format(
    bytes: List[UInt8], limits: ImageLimits
) raises -> Tuple[RasterInfo, RasterFormat]:
    raise runtime_disabled_error()


def downsample_rgba(
    width: Int, height: Int, rgba: List[UInt8], dst_width: Int, dst_height: Int
) raises -> List[UInt8]:
    raise runtime_disabled_error()


def font_file(url: String) raises -> List[UInt8]:
    """Rust `from_url::font_file`. Needs `url_path::file_path` (from_url/path.rs), not ported."""
    raise not_ported("from_url::font_file needs url_path::file_path (from_url/path.rs)")


def mip_dimensions(w_in: Int, h_in: Int, level: Int) -> Tuple[Int, Int]:
    """Rust `mip_dimensions`: halve `level` times, clamping each side to at least 1."""
    var w = w_in
    var h = h_in
    for _ in range(level):
        if w == 1 and h == 1:
            break
        w = max(w // 2, 1)
        h = max(h // 2, 1)
    return (w, h)


def mip_chain_bytes(w_in: Int, h_in: Int) -> Int:
    """Rust `mip_chain_bytes`: total RGBA8 bytes of every mip level down to 1x1."""
    if w_in == 0 or h_in == 0:
        return 0
    var w = w_in
    var h = h_in
    var total = 0
    while True:
        total += w * h * 4
        if w == 1 and h == 1:
            break
        w = max(w // 2, 1)
        h = max(h // 2, 1)
    return total


def scaled_dimensions(w: Int, h: Int, max_px: Int) -> Tuple[Int, Int]:
    """Rust `scaled_dimensions`: fit the longest side to `max_px`, other side rounded and clamped to >= 1."""
    var longest = max(w, h)
    if max_px == 0 or longest <= max_px:
        return (w, h)
    if w >= h:
        var nh = _round_half_away(Float64(h) * Float64(max_px) / Float64(w))
        return (max_px, Int(min(max(nh, 1.0), Float64(max_px))))
    var nw = _round_half_away(Float64(w) * Float64(max_px) / Float64(h))
    return (Int(min(max(nw, 1.0), Float64(max_px))), max_px)


# --- decode::RgbaImage -------------------------------------------------------------------------


struct RgbaPixel(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `RgbaPixel([u8; 4])`."""

    var rgba: SIMD[DType.uint8, 4]

    def __init__(out self, rgba: SIMD[DType.uint8, 4]):
        self.rgba = rgba

    def at(self, index: Int) -> UInt8:
        """Rust `Index<usize>`; out-of-range indexes are a caller error (Mojo bounds check)."""
        return self.rgba[index]


struct RgbaImage(Copyable, Movable):
    """Rust `RgbaImage` (fields private in Rust; no public constructor in the stub build)."""

    var width: Int
    var height: Int
    var data: List[UInt8]

    def __init__(out self, width: Int, height: Int, var data: List[UInt8]):
        self.width = width
        self.height = height
        self.data = data^

    def dimensions(self) -> Tuple[Int, Int]:
        return (self.width, self.height)

    def into_raw(var self) -> List[UInt8]:
        return self.data^

    def get_pixel(self, x: Int, y: Int) raises -> RgbaPixel:
        """Rust `get_pixel` panics out of bounds; this raises `Error` instead."""
        if x < 0 or y < 0 or x >= self.width or y >= self.height:
            raise Error(
                "pixel coordinates (" + String(x) + ", " + String(y) + ") out of bounds for "
                + String(self.width) + "x" + String(self.height) + " image"
            )
        var o = (y * self.width + x) * 4
        return RgbaPixel(SIMD[DType.uint8, 4](self.data[o], self.data[o + 1], self.data[o + 2], self.data[o + 3]))

    def pixel_at(self, index: Int) -> RgbaPixel:
        """Pixel number `index` (row-major). Replaces Rust's `pixels()` iterator."""
        var o = index * 4
        return RgbaPixel(SIMD[DType.uint8, 4](self.data[o], self.data[o + 1], self.data[o + 2], self.data[o + 3]))

    def set_pixel_at(mut self, index: Int, px: SIMD[DType.uint8, 4]):
        """Writes pixel number `index`. Replaces Rust's `pixels_mut()` iterator."""
        var o = index * 4
        self.data[o] = px[0]
        self.data[o + 1] = px[1]
        self.data[o + 2] = px[2]
        self.data[o + 3] = px[3]
