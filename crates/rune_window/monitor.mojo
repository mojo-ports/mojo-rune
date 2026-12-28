# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/monitor.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Monitor and fullscreen video mode descriptors, with lazily loaded video modes.

Deviations from Rust (recorded 2026-12-27):
- The lazy loader is not stored in the handle: Mojo 1.3 cannot store a function value in a struct
  field. Instead `MonitorHandle.info(loader)` and `video_modes(loader)` take a `VideoModeLoader`
  (a trait with one method) at the call site. The first call with a lazy handle runs the loader and
  caches the result in the shared state, as `OnceLock` does in Rust; later calls reuse it.
  Eager handles (from `MonitorHandle.new`) ignore the loader.
- `Hash` is implemented for `MonitorHandle` over the fields of Rust's `cmp_key`. The Windows
  handle string is left out of the hash (equal values still hash equal).
- `Option<f64>` scale factors are compared by bit pattern, as Rust does (`to_bits`).
"""

from std.hash import Hasher
from std.memory import ArcPointer
from rune_window.dpi import PhysicalPosition, PhysicalSize


union MonitorNativeId(Copyable, Equatable):
    """Platform-native monitor identifier."""

    case Unknown(UInt64)
    case MacOS(UInt32)
    case Windows(Int64, String)
    case Wayland(UInt32)
    case X11(UInt32)
    case Web(UInt32)

    def kind(self) -> Int:
        match self:
            case Self.Unknown(_):
                return 0
            case Self.MacOS(_):
                return 1
            case Self.Windows(_, _):
                return 2
            case Self.Wayland(_):
                return 3
            case Self.X11(_):
                return 4
            case Self.Web(_):
                return 5

    def __eq__(self, other: Self) -> Bool:
        return self.cmp(other) == 0

    def cmp(self, other: Self) -> Int:
        """Total order: variant index first, then the payload."""
        var ka = self.kind()
        var kb = other.kind()
        if ka != kb:
            return -1 if ka < kb else 1
        match self:
            case Self.Unknown(a):
                return _cmp_int(a, other.payload_u64())
            case Self.MacOS(a):
                return _cmp_int(UInt64(a), other.payload_u64())
            case Self.Windows(h, name):
                match other:
                    case Self.Windows(h2, name2):
                        if h != h2:
                            return -1 if h < h2 else 1
                        return _cmp_str(name, name2)
                    case _:
                        return 0
            case Self.Wayland(a):
                return _cmp_int(UInt64(a), other.payload_u64())
            case Self.X11(a):
                return _cmp_int(UInt64(a), other.payload_u64())
            case Self.Web(a):
                return _cmp_int(UInt64(a), other.payload_u64())

    def payload_u64(self) -> UInt64:
        match self:
            case Self.Unknown(a):
                return a
            case Self.MacOS(a):
                return UInt64(a)
            case Self.Wayland(a):
                return UInt64(a)
            case Self.X11(a):
                return UInt64(a)
            case Self.Web(a):
                return UInt64(a)
            case Self.Windows(h, _):
                return UInt64(h)


def _cmp_int(a: UInt64, b: UInt64) -> Int:
    if a == b:
        return 0
    return -1 if a < b else 1


def _cmp_str(a: String, b: String) -> Int:
    if a == b:
        return 0
    return -1 if a < b else 1


@fieldwise_init
struct VideoModeInfo(Copyable, Equatable):
    """Pure-data fullscreen video mode supported by a monitor."""

    var size: PhysicalSize[DType.uint32]
    var bit_depth: UInt16
    var refresh_rate_millihertz: UInt32

    def cmp(self, other: Self) -> Int:
        if self.size.width != other.size.width:
            return _cmp_int(UInt64(self.size.width), UInt64(other.size.width))
        if self.size.height != other.size.height:
            return _cmp_int(UInt64(self.size.height), UInt64(other.size.height))
        if self.bit_depth != other.bit_depth:
            return _cmp_int(UInt64(self.bit_depth), UInt64(other.bit_depth))
        return _cmp_int(UInt64(self.refresh_rate_millihertz), UInt64(other.refresh_rate_millihertz))

    def __eq__(self, other: Self) -> Bool:
        return self.cmp(other) == 0


def _cmp_video_modes(a: List[VideoModeInfo], b: List[VideoModeInfo]) -> Int:
    var n = min(len(a), len(b))
    for i in range(n):
        var c = a[i].cmp(b[i])
        if c != 0:
            return c
    return _cmp_int(UInt64(len(a)), UInt64(len(b)))


def _cmp_optional_u32(a: Optional[UInt32], b: Optional[UInt32]) -> Int:
    if a and b:
        return _cmp_int(UInt64(a.value()), UInt64(b.value()))
    if a:
        return 1
    if b:
        return -1
    return 0


def _cmp_optional_str(a: Optional[String], b: Optional[String]) -> Int:
    if a and b:
        return _cmp_str(a.value(), b.value())
    if a:
        return 1
    if b:
        return -1
    return 0


struct MonitorInfo(Copyable, Equatable):
    """Pure-data snapshot of an OS monitor, filled in by platform backends."""

    var name: Optional[String]
    var size: PhysicalSize[DType.uint32]
    var position: PhysicalPosition[DType.int32]
    var scale_factor: Float64
    var refresh_rate_millihertz: Optional[UInt32]
    var native_id: MonitorNativeId
    var video_modes: List[VideoModeInfo]

    def __init__(
        out self,
        var name: Optional[String],
        size: PhysicalSize[DType.uint32],
        position: PhysicalPosition[DType.int32],
        scale_factor: Float64,
        refresh_rate_millihertz: Optional[UInt32],
        var native_id: MonitorNativeId,
        var video_modes: List[VideoModeInfo],
    ):
        self.name = name^
        self.size = size.copy()
        self.position = position.copy()
        self.scale_factor = scale_factor
        self.refresh_rate_millihertz = refresh_rate_millihertz
        self.native_id = native_id^
        self.video_modes = video_modes^

    def cmp(self, other: Self) -> Int:
        """Upstream `cmp_key` order: native id, name, position, size, scale bits, refresh, modes."""
        var c = self.native_id.cmp(other.native_id)
        if c != 0:
            return c
        c = _cmp_optional_str(self.name, other.name)
        if c != 0:
            return c
        if self.position.x != other.position.x:
            return -1 if self.position.x < other.position.x else 1
        if self.position.y != other.position.y:
            return -1 if self.position.y < other.position.y else 1
        if self.size.width != other.size.width:
            return _cmp_int(UInt64(self.size.width), UInt64(other.size.width))
        if self.size.height != other.size.height:
            return _cmp_int(UInt64(self.size.height), UInt64(other.size.height))
        var sa = self.scale_factor.to_bits[DType.uint64]()
        var sb = other.scale_factor.to_bits[DType.uint64]()
        if sa != sb:
            return _cmp_int(sa, sb)
        c = _cmp_optional_u32(self.refresh_rate_millihertz, other.refresh_rate_millihertz)
        if c != 0:
            return c
        return _cmp_video_modes(self.video_modes, other.video_modes)

    def __eq__(self, other: Self) -> Bool:
        return self.cmp(other) == 0


trait VideoModeLoader:
    """Loads a monitor's fullscreen video modes on first use (the Rust `fn` loader)."""

    def load(self, info: MonitorInfo) -> List[VideoModeInfo]:
        ...


struct NoVideoModes(Copyable, VideoModeLoader):
    """Loader for eager handles; never called for them."""

    def load(self, info: MonitorInfo) -> List[VideoModeInfo]:
        return List[VideoModeInfo]()


struct _MonitorShared(Movable):
    var base: MonitorInfo
    var lazy: Bool
    var cache: Optional[MonitorInfo]

    def __init__(out self, var base: MonitorInfo, lazy: Bool):
        self.base = base^
        self.lazy = lazy
        self.cache = None


def _hash_info[H: Hasher](info: MonitorInfo, mut hasher: H):
    """Feeds the same fields as Rust's `cmp_key` into the hasher. The Windows handle string is not
    fed (only the numeric payload), which keeps equal values hashing equal."""
    UInt64(info.native_id.kind()).__hash__(hasher)
    info.native_id.payload_u64().__hash__(hasher)
    if info.name:
        UInt64(1).__hash__(hasher)
        info.name.value().__hash__(hasher)
    else:
        UInt64(0).__hash__(hasher)
    Int64(info.position.x).__hash__(hasher)
    Int64(info.position.y).__hash__(hasher)
    UInt64(info.size.width).__hash__(hasher)
    UInt64(info.size.height).__hash__(hasher)
    info.scale_factor.to_bits().__hash__(hasher)
    if info.refresh_rate_millihertz:
        UInt64(1).__hash__(hasher)
        UInt64(info.refresh_rate_millihertz.value()).__hash__(hasher)
    else:
        UInt64(0).__hash__(hasher)
    UInt64(len(info.video_modes)).__hash__(hasher)
    for i in range(len(info.video_modes)):
        var mode = info.video_modes[i].copy()
        UInt64(mode.size.width).__hash__(hasher)
        UInt64(mode.size.height).__hash__(hasher)
        UInt64(mode.bit_depth).__hash__(hasher)
        UInt64(mode.refresh_rate_millihertz).__hash__(hasher)


struct MonitorHandle(Copyable, Equatable, Hashable):
    """Shared handle to an OS monitor. Clones share the lazy video-mode cache."""

    var _shared: ArcPointer[_MonitorShared]

    def __init__(out self, var info: MonitorInfo):
        self._shared = ArcPointer(_MonitorShared(info^, False))

    @staticmethod
    def with_lazy_video_modes(var base: MonitorInfo) -> Self:
        base.video_modes = List[VideoModeInfo]()
        var handle = Self(base^)
        handle._shared[].lazy = True
        return handle^

    def __eq__(self, other: Self) -> Bool:
        return self._shared[].base == other._shared[].base

    def __hash__[H: Hasher](self, mut hasher: H):
        _hash_info(self._shared[].base, hasher)

    def cmp(self, other: Self) -> Int:
        return self._shared[].base.cmp(other._shared[].base)

    def has_lazy_video_modes(self) -> Bool:
        return self._shared[].lazy

    def has_loaded_lazy_video_modes(self) -> Bool:
        return Bool(self._shared[].cache)

    def info[L: VideoModeLoader](self, loader: L) -> MonitorInfo:
        """Returns the metadata with video modes, loading them once if the handle is lazy."""
        if not self._shared[].lazy:
            return self._shared[].base.copy()
        if not self._shared[].cache:
            var resolved = self._shared[].base.copy()
            resolved.video_modes = loader.load(self._shared[].base)
            self._shared[].cache = resolved^
        return self._shared[].cache.value().copy()

    def name(self) -> Optional[String]:
        return self._shared[].base.name.copy()

    def size(self) -> PhysicalSize[DType.uint32]:
        return self._shared[].base.size.copy()

    def position(self) -> PhysicalPosition[DType.int32]:
        return self._shared[].base.position.copy()

    def refresh_rate_millihertz(self) -> Optional[UInt32]:
        return self._shared[].base.refresh_rate_millihertz

    def scale_factor(self) -> Float64:
        return self._shared[].base.scale_factor

    def native_id_info(self) -> MonitorNativeId:
        return self._shared[].base.native_id.copy()

    def video_modes[L: VideoModeLoader](self, loader: L) -> List[VideoModeHandle]:
        var modes = List[VideoModeHandle]()
        var resolved = self.info(loader)
        for i in range(len(resolved.video_modes)):
            modes.append(VideoModeHandle(self.copy(), resolved.video_modes[i].copy()))
        return modes^


struct VideoModeHandle(Copyable, Equatable):
    """A fullscreen video mode on a specific monitor."""

    var monitor: MonitorHandle
    var info: VideoModeInfo

    def __init__(out self, monitor: MonitorHandle, info: VideoModeInfo):
        self.monitor = monitor.copy()
        self.info = info.copy()

    def size(self) -> PhysicalSize[DType.uint32]:
        return self.info.size.copy()

    def bit_depth(self) -> UInt16:
        return self.info.bit_depth

    def refresh_rate_millihertz(self) -> UInt32:
        return self.info.refresh_rate_millihertz

    def get_monitor(self) -> MonitorHandle:
        return self.monitor.copy()

    def __eq__(self, other: Self) -> Bool:
        return self.monitor == other.monitor and self.info == other.info
