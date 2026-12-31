# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/elements.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Element dispatch, shape and marker enqueueing, pattern entry, and sub-SVG scheduling for the
compile engine. feImage sub-scenes are entered here (`start_fe_image`, step 68.7); text emission is
skipped because the `text` feature is not ported (the text subtree budgets are still charged as in Rust).
"""

from rune_svg.blit.pixmap import Pixmap
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_defs import ancestor_chain
from rune_svg.compile_engine import (
    ChildCtx,
    CompileEngine,
    MaskTarget,
    WT_ENTER,
    WT_EXIT_ELEMENT,
    WT_FINISH_FE_IMAGE,
    WT_FINISH_PATTERN,
    WT_PUSH_CMD,
    WT_RESTORE_CONTEXT,
    WT_START_MARKER,
    WT_START_PATTERN,
    WalkTask,
    _opt_local,
    enqueue_doc_root_children,
    parse_sub_svg,
    exit_guards,
    push_children,
    push_sink,
    switch_context,
)
from rune_svg.compile_image import IMG_RASTER, IMG_SKIPPED_RASTER, IMG_SUB_SVG, resolve_image_href
from rune_svg.compile_ir import (
    CMD_DRAW_IMAGE,
    CMD_DRAW_PATH,
    CMD_POP_LAYER,
    CMD_PUSH_LAYER,
    DrawCmd,
    FillStyle,
    NONE_IDX,
    Paint,
    StrokeStyle,
    empty_cmd,
)
from rune_svg.compile_marker import MARKER_END, MARKER_MID, MARKER_START, MarkerPlacement, marker_transform, path_marker_placements
from rune_svg.compile_resources import (
    PendingLayer,
    PendingPattern,
    charge_text_subtree_budgets,
    is_non_rendering_tag,
    record_bbox,
    resolve_paint_nonrecursive,
)
from rune_svg.compile_shapes import build_shape, concat_tf, parse_transform, transform_rect_aabb
from rune_svg.compile_style import (
    InheritedStyle,
    LocalProps,
    TAG_A,
    TAG_CIRCLE,
    TAG_ELLIPSE,
    TAG_FOREIGN_OBJECT,
    TAG_G,
    TAG_IMAGE,
    TAG_LINE,
    TAG_PATH,
    TAG_POLYGON,
    TAG_POLYLINE,
    TAG_RECT,
    TAG_SVG,
    TAG_SWITCH,
    TAG_SYMBOL,
    TAG_TEXT,
    TAG_USE,
    svg_tag_from_name,
)
from rune_svg.css_color import PAINT_NONE, PaintValue
from rune_svg.css_props import PROP_OVERFLOW
from rune_svg.filter.parse import PFI_ELEMENT_REF
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, MAX_SUB_SVG_XML_DEPTH, SvgOptions
from rune_svg.path_data import PathBuf
from rune_svg.svg_bytes import trim
from rune_svg.xml_mod import Length, PreserveAspectRatio, ViewBox, parse_view_box, view_box_transform
from rune_svg.xml_types import NO_NODE, NodeId, NS_SVG


def _is_finite_rect(x: Float32, y: Float32, w: Float32, h: Float32) -> Bool:
    return (
        _fin(x) and _fin(y) and _fin(w) and _fin(h) and _fin(x + w) and _fin(y + h) and w > 0.0 and h > 0.0
    )


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) <= Float32(3.4028234663852886e38)


def _tf_finite(t: Transform) -> Bool:
    return _fin(t.xx) and _fin(t.xy) and _fin(t.yx) and _fin(t.yy) and _fin(t.x) and _fin(t.y)


def _len_or(doc_node_attr: Optional[String], ref_len: Float32, font_size: Float32, dflt: Float32) -> Float32:
    if doc_node_attr:
        var l = Length.parse(doc_node_attr.value())
        if l:
            return l.value().resolve(ref_len, font_size)
    return dflt


def _len_opt(doc_node_attr: Optional[String], ref_len: Float32, font_size: Float32) -> Optional[Float32]:
    if doc_node_attr:
        var l = Length.parse(doc_node_attr.value())
        if l:
            return Optional(l.value().resolve(ref_len, font_size))
    return None


def _pop_element(mut eng: CompileEngine, has_use_target: Bool):
    _ = eng.ancestors.pop()
    if has_use_target:
        _ = eng.use_cycle.pop()


def enter_element(
    mut eng: CompileEngine,
    t: WalkTask,
    options: SvgOptions,
    mut budget: CompileBudget,
) raises:
    """Handles one Enter task: resolves style, opens a layer if needed, and schedules the children."""
    var doc_idx = t.doc_idx
    var node = t.node
    var ctm = t.ctm
    var vp = t.vp
    var style = t.style.copy()
    var parent_local = t.parent_local.copy()
    var has_parent_local = t.has_parent_local

    var el = eng.docs[doc_idx].doc.element_tag(node)
    if not (el[0] and el[1] == NS_SVG):
        return
    var tag_name = el[2]
    if is_non_rendering_tag(tag_name) and not (t.is_use_root and tag_name == "symbol"):
        return
    var tag = svg_tag_from_name(tag_name)
    var is_container = (
        tag == TAG_G or tag == TAG_A or tag == TAG_SVG or tag == TAG_SYMBOL or tag == TAG_SWITCH or tag == TAG_USE
    )
    var max_depth = budget.max_xml_depth
    if t.sub_depth != 0:
        max_depth = min(MAX_SUB_SVG_XML_DEPTH, budget.max_xml_depth)
    var depth_limit = max_depth if is_container else max_depth + 1
    if t.xml_depth > depth_limit:
        raise Error("SVG exceeds maximum nesting depth of " + String(max_depth))
    budget.charge_nodes(1)

    eng.ancestors.append(node)
    if t.has_use_target:
        eng.use_cycle.append(t.use_target)

    var xs = eng.docs[doc_idx].doc.xml_attr(node, "space")
    if xs:
        var preserve = xs.value() == "preserve"
        if style.xml_space_preserve != preserve:
            style.xml_space_preserve = preserve

    var props = eng.docs[doc_idx].sheet.resolve_props(eng.docs[doc_idx].doc, eng.ancestors, budget)
    var parent_in: Optional[LocalProps] = None
    if has_parent_local:
        parent_in = Optional(parent_local.copy())
    var local = style.apply_props(props, parent_in, vp)
    var overflow_visible = False
    var ov = props.get(PROP_OVERFLOW)
    if ov:
        overflow_visible = trim(ov.value()) == "visible"
    if local.display_none:
        _pop_element(eng, t.has_use_target)
        return

    var tf_str = eng.docs[doc_idx].doc.attr(node, "transform")
    if tf_str:
        ctm = concat_tf(ctm, parse_transform(tf_str.value()))
    if not _tf_finite(ctm):
        _pop_element(eng, t.has_use_target)
        return

    var has_rect_clip = False
    var rect_clip = SIMD[DType.float32, 4](0.0)
    var rect_clip_tf = Transform.identity()
    if tag == TAG_SVG:
        var fs = style.font_size
        var sx = _len_or(eng.docs[doc_idx].doc.attr(node, "x"), vp[0], fs, 0.0)
        var sy = _len_or(eng.docs[doc_idx].doc.attr(node, "y"), vp[1], fs, 0.0)
        var sw = _len_or(eng.docs[doc_idx].doc.attr(node, "width"), vp[0], fs, vp[0])
        var sh = _len_or(eng.docs[doc_idx].doc.attr(node, "height"), vp[1], fs, vp[1])
        if not _is_finite_rect(sx, sy, sw, sh):
            _pop_element(eng, t.has_use_target)
            return
        ctm = concat_tf(ctm, Transform(1.0, 0.0, 0.0, 1.0, sx, sy))
        var clip_ok = _tf_finite(ctm)
        if clip_ok and not overflow_visible:
            has_rect_clip = True
            rect_clip = SIMD[DType.float32, 4](0.0, 0.0, sw, sh)
            rect_clip_tf = ctm
        var vb_str = eng.docs[doc_idx].doc.attr(node, "viewBox")
        var vb: Optional[ViewBox] = None
        if vb_str:
            vb = parse_view_box(vb_str.value())
        if clip_ok and vb:
            var par = PreserveAspectRatio.default()
            var par_str = eng.docs[doc_idx].doc.attr(node, "preserveAspectRatio")
            if par_str:
                par = PreserveAspectRatio.parse(par_str.value())
            ctm = concat_tf(ctm, view_box_transform(vb.value(), 0.0, 0.0, sw, sh, par))
            vp = SIMD[DType.float32, 2](vb.value().w, vb.value().h)
        else:
            vp = SIMD[DType.float32, 2](sw, sh)
        if not clip_ok or not _tf_finite(ctm):
            _pop_element(eng, t.has_use_target)
            return

    var needs_layer = (
        local.opacity < 1.0
        or local.blend_mode != BM_NORMAL
        or local.has_clip_path_id
        or local.has_mask_id
        or local.has_filter_raw
        or has_rect_clip
    )
    if needs_layer:
        var cmd = empty_cmd(CMD_PUSH_LAYER)
        cmd.opacity = local.opacity
        cmd.blend_mode = local.blend_mode
        cmd.has_rect_clip = has_rect_clip
        cmd.rect_clip = rect_clip
        cmd.rect_clip_tf = rect_clip_tf
        var sink_idx = len(eng.sinks) - 1
        var push_cmd_idx = len(eng.sinks[sink_idx].cmds)
        eng.sinks[sink_idx].cmds.append(cmd^)
        var pl = PendingLayer(
            push_cmd_idx,
            doc_idx,
            ctm,
            vp,
            style.font_size,
            style.color,
            t.sub_depth,
            local.has_clip_path_id,
            local.clip_path_id,
            local.has_mask_id,
            local.mask_id,
            local.has_filter_raw,
            local.filter_raw,
            False,
            SIMD[DType.float32, 4](0.0),
            False,
            SIMD[DType.float32, 4](0.0),
        )
        eng.sinks[sink_idx].layer_stack.append(pl^)

    var ex = WalkTask(WT_EXIT_ELEMENT)
    ex.pop_ancestor = True
    ex.pop_use_cycle = t.has_use_target
    ex.finish_layer = needs_layer
    eng.tasks.append(ex^)

    var parent_opt = _opt_local(local.into_parent())

    if tag == TAG_G or tag == TAG_A or tag == TAG_SVG or tag == TAG_SYMBOL:
        var last = eng.docs[doc_idx].doc.nodes[node].last_child
        if last != NO_NODE:
            var ctx = ChildCtx(doc_idx, ctm, vp, t.xml_depth + 1, t.sub_depth)
            push_children(eng, last, ctx, style.copy(), parent_opt[0], parent_opt[1].copy())
    elif tag == TAG_SWITCH:
        var first = NO_NODE
        for c in eng.docs[doc_idx].doc.children(node):
            if eng.docs[doc_idx].doc.is_svg_element(c):
                first = c
                break
        if first != NO_NODE:
            var nt = WalkTask(WT_ENTER)
            nt.doc_idx = doc_idx
            nt.node = first
            nt.ctm = ctm
            nt.vp = vp
            nt.style = style.copy()
            nt.has_parent_local = parent_opt[0]
            nt.parent_local = parent_opt[1].copy()
            nt.xml_depth = t.xml_depth + 1
            nt.sub_depth = t.sub_depth
            eng.tasks.append(nt^)
    elif tag == TAG_USE:
        var target_opt: Optional[NodeId] = None
        var href = eng.docs[doc_idx].doc.href(node)
        if href:
            var h = trim(href.value())
            if h.byte_length() > 0 and h.as_bytes()[0] == 35:
                var tid = String(unsafe_from_utf8=h.as_bytes()[1:])
                target_opt = eng.docs[doc_idx].defs.get(tid)
        if target_opt:
            var target = target_opt.value()
            var in_cycle = False
            for u in eng.use_cycle:
                if u == target:
                    in_cycle = True
            for a in eng.ancestors:
                if a == target:
                    in_cycle = True
            if not in_cycle:
                var ux = _len_or(eng.docs[doc_idx].doc.attr(node, "x"), vp[0], style.font_size, 0.0)
                var uy = _len_or(eng.docs[doc_idx].doc.attr(node, "y"), vp[1], style.font_size, 0.0)
                var use_ctm = concat_tf(ctm, Transform(1.0, 0.0, 0.0, 1.0, ux, uy))
                var valid = _fin(ux) and _fin(uy) and _tf_finite(use_ctm)
                var use_vp = vp
                if valid and eng.docs[doc_idx].doc.element_tag(target)[0] and eng.docs[doc_idx].doc.element_tag(target)[1] == NS_SVG and eng.docs[doc_idx].doc.element_tag(target)[2] == "symbol":
                    var uw = _len_or(eng.docs[doc_idx].doc.attr(node, "width"), vp[0], style.font_size, vp[0])
                    var uh = _len_or(eng.docs[doc_idx].doc.attr(node, "height"), vp[1], style.font_size, vp[1])
                    if not _is_finite_rect(ux, uy, uw, uh):
                        valid = False
                    else:
                        var tvb_str = eng.docs[doc_idx].doc.attr(target, "viewBox")
                        var tvb: Optional[ViewBox] = None
                        if tvb_str:
                            tvb = parse_view_box(tvb_str.value())
                        if tvb:
                            var par = PreserveAspectRatio.default()
                            var tpar = eng.docs[doc_idx].doc.attr(target, "preserveAspectRatio")
                            if tpar:
                                par = PreserveAspectRatio.parse(tpar.value())
                            use_ctm = concat_tf(use_ctm, view_box_transform(tvb.value(), 0.0, 0.0, uw, uh, par))
                            valid = _tf_finite(use_ctm)
                            use_vp = SIMD[DType.float32, 2](tvb.value().w, tvb.value().h)
                if valid:
                    var nt = WalkTask(WT_ENTER)
                    nt.doc_idx = doc_idx
                    nt.node = target
                    nt.ctm = use_ctm
                    nt.vp = use_vp
                    nt.style = style.copy()
                    nt.has_parent_local = parent_opt[0]
                    nt.parent_local = parent_opt[1].copy()
                    nt.xml_depth = t.xml_depth + 1
                    nt.sub_depth = t.sub_depth
                    nt.has_use_target = True
                    nt.use_target = target
                    nt.is_use_root = True
                    eng.tasks.append(nt^)
    elif (
        tag == TAG_PATH
        or tag == TAG_RECT
        or tag == TAG_CIRCLE
        or tag == TAG_ELLIPSE
        or tag == TAG_LINE
        or tag == TAG_POLYLINE
        or tag == TAG_POLYGON
    ):
        if tag == TAG_PATH and style.marker_mid:
            var d_str = eng.docs[doc_idx].doc.attr(node, "d")
            if d_str:
                var arc_cmds = 0
                for b in d_str.value().as_bytes():
                    if b == 97 or b == 65:
                        arc_cmds += 1
                if arc_cmds > 0:
                    budget.charge_resource_ref(arc_cmds * 3)
        var path_opt = build_shape(eng.docs[doc_idx].doc, node, tag_name, vp, style.font_size)
        if path_opt:
            if tag == TAG_LINE and style.fill.kind != PAINT_NONE:
                style.fill = PaintValue(PAINT_NONE, SIMD[DType.uint8, 4](0), String(""), False, SIMD[DType.uint8, 4](0))
            emit_shape_nonrecursive(eng, doc_idx, path_opt.value().copy(), ctm, vp, style, local, t.sub_depth, budget)
    elif tag == TAG_IMAGE:
        if style.visible:
            var href_opt = eng.docs[doc_idx].doc.href(node)
            if href_opt:
                var resolved = resolve_image_href(href_opt.value(), t.sub_depth, options, budget)
                if resolved:
                    var ix = _len_or(eng.docs[doc_idx].doc.attr(node, "x"), vp[0], style.font_size, 0.0)
                    var iy = _len_or(eng.docs[doc_idx].doc.attr(node, "y"), vp[1], style.font_size, 0.0)
                    var iw_opt = _len_opt(eng.docs[doc_idx].doc.attr(node, "width"), vp[0], style.font_size)
                    var ih_opt = _len_opt(eng.docs[doc_idx].doc.attr(node, "height"), vp[1], style.font_size)
                    var par = PreserveAspectRatio.default()
                    var par_str = eng.docs[doc_idx].doc.attr(node, "preserveAspectRatio")
                    if par_str:
                        par = PreserveAspectRatio.parse(par_str.value())
                    var img = resolved.value().copy()
                    if img.kind == IMG_RASTER:
                        var pm = img.pixmap.value().copy()
                        var iw = iw_opt.value() if iw_opt else Float32(pm.width)
                        var ih = ih_opt.value() if ih_opt else Float32(pm.height)
                        if _is_finite_rect(ix, iy, iw, ih):
                            var sink_idx = len(eng.sinks) - 1
                            record_bbox(eng.sinks[sink_idx].layer_stack, ctm, SIMD[DType.float32, 4](ix, iy, ix + iw, iy + ih))
                            var cmd = empty_cmd(CMD_DRAW_IMAGE)
                            cmd.ctm = ctm
                            cmd.opacity = 1.0
                            cmd.image = Optional[Pixmap](pm^)
                            cmd.image_dst = SIMD[DType.float32, 4](ix, iy, iw, ih)
                            cmd.image_par = par
                            eng.sinks[sink_idx].cmds.append(cmd^)
                    elif img.kind == IMG_SUB_SVG:
                        var sub = parse_sub_svg(eng, img.bytes, budget)
                        var sub_doc = sub[0].copy()
                        var sw = sub[1][0]
                        var sh = sub[1][1]
                        var sub_vb_tf = sub[2]
                        var sub_vp = sub[3]
                        var iw = iw_opt.value() if iw_opt else sw
                        var ih = ih_opt.value() if ih_opt else sh
                        if _is_finite_rect(ix, iy, iw, ih):
                            var new_doc_idx = len(eng.docs)
                            var sub_root = sub_doc.doc.root
                            eng.docs.append(sub_doc^)
                            var vb = ViewBox(0.0, 0.0, sw, sh)
                            var fit_tf = view_box_transform(vb, ix, iy, iw, ih, par)
                            var sub_ctm = concat_tf(concat_tf(ctm, fit_tf), sub_vb_tf)
                            if _tf_finite(sub_ctm):
                                var sink_idx = len(eng.sinks) - 1
                                var dest = SIMD[DType.float32, 4](ix, iy, ix + iw, iy + ih)
                                record_bbox(eng.sinks[sink_idx].layer_stack, ctm, dest)
                                var cmd = empty_cmd(CMD_PUSH_LAYER)
                                cmd.opacity = 1.0
                                cmd.blend_mode = BM_NORMAL
                                cmd.has_rect_clip = True
                                cmd.rect_clip = dest
                                cmd.rect_clip_tf = ctm
                                cmd.has_layer_bbox_root = True
                                cmd.layer_bbox_root = transform_rect_aabb(ctm, dest)
                                eng.sinks[sink_idx].cmds.append(cmd^)
                                var saved_anc = eng.ancestors.copy()
                                eng.ancestors = List[NodeId]()
                                eng.ancestors.append(sub_root)
                                var saved_use = eng.use_cycle.copy()
                                eng.use_cycle = List[NodeId]()
                                var rc = WalkTask(WT_RESTORE_CONTEXT)
                                rc.ancestors = saved_anc^
                                rc.use_cycle = saved_use^
                                eng.tasks.append(rc^)
                                var pc = WalkTask(WT_PUSH_CMD)
                                pc.cmd = empty_cmd(CMD_POP_LAYER)
                                eng.tasks.append(pc^)
                                enqueue_doc_root_children(eng, new_doc_idx, sub_ctm, sub_vp, t.sub_depth + 1, options, budget)
                        # Rust drops the parsed sub-document (not part of the output) when the rect is not finite.
                    # IMG_SKIPPED_RASTER draws nothing (raster decode disabled by default, as in Rust).

    elif tag == TAG_TEXT or tag == TAG_FOREIGN_OBJECT:
        charge_text_subtree_budgets(eng.docs[doc_idx].doc, eng.docs[doc_idx].defs, node, t.sub_depth, budget)
        # Glyph emission needs the `text` feature (step 69 and text): not ported.


def emit_shape_nonrecursive(
    mut eng: CompileEngine,
    doc_idx: Int,
    var path: PathBuf,
    ctm: Transform,
    vp: SIMD[DType.float32, 2],
    style: InheritedStyle,
    local: LocalProps,
    sub_depth: Int,
    mut budget: CompileBudget,
) raises:
    """Resolves the paints for one shape, schedules its markers, and emits its DrawPath command."""
    if not style.visible:
        return
    var pb = path.bounds
    var bbox = SIMD[DType.float32, 4](pb.left, pb.top, pb.right, pb.bottom)
    var fres = resolve_paint_nonrecursive(
        style.fill, doc_idx, eng.docs[doc_idx], bbox, style.color, vp, style.font_size, budget, eng.res_guard, eng.arena
    )
    var has_fill = fres[0].__bool__()
    var fill_paint = Paint(0, SIMD[DType.uint8, 4](0), NONE_IDX)
    if fres[0]:
        fill_paint = fres[0].value()
    var fill_pat = fres[1].copy()
    var fill = FillStyle(fill_paint, style.fill_opacity, style.fill_rule)

    var has_stroke = False
    var stroke_paint = Paint(0, SIMD[DType.uint8, 4](0), NONE_IDX)
    var stroke_pat = Optional[PendingPattern]()
    if style.stroke_width > 0.0:
        var sres = resolve_paint_nonrecursive(
            style.stroke, doc_idx, eng.docs[doc_idx], bbox, style.color, vp, style.font_size, budget, eng.res_guard, eng.arena
        )
        if sres[0]:
            has_stroke = True
            stroke_paint = sres[0].value()
        stroke_pat = sres[1].copy()
    var stroke = StrokeStyle(
        stroke_paint,
        style.stroke_opacity,
        style.stroke_width,
        style.stroke_linecap,
        style.stroke_linejoin,
        style.stroke_miterlimit,
        style.stroke_dasharray.copy(),
        style.stroke_dashoffset,
        local.non_scaling_stroke,
    )

    var has_markers = style.marker_start.__bool__() or style.marker_mid.__bool__() or style.marker_end.__bool__()
    if has_markers:
        var placements = path_marker_placements(path)
        var scheduled_node = List[Int]()
        var scheduled_tf = List[Transform]()
        var scheduled_has_clip = List[Bool]()
        var scheduled_clip_rect = List[SIMD[DType.float32, 4]]()
        var scheduled_clip_tf = List[Transform]()
        var scheduled_vp = List[SIMD[DType.float32, 2]]()
        for pl in placements:
            var mid: Optional[String]
            if pl.pos == MARKER_START:
                mid = style.marker_start
            elif pl.pos == MARKER_MID:
                mid = style.marker_mid
            else:
                mid = style.marker_end
            if not mid:
                continue
            var mnode_opt = eng.docs[doc_idx].defs.get(mid.value())
            if not mnode_opt:
                continue
            var mnode = mnode_opt.value()
            var mel = eng.docs[doc_idx].doc.element_tag(mnode)
            if not (mel[0] and mel[1] == NS_SVG and mel[2] == "marker"):
                continue
            budget.charge_resource_ref(1)
            var mt_opt = marker_transform(eng.docs[doc_idx].doc, mnode, pl, style.stroke_width, vp, style.font_size)
            if mt_opt:
                var mt = mt_opt.value()
                var full_tf = concat_tf(ctm, mt.tf)
                var clip_tf = concat_tf(ctm, mt.clip_tf)
                var ok = _tf_finite(full_tf)
                if mt.has_clip:
                    ok = ok and _tf_finite(clip_tf)
                if ok:
                    scheduled_node.append(mnode)
                    scheduled_tf.append(full_tf)
                    scheduled_has_clip.append(mt.has_clip)
                    scheduled_clip_rect.append(mt.clip_rect)
                    scheduled_clip_tf.append(clip_tf)
                    scheduled_vp.append(mt.marker_vp)
        var k = len(scheduled_node) - 1
        while k >= 0:
            var st = WalkTask(WT_START_MARKER)
            st.doc_idx = doc_idx
            st.node = scheduled_node[k]
            st.ctm = scheduled_tf[k]
            st.has_clip = scheduled_has_clip[k]
            st.clip_rect = scheduled_clip_rect[k]
            st.clip_tf = scheduled_clip_tf[k]
            st.vp = scheduled_vp[k]
            st.color = style.color
            st.sub_depth = sub_depth
            eng.tasks.append(st^)
            k -= 1

    var sink_idx = len(eng.sinks) - 1
    var cmd_idx = len(eng.sinks[sink_idx].cmds)
    if has_fill or has_stroke:
        var draw_bbox = bbox
        if has_stroke:
            var pad = stroke.width * max(stroke.miter_limit, Float32(1.0)) * 0.5
            draw_bbox = SIMD[DType.float32, 4](bbox[0] - pad, bbox[1] - pad, bbox[2] + pad, bbox[3] + pad)
        record_bbox(eng.sinks[sink_idx].layer_stack, ctm, draw_bbox)
        var cmd = empty_cmd(CMD_DRAW_PATH)
        cmd.path = path^
        cmd.ctm = ctm
        cmd.has_fill = has_fill
        cmd.fill = fill^
        cmd.has_stroke = has_stroke
        cmd.stroke = stroke^
        cmd.stroke_first = style.paint_order_stroke_first
        cmd.crisp_edges = style.crisp_edges
        cmd.object_bbox = bbox
        eng.sinks[sink_idx].cmds.append(cmd^)

        # Stroke pattern entry is queued first, so the fill pattern runs first (LIFO, as in Rust).
        if stroke_pat:
            var sp = stroke_pat.value().copy()
            var st = WalkTask(WT_START_PATTERN)
            st.doc_idx = doc_idx
            st.is_stroke = True
            st.node = sp.pattern_node
            st.content_node = sp.content_node
            st.content_tf = sp.content_tf
            st.tile_vp = sp.tile_vp
            st.color = sp.current_color
            st.pattern_idx = sp.pattern_idx
            st.sub_depth = sub_depth
            st.target = MaskTarget(sink_idx, cmd_idx, doc_idx, ctm, False, bbox, vp, style.font_size, style.color, sub_depth)
            eng.tasks.append(st^)
        if fill_pat:
            var fp = fill_pat.value().copy()
            var ft = WalkTask(WT_START_PATTERN)
            ft.doc_idx = doc_idx
            ft.is_stroke = False
            ft.node = fp.pattern_node
            ft.content_node = fp.content_node
            ft.content_tf = fp.content_tf
            ft.tile_vp = fp.tile_vp
            ft.color = fp.current_color
            ft.pattern_idx = fp.pattern_idx
            ft.sub_depth = sub_depth
            ft.target = MaskTarget(sink_idx, cmd_idx, doc_idx, ctm, False, bbox, vp, style.font_size, style.color, sub_depth)
            eng.tasks.append(ft^)


def start_pattern(
    mut eng: CompileEngine,
    t: WalkTask,
    mut budget: CompileBudget,
) raises:
    """Enters a <pattern> tile: guards the pattern node and schedules its content in an isolated sink."""
    if not eng.res_guard.enter(t.doc_idx, t.node, budget):
        return
    push_sink(eng)
    var saved_anc = eng.ancestors.copy()
    eng.ancestors = ancestor_chain(eng.docs[t.doc_idx].doc, t.content_node)
    var saved_use = eng.use_cycle.copy()
    eng.use_cycle = List[NodeId]()
    var rc = WalkTask(WT_RESTORE_CONTEXT)
    rc.ancestors = saved_anc^
    rc.use_cycle = saved_use^
    eng.tasks.append(rc^)
    var fp = WalkTask(WT_FINISH_PATTERN)
    fp.pattern_idx = t.pattern_idx
    fp.is_stroke = t.is_stroke
    eng.tasks.append(fp^)
    var last = eng.docs[t.doc_idx].doc.nodes[t.content_node].last_child
    if last != NO_NODE:
        var ctx = ChildCtx(t.doc_idx, t.content_tf, t.tile_vp, 1, t.sub_depth)
        push_children(eng, last, ctx, InheritedStyle.root(t.color), False, LocalProps())


def _finish_fe_task(target: MaskTarget, prim_idx: Int, pop_guard: Bool) -> WalkTask:
    var ff = WalkTask(WT_FINISH_FE_IMAGE)
    ff.target = target.copy()
    ff.prim_idx = prim_idx
    ff.pop_guard = pop_guard
    return ff^


def start_fe_image(mut eng: CompileEngine, t: WalkTask, options: SvgOptions, mut budget: CompileBudget) raises:
    """Enters one deferred feImage sub-scene (Rust elements.rs start_fe_image). An element reference is
    entered like `use` with an identity CTM and a root style, guarded by its node; an embedded SVG
    document is parsed and its root children are scheduled. Either way a WT_FINISH_FE_IMAGE task
    stores the sub-sink commands in the primitive."""
    var doc_idx = t.target.doc_idx
    var pf = t.pending_fe.copy()
    if pf.kind == PFI_ELEMENT_REF:
        if not eng.res_guard.enter(doc_idx, pf.target, budget):
            return
        push_sink(eng)
        var saved_anc = eng.ancestors.copy()
        eng.ancestors = ancestor_chain(eng.docs[doc_idx].doc, pf.target)
        _ = eng.ancestors.pop()
        var saved_use = eng.use_cycle.copy()
        eng.use_cycle = List[NodeId]()
        var rc = WalkTask(WT_RESTORE_CONTEXT)
        rc.ancestors = saved_anc^
        rc.use_cycle = saved_use^
        eng.tasks.append(rc^)
        eng.tasks.append(_finish_fe_task(t.target, pf.prim_idx, True))
        var en = WalkTask(WT_ENTER)
        en.doc_idx = doc_idx
        en.node = pf.target
        en.ctm = Transform.identity()
        en.vp = t.target.vp
        en.style = InheritedStyle.root(t.target.current_color)
        en.has_parent_local = False
        en.parent_local = LocalProps()
        en.xml_depth = 1
        en.sub_depth = t.target.sub_depth
        en.is_use_root = True
        eng.tasks.append(en^)
    else:
        var parsed = parse_sub_svg(eng, pf.bytes.copy(), budget)
        var new_doc_idx = len(eng.docs)
        var sub_root = parsed[0].doc.root
        var sub_vb_tf = parsed[2]
        var sub_vp = parsed[3]
        eng.docs.append(parsed[0].copy())
        push_sink(eng)
        var saved_anc = eng.ancestors.copy()
        eng.ancestors = List[NodeId]()
        eng.ancestors.append(sub_root)
        var saved_use = eng.use_cycle.copy()
        eng.use_cycle = List[NodeId]()
        var rc = WalkTask(WT_RESTORE_CONTEXT)
        rc.ancestors = saved_anc^
        rc.use_cycle = saved_use^
        eng.tasks.append(rc^)
        eng.tasks.append(_finish_fe_task(t.target, pf.prim_idx, False))
        enqueue_doc_root_children(eng, new_doc_idx, sub_vb_tf, sub_vp, t.target.sub_depth + 1, options, budget)
