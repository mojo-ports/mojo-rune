# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/blame.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: the constants, UnsupportedReason, UnsupportedHit, PixelContribution and PixelAttribution
# data types. `blame_pixel` / `blame_pixel_with_limit` live in scan.mojo, with the per-primitive
# predicates in support.mojo.

from std.testing import TestSuite, assert_equal, assert_true, assert_false


# Default maximum contributors retained per pixel query (keeps the topmost draws).
comptime DEFAULT_MAX_CONTRIBUTORS: Int = 32
# Hard ceiling on `max_contributors` to keep auxiliary storage strictly bounded.
comptime MAX_CONTRIBUTORS_LIMIT: Int = 256
# Hard ceiling on unsupported-primitive diagnostics recorded for a single pixel query.
comptime MAX_UNSUPPORTED_HITS: Int = 64


enum UnsupportedReason(Copyable, ImplicitlyCopyable, Equatable):
    # Image draw (`kind == 7`), not implemented in `rune-ref`.
    case Image
    # Backdrop blur (`kind == 13`), requires a neighborhood readback of prior pixels.
    case BackdropBlur
    # Blurred layer (`kind == 8` with `params[2] != 0`), requires a filter neighborhood buffer.
    case LayerBlur
    # Compositor effect slot / custom shader (`kind == 12`).
    case CustomShader
    # Non-inline isolated/cached/faded/masked layer (`kind == 8`) requiring an offscreen buffer.
    case IsolatedLayer
    # Rotated or affine-transformed layer (`kind == 8`) requiring bilinear 2x2 compositing.
    case TransformedLayer
    # Conic gradient (`kind == 11` with `uv[2] < 0`), unimplemented in `rune-ref`.
    case ConicGradient
    # Glyph draw (`kind == 2`) with a missing/malformed atlas buffer or invalid gamma parameter.
    case InvalidAtlas
    # Layer nesting exceeded `MAX_LAYER_DEPTH`.
    case LayerDepthExceeded
    # Layer open (`kind == 8`) and close (`kind == 9`) tags were unbalanced.
    case UnbalancedLayer
    # Primitive carried a non-finite (`NaN`/`Inf`) coordinate or parameter.
    case NonFinitePrimitive
    # Unrecognized primitive kind.
    case UnknownKind


struct UnsupportedHit(Copyable, Movable):
    """One unsupported primitive whose scope or bounds intersected the queried pixel."""

    var index: Int
    var node: UInt32
    var source: String
    var kind: UInt32
    var reason: UnsupportedReason

    def __init__(
        out self,
        index: Int,
        node: UInt32,
        var source: String,
        kind: UInt32,
        reason: UnsupportedReason,
    ):
        self.index = index
        self.node = node
        self.source = source^
        self.kind = kind
        self.reason = reason


struct PixelContribution(Copyable, Movable):
    """One nonzero-alpha flat primitive contribution at (x, y)."""

    # Index into the scene's primitives.
    var index: Int
    var node: UInt32
    var source: String
    var kind: UInt32
    # Premultiplied linear RGBA output of `shader::fragment` at (x + 0.5, y + 0.5).
    var premul_rgba: SIMD[DType.float32, 4]
    # Straight alpha (`premul_rgba[3]`, strictly > 0.0).
    var alpha: Float32
    # True when `alpha >= 1.0 - 1e-6` (effectively hides prior draws under source-over).
    var opaque: Bool

    def __init__(
        out self,
        index: Int,
        node: UInt32,
        var source: String,
        kind: UInt32,
        premul_rgba: SIMD[DType.float32, 4],
        alpha: Float32,
        opaque: Bool,
    ):
        self.index = index
        self.node = node
        self.source = source^
        self.kind = kind
        self.premul_rgba = premul_rgba
        self.alpha = alpha
        self.opaque = opaque


struct PixelAttribution(Copyable, Movable):
    """Result of a single-point scoped pixel attribution query."""

    var x: UInt32
    var y: UInt32
    # False when (x, y) lies outside 0..width x 0..height.
    var in_bounds: Bool
    # True only when (x, y) is in bounds AND zero unsupported primitives intersected (x, y).
    var complete: Bool
    # Single-pixel sRGB RGBA8 result across evaluated supported flat draws.
    var resolved_rgba: SIMD[DType.uint8, 4]
    # Last nonzero-alpha supported contributor. Always exact even when max_contributors == 0.
    var last_contributor: Optional[PixelContribution]
    # True when `last_contributor` has 0.0 < alpha < 1.0.
    var translucent_top: Bool
    # Total nonzero-alpha supported contributors encountered at (x, y) before capping.
    var total_contributors: Int
    # Up to max_contributors topmost contributors in back-to-front draw order.
    var contributors: List[PixelContribution]
    # True when total_contributors > contributors.len().
    var contributors_truncated: Bool
    # Number of earliest contributors evicted to honor max_contributors.
    var dropped_contributors: Int
    # Bounded list of unsupported primitives intersecting (x, y).
    var unsupported: List[UnsupportedHit]
    # Total unsupported hits encountered (may exceed unsupported.len()).
    var total_unsupported: Int
    # True when total_unsupported > unsupported.len().
    var unsupported_truncated: Bool

    def __init__(
        out self,
        x: UInt32,
        y: UInt32,
        in_bounds: Bool,
        complete: Bool,
        resolved_rgba: SIMD[DType.uint8, 4],
        var last_contributor: Optional[PixelContribution],
        translucent_top: Bool,
        total_contributors: Int,
        var contributors: List[PixelContribution],
        contributors_truncated: Bool,
        dropped_contributors: Int,
        var unsupported: List[UnsupportedHit],
        total_unsupported: Int,
        unsupported_truncated: Bool,
    ):
        self.x = x
        self.y = y
        self.in_bounds = in_bounds
        self.complete = complete
        self.resolved_rgba = resolved_rgba
        self.last_contributor = last_contributor^
        self.translucent_top = translucent_top
        self.total_contributors = total_contributors
        self.contributors = contributors^
        self.contributors_truncated = contributors_truncated
        self.dropped_contributors = dropped_contributors
        self.unsupported = unsupported^
        self.total_unsupported = total_unsupported
        self.unsupported_truncated = unsupported_truncated


def test_limits_match_the_rust_constants() raises:
    assert_equal(DEFAULT_MAX_CONTRIBUTORS, 32)
    assert_equal(MAX_CONTRIBUTORS_LIMIT, 256)
    assert_equal(MAX_UNSUPPORTED_HITS, 64)
    assert_true(DEFAULT_MAX_CONTRIBUTORS <= MAX_CONTRIBUTORS_LIMIT)


def test_unsupported_reason_variants_are_distinct() raises:
    assert_true(UnsupportedReason.Image == UnsupportedReason.Image)
    assert_false(UnsupportedReason.Image == UnsupportedReason.BackdropBlur)
    assert_false(UnsupportedReason.ConicGradient == UnsupportedReason.UnknownKind)


def test_unsupported_hit_keeps_its_fields() raises:
    var hit = UnsupportedHit(3, 9, "blur.rs", 13, UnsupportedReason.BackdropBlur)
    assert_equal(hit.index, 3)
    assert_equal(hit.node, 9)
    assert_equal(hit.source, "blur.rs")
    assert_equal(hit.kind, 13)
    assert_true(hit.reason == UnsupportedReason.BackdropBlur)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
