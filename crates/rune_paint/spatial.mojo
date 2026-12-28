# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/spatial.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-frame spatial node table ABI: the 48-byte `SpatialNode` and its meta flags.

The `(kind, spatial_id)` codecs for `Instance.params[1]` live in `instance.mojo`
(`pack_kind_spatial`, `unpack_spatial_id`, `unpack_kind_spatial`) and are re-used here.
Rust `[u32; 4]` for `fade` is `U4`; the `impl_pod_zeroable!` marker is not needed in Mojo.
"""
from std.math import floor, isfinite
from std.memory import bitcast
from rune_paint.instance import NO_CLIP, pack_kind_spatial, unpack_spatial_id, unpack_kind_spatial
from rune_paint.types import V4, U4

comptime MAX_SPATIAL_NODES: Int = 256
comptime SPATIAL_TABLE_BYTES: Int = MAX_SPATIAL_NODES * 48

comptime SPATIAL_FLAG_HAS_FADE: UInt32 = 1 << 0
comptime SPATIAL_FLAG_HAS_ROUND_CLIP: UInt32 = 1 << 1
comptime SPATIAL_FLAG_HAS_OPACITY: UInt32 = 1 << 2
comptime SPATIAL_FLAG_FRAC_OFFSET: UInt32 = 1 << 3
comptime SPATIAL_FLAG_FRAC_CLIP: UInt32 = 1 << 4
comptime SPATIAL_FLAG_EXEMPT_FADE: UInt32 = 1 << 5


@always_inline
def _is_integral(x: Float32) -> Bool:
    """Rust `is_finite() && fract() == 0.0`."""
    return isfinite(x) and floor(x) == x


@always_inline
def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


@fieldwise_init
struct SpatialNode(Copyable, ImplicitlyCopyable):
    """One flattened entry of the spatial table (`48 B`, `3 x vec4`).

    `offset` is content-local to window device-pixel offset; `opacity` cumulative (1.0 identity);
    `meta` bits 0..8 are `SPATIAL_FLAG_*`, bits 8..16 `fade_parent`; `clip` is `[x0, y0, x1, y1]`
    in window device pixels; `fade` is the packed soft-fade and signed clip-radius words.
    """
    var offset: SIMD[DType.float32, 2]
    var opacity: Float32
    var meta: UInt32
    var clip: V4
    var fade: U4

    @staticmethod
    def identity() -> SpatialNode:
        """Slot 0 of every table (Rust `SpatialNode::IDENTITY`)."""
        return SpatialNode(SIMD[DType.float32, 2](0.0, 0.0), 1.0, 0, NO_CLIP, U4(0))

    def is_identity(self) -> Bool:
        """True when every field is bit-identical to `identity()` (so `-0.0` is not identity)."""
        var id = SpatialNode.identity()
        return (
            _bits(self.offset[0]) == _bits(id.offset[0])
            and _bits(self.offset[1]) == _bits(id.offset[1])
            and _bits(self.opacity) == _bits(id.opacity)
            and self.meta == id.meta
            and _bits(self.clip[0]) == _bits(id.clip[0])
            and _bits(self.clip[1]) == _bits(id.clip[1])
            and _bits(self.clip[2]) == _bits(id.clip[2])
            and _bits(self.clip[3]) == _bits(id.clip[3])
            and self.fade == id.fade
        )

    def effective_meta(self) -> UInt32:
        """`meta` with flags 0..4 re-derived from the fields, keeping EXEMPT_FADE and fade_parent."""
        comptime PRESERVE: UInt32 = (
            SPATIAL_FLAG_HAS_FADE
            | SPATIAL_FLAG_HAS_ROUND_CLIP
            | SPATIAL_FLAG_HAS_OPACITY
            | SPATIAL_FLAG_FRAC_OFFSET
            | SPATIAL_FLAG_FRAC_CLIP
            | SPATIAL_FLAG_EXEMPT_FADE
            | 0xFF00
        )
        var m = self.meta & PRESERVE
        if (self.fade[0] | self.fade[1] | self.fade[2]) != 0:
            m |= SPATIAL_FLAG_HAS_FADE
        if self.fade[3] != 0:
            m |= SPATIAL_FLAG_HAS_ROUND_CLIP
        if self.opacity != 1.0:
            m |= SPATIAL_FLAG_HAS_OPACITY
        if not _is_integral(self.offset[0]) or not _is_integral(self.offset[1]):
            m |= SPATIAL_FLAG_FRAC_OFFSET
        for k in range(4):
            var e = self.clip[k]
            if not isfinite(e) or floor(e) != e:
                m |= SPATIAL_FLAG_FRAC_CLIP
                break
        return m
