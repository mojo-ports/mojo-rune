# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/resources.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resource resolution helpers for the compile pass: the resource cycle guard, embedded sub-SVG
parsing, paint servers (gradients, patterns), `<clipPath>` and `<mask>` setup, text-budget charging
and bounding-box bookkeeping. All worklists stay iterative (no recursion).
"""

from rune_svg.compile_defs import (
    DefsTable,
    MASK_ALPHA,
    MASK_LUMINANCE,
    UNITS_OBJECT_BBOX,
    UNITS_USER_SPACE,
    bbox_to_user_tf,
    ancestor_chain,
    units_parse,
)
from rune_svg.compile_ir import (
    Arena,
    ClipPlan,
    ClipShape,
    MaskPlan,
    NONE_IDX,
    PK_CURRENT,
    PK_GRADIENT,
    PK_PATTERN,
    PK_SOLID,
    Paint,
    PatternPlan,
    DrawCmd,
)
from rune_svg.compile_shapes import build_shape, concat_tf, invert_tf, parse_transform, transform_rect_aabb
from rune_svg.css_color import PAINT_COLOR, PAINT_CURRENT_COLOR, PAINT_NONE, PaintValue, parse_url_ref
from rune_svg.aaa_stub import RULE_EVENODD, RULE_NONZERO
from rune_svg.css_mod import ResolvedProps, Stylesheet
from rune_svg.css_props import PROP_MASK, PROP_MASK_TYPE
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, MAX_SUB_SVG_BYTES, MAX_SUB_SVG_XML_DEPTH, decompress_svgz
from rune_svg.svg_bytes import eq_ignore_ascii_case, trim
from rune_svg.xml_mod import Length, LEN_PERCENT, XmlDoc, resolve_root_viewport, view_box_transform
from rune_svg.xml_arena import XmlParseScratch
from rune_svg.xml_types import NODE_TEXT, NO_NODE, NodeId, NS_SVG


def utf8_valid(bytes: List[UInt8]) -> Bool:
    """Strict UTF-8 validation (no overlongs, surrogates, or code points above U+10FFFF)."""
    var i = 0
    var n = len(bytes)
    while i < n:
        var b = Int(bytes[i])
        if b < 0x80:
            i += 1
            continue
        var need: Int
        var lo = 0x80
        var hi = 0xBF
        if 0xC2 <= b and b <= 0xDF:
            need = 1
        elif b == 0xE0:
            need = 2
            lo = 0xA0
        elif 0xE1 <= b and b <= 0xEC:
            need = 2
        elif b == 0xED:
            need = 2
            hi = 0x9F
        elif 0xEE <= b and b <= 0xEF:
            need = 2
        elif b == 0xF0:
            need = 3
            lo = 0x90
        elif 0xF1 <= b and b <= 0xF3:
            need = 3
        elif b == 0xF4:
            need = 3
            hi = 0x8F
        else:
            return False
        if i + need >= n:
            return False
        var c1 = Int(bytes[i + 1])
        if c1 < lo or c1 > hi:
            return False
        for k in range(2, need + 1):
            var ck = Int(bytes[i + k])
            if ck < 0x80 or ck > 0xBF:
                return False
        i += need + 1
    return True


@fieldwise_init
struct OwnedDoc(Copyable, Movable):
    """Parsed document bundle for the root and each embedded sub-SVG."""

    var doc: XmlDoc
    var sheet: Stylesheet
    var defs: DefsTable

    def __init__(out self):
        self.doc = XmlDoc()
        self.sheet = Stylesheet()
        self.defs = DefsTable()

    def clear(mut self):
        self.doc.clear()
        self.sheet = Stylesheet()
        self.defs.clear()


struct ResourceGuard(Copyable, Movable):
    """Active (doc, node) resource stack with a depth limit (cycle and nesting guard)."""

    var active_doc: List[Int]
    var active_node: List[NodeId]
    var depth: Int

    def __init__(out self):
        self.active_doc = List[Int]()
        self.active_node = List[NodeId]()
        self.depth = 0

    def clear(mut self):
        self.active_doc = List[Int]()
        self.active_node = List[NodeId]()
        self.depth = 0

    def can_enter(self, doc_idx: Int, node: NodeId, budget: CompileBudget) raises -> Bool:
        for i in range(len(self.active_doc)):
            if self.active_doc[i] == doc_idx and self.active_node[i] == node:
                return False
        if self.depth >= budget.max_resource_depth:
            raise Error(
                "SVG exceeds maximum resource nesting depth of " + String(budget.max_resource_depth)
            )
        return True

    def enter(mut self, doc_idx: Int, node: NodeId, budget: CompileBudget) raises -> Bool:
        if not self.can_enter(doc_idx, node, budget):
            return False
        self.active_doc.append(doc_idx)
        self.active_node.append(node)
        self.depth += 1
        return True

    def exit(mut self):
        if len(self.active_doc) > 0:
            _ = self.active_doc.pop()
            _ = self.active_node.pop()
        if self.depth > 0:
            self.depth -= 1


@fieldwise_init
struct PendingPattern(Copyable, ImplicitlyCopyable, Movable):
    var pattern_node: NodeId
    var content_node: NodeId
    var content_tf: Transform
    var tile_vp: SIMD[DType.float32, 2]
    var current_color: SIMD[DType.uint8, 4]
    var pattern_idx: Int


@fieldwise_init
struct PreparedMask(Copyable, Movable):
    var mask_node: NodeId
    var mask_type: Int
    var rect_user: SIMD[DType.float32, 4]
    var content_ctm: Transform
    var has_parent_mask_id: Bool
    var parent_mask_id: String


@fieldwise_init
struct PendingLayer(Copyable, Movable):
    """Isolated layer metadata finalized when its element exits (Rust PendingLayer)."""

    var push_cmd_idx: Int
    var doc_idx: Int
    var owner_ctm: Transform
    var vp: SIMD[DType.float32, 2]
    var font_size: Float32
    var current_color: SIMD[DType.uint8, 4]
    var sub_depth: Int
    var has_clip_id: Bool
    var clip_id: String
    var has_mask_id: Bool
    var mask_id: String
    var has_filter_raw: Bool
    var filter_raw: String
    var has_bbox_root: Bool
    var bbox_root: SIMD[DType.float32, 4]
    var has_bbox_local: Bool
    var bbox_local: SIMD[DType.float32, 4]


def _fin32(v: Float32) -> Bool:
    return v == v and abs(v) <= Float32(3.4028234663852886e38)


def _fin_box(b: SIMD[DType.float32, 4]) -> Bool:
    return _fin32(b[0]) and _fin32(b[1]) and _fin32(b[2]) and _fin32(b[3])


def _fin_tf(t: Transform) -> Bool:
    return _fin32(t.xx) and _fin32(t.xy) and _fin32(t.yx) and _fin32(t.yy) and _fin32(t.x) and _fin32(t.y)


def parse_sub_svg_doc(
    bytes: List[UInt8],
    mut budget: CompileBudget,
    mut dst: OwnedDoc,
) raises -> Tuple[SIMD[DType.float32, 2], Transform, SIMD[DType.float32, 2]]:
    """Parses an embedded data:image/svg+xml document into dst under the sub-SVG limits.

    Returns (intrinsic size, root viewBox transform, viewport size). The shared budget is restored
    afterwards; dst is cleared on failure.
    """
    dst.clear()
    var saved_max_bytes = budget.max_bytes
    var saved_max_depth = budget.max_xml_depth
    var saved_max_text = budget.max_text_bytes
    var saved_max_tref = budget.max_tref_bytes

    var sub_max_bytes = min(MAX_SUB_SVG_BYTES, saved_max_bytes)
    budget.max_bytes = sub_max_bytes
    budget.max_xml_depth = min(MAX_SUB_SVG_XML_DEPTH, saved_max_depth)
    budget.max_text_bytes = min(budget.max_text_bytes, budget.text_bytes_used + sub_max_bytes)
    budget.max_tref_bytes = min(budget.max_tref_bytes, budget.tref_bytes_used + sub_max_bytes)

    var result = Tuple[SIMD[DType.float32, 2], Transform, SIMD[DType.float32, 2]](
        SIMD[DType.float32, 2](0.0), Transform.identity(), SIMD[DType.float32, 2](0.0)
    )
    var failed = False
    var message = String("")
    try:
        if len(bytes) > sub_max_bytes:
            raise Error("SVG is too large")
        var raw = bytes.copy()
        if len(bytes) >= 2 and bytes[0] == 0x1F and bytes[1] == 0x8B:
            raw = decompress_svgz(bytes, sub_max_bytes)
        if not utf8_valid(raw):
            raise Error("SVG is not UTF-8")
        var text = String(unsafe_from_utf8=raw)
        var scratch = XmlParseScratch()
        dst.doc.parse_into_reused(text, budget, False, scratch)
        var rv = resolve_root_viewport(dst.doc)
        var root_vb_tf = Transform.identity()
        if rv.has_view_box:
            root_vb_tf = view_box_transform(
                rv.view_box, 0.0, 0.0, rv.w, rv.h, rv.par
            )
        dst.sheet = Stylesheet.from_doc(dst.doc, budget)
        dst.defs.populate_from(dst.doc)
        var vp = SIMD[DType.float32, 2](rv.w, rv.h)
        if rv.has_view_box:
            vp = SIMD[DType.float32, 2](rv.view_box.w, rv.view_box.h)
        result = (SIMD[DType.float32, 2](rv.w, rv.h), root_vb_tf, vp)
    except err:
        failed = True
        message = String(err)

    budget.max_bytes = saved_max_bytes
    budget.max_xml_depth = saved_max_depth
    budget.max_text_bytes = saved_max_text
    budget.max_tref_bytes = saved_max_tref
    if failed:
        dst.clear()
        raise Error(message)
    return result^


def resolve_paint_nonrecursive(
    pv: PaintValue,
    doc_idx: Int,
    mut owned: OwnedDoc,
    bbox: SIMD[DType.float32, 4],
    current_color: SIMD[DType.uint8, 4],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
    mut budget: CompileBudget,
    res_guard: ResourceGuard,
    mut arena: Arena,
) raises -> Tuple[Optional[Paint], Optional[PendingPattern]]:
    """Resolves a fill or stroke paint. Patterns return a placeholder plan plus a pending entry."""
    if pv.kind == PAINT_NONE:
        return (Optional[Paint](), Optional[PendingPattern]())
    if pv.kind == PAINT_CURRENT_COLOR:
        return (Optional(Paint(PK_CURRENT, SIMD[DType.uint8, 4](0), NONE_IDX)), Optional[PendingPattern]())
    if pv.kind == PAINT_COLOR:
        return (Optional(Paint(PK_SOLID, pv.color, NONE_IDX)), Optional[PendingPattern]())

    # PAINT_URL: fallback is a solid color when present.
    var fb: Optional[Paint] = None
    if pv.has_fallback:
        fb = Optional(Paint(PK_SOLID, pv.fallback, NONE_IDX))
    var target_opt = owned.defs.get(pv.url_id)
    if not target_opt:
        return (fb, Optional[PendingPattern]())
    var target = target_opt.value()
    var t = owned.doc.element_tag(target)
    if not (t[0] and t[1] == NS_SVG):
        return (fb, Optional[PendingPattern]())
    var tag = t[2]
    if tag == "linearGradient" or tag == "radialGradient":
        var g = owned.defs.resolve_gradient(owned.doc, owned.sheet, target, current_color, budget)
        if g:
            arena.gradients.append(g.value().copy())
            return (Optional(Paint(PK_GRADIENT, SIMD[DType.uint8, 4](0), len(arena.gradients) - 1)), Optional[PendingPattern]())
        return (fb, Optional[PendingPattern]())
    if tag == "pattern":
        budget.charge_resource_ref(1)
        if not res_guard.can_enter(doc_idx, target, budget):
            return (fb, Optional[PendingPattern]())
        var meta_opt = owned.defs.resolve_pattern_meta(owned.doc, target, budget)
        if not meta_opt:
            return (fb, Optional[PendingPattern]())
        var meta = meta_opt.value()
        var bw = bbox[2] - bbox[0]
        var bh = bbox[3] - bbox[1]
        var rx: Float32
        var ry: Float32
        var rw: Float32
        var rh: Float32
        if meta.units == UNITS_OBJECT_BBOX:
            if not _fin32(bw) or not _fin32(bh) or bw <= 0.0 or bh <= 0.0:
                return (fb, Optional[PendingPattern]())
            rx = bbox[0] + meta.x.resolve_bbox(bw, font_size)
            ry = bbox[1] + meta.y.resolve_bbox(bh, font_size)
            rw = meta.w.resolve_bbox(bw, font_size)
            rh = meta.h.resolve_bbox(bh, font_size)
        else:
            rx = meta.x.resolve(vp[0], font_size)
            ry = meta.y.resolve(vp[1], font_size)
            rw = meta.w.resolve(vp[0], font_size)
            rh = meta.h.resolve(vp[1], font_size)
        if not _fin32(rx) or not _fin32(ry) or not _fin32(rw) or not _fin32(rh) or rw <= 0.0 or rh <= 0.0:
            return (fb, Optional[PendingPattern]())
        var content_tf: Transform
        if meta.has_view_box:
            content_tf = view_box_transform(meta.view_box, 0.0, 0.0, rw, rh, meta.par)
        elif meta.content_units == UNITS_OBJECT_BBOX:
            content_tf = Transform(bw, 0.0, 0.0, bh, 0.0, 0.0)
        else:
            content_tf = Transform.identity()
        var cmds = List[DrawCmd]()
        arena.patterns.append(PatternPlan(SIMD[DType.float32, 4](rx, ry, rw, rh), meta.transform, cmds^))
        var pidx = len(arena.patterns) - 1
        var pending = PendingPattern(
            target,
            meta.content_node,
            content_tf,
            SIMD[DType.float32, 2](rw, rh),
            current_color,
            pidx,
        )
        return (Optional(Paint(PK_PATTERN, SIMD[DType.uint8, 4](0), pidx)), Optional(pending))
    return (fb, Optional[PendingPattern]())


comptime CA_ROOT: Int = 0
comptime CA_PARENT: Int = 1
comptime CA_SHAPE_CHILD: Int = 2


@fieldwise_init
struct _ClipTask(Copyable, ImplicitlyCopyable, Movable):
    var is_pop: Bool
    var nid: NodeId
    var cur_tf: Transform
    var depth: Int


@fieldwise_init
struct _ClipFrame(Copyable, Movable):
    var owner_ctm: Transform
    var has_owner_bbox: Bool
    var owner_bbox: SIMD[DType.float32, 4]
    var units: Int
    var clip_tf: Transform
    var content_base_ctm: Transform
    var shapes: List[ClipShape]
    var pending: List[_ClipTask]
    var use_cycle: List[NodeId]
    var has_parent_clip_id: Bool
    var parent_clip_id: String
    var parent_clip: Int
    var parent_done: Bool
    var attach_kind: Int
    var attach_shape_idx: Int


def _clip_make_frame(
    doc_idx: Int,
    owned: OwnedDoc,
    id: String,
    o_ctm: Transform,
    has_o_bbox: Bool,
    o_bbox: SIMD[DType.float32, 4],
    attach_kind: Int,
    attach_shape_idx: Int,
    mut budget: CompileBudget,
    mut res_guard: ResourceGuard,
) raises -> Optional[_ClipFrame]:
    var cnode_opt = owned.defs.get(id)
    if not cnode_opt:
        return None
    var cnode = cnode_opt.value()
    var el = owned.doc.element_tag(cnode)
    if not (el[0] and el[1] == NS_SVG and el[2] == "clipPath"):
        return None
    budget.charge_resource_ref(1)
    if not res_guard.enter(doc_idx, cnode, budget):
        return None
    var units = units_parse(owned.doc.attr(cnode, "clipPathUnits"), UNITS_USER_SPACE)
    var clip_tf = Transform.identity()
    var ctf = owned.doc.attr(cnode, "transform")
    if ctf:
        clip_tf = parse_transform(ctf.value())
    var unit_tf = Transform.identity()
    if units == UNITS_OBJECT_BBOX and has_o_bbox:
        unit_tf = bbox_to_user_tf(o_bbox, Transform.identity())
    var content_base = concat_tf(o_ctm, concat_tf(clip_tf, unit_tf))
    var children = owned.doc.children(cnode)
    var pending = List[_ClipTask]()
    var k = len(children) - 1
    while k >= 0:
        pending.append(_ClipTask(False, children[k], Transform.identity(), 0))
        k -= 1
    var pid_opt = owned.doc.attr(cnode, "clip-path")
    var has_pid = False
    var pid = String("")
    if pid_opt:
        var r = parse_url_ref(pid_opt.value())
        if r:
            has_pid = True
            pid = r.value()
    return Optional(_ClipFrame(
        o_ctm,
        has_o_bbox,
        o_bbox,
        units,
        clip_tf,
        content_base,
        List[ClipShape](),
        pending^,
        List[NodeId](),
        has_pid,
        pid,
        NONE_IDX,
        False,
        attach_kind,
        attach_shape_idx,
    ))


def build_clip_plan(
    doc_idx: Int,
    owned: OwnedDoc,
    clip_id: String,
    owner_ctm: Transform,
    has_owner_bbox: Bool,
    owner_bbox: SIMD[DType.float32, 4],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
    mut budget: CompileBudget,
    mut res_guard: ResourceGuard,
    mut arena: Arena,
) raises -> Int:
    """Builds a <clipPath> (with chained clip-path and per-shape clip-path intersections).

    Returns the arena index of the root plan, or NONE_IDX when the clip does not resolve.
    """
    var root_opt = _clip_make_frame(
        doc_idx, owned, clip_id, owner_ctm, has_owner_bbox, owner_bbox, CA_ROOT, -1, budget, res_guard
    )
    if not root_opt:
        return NONE_IDX
    var frames = List[_ClipFrame]()
    frames.append(root_opt.value().copy())
    try:
        while len(frames) > 0:
            var ti = len(frames) - 1
            if len(frames[ti].pending) > 0:
                var task = frames[ti].pending.pop()
                if task.is_pop:
                    _ = frames[ti].use_cycle.pop()
                    continue
                budget.charge_nodes(1)
                if task.depth > budget.max_xml_depth:
                    raise Error("SVG clipPath nesting is too deep")
                var el = owned.doc.element_tag(task.nid)
                if not (el[0] and el[1] == NS_SVG):
                    continue
                var tag = el[2]
                var disp = owned.doc.attr(task.nid, "display")
                if disp and eq_ignore_ascii_case(trim(disp.value()), "none"):
                    continue
                var ntf = task.cur_tf
                var ts = owned.doc.attr(task.nid, "transform")
                if ts:
                    ntf = concat_tf(ntf, parse_transform(ts.value()))
                if tag == "use":
                    var href = owned.doc.href(task.nid)
                    if href:
                        var h = trim(href.value())
                        if h.byte_length() > 0 and h.as_bytes()[0] == 35:
                            var tid = String(unsafe_from_utf8=h.as_bytes()[1:])
                            var target_opt = owned.defs.get(tid)
                            if target_opt:
                                var target = target_opt.value()
                                var in_use = False
                                for u in frames[ti].use_cycle:
                                    if u == target:
                                        in_use = True
                                if not in_use:
                                    var ux = Float32(0.0)
                                    var uxa = owned.doc.attr(task.nid, "x")
                                    if uxa:
                                        var l = Length.parse(uxa.value())
                                        if l:
                                            ux = l.value().resolve(vp[0], font_size)
                                    var uy = Float32(0.0)
                                    var uya = owned.doc.attr(task.nid, "y")
                                    if uya:
                                        var l = Length.parse(uya.value())
                                        if l:
                                            uy = l.value().resolve(vp[1], font_size)
                                    frames[ti].use_cycle.append(target)
                                    frames[ti].pending.append(_ClipTask(True, NO_NODE, Transform.identity(), 0))
                                    frames[ti].pending.append(_ClipTask(
                                        False,
                                        target,
                                        concat_tf(ntf, Transform(1.0, 0.0, 0.0, 1.0, ux, uy)),
                                        task.depth + 1,
                                    ))
                    continue
                var p_opt = build_shape(owned.doc, task.nid, tag, vp, font_size)
                if p_opt:
                    var p = p_opt.value().copy()
                    var rule = RULE_NONZERO
                    var cr = owned.doc.attr(task.nid, "clip-rule")
                    if cr and trim(cr.value()) == "evenodd":
                        rule = RULE_EVENODD
                    var pb = p.bounds
                    var shape_bbox = SIMD[DType.float32, 4](pb.left, pb.top, pb.right, pb.bottom)
                    var shape_idx = len(frames[ti].shapes)
                    var content_base = frames[ti].content_base_ctm
                    frames[ti].shapes.append(ClipShape(p^, ntf, rule, NONE_IDX))
                    var ccp = owned.doc.attr(task.nid, "clip-path")
                    if ccp:
                        var child_id_opt = parse_url_ref(ccp.value())
                        if child_id_opt:
                            var child_owner_ctm = concat_tf(content_base, ntf)
                            var cf = _clip_make_frame(
                                doc_idx,
                                owned,
                                child_id_opt.value(),
                                child_owner_ctm,
                                True,
                                shape_bbox,
                                CA_SHAPE_CHILD,
                                shape_idx,
                                budget,
                                res_guard,
                            )
                            if cf:
                                frames.append(cf.value().copy())
                continue

            if not frames[ti].parent_done:
                frames[ti].parent_done = True
                if frames[ti].has_parent_clip_id:
                    var pid = frames[ti].parent_clip_id
                    var o_ctm = frames[ti].owner_ctm
                    var o_has = frames[ti].has_owner_bbox
                    var o_bbox = frames[ti].owner_bbox
                    var pf = _clip_make_frame(doc_idx, owned, pid, o_ctm, o_has, o_bbox, CA_PARENT, -1, budget, res_guard)
                    if pf:
                        frames.append(pf.value().copy())
                continue

            var done = frames.pop()
            res_guard.exit()
            var done_attach_kind = done.attach_kind
            var done_attach_idx = done.attach_shape_idx
            arena.clips.append(ClipPlan(
                done.shapes.copy(),
                done.units,
                done.clip_tf,
                done.owner_ctm,
                done.has_owner_bbox,
                done.owner_bbox,
                done.parent_clip,
            ))
            var plan_idx = len(arena.clips) - 1
            if done_attach_kind == CA_ROOT:
                return plan_idx
            var last = len(frames) - 1
            if done_attach_kind == CA_PARENT:
                if last >= 0:
                    frames[last].parent_clip = plan_idx
            else:
                if last >= 0:
                    frames[last].shapes[done_attach_idx].child_clip = plan_idx
        return NONE_IDX
    except err:
        for _ in range(len(frames)):
            res_guard.exit()
        raise err


def _mask_len(doc: XmlDoc, node: NodeId, name: String, default: Length) -> Optional[Length]:
    var raw = doc.attr(node, name)
    if not raw:
        return Optional(default)
    return Length.parse(raw.value())


def prepare_mask_level(
    doc_idx: Int,
    owned: OwnedDoc,
    mask_id: String,
    owner_ctm: Transform,
    has_owner_bbox: Bool,
    owner_bbox: SIMD[DType.float32, 4],
    vp: SIMD[DType.float32, 2],
    font_size: Float32,
    mut budget: CompileBudget,
    mut res_guard: ResourceGuard,
) raises -> Optional[PreparedMask]:
    """Resolves one <mask> level and enters the guard (the caller exits it at FinishMask)."""
    var mnode_opt = owned.defs.get(mask_id)
    if not mnode_opt:
        return None
    var mnode = mnode_opt.value()
    var el = owned.doc.element_tag(mnode)
    if not (el[0] and el[1] == NS_SVG and el[2] == "mask"):
        return None
    budget.charge_resource_ref(1)
    if not res_guard.enter(doc_idx, mnode, budget):
        return None

    var anc = ancestor_chain(owned.doc, mnode)
    var mprops_ok = True
    var mprops_err = String("")
    var mprops = ResolvedProps()
    try:
        mprops = owned.sheet.resolve_props(owned.doc, anc, budget)
    except err:
        mprops_ok = False
        mprops_err = String(err)
    if not mprops_ok:
        res_guard.exit()
        raise Error(mprops_err)

    var mask_type = MASK_LUMINANCE
    if mprops.has(PROP_MASK_TYPE):
        if eq_ignore_ascii_case(trim(mprops.get(PROP_MASK_TYPE).value()), "alpha"):
            mask_type = MASK_ALPHA
    var mask_units = units_parse(owned.doc.attr(mnode, "maskUnits"), UNITS_OBJECT_BBOX)
    var content_units = units_parse(owned.doc.attr(mnode, "maskContentUnits"), UNITS_USER_SPACE)

    var mx = _mask_len(owned.doc, mnode, "x", Length(LEN_PERCENT, -0.1))
    var my = _mask_len(owned.doc, mnode, "y", Length(LEN_PERCENT, -0.1))
    var mw = _mask_len(owned.doc, mnode, "width", Length(LEN_PERCENT, 1.2))
    var mh = _mask_len(owned.doc, mnode, "height", Length(LEN_PERCENT, 1.2))
    var rect = SIMD[DType.float32, 4](0.0)
    if mx and my and mw and mh:
        var lx = mx.value()
        var ly = my.value()
        var lw = mw.value()
        var lh = mh.value()
        if mask_units == UNITS_OBJECT_BBOX and has_owner_bbox:
            var b = owner_bbox
            var bw = b[2] - b[0]
            var bh = b[3] - b[1]
            if _fin32(bw) and _fin32(bh):
                rect = SIMD[DType.float32, 4](
                    b[0] + lx.resolve_bbox(bw, font_size),
                    b[1] + ly.resolve_bbox(bh, font_size),
                    lw.resolve_bbox(bw, font_size),
                    lh.resolve_bbox(bh, font_size),
                )
        elif mask_units == UNITS_USER_SPACE:
            rect = SIMD[DType.float32, 4](
                lx.resolve(vp[0], font_size),
                ly.resolve(vp[1], font_size),
                lw.resolve(vp[0], font_size),
                lh.resolve(vp[1], font_size),
            )
    var rect_user: SIMD[DType.float32, 4]
    var rx = rect[0]
    var ry = rect[1]
    var rw = rect[2]
    var rh = rect[3]
    if _fin32(rx) and _fin32(ry) and _fin32(rw) and _fin32(rh) and _fin32(rx + rw) and _fin32(ry + rh) and rw > 0.0 and rh > 0.0:
        rect_user = rect
    else:
        rect_user = SIMD[DType.float32, 4](0.0)

    var content_ctm = owner_ctm
    if content_units == UNITS_OBJECT_BBOX and has_owner_bbox:
        content_ctm = concat_tf(owner_ctm, bbox_to_user_tf(owner_bbox, Transform.identity()))

    var has_pm = False
    var pm = String("")
    var pm_raw = mprops.get(PROP_MASK)
    if pm_raw:
        var r = parse_url_ref(pm_raw.value())
        if r:
            has_pm = True
            pm = r.value()
    return Optional(PreparedMask(mnode, mask_type, rect_user, content_ctm, has_pm, pm))


def charge_text_subtree_budgets(
    doc: XmlDoc,
    defs: DefsTable,
    root: NodeId,
    sub_depth: Int,
    mut budget: CompileBudget,
) raises:
    """Charges text and <tref> bytes for a text subtree (Rust charge_text_subtree_budgets)."""
    var stack = List[NodeId]()
    stack.append(root)
    while len(stack) > 0:
        var id = stack.pop()
        var n = doc.nodes[id]
        if n.kind == NODE_TEXT:
            budget.charge_text_bytes_at_depth(doc.str(n.text).byte_length(), sub_depth)
        else:
            var el = doc.element_tag(id)
            if el[1] == NS_SVG and el[2] == "tref":
                var nbytes = 0
                var href = doc.href(id)
                if href:
                    var h = trim(href.value())
                    if h.byte_length() > 0 and h.as_bytes()[0] == 35:
                        var tid = String(unsafe_from_utf8=h.as_bytes()[1:])
                        var target_opt = defs.get(tid)
                        if target_opt:
                            nbytes = doc.collect_text(target_opt.value(), budget.max_tref_bytes).byte_length()
                budget.charge_tref(nbytes)
                if sub_depth > 0:
                    budget.charge_text_bytes_at_depth(nbytes, sub_depth)
            for child in doc.children(id):
                stack.append(child)


def union_bbox(mut has: Bool, mut dst: SIMD[DType.float32, 4], add: SIMD[DType.float32, 4]):
    if has:
        dst[0] = min(dst[0], add[0])
        dst[1] = min(dst[1], add[1])
        dst[2] = max(dst[2], add[2])
        dst[3] = max(dst[3], add[3])
    else:
        has = True
        dst = add


def record_bbox(mut layers: List[PendingLayer], ctm: Transform, local_bbox: SIMD[DType.float32, 4]):
    """Adds a local box to every open layer's root and local bounds (Rust record_bbox)."""
    if not _fin_box(local_bbox):
        return
    var root_b = transform_rect_aabb(ctm, local_bbox)
    if not _fin_box(root_b):
        return
    for i in range(len(layers)):
        var has_r = layers[i].has_bbox_root
        var r = layers[i].bbox_root
        union_bbox(has_r, r, root_b)
        layers[i].has_bbox_root = has_r
        layers[i].bbox_root = r
        var inv = invert_tf(layers[i].owner_ctm)
        var lb = root_b
        if inv:
            lb = transform_rect_aabb(inv.value(), root_b)
        if _fin_box(lb):
            var has_l = layers[i].has_bbox_local
            var l = layers[i].bbox_local
            union_bbox(has_l, l, lb)
            layers[i].has_bbox_local = has_l
            layers[i].bbox_local = l


def is_non_rendering_tag(tag: String) -> Bool:
    var NON_RENDERING: List[String] = [
        "defs", "clipPath", "mask", "pattern", "marker", "filter", "linearGradient", "radialGradient",
        "stop", "symbol", "style", "title", "desc", "metadata", "script",
    ]
    for k in NON_RENDERING:
        if tag == k:
            return True
    return False
