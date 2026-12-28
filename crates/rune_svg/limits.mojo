# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/limits.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unified compile and render budgets, SVGZ gzip decompression, and raster options."""

from std.math import floor, ceil
from rune_deflate.container import GzipLimits, decompress_gzip_stream_with_limits
from rune_deflate.inflate import InflateLimits, InflateScratch

comptime MAX_SVG_BYTES: Int = 32 << 20
comptime MAX_SUB_SVG_BYTES: Int = 256 << 10
comptime MAX_SUB_SVG_DEPTH: Int = 2
comptime MAX_SUB_SVG_COUNT: Int = 32
comptime MAX_SVG_DEPTH: Int = 512
comptime MAX_SUB_SVG_XML_DEPTH: Int = 128
comptime MAX_SVG_NODES: Int = 100_000
comptime MAX_SVG_SIDE: UInt32 = 4096
comptime MAX_SVG_RESOURCE_REFS: Int = 4_096
comptime MAX_SVG_RESOURCE_DEPTH: Int = 32
comptime MAX_SVG_HREF_CHAIN: Int = 64
comptime MAX_SVG_TREF_COUNT: Int = 256
comptime MAX_SVG_TEXT_BYTES: Int = 1 << 20
comptime MAX_SVG_TREF_BYTES: Int = 256 << 10
comptime MAX_CSS_STYLE_BYTES: Int = 64 << 10
comptime MAX_CSS_RULES: Int = 1_024
comptime MAX_CSS_DECLARATIONS: Int = 2_048
comptime MAX_CSS_EXPANDED_DECLARATIONS: Int = 8_192
comptime MAX_CSS_DECL_TERMS: Int = 4_096
comptime MAX_INLINE_STYLE_BYTES: Int = 4 << 10
comptime MAX_INLINE_STYLE_DECLARATIONS: Int = 128
comptime MAX_INLINE_STYLE_TERMS: Int = 256
comptime MAX_TOTAL_INLINE_STYLE_BYTES: Int = 512 << 10
comptime MAX_TOTAL_INLINE_STYLE_DECLARATIONS: Int = 16_384
comptime MAX_CSS_MATCH_BUDGET: Int = 4_000_000
comptime MAX_CSS_SELECTOR_COMPONENTS: Int = 32
comptime MAX_CSS_DESCENDANT_COMBINATORS: Int = 6
comptime DEFAULT_MAX_LAYER_SIDE: UInt32 = 8192
comptime DEFAULT_MAX_ALLOC_BYTES: UInt64 = 256 * 1024 * 1024
comptime DEFAULT_MAX_PIXELS: UInt64 = 8192 * 8192

comptime ERR_PIXEL_BUDGET = "SVG exceeds decoded pixel budget"
comptime ERR_LAYER_RANGE = "SVG layer bounds are out of range"


@fieldwise_init
struct CompileBudget(Copyable, ImplicitlyCopyable, Movable):
    """Live compile and render budget; charges fail with Error(message) once a limit is exceeded."""

    var max_bytes: Int
    var max_xml_depth: Int
    var max_nodes: Int
    var max_resource_refs: Int
    var max_resource_depth: Int
    var max_href_chain: Int
    var max_tref_count: Int
    var max_tref_bytes: Int
    var max_text_bytes: Int
    var max_css_match_work: Int
    var max_sub_svg_depth: Int
    var max_sub_svg_count: Int
    var max_side: UInt32
    var max_pixels: UInt64
    var max_alloc_bytes: UInt64

    var nodes_used: Int
    var resource_refs_used: Int
    var tref_count_used: Int
    var tref_bytes_used: Int
    var text_bytes_used: Int
    var sub_text_bytes_used: Int
    var css_match_work_used: Int
    var inline_style_bytes_used: Int
    var inline_style_decls_used: Int
    var sub_svg_count_used: Int
    var live_alloc_bytes: UInt64
    var peak_alloc_bytes: UInt64
    var alloc_bytes_used: UInt64

    @staticmethod
    def root() -> CompileBudget:
        return CompileBudget(
            max_bytes=MAX_SVG_BYTES,
            max_xml_depth=MAX_SVG_DEPTH,
            max_nodes=MAX_SVG_NODES,
            max_resource_refs=MAX_SVG_RESOURCE_REFS,
            max_resource_depth=MAX_SVG_RESOURCE_DEPTH,
            max_href_chain=MAX_SVG_HREF_CHAIN,
            max_tref_count=MAX_SVG_TREF_COUNT,
            max_tref_bytes=MAX_SVG_TREF_BYTES,
            max_text_bytes=MAX_SVG_TEXT_BYTES,
            max_css_match_work=MAX_CSS_MATCH_BUDGET,
            max_sub_svg_depth=MAX_SUB_SVG_DEPTH,
            max_sub_svg_count=MAX_SUB_SVG_COUNT,
            max_side=DEFAULT_MAX_LAYER_SIDE,
            max_pixels=DEFAULT_MAX_PIXELS,
            max_alloc_bytes=DEFAULT_MAX_ALLOC_BYTES,
            nodes_used=0,
            resource_refs_used=0,
            tref_count_used=0,
            tref_bytes_used=0,
            text_bytes_used=0,
            sub_text_bytes_used=0,
            css_match_work_used=0,
            inline_style_bytes_used=0,
            inline_style_decls_used=0,
            sub_svg_count_used=0,
            live_alloc_bytes=0,
            peak_alloc_bytes=0,
            alloc_bytes_used=0,
        )

    def for_sub_svg(self) -> CompileBudget:
        """Tighter budget derived for an embedded data:image/svg+xml sub-SVG."""
        return CompileBudget(
            max_bytes=min(MAX_SUB_SVG_BYTES, self.max_bytes),
            max_xml_depth=min(MAX_SUB_SVG_XML_DEPTH, self.max_xml_depth),
            max_nodes=_sat_sub(self.max_nodes, self.nodes_used),
            max_resource_refs=_sat_sub(self.max_resource_refs, self.resource_refs_used),
            max_resource_depth=self.max_resource_depth,
            max_href_chain=self.max_href_chain,
            max_tref_count=_sat_sub(self.max_tref_count, self.tref_count_used),
            max_tref_bytes=_sat_sub(min(MAX_SVG_TREF_BYTES, MAX_SUB_SVG_BYTES), self.tref_bytes_used),
            max_text_bytes=_sat_sub(MAX_SUB_SVG_BYTES, self.text_bytes_used),
            max_css_match_work=_sat_sub(self.max_css_match_work, self.css_match_work_used),
            max_sub_svg_depth=self.max_sub_svg_depth,
            max_sub_svg_count=self.max_sub_svg_count,
            max_side=self.max_side,
            max_pixels=self.max_pixels,
            max_alloc_bytes=self.max_alloc_bytes,
            nodes_used=0,
            resource_refs_used=0,
            tref_count_used=0,
            tref_bytes_used=0,
            text_bytes_used=0,
            sub_text_bytes_used=0,
            css_match_work_used=0,
            inline_style_bytes_used=0,
            inline_style_decls_used=0,
            sub_svg_count_used=self.sub_svg_count_used,
            live_alloc_bytes=self.live_alloc_bytes,
            peak_alloc_bytes=self.peak_alloc_bytes,
            alloc_bytes_used=self.alloc_bytes_used,
        )

    def charge_nodes(mut self, n: Int) raises:
        self.nodes_used = _sat_add(self.nodes_used, n)
        if self.nodes_used > self.max_nodes:
            raise Error("SVG exceeds maximum node count of " + String(self.max_nodes))

    def charge_resource_ref(mut self, n: Int) raises:
        self.resource_refs_used = _sat_add(self.resource_refs_used, n)
        if self.resource_refs_used > self.max_resource_refs:
            raise Error(
                "SVG exceeds maximum resource reference count of " + String(self.max_resource_refs)
            )

    def charge_css_work(mut self, work: Int) raises:
        self.css_match_work_used = _sat_add(self.css_match_work_used, work)
        if self.css_match_work_used > self.max_css_match_work:
            raise Error(
                "SVG CSS selector matching exceeds maximum work budget of "
                + String(self.max_css_match_work)
            )

    def charge_inline_style(mut self, bytes: Int, decls: Int) raises:
        self.inline_style_bytes_used = _sat_add(self.inline_style_bytes_used, bytes)
        if self.inline_style_bytes_used > MAX_TOTAL_INLINE_STYLE_BYTES:
            raise Error(
                "SVG inline styles exceed maximum combined size of "
                + String(MAX_TOTAL_INLINE_STYLE_BYTES)
                + " bytes"
            )
        self.inline_style_decls_used = _sat_add(self.inline_style_decls_used, decls)
        if self.inline_style_decls_used > MAX_TOTAL_INLINE_STYLE_DECLARATIONS:
            raise Error(
                "SVG inline styles exceed maximum combined count of "
                + String(MAX_TOTAL_INLINE_STYLE_DECLARATIONS)
                + " declarations"
            )

    def charge_tref(mut self, bytes: Int) raises:
        self.tref_count_used = _sat_add(self.tref_count_used, 1)
        if self.tref_count_used > self.max_tref_count:
            raise Error("SVG exceeds maximum <tref> count of " + String(self.max_tref_count))
        self.tref_bytes_used = _sat_add(self.tref_bytes_used, bytes)
        if self.tref_bytes_used > self.max_tref_bytes:
            raise Error(
                "SVG <tref> text exceeds maximum budget of " + String(self.max_tref_bytes) + " bytes"
            )
        self.charge_text_bytes(bytes)

    def charge_text_bytes(mut self, bytes: Int) raises:
        self.text_bytes_used = _sat_add(self.text_bytes_used, bytes)
        if self.text_bytes_used > self.max_text_bytes:
            raise Error(
                "SVG text content exceeds maximum budget of " + String(self.max_text_bytes) + " bytes"
            )

    def charge_text_bytes_at_depth(mut self, bytes: Int, sub_depth: Int) raises:
        if sub_depth > 0:
            self.sub_text_bytes_used = _sat_add(self.sub_text_bytes_used, bytes)
            if self.sub_text_bytes_used > MAX_SUB_SVG_BYTES:
                raise Error(
                    "SVG sub-document text content exceeds maximum budget of "
                    + String(MAX_SUB_SVG_BYTES)
                    + " bytes"
                )
        self.charge_text_bytes(bytes)

    def tighten_for_render(self, caller: CompileBudget) raises -> CompileBudget:
        """Combines compile-time charges in self with caller's ceilings (tighter bound wins)."""
        var out = self
        out.max_bytes = min(self.max_bytes, caller.max_bytes)
        out.max_xml_depth = min(self.max_xml_depth, caller.max_xml_depth)
        out.max_nodes = min(self.max_nodes, caller.max_nodes)
        out.max_resource_refs = min(self.max_resource_refs, caller.max_resource_refs)
        out.max_resource_depth = min(self.max_resource_depth, caller.max_resource_depth)
        out.max_href_chain = min(self.max_href_chain, caller.max_href_chain)
        out.max_tref_count = min(self.max_tref_count, caller.max_tref_count)
        out.max_tref_bytes = min(self.max_tref_bytes, caller.max_tref_bytes)
        out.max_text_bytes = min(self.max_text_bytes, caller.max_text_bytes)
        out.max_css_match_work = min(self.max_css_match_work, caller.max_css_match_work)
        out.max_sub_svg_depth = min(self.max_sub_svg_depth, caller.max_sub_svg_depth)
        out.max_sub_svg_count = min(self.max_sub_svg_count, caller.max_sub_svg_count)
        out.max_side = min(self.max_side, caller.max_side)
        out.max_pixels = min(self.max_pixels, caller.max_pixels)
        out.max_alloc_bytes = min(self.max_alloc_bytes, caller.max_alloc_bytes)
        if out.nodes_used > out.max_nodes:
            raise Error("SVG exceeds maximum node count of " + String(out.max_nodes))
        if out.resource_refs_used > out.max_resource_refs:
            raise Error(
                "SVG exceeds maximum resource reference count of " + String(out.max_resource_refs)
            )
        if out.tref_count_used > out.max_tref_count:
            raise Error("SVG exceeds maximum <tref> count of " + String(out.max_tref_count))
        if out.tref_bytes_used > out.max_tref_bytes:
            raise Error(
                "SVG <tref> text exceeds maximum budget of " + String(out.max_tref_bytes) + " bytes"
            )
        if out.text_bytes_used > out.max_text_bytes:
            raise Error(
                "SVG text content exceeds maximum budget of " + String(out.max_text_bytes) + " bytes"
            )
        if out.css_match_work_used > out.max_css_match_work:
            raise Error(
                "SVG CSS selector matching exceeds maximum work budget of "
                + String(out.max_css_match_work)
            )
        if out.sub_svg_count_used > out.max_sub_svg_count:
            raise Error(
                "SVG exceeds maximum embedded sub-SVG count of " + String(out.max_sub_svg_count)
            )
        if (
            out.live_alloc_bytes > out.max_alloc_bytes
            or out.peak_alloc_bytes > out.max_alloc_bytes
            or out.alloc_bytes_used > out.max_alloc_bytes * 4
        ):
            raise Error(ERR_PIXEL_BUDGET)
        return out

    def fits_surface(self, w: UInt32, h: UInt32) -> Bool:
        if w == 0 or h == 0 or w > self.max_side or h > self.max_side:
            return False
        var pixels = UInt64(w) * UInt64(h)
        if pixels > self.max_pixels:
            return False
        return pixels * 4 <= self.max_alloc_bytes

    def charge_pixmap(mut self, w: UInt32, h: UInt32) raises -> UInt64:
        """Charges a live w x h x 4 raster allocation; returns the charged byte count."""
        if w == 0 or h == 0 or w > self.max_side or h > self.max_side:
            raise Error(ERR_PIXEL_BUDGET)
        var pixels = UInt64(w) * UInt64(h)
        if pixels > self.max_pixels:
            raise Error(ERR_PIXEL_BUDGET)
        var bytes = pixels * 4
        self.charge_bytes(bytes)
        return bytes

    def charge_bytes(mut self, bytes: UInt64) raises:
        var next_live = self.live_alloc_bytes + bytes
        if next_live < self.live_alloc_bytes or next_live > self.max_alloc_bytes:
            raise Error(ERR_PIXEL_BUDGET)
        var churn_cap = self.max_alloc_bytes * 4
        var next_cum = self.alloc_bytes_used + bytes
        if next_cum < self.alloc_bytes_used or next_cum > churn_cap:
            raise Error(ERR_PIXEL_BUDGET)
        self.live_alloc_bytes = next_live
        if next_live > self.peak_alloc_bytes:
            self.peak_alloc_bytes = next_live
        self.alloc_bytes_used = next_cum

    def release_bytes(mut self, bytes: UInt64):
        if bytes >= self.live_alloc_bytes:
            self.live_alloc_bytes = 0
        else:
            self.live_alloc_bytes -= bytes


def checked_layer_rect(x: Float32, y: Float32, w: Float32, h: Float32, pad: Int32) raises -> SIMD[DType.int32, 4]:
    """Integer layer bounds [l, t, r, b] grown by pad on each side."""
    if not (_fin(x) and _fin(y) and _fin(w) and _fin(h)):
        raise Error("SVG layer size is invalid")
    var x0 = floor(x)
    var y0 = floor(y)
    var x1 = ceil(x + w)
    var y1 = ceil(y + h)
    comptime MIN_I32 = Float32(-2147483648.0)
    comptime MAX_I32 = Float32(2147483520.0)
    if (
        x0 < MIN_I32 or x0 > MAX_I32 or y0 < MIN_I32 or y0 > MAX_I32
        or x1 < MIN_I32 or x1 > MAX_I32 or y1 < MIN_I32 or y1 > MAX_I32
    ):
        raise Error(ERR_LAYER_RANGE)
    var l = Int32(x0) - pad
    var t = Int32(y0) - pad
    var r = Int32(x1) + pad
    var b = Int32(y1) + pad
    if r - l <= 0 or b - t <= 0:
        raise Error(ERR_LAYER_RANGE)
    return SIMD[DType.int32, 4](l, t, r, b)


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) < Float32(3.4028234663852886e38)


def _sat_add(a: Int, b: Int) -> Int:
    var s = a + b
    if s < a:
        return Int.max
    return s


def _sat_sub(a: Int, b: Int) -> Int:
    if b >= a:
        return 0
    return a - b


@fieldwise_init
struct SvgOptions(Copyable, ImplicitlyCopyable, Movable):
    """Options controlling SVG compilation and rasterization.

    The text font set is not carried yet (text step). Raster decode is a flag (see decode_rasters).
    """

    var budget: CompileBudget
    var current_color: SIMD[DType.uint8, 4]
    var stroke_scale: Float32
    # Rust raster_decode: when False (default, Rust None) validated rasters are skipped and emit no DrawImage.
    var decode_rasters: Bool

    @staticmethod
    def default() -> SvgOptions:
        return SvgOptions(CompileBudget.root(), SIMD[DType.uint8, 4](0, 0, 0, 255), 1.0, False)

    @staticmethod
    def with_raster_decode() -> SvgOptions:
        return SvgOptions(CompileBudget.root(), SIMD[DType.uint8, 4](0, 0, 0, 255), 1.0, True)


def decompress_svgz(bytes: List[UInt8], max_bytes: Int) raises -> List[UInt8]:
    """Bounded RFC 1952 gzip decompression for SVGZ inputs."""
    comptime MAX_GZIP_EMPTY_BLOCKS = 64
    comptime MAX_GZIP_BLOCKS_BASE = 4_096
    comptime MAX_GZIP_EMPTY_MEMBERS = 64
    comptime MAX_GZIP_MEMBERS = 4_096
    var scratch = InflateScratch()
    var member_inflate = InflateLimits.new(max_bytes)
    member_inflate.max_blocks = MAX_GZIP_BLOCKS_BASE + max_bytes // 256
    member_inflate.max_consecutive_empty_blocks = MAX_GZIP_EMPTY_BLOCKS
    member_inflate.max_total_empty_blocks = MAX_GZIP_EMPTY_BLOCKS
    var limits = GzipLimits(
        max_bytes,
        MAX_GZIP_MEMBERS,
        MAX_GZIP_EMPTY_MEMBERS,
        MAX_GZIP_EMPTY_MEMBERS,
        True,
        member_inflate,
    )
    var out = List[UInt8]()
    try:
        _ = decompress_gzip_stream_with_limits(bytes, 0, out, limits, scratch)
    except err:
        if "OutputLimitExceeded" in String(err) or "OutOfMemory" in String(err):
            raise Error("SVG is too large")
        raise Error("SVG: provided data has a malformed GZip content")
    return out^
