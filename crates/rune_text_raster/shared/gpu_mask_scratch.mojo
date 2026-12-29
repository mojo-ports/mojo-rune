# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/windfoil/cold.rs (GpuMaskScratch)
#   and crates/rune-text-raster/src/raster/macos/hint.rs (HintMetrics struct only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GpuMaskScratch: reusable scratch state for batch `Residency::GpuMask` reconstruction. It shares
one bounded outline store, one coverage byte buffer, and small per-face caches across all the
masks it rebuilds.

Ported here: the struct, its `default`, `unbounded` and `with_max_rows` constructors, and
`store_generation`. Also `HintMetrics` (the macOS hint struct, as plain data only; its
`eval` and transform code stay out) and the two cache key structs.

Not ported (needs later parts):
- `reconstruct_gpu_mask_with_scratch` and `reconstruct_gpu_mask_inner` need the 52.8 and 52.9
  bodies (glyph rebuild and CoreGraphics hint source), so they stay out.
- `CgHintSource` and `MaskReadback` belong to those bodies and stay out.

Deviations:
- The Rust `FxHashMap` maps become Mojo `Dict` with a `Hashable` key struct. Only keyed lookups
  use them, so iteration order is never observable and the hasher choice does not change output.
- `Vec<[u32; 4]>` becomes `List[SIMD[DType.uint32, 4]]` (the `Texel` alias).
- `Vec<u8>` becomes `List[UInt8]`.
- `Option<HintMetrics>` becomes `Optional[HintMetrics]`.
"""

from std.hash import Hashable, Hasher
from rune_text_raster.outline.store.mod import OutlineStore
from rune_text_raster.shared.face_kind import FaceKind


comptime TEXELS_LIMIT_ROWS: UInt32 = 64
"""Scratch texels are capped at 64 rows (1 MiB). Past that the store resets in place, or falls
back to a one-shot full-capacity store for one complex outline."""


struct HintMetrics(Copyable, ImplicitlyCopyable, Equatable):
    """The font's metrics for macOS hinting: `upem` is the em size; `x_height` and `cap_height`
    are the heights of 'x' and 'X' (not the OS/2 fields); `max_y` is the font bounding box's top;
    `stem_height` is the descriptor's stemH (0 for TrueType)."""

    var upem: Float64
    var x_height: Float64
    var cap_height: Float64
    var max_y: Float64
    var stem_height: Float64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.upem == other.upem and self.x_height == other.x_height
            and self.cap_height == other.cap_height and self.max_y == other.max_y
            and self.stem_height == other.stem_height
        )


@fieldwise_init
struct FaceKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """A face's (font data id, face index) key."""

    var font: UInt64
    var index: UInt32

    def __eq__(self, other: Self) -> Bool:
        return self.font == other.font and self.index == other.index

    def __hash__[H: Hasher](self, mut hasher: H):
        self.font.__hash__(hasher)
        self.index.__hash__(hasher)


@fieldwise_init
struct HintKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """A face's (font data id, face index, coords key) key for the hint metrics cache."""

    var font: UInt64
    var index: UInt32
    var coords: UInt64

    def __eq__(self, other: Self) -> Bool:
        return self.font == other.font and self.index == other.index and self.coords == other.coords

    def __hash__[H: Hasher](self, mut hasher: H):
        self.font.__hash__(hasher)
        self.index.__hash__(hasher)
        self.coords.__hash__(hasher)


struct GpuMaskScratch(Movable):
    """Reusable scratch for GPU mask reconstruction (see the module header)."""

    var store: OutlineStore
    var texels: List[SIMD[DType.uint32, 4]]
    var face_kinds: Dict[FaceKey, FaceKind]
    var hint_metrics: Dict[HintKey, Optional[HintMetrics]]
    var bytes: List[UInt8]

    def __init__(out self):
        """`GpuMaskScratch::default`: a store capped at `TEXELS_LIMIT_ROWS` rows, empty caches."""
        var store = OutlineStore()
        store.limit_rows(TEXELS_LIMIT_ROWS)
        self.store = store^
        self.texels = List[SIMD[DType.uint32, 4]]()
        self.face_kinds = Dict[FaceKey, FaceKind]()
        self.hint_metrics = Dict[HintKey, Optional[HintMetrics]]()
        self.bytes = List[UInt8]()

    @staticmethod
    def unbounded() -> GpuMaskScratch:
        """The full-capacity (`MAX_ROWS = 2048`) one-shot scratch used by
        `TextSystem::reconstruct_gpu_mask`: the store keeps its default row budget."""
        return GpuMaskScratch(
            OutlineStore(),
            List[SIMD[DType.uint32, 4]](),
            Dict[FaceKey, FaceKind](),
            Dict[HintKey, Optional[HintMetrics]](),
            List[UInt8](),
        )

    @staticmethod
    def with_max_rows(rows: UInt32) -> GpuMaskScratch:
        """A default scratch whose store is limited to `rows` rows (test hook)."""
        var scratch = GpuMaskScratch()
        scratch.store.limit_rows(rows)
        return scratch^

    def store_generation(self) -> UInt64:
        """The outline store's generation counter (test hook)."""
        return self.store.generation

    def __init__(
        out self,
        var store: OutlineStore,
        var texels: List[SIMD[DType.uint32, 4]],
        var face_kinds: Dict[FaceKey, FaceKind],
        var hint_metrics: Dict[HintKey, Optional[HintMetrics]],
        var bytes: List[UInt8],
    ):
        self.store = store^
        self.texels = texels^
        self.face_kinds = face_kinds^
        self.hint_metrics = hint_metrics^
        self.bytes = bytes^


def main() raises:
    """Smoke check: the three constructors build empty scratch state with the right row budgets."""
    var d = GpuMaskScratch()
    if d.store_generation() != 0 or len(d.texels) != 0 or len(d.bytes) != 0:
        raise Error("default scratch is not empty")
    if len(d.face_kinds) != 0 or len(d.hint_metrics) != 0:
        raise Error("default caches are not empty")
    if d.store.max_rows != TEXELS_LIMIT_ROWS:
        raise Error("default store is not capped at 64 rows")
    var u = GpuMaskScratch.unbounded()
    if u.store.max_rows == TEXELS_LIMIT_ROWS:
        raise Error("unbounded store should keep the full row budget")
    var m = GpuMaskScratch.with_max_rows(8)
    if m.store.max_rows != 8:
        raise Error("with_max_rows(8) did not limit the store")
    d.face_kinds[FaceKey(1, 0)] = FaceKind.Cjk
    if d.face_kinds[FaceKey(1, 0)] != FaceKind.Cjk:
        raise Error("face kind lookup failed")
    d.hint_metrics[HintKey(1, 0, 0)] = Optional[HintMetrics](None)
    print("gpu_mask_scratch ok")
