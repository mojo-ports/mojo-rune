# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/parse.rs (helper section).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative parsing for SVG `<filter>` graphs and CSS `filter:` functions (`blur()`,
`drop-shadow()`, `opacity()`, `grayscale()`), Rust `filter/parse.rs` (step 69.4).

Never recurses into tree compilation: `<feImage>` element references and embedded sub-SVGs are
returned as `PendingFeImage` work items for the caller's explicit worklist.

Deviations: the `PendingFeImage` enum is a struct with a `PFI_*` kind id; `ParsedFilter.guarded_filter_node`
uses `NO_NODE` for `None`; `FilterInput`, `ColorInterp` and the plan types come from `filter/plan.mojo`.
"""

from std.math import isfinite

from rune_svg.blit.pixmap import Pixmap, round_half_away
from rune_svg.blit_stub import BM_NORMAL, blend_mode_parse
from rune_svg.compile_defs import (
    DefsTable,
    UNITS_OBJECT_BBOX,
    UNITS_USER_SPACE,
    ancestor_chain,
    parse_opacity,
    units_parse,
)
from rune_svg.compile_image import IMG_RASTER, IMG_SUB_SVG, resolve_image_href
from rune_svg.compile_ir import DrawCmd
from rune_svg.compile_resources import ResourceGuard
from rune_svg.compile_shapes import parse_number_list
from rune_svg.css_color import parse_color, parse_url_ref
from rune_svg.css_mod import ResolvedProps, Stylesheet
from rune_svg.css_props import PROP_COLOR_INTERPOLATION_FILTERS, PROP_FLOOD_COLOR, PROP_FLOOD_OPACITY
from rune_svg.filter.mod import MAX_FILTER_PRIMITIVES
from rune_svg.filter.ops import (
    CM_HUE_ROTATE,
    CM_LUMINANCE_TO_ALPHA,
    CM_MATRIX,
    CM_SATURATE,
    CO_ARITHMETIC,
    CO_ATOP,
    CO_IN,
    CO_LIGHTER,
    CO_OUT,
    CO_OVER,
    CO_XOR,
    ColorMatrixOp,
    CompositeOp,
)
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgOptions
from rune_svg.svg_bytes import eq_ignore_ascii_case, split_ascii_ws, trim, trim_start
from rune_svg.xml_mod import LEN_PERCENT, Length, XmlDoc
from rune_svg.xml_types import NO_NODE, NS_SVG, NodeId
from rune_svg.filter.plan import (
    CI_LINEAR_RGB,
    CI_SRGB,
    ColorInterp,
    FI_NAMED,
    FI_PREVIOUS,
    FI_SOURCE_ALPHA,
    FI_SOURCE_GRAPHIC,
    FilterInput,
    FilterPlan,
    FilterPrim,
    FilterPrimKind,
    Rect4,
    Rgba8,
)

comptime PFI_ELEMENT_REF: Int = 0
comptime PFI_SUB_SVG: Int = 1


@fieldwise_init
struct PendingFeImage(Copyable, Movable):
    """Deferred `<feImage>` sub-scene: `PFI_ELEMENT_REF` (`target`) or `PFI_SUB_SVG` (`bytes`)."""

    var kind: Int
    var prim_idx: Int
    var target: NodeId
    var bytes: List[UInt8]


@fieldwise_init
struct ParsedFilter(Copyable, Movable):
    """Parsed filter plan plus deferred `<feImage>` sub-scenes. `guarded_filter_node` is the
    `<filter>` node left entered in the `ResourceGuard` until those tasks finish (`NO_NODE` when
    none)."""

    var plan: FilterPlan
    var pending_images: List[PendingFeImage]
    var guarded_filter_node: NodeId
from rune_svg.svg_bytes import parse_decimal

def parse_filter_input(raw: Optional[String], is_first: Bool) -> FilterInput:
    """`in`/`in2` value: empty or missing picks SourceGraphic for the first primitive, Previous otherwise."""
    if not raw:
        if is_first:
            return FilterInput(FI_SOURCE_GRAPHIC)
        return FilterInput(FI_PREVIOUS)
    var trimmed = String(raw.value().strip())
    if trimmed == "":
        if is_first:
            return FilterInput(FI_SOURCE_GRAPHIC)
        return FilterInput(FI_PREVIOUS)
    if trimmed == "SourceGraphic":
        return FilterInput(FI_SOURCE_GRAPHIC)
    if trimmed == "SourceAlpha":
        return FilterInput(FI_SOURCE_ALPHA)
    return FilterInput(FI_NAMED, trimmed)


def charge_filter_entry(mut count: Int) raises:
    """Counts one more primitive; fails once the per-filter cap is reached."""
    if count >= MAX_FILTER_PRIMITIVES:
        raise Error(
            "SVG filter exceeds maximum primitive count of " + String(MAX_FILTER_PRIMITIVES)
        )
    count += 1


def finite_or(v: Float32, default: Float32) -> Float32:
    """`v` when finite, otherwise `default`."""
    if isfinite(v):
        return v
    return default


def parse_finite_f32(raw: Optional[String], default: Float32) -> Float32:
    """Parses a trimmed decimal; non-numeric or non-finite values give `default`."""
    if not raw:
        return default
    var parsed = parse_decimal(String(raw.value().strip()))
    if not parsed:
        return default
    var v = Float32(parsed.value())
    if isfinite(v):
        return v
    return default


def finite_region(
    x0: Float32, y0: Float32, rw: Float32, rh: Float32
) -> Optional[SIMD[DType.float32, 4]]:
    """`[x0, y0, x0 + rw, y0 + rh]` when all inputs and the far corner are finite and the size is positive."""
    if not (isfinite(x0) and isfinite(y0) and isfinite(rw) and isfinite(rh)):
        return None
    if rw <= 0.0 or rh <= 0.0:
        return None
    var x1 = x0 + rw
    var y1 = y0 + rh
    if not (isfinite(x1) and isfinite(y1)):
        return None
    return SIMD[DType.float32, 4](x0, y0, x1, y1)


def is_filter_primitive_tag(tag: String) -> Bool:
    """True for the SVG filter primitive element names."""
    return (
        tag == "feGaussianBlur"
        or tag == "feDropShadow"
        or tag == "feOffset"
        or tag == "feFlood"
        or tag == "feColorMatrix"
        or tag == "feBlend"
        or tag == "feComposite"
        or tag == "feMerge"
        or tag == "feImage"
    )


def parse_color_interp(raw: String) -> ColorInterp:
    """`sRGB` (ASCII case-insensitive, trimmed) selects sRGB; anything else is linearRGB."""
    var trimmed = String(raw.strip())
    if trimmed.lower() == "srgb":
        return ColorInterp(CI_SRGB)
    return ColorInterp(CI_LINEAR_RGB)


def _is_svg_tag(doc: XmlDoc, node: NodeId, name: String) -> Bool:
    var t = doc.element_tag(node)
    return t[0] and t[1] == NS_SVG and t[2] == name


def _trimmed_attr(doc: XmlDoc, node: NodeId, name: String) -> Optional[String]:
    var raw = doc.attr(node, name)
    if not raw:
        return None
    return String(raw.value().strip())


def _flood_color(props: ResolvedProps, current_color: Rgba8) -> Rgba8:
    """`flood-color` times `flood-opacity` (default opaque black)."""
    var col = Rgba8(0, 0, 0, 255)
    var raw = props.get(PROP_FLOOD_COLOR)
    if raw:
        var parsed = parse_color(raw.value(), current_color)
        if parsed:
            col = parsed.value()
    var op = Float32(1.0)
    var raw_op = props.get(PROP_FLOOD_OPACITY)
    if raw_op:
        op = parse_opacity(raw_op.value(), 1.0)
    var a = round_half_away(Float32(Int(col[3])) * op)
    col[3] = UInt8(Int(min(max(a, Float32(0.0)), Float32(255.0))))
    return col


def _std_deviation(doc: XmlDoc, node: NodeId, default: Float32) -> Tuple[Float32, Float32]:
    var nums = List[Float32]()
    var raw = doc.attr(node, "stdDeviation")
    if raw:
        nums = parse_number_list(raw.value())
    var first = nums[0] if len(nums) > 0 else default
    var sx = max(finite_or(first, default), Float32(0.0))
    var second = nums[1] if len(nums) > 1 else sx
    var sy = max(finite_or(second, sx), Float32(0.0))
    return (sx, sy)


def parse_filter_attr(
    raw: String,
    doc_idx: Int,
    doc: XmlDoc,
    sheet: Stylesheet,
    defs: DefsTable,
    owner_ctm: Transform,
    owner_bbox: Optional[Rect4],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
    current_color: Rgba8,
    sub_depth: Int,
    options: SvgOptions,
    mut budget: CompileBudget,
    mut res_guard: ResourceGuard,
) raises -> Optional[ParsedFilter]:
    """Resolves a `filter="..."` value (`url(#id)` or CSS filter functions) while checking the
    active `ResourceGuard` for `<filter>` <-> `<feImage>` cycles."""
    var trimmed = String(raw.strip())
    if trimmed.byte_length() == 0 or eq_ignore_ascii_case(trimmed, "none"):
        return None
    var url = parse_url_ref(trimmed)
    if url:
        var found = defs.get(url.value())
        if not found:
            return None
        var fnode = found.value()
        if not _is_svg_tag(doc, fnode, "filter"):
            return None
        budget.charge_resource_ref(1)
        if not res_guard.enter(doc_idx, fnode, budget):
            return None
        var res: Optional[Tuple[FilterPlan, List[PendingFeImage]]]
        try:
            res = parse_filter_element(
                doc, sheet, defs, fnode, owner_ctm, owner_bbox, vp, font_size, current_color,
                sub_depth, options, budget,
            )
        except e:
            res_guard.exit()
            raise e^
        if not res:
            res_guard.exit()
            return None
        var parsed = res.take()
        if len(parsed[1]) == 0:
            res_guard.exit()
            return ParsedFilter(parsed[0].copy(), parsed[1].copy(), NO_NODE)
        return ParsedFilter(parsed[0].copy(), parsed[1].copy(), fnode)
    var plan = parse_css_filter_functions(trimmed, owner_ctm, owner_bbox, current_color, budget)
    if not plan:
        return None
    return ParsedFilter(plan.take(), List[PendingFeImage](), NO_NODE)


def parse_filter_element(
    doc: XmlDoc,
    sheet: Stylesheet,
    defs: DefsTable,
    fnode: NodeId,
    owner_ctm: Transform,
    owner_bbox: Optional[Rect4],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
    current_color: Rgba8,
    sub_depth: Int,
    options: SvgOptions,
    mut budget: CompileBudget,
) raises -> Optional[Tuple[FilterPlan, List[PendingFeImage]]]:
    """Builds the `FilterPlan` of a `<filter>` element, following its href chain for attributes
    and the first filter in the chain that has children for primitives."""
    var chain = defs.resolve_href_chain(doc, fnode, budget)
    var filter_units = -1
    var primitive_units = -1
    var fx: Optional[Length] = None
    var fy: Optional[Length] = None
    var fw: Optional[Length] = None
    var fh: Optional[Length] = None
    var prim_parent = NO_NODE
    var default_interp = ColorInterp(CI_LINEAR_RGB)

    for nid in chain:
        if not _is_svg_tag(doc, nid, "filter"):
            continue
        if filter_units < 0:
            var u = doc.attr(nid, "filterUnits")
            if u:
                filter_units = units_parse(u, UNITS_OBJECT_BBOX)
        if primitive_units < 0:
            var u = doc.attr(nid, "primitiveUnits")
            if u:
                primitive_units = units_parse(u, UNITS_USER_SPACE)
        if not fx:
            var a = doc.attr(nid, "x")
            if a:
                fx = Length.parse(a.value())
        if not fy:
            var a = doc.attr(nid, "y")
            if a:
                fy = Length.parse(a.value())
        if not fw:
            var a = doc.attr(nid, "width")
            if a:
                fw = Length.parse(a.value())
        if not fh:
            var a = doc.attr(nid, "height")
            if a:
                fh = Length.parse(a.value())
        var cif = doc.attr(nid, "color-interpolation-filters")
        if cif:
            default_interp = parse_color_interp(cif.value())
        if prim_parent == NO_NODE and len(doc.children(nid)) > 0:
            prim_parent = nid

    if prim_parent == NO_NODE:
        return None
    var f_units = filter_units if filter_units >= 0 else UNITS_OBJECT_BBOX
    var p_units = primitive_units if primitive_units >= 0 else UNITS_USER_SPACE

    var dx_len = fx.value() if fx else Length(LEN_PERCENT, -0.1)
    var dy_len = fy.value() if fy else Length(LEN_PERCENT, -0.1)
    var dw_len = fw.value() if fw else Length(LEN_PERCENT, 1.2)
    var dh_len = fh.value() if fh else Length(LEN_PERCENT, 1.2)
    var region_user: Optional[Rect4] = None
    if f_units == UNITS_OBJECT_BBOX and owner_bbox:
        var b = owner_bbox.value()
        var bw = b[2] - b[0]
        var bh = b[3] - b[1]
        region_user = finite_region(
            b[0] + dx_len.resolve_bbox(bw, font_size),
            b[1] + dy_len.resolve_bbox(bh, font_size),
            dw_len.resolve_bbox(bw, font_size),
            dh_len.resolve_bbox(bh, font_size),
        )
    elif f_units == UNITS_USER_SPACE:
        region_user = finite_region(
            dx_len.resolve(vp[0], font_size),
            dy_len.resolve(vp[1], font_size),
            dw_len.resolve(vp[0], font_size),
            dh_len.resolve(vp[1], font_size),
        )

    var prims = List[FilterPrim]()
    var prim_entries = 0
    var pending_images = List[PendingFeImage]()
    var ancestors = ancestor_chain(doc, prim_parent)
    var props = ResolvedProps()
    for child in doc.children(prim_parent):
        budget.charge_nodes(1)
        var tag_info = doc.element_tag(child)
        if not tag_info[0] or tag_info[1] != NS_SVG:
            continue
        var tag = tag_info[2]
        if not is_filter_primitive_tag(tag):
            continue
        charge_filter_entry(prim_entries)
        budget.charge_resource_ref(1)
        ancestors.append(child)
        sheet.resolve_props_into(doc, ancestors, budget, props)
        _ = ancestors.pop()

        var interp = default_interp
        var cif = props.get(PROP_COLOR_INTERPOLATION_FILTERS)
        if cif:
            interp = parse_color_interp(cif.value())
        var result: Optional[String] = None
        var res_attr = _trimmed_attr(doc, child, "result")
        if res_attr and res_attr.value().byte_length() > 0:
            result = res_attr.value()
        var is_first = len(prims) == 0
        var in1 = parse_filter_input(doc.attr(child, "in"), is_first)

        var kind: FilterPrimKind
        if tag == "feGaussianBlur":
            var sd = _std_deviation(doc, child, 0.0)
            kind = FilterPrimKind.gaussian_blur(in1, sd[0], sd[1])
        elif tag == "feDropShadow":
            var dx = parse_finite_f32(doc.attr(child, "dx"), 2.0)
            var dy = parse_finite_f32(doc.attr(child, "dy"), 2.0)
            var sd = _std_deviation(doc, child, 2.0)
            kind = FilterPrimKind.drop_shadow(in1, dx, dy, sd[0], sd[1], _flood_color(props, current_color))
        elif tag == "feOffset":
            var dx = parse_finite_f32(doc.attr(child, "dx"), 0.0)
            var dy = parse_finite_f32(doc.attr(child, "dy"), 0.0)
            kind = FilterPrimKind.offset(in1, dx, dy)
        elif tag == "feFlood":
            kind = FilterPrimKind.flood(_flood_color(props, current_color))
        elif tag == "feColorMatrix":
            var type_attr = _trimmed_attr(doc, child, "type")
            var kind_str = type_attr.value() if type_attr else String("matrix")
            var vals = List[Float32]()
            var raw_vals = doc.attr(child, "values")
            if raw_vals:
                vals = parse_number_list(raw_vals.value())
            var op: ColorMatrixOp
            if kind_str == "saturate":
                var v = vals[0] if len(vals) > 0 else Float32(1.0)
                op = ColorMatrixOp(CM_SATURATE, List[Float32](), finite_or(v, 1.0))
            elif kind_str == "hueRotate":
                var v = vals[0] if len(vals) > 0 else Float32(0.0)
                op = ColorMatrixOp(CM_HUE_ROTATE, List[Float32](), finite_or(v, 0.0))
            elif kind_str == "luminanceToAlpha":
                op = ColorMatrixOp(CM_LUMINANCE_TO_ALPHA, List[Float32](), 0.0)
            else:
                var m = List[Float32](length=20, fill=0.0)
                var all_finite = len(vals) >= 20
                if all_finite:
                    for i in range(20):
                        if not isfinite(vals[i]):
                            all_finite = False
                if all_finite:
                    for i in range(20):
                        m[i] = vals[i]
                else:
                    m[0] = 1.0
                    m[6] = 1.0
                    m[12] = 1.0
                    m[18] = 1.0
                op = ColorMatrixOp(CM_MATRIX, m^, 0.0)
            kind = FilterPrimKind.color_matrix(in1, op^)
        elif tag == "feBlend":
            var in2 = parse_filter_input(doc.attr(child, "in2"), is_first)
            var mode = BM_NORMAL
            var mode_attr = doc.attr(child, "mode")
            if mode_attr:
                var m = blend_mode_parse(mode_attr.value())
                if m >= 0:
                    mode = m
            kind = FilterPrimKind.blend(in1, in2, mode)
        elif tag == "feComposite":
            var in2 = parse_filter_input(doc.attr(child, "in2"), is_first)
            var op_attr = _trimmed_attr(doc, child, "operator")
            var op_str = op_attr.value() if op_attr else String("over")
            var op = CompositeOp(CO_OVER, 0.0, 0.0, 0.0, 0.0)
            if op_str == "in":
                op.kind = CO_IN
            elif op_str == "out":
                op.kind = CO_OUT
            elif op_str == "atop":
                op.kind = CO_ATOP
            elif op_str == "xor":
                op.kind = CO_XOR
            elif op_str == "lighter":
                op.kind = CO_LIGHTER
            elif op_str == "arithmetic":
                op = CompositeOp(
                    CO_ARITHMETIC,
                    parse_finite_f32(doc.attr(child, "k1"), 0.0),
                    parse_finite_f32(doc.attr(child, "k2"), 0.0),
                    parse_finite_f32(doc.attr(child, "k3"), 0.0),
                    parse_finite_f32(doc.attr(child, "k4"), 0.0),
                )
            kind = FilterPrimKind.composite(in1, in2, op)
        elif tag == "feMerge":
            var inputs = List[FilterInput]()
            for mn in doc.children(child):
                budget.charge_nodes(1)
                if _is_svg_tag(doc, mn, "feMergeNode"):
                    charge_filter_entry(prim_entries)
                    budget.charge_resource_ref(1)
                    inputs.append(parse_filter_input(doc.attr(mn, "in"), is_first))
            kind = FilterPrimKind.merge(inputs^)
        else:
            # feImage
            var prim_idx = len(prims)
            var pixmap: Optional[Pixmap] = None
            var href = doc.href(child)
            if href:
                var h = String(href.value().strip())
                if h.byte_length() > 0 and h.as_bytes()[0] == 35:
                    var id = String(unsafe_from_utf8=h.as_bytes()[1:])
                    var target = defs.get(id)
                    if target:
                        budget.charge_resource_ref(1)
                        pending_images.append(
                            PendingFeImage(PFI_ELEMENT_REF, prim_idx, target.value(), List[UInt8]())
                        )
                else:
                    var resolved = resolve_image_href(h, sub_depth, options, budget)
                    if resolved:
                        var img = resolved.take()
                        if img.kind == IMG_RASTER:
                            pixmap = img.pixmap.take()
                        elif img.kind == IMG_SUB_SVG:
                            pending_images.append(
                                PendingFeImage(PFI_SUB_SVG, prim_idx, NO_NODE, img.bytes.copy())
                            )
            kind = FilterPrimKind.image(pixmap^, List[DrawCmd]())

        prims.append(FilterPrim(kind^, result, interp))

    if len(prims) == 0:
        return None
    return (FilterPlan(region_user, owner_ctm, p_units, owner_bbox, prims^), pending_images^)


def parse_css_filter_functions(
    raw: String,
    owner_ctm: Transform,
    owner_bbox: Optional[Rect4],
    current_color: Rgba8,
    mut budget: CompileBudget,
) raises -> Optional[FilterPlan]:
    """CSS `filter:` function list: `blur()`, `opacity()`, `grayscale()` and `drop-shadow()`;
    unknown functions are skipped, an unclosed `(` ends the list."""
    var prims = List[FilterPrim]()
    var rest = trim(raw)
    while rest.byte_length() > 0:
        var bytes = rest.as_bytes()
        var open = -1
        for i in range(len(bytes)):
            if bytes[i] == 40:
                open = i
                break
        if open < 0:
            break
        var name = trim(String(unsafe_from_utf8=bytes[:open]))
        var after_start = open + 1
        var depth = 1
        var close = -1
        for i in range(after_start, len(bytes)):
            var b = bytes[i]
            if b == 40:
                depth += 1
            elif b == 41:
                depth -= 1
                if depth == 0:
                    close = i
                    break
        if close < 0:
            break
        var args = trim(String(unsafe_from_utf8=bytes[after_start:close]))
        var next_rest = trim_start(String(unsafe_from_utf8=bytes[close + 1 :]))
        rest = next_rest
        budget.charge_resource_ref(1)
        if len(prims) >= MAX_FILTER_PRIMITIVES:
            raise Error(
                "SVG filter exceeds maximum primitive count of " + String(MAX_FILTER_PRIMITIVES)
            )

        var input = FilterInput(FI_SOURCE_GRAPHIC) if len(prims) == 0 else FilterInput(FI_PREVIOUS)
        if eq_ignore_ascii_case(name, "blur"):
            var l = Length.parse(args)
            var v = l.value().resolve(0.0, 12.0) if l else Float32(0.0)
            var r = max(finite_or(v, 0.0), Float32(0.0))
            prims.append(
                FilterPrim(FilterPrimKind.gaussian_blur(input, r, r), None, ColorInterp(CI_SRGB))
            )
        elif eq_ignore_ascii_case(name, "opacity"):
            var op = parse_opacity(args, 1.0)
            var m = List[Float32](length=20, fill=0.0)
            m[0] = 1.0
            m[6] = 1.0
            m[12] = 1.0
            m[18] = op
            prims.append(
                FilterPrim(
                    FilterPrimKind.color_matrix(input, ColorMatrixOp(CM_MATRIX, m^, 0.0)),
                    None,
                    ColorInterp(CI_SRGB),
                )
            )
        elif eq_ignore_ascii_case(name, "grayscale"):
            var amt = parse_opacity(args, 1.0)
            prims.append(
                FilterPrim(
                    FilterPrimKind.color_matrix(
                        input, ColorMatrixOp(CM_SATURATE, List[Float32](), 1.0 - amt)
                    ),
                    None,
                    ColorInterp(CI_SRGB),
                )
            )
        elif eq_ignore_ascii_case(name, "drop-shadow"):
            var nums = List[Float32]()
            var col = current_color
            for tok in split_ascii_ws(args):
                var l = Length.parse(tok)
                if l:
                    var v = l.value().resolve(0.0, 12.0)
                    if isfinite(v):
                        nums.append(v)
                else:
                    var c = parse_color(tok, current_color)
                    if c:
                        col = c.value()
            var dx = nums[0] if len(nums) > 0 else Float32(0.0)
            var dy = nums[1] if len(nums) > 1 else Float32(0.0)
            var blur = max(nums[2] if len(nums) > 2 else Float32(0.0), Float32(0.0))
            prims.append(
                FilterPrim(
                    FilterPrimKind.drop_shadow(input, dx, dy, blur, blur, col),
                    None,
                    ColorInterp(CI_SRGB),
                )
            )
    if len(prims) == 0:
        return None
    return FilterPlan(None, owner_ctm, UNITS_USER_SPACE, owner_bbox, prims^)
