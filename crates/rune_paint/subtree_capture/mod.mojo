# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU-free subtree-capture helpers: capture byte and tile planning, cached-layer tile-grid
geometry, the unit-aligned image predicate, and the constants they use.

The container and draw descriptors are in `capture.mojo`; culling is in `cull/`; the RGBA
conversion is in `subtree_rgba.mojo` (kept flat, see that file).

Deviations from upstream:
- `try_alloc_capture_rgba` is not ported: a Mojo `List` allocation aborts on failure rather than
  returning `Err`, and the Rust `Result` has no caller that can act on it here.
- `TileGrid.cols` and `TileGrid.rows` are always present (upstream includes them only under
  `cfg(test)` or the `test-hooks` feature).
- `TileGrid::visible_tiles` returns a `List[TilePlacement]` instead of an iterator.
- `tiled_cache_resident` takes a `Dict[UInt64, ResidentTileEntry]`.
"""
from std.collections import Dict
from std.math import ceil, floor, isfinite
from std.memory import bitcast
from rune_paint.instance import Instance, Kind, NO_CLIP
from rune_paint.shader_consts import CONTINUOUS_K, IMAGE_FLAG_NEAREST
from rune_paint.types import V4, round_away
from rune_paint.subtree_capture.capture import CaptureTile

comptime MAX_SUBTREE_CAPTURE_BYTES: UInt64 = 256 * 1024 * 1024
comptime MAX_CAPTURE_TILES: Int = 256

# Maximum width or height of a cached subtree's offscreen texture in device pixels (non-wasm).
comptime MAX_CACHE_DIM: UInt32 = 4096
comptime CACHE_TILE_SIZE: UInt32 = 512
comptime MAX_TILED_CACHE_DIM: UInt32 = 1 << 18
comptime MAX_TILED_COORD: Float32 = Float32(1 << 19)
comptime MAX_VISIBLE_TILES_PER_LAYER: Int = 256
comptime TILE_BUCKET: UInt32 = 64

comptime LCD_MEAN_EPSILON: Float32 = 1.0e-5
comptime MAX_UNIT_SPAN: Float32 = 16384.0
comptime MAX_CLAMPED_ORIGIN: Float32 = 1048576.0
comptime MAX_WRAPPED_COORD: Float32 = 65536.0
comptime UNIT_SPAN_EPS: Float32 = 1.0 / 4096.0
comptime MAX_IMAGE_FLAGS: Float32 = 255.0
comptime MAX_WRAP_PARAM: Float32 = 16.0


def checked_capture_bytes(width: UInt32, height: UInt32, max_bytes: UInt64) -> Optional[Int]:
    """`width * height * 4` without overflow, or `None` when zero, overflowing, or above `max_bytes`."""
    if width == 0 or height == 0:
        return None
    var bytes = UInt64(width) * UInt64(height) * 4
    if bytes > max_bytes:
        return None
    return Int(bytes)


@fieldwise_init
struct CaptureTilePlan(Copyable, Movable):
    var tiles: List[CaptureTile]
    var total_bytes: Int


def plan_capture_tiles(width: UInt32, height: UInt32, max_dim: UInt32, max_bytes: UInt64) raises -> CaptureTilePlan:
    """Splits a `(width, height)` device-pixel target into row-major tiles whose edges each fit in
    `1..=max_dim`. Raises for zero sizes, byte counts above `min(max_bytes, 256 MiB)`, or plans
    needing more than `MAX_CAPTURE_TILES` tiles."""
    if width == 0 or height == 0:
        raise Error("subtree capture has zero size")
    var tile_dim = max(max_dim, UInt32(1))
    var cap = min(max_bytes, MAX_SUBTREE_CAPTURE_BYTES)
    var total = checked_capture_bytes(width, height, cap)
    if not total:
        raise Error("subtree capture (" + String(width) + "x" + String(height) + ") exceeds capture byte limit " + String(cap))
    var cols = Int((width + tile_dim - 1) // tile_dim)
    var rows = Int((height + tile_dim - 1) // tile_dim)
    var count = cols * rows
    if count > MAX_CAPTURE_TILES:
        raise Error(
            "subtree capture (" + String(width) + "x" + String(height)
            + ") requires too many tiles for GPU max texture size " + String(tile_dim)
        )
    var tiles = List[CaptureTile]()
    var y: UInt32 = 0
    while y < height:
        var th = min(height - y, tile_dim)
        var x: UInt32 = 0
        while x < width:
            var tw = min(width - x, tile_dim)
            tiles.append(CaptureTile(x, y, tw, th))
            x += tw
        y += th
    return CaptureTilePlan(tiles^, total.value())


def blit_capture_tile(
    mut dst: List[UInt8], full_width: UInt32, full_height: UInt32, tile: CaptureTile, src: List[UInt8]
) -> Bool:
    """Copies one tightly packed RGBA8 tile into a full `(full_width, full_height)` RGBA8 buffer.
    Returns `False` on any out-of-bounds or length-mismatched input without writing."""
    var x_end64 = UInt64(tile.x) + UInt64(tile.width)
    var y_end64 = UInt64(tile.y) + UInt64(tile.height)
    if x_end64 > UInt64(full_width) or y_end64 > UInt64(full_height):
        return False
    var dst_stride = Int(full_width) * 4
    var dst_need = dst_stride * Int(full_height)
    if tile.width == 0 or tile.height == 0:
        return len(dst) == dst_need and len(src) == 0
    var src_row = Int(tile.width) * 4
    var src_need = src_row * Int(tile.height)
    if len(dst) != dst_need or len(src) != src_need:
        return False
    var dst_x_off = Int(tile.x) * 4
    for row in range(Int(tile.height)):
        var src_start = row * src_row
        var dst_start = (Int(tile.y) + row) * dst_stride + dst_x_off
        for i in range(src_row):
            dst[dst_start + i] = src[src_start + i]
    return True


def is_scissor_clip(clip: V4, fade: SIMD[DType.uint32, 4]) -> Bool:
    """Whether a layer's clip can be a hardware scissor: unclipped, or an integer-aligned square
    rectangle with no fade."""
    var unclipped = clip[0] == NO_CLIP[0] and clip[1] == NO_CLIP[1] and clip[2] == NO_CLIP[2] and clip[3] == NO_CLIP[3]
    if unclipped:
        return True
    if fade != SIMD[DType.uint32, 4](0):
        return False
    for k in range(4):
        var v = clip[k]
        if not (abs(v - round_away(v)) < 1.0e-3):
            return False
    return True


def corner_extent(radius: Float32) -> Float32:
    """Signed corner-curve extent in device pixels."""
    if radius < 0.0:
        return -radius * CONTINUOUS_K
    return radius


def can_tile_cache_bounds(edges: V4) -> Bool:
    """`True` when `edges` (`[x0, y0, x1, y1]`, device px) are finite, non-empty, within
    `MAX_TILED_COORD`, and within `MAX_TILED_CACHE_DIM` per axis."""
    for k in range(4):
        if not isfinite(edges[k]) or abs(edges[k]) > MAX_TILED_COORD:
            return False
    var w = edges[2] - edges[0]
    var h = edges[3] - edges[1]
    return w > 0.0 and h > 0.0 and w <= Float32(MAX_TILED_CACHE_DIM) and h <= Float32(MAX_TILED_CACHE_DIM)


def pack_tile_coord(col: UInt32, row: UInt32) -> UInt64:
    """Packs `(col, row)` into a sortable `UInt64` in row-major order (`row` in the high 32 bits)."""
    return (UInt64(row) << 32) | UInt64(col)


@fieldwise_init
struct TileKey(Copyable, ImplicitlyCopyable, Equatable):
    var node: UInt64
    var sig: UInt64
    var col: UInt32
    var row: UInt32


@fieldwise_init
struct TilePlacement(Copyable, ImplicitlyCopyable, Equatable):
    """One visible tile in window device pixels with its 64-px bucket size."""

    var col: UInt32
    var row: UInt32
    var rect: V4
    var bucket: SIMD[DType.uint32, 2]


@fieldwise_init
struct TileGrid(Copyable, ImplicitlyCopyable):
    """Pure geometric layout of a tiled layer's grid and visible tile window."""

    var origin: SIMD[DType.float32, 2]
    var layer_size: SIMD[DType.uint32, 2]
    var tile_size: UInt32
    var cols: UInt32
    var rows: UInt32
    var col_start: UInt32
    var col_end: UInt32
    var row_start: UInt32
    var row_end: UInt32

    @staticmethod
    def effective_tile_size(max_dim: UInt32) -> Optional[UInt32]:
        """Tile edge length usable under `max_dim` (64-px aligned, up to `CACHE_TILE_SIZE`)."""
        if max_dim < TILE_BUCKET:
            return None
        var aligned = (max_dim // TILE_BUCKET) * TILE_BUCKET
        if aligned < CACHE_TILE_SIZE:
            return aligned
        return CACHE_TILE_SIZE

    @staticmethod
    def compute(edges: V4, vis: V4, tile_size: UInt32) -> Optional[TileGrid]:
        """A layer's tile grid and the subset of tiles intersecting `vis`."""
        if tile_size < TILE_BUCKET or tile_size % TILE_BUCKET != 0:
            return None
        for k in range(4):
            if not isfinite(vis[k]):
                return None
        var snapped = V4(floor(edges[0]), floor(edges[1]), ceil(edges[2]), ceil(edges[3]))
        if not can_tile_cache_bounds(snapped):
            return None
        var layer_w = UInt32(snapped[2] - snapped[0])
        var layer_h = UInt32(snapped[3] - snapped[1])
        if layer_w == 0 or layer_h == 0:
            return None
        var cols = (layer_w + tile_size - 1) // tile_size
        var rows = (layer_h + tile_size - 1) // tile_size
        var ix0 = _clamp(vis[0], snapped[0], snapped[2])
        var iy0 = _clamp(vis[1], snapped[1], snapped[3])
        var ix1 = _clamp(vis[2], snapped[0], snapped[2])
        var iy1 = _clamp(vis[3], snapped[1], snapped[3])
        var col_start: UInt32 = 0
        var col_end: UInt32 = 0
        var row_start: UInt32 = 0
        var row_end: UInt32 = 0
        if not (ix1 <= ix0 or iy1 <= iy0):
            var lx0 = UInt32(max(floor(ix0 - snapped[0]), 0.0))
            var ly0 = UInt32(max(floor(iy0 - snapped[1]), 0.0))
            var lx1 = UInt32(_clamp(ceil(ix1 - snapped[0]), 0.0, Float32(layer_w)))
            var ly1 = UInt32(_clamp(ceil(iy1 - snapped[1]), 0.0, Float32(layer_h)))
            if not (lx1 <= lx0 or ly1 <= ly0):
                col_start = lx0 // tile_size
                col_end = min((lx1 + tile_size - 1) // tile_size, cols)
                row_start = ly0 // tile_size
                row_end = min((ly1 + tile_size - 1) // tile_size, rows)
        return TileGrid(
            SIMD[DType.float32, 2](snapped[0], snapped[1]),
            SIMD[DType.uint32, 2](layer_w, layer_h),
            tile_size, cols, rows, col_start, col_end, row_start, row_end,
        )

    def visible_count(self) -> Int:
        var cs = Int(self.col_end) - Int(self.col_start)
        var rs = Int(self.row_end) - Int(self.row_start)
        if cs <= 0 or rs <= 0:
            return 0
        return cs * rs

    def placement(self, col: UInt32, row: UInt32) -> TilePlacement:
        var tx0 = col * self.tile_size
        var ty0 = row * self.tile_size
        var tx1 = min(tx0 + self.tile_size, self.layer_size[0])
        var ty1 = min(ty0 + self.tile_size, self.layer_size[1])
        var tw = tx1 - tx0 if tx1 > tx0 else UInt32(0)
        var th = ty1 - ty0 if ty1 > ty0 else UInt32(0)
        return TilePlacement(
            col, row,
            V4(self.origin[0] + Float32(tx0), self.origin[1] + Float32(ty0), Float32(tw), Float32(th)),
            SIMD[DType.uint32, 2](_next_multiple_64(tw), _next_multiple_64(th)),
        )

    def visible_tiles(self) -> List[TilePlacement]:
        """Visible tiles in deterministic row-major order."""
        var out = List[TilePlacement]()
        for row in range(Int(self.row_start), Int(self.row_end)):
            for col in range(Int(self.col_start), Int(self.col_end)):
                out.append(self.placement(UInt32(col), UInt32(row)))
        return out^


def _next_multiple_64(v: UInt32) -> UInt32:
    return ((v + TILE_BUCKET - 1) // TILE_BUCKET) * TILE_BUCKET


def _clamp(v: Float32, lo: Float32, hi: Float32) -> Float32:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def all_visible_tiles_resident(sorted_coords: List[UInt64], grid: TileGrid) -> Bool:
    """`True` when every visible tile in `grid` appears in sorted `sorted_coords`."""
    if grid.visible_count() == 0:
        return False
    var span = Int(grid.col_end) - Int(grid.col_start)
    for row in range(Int(grid.row_start), Int(grid.row_end)):
        var first = pack_tile_coord(grid.col_start, UInt32(row))
        var pos = -1
        var lo = 0
        var hi = len(sorted_coords)
        while lo < hi:
            var mid = (lo + hi) // 2
            if sorted_coords[mid] < first:
                lo = mid + 1
            else:
                hi = mid
        if lo < len(sorted_coords) and sorted_coords[lo] == first:
            pos = lo
        if pos < 0:
            return False
        if pos + span > len(sorted_coords):
            return False
        for offset in range(1, span):
            if sorted_coords[pos + offset] != first + UInt64(offset):
                return False
    return True


struct ResidentTileEntry(Copyable, Movable):
    """`(sig, tile_size, layer_size, sorted packed tile coords)` for a resident cache node."""

    var sig: UInt64
    var tile_size: UInt32
    var res_size: SIMD[DType.uint32, 2]
    var coords: List[UInt64]

    def __init__(
        out self, sig: UInt64, tile_size: UInt32, res_size: SIMD[DType.uint32, 2], var coords: List[UInt64]
    ):
        self.sig = sig
        self.tile_size = tile_size
        self.res_size = res_size
        self.coords = coords^

    def __copyinit__(out self, existing: Self):
        self.sig = existing.sig
        self.tile_size = existing.tile_size
        self.res_size = existing.res_size
        self.coords = existing.coords.copy()


def tiled_cache_resident(
    map: Dict[UInt64, ResidentTileEntry], node: UInt64, sig: UInt64, edges: V4, vis: V4
) -> Bool:
    """Whether every tile of `(node, sig)` intersecting `vis` is currently resident on the GPU."""
    if node not in map:
        return False
    var entry: ResidentTileEntry
    try:
        entry = map[node].copy()
    except:
        return False
    if entry.sig != sig:
        return False
    var grid_opt = TileGrid.compute(edges, vis, entry.tile_size)
    if not grid_opt:
        return False
    var grid = grid_opt.value()
    return (
        grid.layer_size == entry.res_size
        and grid.visible_count() <= MAX_VISIBLE_TILES_PER_LAYER
        and all_visible_tiles_resident(entry.coords, grid)
    )


def _is_whole_finite(v: Float32) -> Bool:
    return isfinite(v) and v == floor(v)


def is_unit_aligned_image(inst: Instance) -> Bool:
    """Whether `inst` is a `Kind::Image` aligned 1:1 with the device-pixel grid, so single-tap
    nearest sampling matches bilinear sampling at every half-integer pixel centre."""
    var k = inst.kind()
    if not k or k.value() != Kind.Image or inst.spatial_id() != 0:
        return False
    if not (inst.params[2] >= 0.0 and inst.params[2] <= MAX_IMAGE_FLAGS):
        return False
    if not (inst.params[3] >= 0.0 and inst.params[3] <= MAX_WRAP_PARAM):
        return False
    var wrap = UInt32(inst.params[3] + 0.5)
    var uv = inst.uv
    if (
        not _is_whole_finite(uv[0]) or not _is_whole_finite(uv[1])
        or uv[0] < 0.0 or uv[1] < 0.0
        or uv[0] > MAX_CLAMPED_ORIGIN or uv[1] > MAX_CLAMPED_ORIGIN
        or not isfinite(uv[2]) or not isfinite(uv[3])
    ):
        return False
    var r = inst.rect
    if wrap <= 1:
        return (
            _is_whole_finite(r[0]) and _is_whole_finite(r[1]) and _is_whole_finite(r[2]) and _is_whole_finite(r[3])
            and abs(r[0]) <= MAX_CLAMPED_ORIGIN and abs(r[1]) <= MAX_CLAMPED_ORIGIN
            and r[2] >= 1.0 and r[2] <= MAX_UNIT_SPAN and r[3] >= 1.0 and r[3] <= MAX_UNIT_SPAN
            and abs(uv[2] - r[2]) <= UNIT_SPAN_EPS and abs(uv[3] - r[3]) <= UNIT_SPAN_EPS
        )
    var b = inst.border
    return (
        _is_whole_finite(b[0]) and _is_whole_finite(b[1]) and _is_whole_finite(b[2]) and _is_whole_finite(b[3])
        and b[2] >= 1.0 and b[2] <= MAX_UNIT_SPAN and b[3] >= 1.0 and b[3] <= MAX_UNIT_SPAN
        and uv[2] == b[2] and uv[3] == b[3]
        and abs(b[0]) <= MAX_WRAPPED_COORD and abs(b[1]) <= MAX_WRAPPED_COORD
        and isfinite(r[0]) and isfinite(r[1]) and isfinite(r[2]) and isfinite(r[3])
        and abs(r[0]) <= MAX_WRAPPED_COORD and abs(r[1]) <= MAX_WRAPPED_COORD
        and abs(r[0] + r[2]) <= MAX_WRAPPED_COORD and abs(r[1] + r[3]) <= MAX_WRAPPED_COORD
    )


def is_promotable_unit_image(inst: Instance) -> Bool:
    """Whether `inst` is a 1:1 device-pixel-aligned `Kind::Image` whose `IMAGE_FLAG_NEAREST` bit
    is unset and should be promoted on GPU upload."""
    return is_unit_aligned_image(inst) and (UInt32(inst.params[2] + 0.5) & IMAGE_FLAG_NEAREST) == 0
