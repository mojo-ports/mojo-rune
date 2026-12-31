# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/native_surface/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Frame descriptors, pixel formats, dirty-rectangle deltas, packed CPU byte frames and sampling
orientation (`Orient`).

Ported here: `Format` (all methods), `ByteFrameDelta`, `DirtyByteFrame`, `StridedByteFrame`,
`ByteFrame` (constructor and pairing helpers), `Orient` (all constants and methods),
`validate_orient`, `checked_strided_plane_len`.

Deviations:
- Rust `Option<T>` is `Optional[T]` where the type is Copyable; `Option<Arc<[[u32; 4]]>>` is a
  `Bool` flag plus `List[DirtyRect]` (Mojo 1.3 has no Optional over a non-Copyable List).
- `[[u32; 4]]` becomes `List[DirtyRect]` (x, y, width, height).
- `[Vec<u8>; 2]` becomes two `List[UInt8]` fields, `plane0` and `plane1`.
- Rust `Result<_, String>` becomes `raises` with the same message text.
- `Format.plane0_row_bytes` cannot overflow for a `UInt32` width and element size <= 8, so it returns
  `Int`, not `Optional[Int]`.
- Rust `#[derive(Clone)]` on `Orient` and `Format` is Copyable here; `ByteFrame` and the frame
  wrappers are Movable only (no implicit copies of plane buffers).

Not ported (reason in each item):
- `Frame`, `Source`, `Frame::plane0_stride_bytes`, `Frame::effective_plane0_stride_bytes`,
  `Frame::is_tightly_packed_bytes`, `Drop for Frame`: `Frame` is the handle that holds `Source` (a
  platform union: macOS PixelBuffer, Windows shared/decoded textures, Linux dmabuf, Android
  HardwareBuffer, wasm web video), `ReleaseGuard` (release.rs, unwinding-based one-shot callbacks)
  and `FrameMeta` (frame/handle/meta.rs, gate 112.3 open). Blocked by gate 112.3 and GPU/native
  windows.
- `PlaneRecycler` trait, `recycle_planes_guarded`, `Frame` recycler field: Mojo 1.3 has no trait
  objects, and recycle runs on any thread inside `catch_unwind`. Not portable.
- `WebVideoFrame`, web-video `Source::WebExternal`, Windows/macOS/Linux/Android `Source` variants:
  platform-gated native or browser handles.
- `validate_byte_frame`, `validate_strided_byte_frame`: need `validate_gpu_size` and
  `validate_biplanar_size` from gpu_frame (shared types 112.3, gate open).
- `NativeSurface::push_*` (including `push_strided_bytes*`, `push_strided_bytes_inner`): use the
  NativeSurface mailbox (`Arc<Mutex<State>>`), recyclers and wakers. Threads and locks, not portable.
- `WebVideoFrame::video`: browser `web_sys` handle.
- Tests (`#[cfg(any(test, feature = "test-hooks"))] Frame::bytes`, `is_decoded_source`): depend on
  `Frame`.
"""

from rune_image.color_info import ColorInfo, Matrix, Transfer


enum Format(Copyable, ImplicitlyCopyable, Equatable):
    """Pixel format of a CPU or GPU frame (`Format` in types.rs)."""

    case Bgra
    case Rgbx
    case Bgrx
    case Rgba16Float
    case Nv12Video
    case Nv12Full
    case P010Video
    case P010Full

    def packed_bpp(self) -> Optional[Int]:
        """Bytes per pixel for single-plane packed formats, or None for biplanar formats."""
        if self == Format.Bgra or self == Format.Rgbx or self == Format.Bgrx:
            return 4
        if self == Format.Rgba16Float:
            return 8
        return None

    def biplanar_bpc(self) -> Optional[Int]:
        """Bytes per sample component for 4:2:0 biplanar formats (1 for NV12, 2 for P010)."""
        if self == Format.Nv12Video or self == Format.Nv12Full:
            return 1
        if self == Format.P010Video or self == Format.P010Full:
            return 2
        return None

    def plane0_row_bytes(self, width: UInt32) -> Int:
        """Tightly packed plane 0 row length in bytes for `width` pixels.

        Cannot overflow for a UInt32 width (the largest element size is 8 bytes), so no None case.
        """
        if self == Format.Bgra or self == Format.Rgbx or self == Format.Bgrx:
            return Int(width) * 4
        if self == Format.Rgba16Float:
            return Int(width) * 8
        if self == Format.Nv12Video or self == Format.Nv12Full:
            return Int(width)
        return Int(width) * 2

    def plane_byte_sizes(self, width: Int, height: Int) -> Tuple[Int, Int]:
        """Expected packed byte lengths `(plane0, plane1)` for a `width x height` frame."""
        var n = width * height
        var bpp = self.packed_bpp()
        if bpp:
            return (n * bpp.value(), 0)
        var bpc = self.biplanar_bpc()
        if bpc:
            return (n * bpc.value(), (n // 2) * bpc.value())
        return (0, 0)


@fieldwise_init
struct DirtyRect(Copyable, ImplicitlyCopyable):
    """One changed buffer-space sub-rectangle `[x, y, width, height]` (Rust `[u32; 4]`)."""

    var x: UInt32
    var y: UInt32
    var width: UInt32
    var height: UInt32


struct ByteFrameDelta(Movable):
    """Incremental dirty-rectangle metadata relative to an earlier `predecessor_frame_id`.

    `has_dirty_rects` / `has_predecessor` stand in for the two Rust `Option`s.
    """

    var has_dirty_rects: Bool
    var dirty_rects: List[DirtyRect]
    var has_predecessor: Bool
    var predecessor_frame_id: UInt64

    def __init__(out self):
        """Empty delta (`ByteFrameDelta::default()`)."""
        self.has_dirty_rects = False
        self.dirty_rects = List[DirtyRect]()
        self.has_predecessor = False
        self.predecessor_frame_id = 0

    @staticmethod
    def new(predecessor_frame_id: UInt64, var dirty_rects: List[DirtyRect]) -> ByteFrameDelta:
        """Incremental delta relative to `predecessor_frame_id`."""
        var d = ByteFrameDelta()
        d.has_dirty_rects = True
        d.dirty_rects = dirty_rects^
        d.has_predecessor = True
        d.predecessor_frame_id = predecessor_frame_id
        return d^

    def is_none(self) -> Bool:
        return not self.has_dirty_rects and not self.has_predecessor


struct ByteFrame(Movable):
    """Immutable packed planes. Biplanar 4:2:0 (NV12/P010) plane 0 is Y, plane 1 is CbCr."""

    var width: UInt32
    var height: UInt32
    var format: Format
    var color: ColorInfo
    var plane0: List[UInt8]
    var plane1: List[UInt8]

    def __init__(
        out self,
        width: UInt32,
        height: UInt32,
        format: Format,
        color: ColorInfo,
        var plane0: List[UInt8],
        var plane1: List[UInt8],
    ):
        """Creates a packed CPU frame (`ByteFrame::new`)."""
        self.width = width
        self.height = height
        self.format = format
        self.color = color
        self.plane0 = plane0^
        self.plane1 = plane1^

    def with_stride_bytes(var self, stride_bytes: Int) -> StridedByteFrame:
        """Pairs this single-plane packed frame with an explicit row stride in bytes."""
        return StridedByteFrame(self^, stride_bytes)

    def with_delta(var self, var delta: ByteFrameDelta) -> DirtyByteFrame:
        """Pairs this frame with owned delta metadata."""
        return DirtyByteFrame(self^, delta^)


struct DirtyByteFrame(Movable):
    """`ByteFrame` paired with incremental `ByteFrameDelta` metadata."""

    var frame: ByteFrame
    var delta: ByteFrameDelta

    def __init__(out self, var frame: ByteFrame, var delta: ByteFrameDelta):
        self.frame = frame^
        self.delta = delta^

    def predecessor_frame_id(self) -> Optional[UInt64]:
        """The predecessor frame id, or None when not set."""
        if self.delta.has_predecessor:
            return self.delta.predecessor_frame_id
        return None

    def with_stride_bytes(deinit self, stride_bytes: Int) -> StridedByteFrame:
        """Pairs this frame and its delta with an explicit row stride in bytes."""
        return StridedByteFrame(self.frame^, stride_bytes, self.delta^)


struct StridedByteFrame(Movable):
    """Single-plane packed `ByteFrame` with an explicit row stride in bytes and optional delta.

    Rust `#[non_exhaustive]` is not expressible in Mojo 1.3; construct only via `new`.
    """

    var frame: ByteFrame
    var stride_bytes: Int
    var delta: ByteFrameDelta

    def __init__(out self, var frame: ByteFrame, stride_bytes: Int):
        """Pairs a single-plane packed `ByteFrame` with an explicit row stride (`StridedByteFrame::new`)."""
        self.frame = frame^
        self.stride_bytes = stride_bytes
        self.delta = ByteFrameDelta()

    def __init__(out self, var frame: ByteFrame, stride_bytes: Int, var delta: ByteFrameDelta):
        self.frame = frame^
        self.stride_bytes = stride_bytes
        self.delta = delta^

    def with_delta(var self, var delta: ByteFrameDelta) -> StridedByteFrame:
        """Attaches incremental delta metadata."""
        self.delta = delta^
        return self^


comptime _I64_MAX: Int = 0x7FFFFFFFFFFFFFFF


def checked_strided_plane_len(width: UInt32, height: UInt32, bpp: Int, stride_bytes: Int) raises -> Int:
    """Minimum plane 0 byte length `(height - 1) * stride_bytes + width * bpp` for a non-empty
    single-plane packed image. Rejects undersized strides and overflow.
    """
    if width == 0 or height == 0 or bpp == 0:
        raise Error("video size must be 1..16384")
    var row_bytes = Int(width) * bpp
    if stride_bytes < row_bytes:
        raise Error("video row stride is smaller than packed row width")
    var rows = Int(height) - 1
    if rows > 0 and stride_bytes > (_I64_MAX - row_bytes) // rows:
        raise Error("video plane byte length overflow")
    return rows * stride_bytes + row_bytes


@fieldwise_init
struct Orient(Copyable, ImplicitlyCopyable, Equatable):
    """Quarter-turn rotation and/or flip applied while sampling.

    Matrix `[m0, m1, m2, m3]` maps centred upright coordinates (y down) to centred buffer
    coordinates: `buffer = [m0 m1; m2 m3] * upright`.
    """

    var m0: Int8
    var m1: Int8
    var m2: Int8
    var m3: Int8

    @staticmethod
    def up() -> Orient:
        """Upright identity."""
        return Orient(1, 0, 0, 1)

    @staticmethod
    def rotate_90_cw() -> Orient:
        return Orient(0, 1, -1, 0)

    @staticmethod
    def rotate_180() -> Orient:
        return Orient(-1, 0, 0, -1)

    @staticmethod
    def rotate_270_cw() -> Orient:
        return Orient(0, -1, 1, 0)

    @staticmethod
    def flip_h() -> Orient:
        return Orient(-1, 0, 0, 1)

    @staticmethod
    def flip_v() -> Orient:
        return Orient(1, 0, 0, -1)

    @staticmethod
    def transpose() -> Orient:
        return Orient(0, 1, 1, 0)

    @staticmethod
    def transverse() -> Orient:
        return Orient(0, -1, -1, 0)

    @staticmethod
    def from_transform(a: Float64, b: Float64, c: Float64, d: Float64) -> Orient:
        """From an affine buffer-to-upright transform `[a b; c d]`. Anything but a quarter turn or
        flip is drawn upright as is.
        """
        var m0 = _round_half_away(a)
        var m1 = _round_half_away(b)
        var m2 = _round_half_away(c)
        var m3 = _round_half_away(d)
        var unit = (
            _abs(m0) <= 1.0
            and _abs(m1) <= 1.0
            and _abs(m2) <= 1.0
            and _abs(m3) <= 1.0
            and _abs(m0 - a) < 1e-3
            and _abs(m1 - b) < 1e-3
            and _abs(m2 - c) < 1e-3
            and _abs(m3 - d) < 1e-3
        )
        var quarter = (m0 != 0.0 and m3 != 0.0 and m1 == 0.0 and m2 == 0.0) or (
            m0 == 0.0 and m3 == 0.0 and m1 != 0.0 and m2 != 0.0
        )
        if unit and quarter:
            return Orient(Int8(m0), Int8(m1), Int8(m2), Int8(m3))
        return Orient.up()

    def is_valid(self) -> Bool:
        """Whether this is one of the eight quarter-turn rotations and/or flips."""
        var axis_ok = (self.m0 == 1 or self.m0 == -1) and self.m1 == 0 and self.m2 == 0 and (
            self.m3 == 1 or self.m3 == -1
        )
        var quarter_ok = self.m0 == 0 and (self.m1 == 1 or self.m1 == -1) and (
            self.m2 == 1 or self.m2 == -1
        ) and self.m3 == 0
        return axis_ok or quarter_ok

    def swaps(self) -> Bool:
        """Whether width and height trade places."""
        return self.m0 == 0

    def upright(self, width: UInt32, height: UInt32) -> Tuple[UInt32, UInt32]:
        """The upright size of a buffer of `width x height`."""
        if self.swaps():
            return (height, width)
        return (width, height)


def _abs(x: Float64) -> Float64:
    if x < 0.0:
        return -x
    return x


def _round_half_away(x: Float64) -> Float64:
    """Rust `f64::round`: nearest integer, halves away from zero. Inputs beyond +-1e6 are clamped
    (they fail the unit test in `from_transform` either way, so the clamp does not change results).
    """
    if x > 1e6:
        return 1e6
    if x < -1e6:
        return -1e6
    if x >= 0.0:
        return Float64(Int(x + 0.5))
    return -Float64(Int(-x + 0.5))


def validate_orient(orient: Orient) raises:
    """Rejects anything but a quarter-turn rotation or flip."""
    if not orient.is_valid():
        raise Error("video orientation must be a quarter-turn rotation or flip")
