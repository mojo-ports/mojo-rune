# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/frame/capture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Frame capture request types: `CaptureKind` (part 86.12), and what it needs (`CaptureError`,
# `FramePixels`, `LinearFramePixels`, `CapturedData`, `CaptureResult`, `CaptureFn`, `CaptureRequest`)
# for `CaptureQueue` in runtime_pods/frame.mojo (part 89.7).
#
# Not ported, with reasons:
# - `Arc<[u8]>` / `Arc<[[f32; 4]]>` pixel buffers are plain `List`s here (each copy is a deep copy,
#   so a delivered frame is owned by its one receiver).
# - `FramePixels::to_png` needs `rune_transfer::drag_out::encode_png` (another crate).
# - The `Tx::capture_frame*` methods push onto `Tx`'s cold block (TxCold, not ported). Their
#   typed-callback wrappers (`push_frame_capture`) are left with `Tx`.
# - `CaptureRequest` shares its callback between `Tx` clones through `Rc<Cell<Option<_>>>`. This port
#   has no `Tx` clones yet, so a request owns its callback and `take` moves it out.
"""Frame capture request types: `CaptureKind` and the pixel payloads a capture delivers."""

from rune_port_rt.dyn_fn import DynFn2Mut1
from rune_el.states import StateAccess
from rune_el.el.tx import Tx


enum CaptureKind(Copyable, ImplicitlyCopyable, Equatable):
    """Target pixel representation requested by a pending capture."""

    case Srgb8
    """Straight sRGB RGBA8 (`FramePixels`)."""
    case LinearF32
    """Unclamped linear extended-sRGB `[r, g, b, a]` floats (`LinearFramePixels`)."""


union CaptureError(Copyable, ImplicitlyCopyable):
    """Why a frame capture request did not return pixels."""

    case EmptyRect()
    """The requested crop rectangle was empty, non-finite, or outside the rendered frame."""
    case WindowClosed()
    """The window or surface closed before the captured frame finished."""
    case UnsupportedSurface()
    """The surface cannot be copied on this device (lacks `COPY_SRC`)."""
    case UnsupportedFormat()
    """The rendered surface pixel format cannot be decoded for frame capture."""
    case DeviceLost()
    """The GPU device was lost before the readback completed."""
    case Failed(String)
    """Readback failed for another platform or driver reason."""

    def message(self) -> String:
        """The `Display` text of the error."""
        match self:
            case CaptureError.EmptyRect():
                return "capture rectangle is empty or outside the frame"
            case CaptureError.WindowClosed():
                return "window closed before frame capture completed"
            case CaptureError.UnsupportedSurface():
                return "surface does not support pixel readback"
            case CaptureError.UnsupportedFormat():
                return "surface pixel format is unsupported for capture"
            case CaptureError.DeviceLost():
                return "GPU device was lost during frame capture"
            case CaptureError.Failed(why):
                return "frame capture failed: " + why


struct FramePixels(Copyable, Movable):
    """Pixels read back from a rendered frame: straight (not premultiplied) sRGB RGBA8."""

    var width: UInt32
    """Width in physical (device) pixels."""
    var height: UInt32
    """Height in physical (device) pixels."""
    var scale: Float32
    """Device pixels per window point."""
    var rgba: List[UInt8]
    """Tightly packed `width * height * 4` bytes, row-major from the top left."""

    def __init__(out self, width: UInt32, height: UInt32, scale: Float32, var rgba: List[UInt8]):
        self.width = width
        self.height = height
        self.scale = scale
        self.rgba = rgba^

    def is_consistent(self) -> Bool:
        """True when `rgba` holds exactly `width * height * 4` bytes (the PNG encoder's precondition)."""
        return len(self.rgba) == Int(self.width) * Int(self.height) * 4 and self.width > 0 and self.height > 0


struct LinearFramePixels(Copyable, Movable):
    """Unclamped linear extended-sRGB pixels read back from a rendered frame."""

    var width: UInt32
    """Width in physical (device) pixels."""
    var height: UInt32
    """Height in physical (device) pixels."""
    var scale: Float32
    """Device pixels per window point."""
    var rgba: List[SIMD[DType.float32, 4]]
    """`width * height` straight linear extended-sRGB `[r, g, b, a]` entries, row-major from the top left."""

    def __init__(
        out self, width: UInt32, height: UInt32, scale: Float32, var rgba: List[SIMD[DType.float32, 4]]
    ):
        self.width = width
        self.height = height
        self.scale = scale
        self.rgba = rgba^

    def pixel(self, x: UInt32, y: UInt32) -> Optional[SIMD[DType.float32, 4]]:
        """The pixel at device coordinates `(x, y)`, or None when out of bounds or `rgba` is too short."""
        if x >= self.width or y >= self.height:
            return None
        var idx = Int(y) * Int(self.width) + Int(x)
        if idx >= len(self.rgba):
            return None
        return self.rgba[idx]


struct CapturedData(Movable):
    """Decoded capture payload; sRGB8 and linear float requests share one readback batch.

    Upstream is an enum. A Mojo union cannot hold these payloads (their `List` fields are not
    implicitly copyable), so exactly one of `srgb8` / `linear` is set, as `kind` says.
    """

    var kind: CaptureKind
    var srgb8: Optional[FramePixels]
    var linear: Optional[LinearFramePixels]

    def __init__(out self, var px: FramePixels):
        self.kind = CaptureKind.Srgb8
        self.srgb8 = Optional[FramePixels](px^)
        self.linear = None

    def __init__(out self, var px: LinearFramePixels):
        self.kind = CaptureKind.LinearF32
        self.srgb8 = None
        self.linear = Optional[LinearFramePixels](px^)


struct CaptureResult(Movable):
    """`Result<CapturedData, CaptureError>` as delivered to a capture callback: exactly one is set."""

    var ok: Optional[CapturedData]
    var err: Optional[CaptureError]

    def __init__(out self, var data: CapturedData):
        self.ok = Optional[CapturedData](data^)
        self.err = None

    def __init__(out self, err: CaptureError):
        self.ok = None
        self.err = Optional[CaptureError](err)


comptime CaptureFn = DynFn2Mut1[StateAccess, CaptureResult, Tx, NoneType]
"""`Box<dyn FnOnce(States, Result<CapturedData, CaptureError>, &mut Tx)>`, run on the UI thread."""


struct CaptureRequest(Movable):
    """A queued capture request: its rect, its kind, and the callback it answers to (taken once)."""

    var rect: Optional[SIMD[DType.float32, 4]]
    """`[x, y, width, height]` in window points, or None for the whole frame."""
    var kind: CaptureKind
    var callback: Optional[CaptureFn]

    def __init__(out self, rect: Optional[SIMD[DType.float32, 4]], kind: CaptureKind, var callback: CaptureFn):
        self.rect = rect
        self.kind = kind
        self.callback = Optional[CaptureFn](callback^)

    def take(mut self) -> Optional[CaptureFn]:
        """Moves the callback out; later calls return None, so each request is answered once."""
        var f = self.callback^
        self.callback = None
        return f^
