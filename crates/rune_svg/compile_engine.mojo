# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/walk.rs (engine state)
# and crates/rune-svg/src/compile/walk/cold.rs and the walk helpers of compile/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compile engine state: the explicit worklist (WalkTask), command sinks, child scheduling, the
root and sub-document style resolution, and the layer finishing step (clip, filter plan, and the
deferred filter feImage and mask tasks).

The Rust enum WalkTask is one struct with a kind tag; each kind reads only its own fields.
Rust Rc<InheritedStyle> and Rc<LocalProps> sharing is plain value copies here.
"""

from rune_svg.aaa_stub import RULE_NONZERO
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_defs import ancestor_chain, parse_opacity
from rune_svg.compile_ir import (
    Arena,
    CMD_POP_LAYER,
    CMD_PUSH_LAYER,
    DrawCmd,
    MaskPlan,
    NONE_IDX,
    Rect4,
    empty_cmd,
)
from rune_svg.compile_resources import (
    OwnedDoc,
    PendingLayer,
    ResourceGuard,
    build_clip_plan,
    parse_sub_svg_doc,
)
from rune_svg.compile_shapes import concat_tf, parse_transform, transform_rect_aabb
from rune_svg.compile_style import InheritedStyle, LocalProps
from rune_svg.css_props import PROP_FILTER
from rune_svg.filter.parse import PendingFeImage, parse_filter_attr
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgError, SvgOptions
from rune_svg.svg_bytes import eq_ignore_ascii_case, trim
from rune_svg.xml_types import NO_NODE, NodeId, NS_SVG

# WalkTask kinds.
comptime WT_ENTER: Int = 0
comptime WT_EXIT_ELEMENT: Int = 1
comptime WT_POP_RESOURCE_GUARD: Int = 2
comptime WT_PUSH_CMD: Int = 3
comptime WT_RESTORE_CONTEXT: Int = 4
comptime WT_START_MARKER: Int = 5
comptime WT_START_PATTERN: Int = 6
comptime WT_FINISH_PATTERN: Int = 7
comptime WT_START_MASK: Int = 8
comptime WT_FINISH_MASK: Int = 9
comptime WT_START_FILTER_IMAGES: Int = 10
comptime WT_START_FE_IMAGE: Int = 11
comptime WT_FINISH_FE_IMAGE: Int = 12


@fieldwise_init
struct ChildCtx(Copyable, ImplicitlyCopyable, Movable):
    var doc_idx: Int
    var ctm: Transform
    var vp: SIMD[DType.float32, 2]
    var xml_depth: Int
    var sub_depth: Int


@fieldwise_init
struct MaskTarget(Copyable, ImplicitlyCopyable, Movable):
    var target_sink_idx: Int
    var push_cmd_idx: Int
    var doc_idx: Int
    var owner_ctm: Transform
    var has_owner_bbox: Bool
    var owner_bbox: SIMD[DType.float32, 4]
    var vp: SIMD[DType.float32, 2]
    var font_size: Float32
    var current_color: SIMD[DType.uint8, 4]
    var sub_depth: Int


struct CmdSink(Copyable, Movable):
    var cmds: List[DrawCmd]
    var layer_stack: List[PendingLayer]

    def __init__(out self):
        self.cmds = List[DrawCmd]()
        self.layer_stack = List[PendingLayer]()


struct WalkTask(Copyable, Movable):
    """One worklist entry. Only the fields of its kind are meaningful."""

    var kind: Int
    var doc_idx: Int
    var node: NodeId
    var ctm: Transform
    var vp: SIMD[DType.float32, 2]
    var style: InheritedStyle
    var has_parent_local: Bool
    var parent_local: LocalProps
    var xml_depth: Int
    var sub_depth: Int
    var has_use_target: Bool
    var use_target: NodeId
    var is_use_root: Bool
    var pop_ancestor: Bool
    var pop_use_cycle: Bool
    var finish_layer: Bool
    var cmd: DrawCmd
    var ancestors: List[NodeId]
    var use_cycle: List[NodeId]
    var has_clip: Bool
    var clip_rect: SIMD[DType.float32, 4]
    var clip_tf: Transform
    var color: SIMD[DType.uint8, 4]
    var target: MaskTarget
    var mask_id: String
    var mask_type: Int
    var has_rect_user: Bool
    var rect_user: SIMD[DType.float32, 4]
    var has_parent_mask_id: Bool
    var parent_mask_id: String
    var mask_chain_depth: Int
    var pattern_idx: Int
    var content_node: NodeId
    var content_tf: Transform
    var tile_vp: SIMD[DType.float32, 2]
    var is_stroke: Bool
    var filter_node: NodeId
    var pending_images: List[PendingFeImage]
    var pending_fe: PendingFeImage
    var prim_idx: Int
    var pop_guard: Bool

    def __init__(out self, kind: Int):
        self.kind = kind
        self.doc_idx = 0
        self.node = NO_NODE
        self.ctm = Transform.identity()
        self.vp = SIMD[DType.float32, 2](0.0)
        self.style = InheritedStyle.root(SIMD[DType.uint8, 4](0, 0, 0, 255))
        self.has_parent_local = False
        self.parent_local = LocalProps()
        self.xml_depth = 0
        self.sub_depth = 0
        self.has_use_target = False
        self.use_target = NO_NODE
        self.is_use_root = False
        self.pop_ancestor = False
        self.pop_use_cycle = False
        self.finish_layer = False
        self.cmd = empty_cmd(CMD_POP_LAYER)
        self.ancestors = List[NodeId]()
        self.use_cycle = List[NodeId]()
        self.has_clip = False
        self.clip_rect = SIMD[DType.float32, 4](0.0)
        self.clip_tf = Transform.identity()
        self.color = SIMD[DType.uint8, 4](0, 0, 0, 255)
        self.target = MaskTarget(
            0, 0, 0, Transform.identity(), False, SIMD[DType.float32, 4](0.0),
            SIMD[DType.float32, 2](0.0), 12.0, SIMD[DType.uint8, 4](0, 0, 0, 255), 0,
        )
        self.mask_id = String("")
        self.mask_type = 0
        self.has_rect_user = False
        self.rect_user = SIMD[DType.float32, 4](0.0)
        self.has_parent_mask_id = False
        self.parent_mask_id = String("")
        self.mask_chain_depth = 0
        self.pattern_idx = NONE_IDX
        self.content_node = NO_NODE
        self.content_tf = Transform.identity()
        self.tile_vp = SIMD[DType.float32, 2](0.0)
        self.is_stroke = False
        self.filter_node = NO_NODE
        self.pending_images = List[PendingFeImage]()
        self.pending_fe = PendingFeImage(0, 0, NO_NODE, List[UInt8]())
        self.prim_idx = 0
        self.pop_guard = False


struct CompileEngine(Movable):
    var docs: List[OwnedDoc]
    var sinks: List[CmdSink]
    var res_guard: ResourceGuard
    var tasks: List[WalkTask]
    var ancestors: List[NodeId]
    var use_cycle: List[NodeId]
    var arena: Arena

    def __init__(out self):
        self.docs = List[OwnedDoc]()
        self.sinks = List[CmdSink]()
        self.res_guard = ResourceGuard()
        self.tasks = List[WalkTask]()
        self.ancestors = List[NodeId]()
        self.use_cycle = List[NodeId]()
        self.arena = Arena()


def push_sink(mut eng: CompileEngine):
    eng.sinks.append(CmdSink())


def push_children(
    mut eng: CompileEngine,
    last_child: NodeId,
    ctx: ChildCtx,
    style: InheritedStyle,
    has_parent_local: Bool,
    parent_local: LocalProps,
):
    """Schedules a sibling chain (given by its last child) so the first child runs first."""
    var kids = List[NodeId]()
    var cur = last_child
    while cur != NO_NODE:
        kids.append(cur)
        cur = eng.docs[ctx.doc_idx].doc.nodes[cur].prev_sibling
    # kids holds the last child first; push in that order so the first child is popped first.
    for i in range(len(kids)):
        var t = WalkTask(WT_ENTER)
        t.doc_idx = ctx.doc_idx
        t.node = kids[i]
        t.ctm = ctx.ctm
        t.vp = ctx.vp
        t.style = style.copy()
        t.has_parent_local = has_parent_local
        t.parent_local = parent_local.copy()
        t.xml_depth = ctx.xml_depth
        t.sub_depth = ctx.sub_depth
        eng.tasks.append(t^)


def parse_sub_svg(
    mut eng: CompileEngine, bytes: List[UInt8], mut budget: CompileBudget
) raises -> Tuple[OwnedDoc, SIMD[DType.float32, 2], Transform, SIMD[DType.float32, 2]]:
    var owned = OwnedDoc()
    var r = parse_sub_svg_doc(bytes, budget, owned)
    return (owned^, r[0], r[1], r[2])


def resolve_doc_root_style(
    mut eng: CompileEngine,
    doc_idx: Int,
    root_node: NodeId,
    vp: SIMD[DType.float32, 2],
    options: SvgOptions,
    mut budget: CompileBudget,
) raises -> Optional[Tuple[InheritedStyle, LocalProps]]:
    var style = InheritedStyle.root(options.current_color)
    var sp = eng.docs[doc_idx].doc.xml_attr(root_node, "space")
    if sp:
        if sp.value() == "preserve":
            style.xml_space_preserve = True
    var props = eng.docs[doc_idx].sheet.resolve_props(eng.docs[doc_idx].doc, eng.ancestors, budget)
    var local = style.apply_props(props, None, vp)
    if local.display_none:
        return None
    return Optional((style^, local^))


def enqueue_doc_root_children(
    mut eng: CompileEngine,
    doc_idx: Int,
    ctm: Transform,
    vp: SIMD[DType.float32, 2],
    sub_depth: Int,
    options: SvgOptions,
    mut budget: CompileBudget,
) raises:
    var root_node = eng.docs[doc_idx].doc.root
    var r = resolve_doc_root_style(eng, doc_idx, root_node, vp, options, budget)
    if not r:
        return
    var pair = r.value().copy()
    var last = eng.docs[doc_idx].doc.nodes[root_node].last_child
    if last != NO_NODE:
        var ctx = ChildCtx(doc_idx, ctm, vp, 1, sub_depth)
        var parent = _opt_local(pair[1].into_parent())
        push_children(eng, last, ctx, pair[0].copy(), parent[0], parent[1].copy())


def _opt_local(opt: Optional[LocalProps]) -> Tuple[Bool, LocalProps]:
    """(has, value) form of an Optional LocalProps (the Rust Option<Rc<LocalProps>> parent)."""
    if opt:
        return (True, opt.value().copy())
    return (False, LocalProps())


def switch_context(mut eng: CompileEngine, doc_idx: Int, anchor: NodeId):
    var saved_anc = eng.ancestors.copy()
    eng.ancestors = ancestor_chain(eng.docs[doc_idx].doc, anchor)
    var saved_use = eng.use_cycle.copy()
    eng.use_cycle = List[NodeId]()
    var t = WalkTask(WT_RESTORE_CONTEXT)
    t.ancestors = saved_anc^
    t.use_cycle = saved_use^
    eng.tasks.append(t^)


def push_isolated_children(mut eng: CompileEngine, parent: NodeId, ctx: ChildCtx, color: SIMD[DType.uint8, 4]):
    var last = eng.docs[ctx.doc_idx].doc.nodes[parent].last_child
    if last != NO_NODE:
        push_children(eng, last, ctx, InheritedStyle.root(color), False, LocalProps())


def exit_guards(mut eng: CompileEngine, count: Int):
    for _ in range(count):
        eng.res_guard.exit()


def push_root_layer(
    mut eng: CompileEngine,
    ctm: Transform,
    vp: SIMD[DType.float32, 2],
    style: InheritedStyle,
    local: LocalProps,
) raises:
    var cmd = empty_cmd(CMD_PUSH_LAYER)
    cmd.opacity = local.opacity
    cmd.blend_mode = local.blend_mode
    var push_idx = len(eng.sinks[0].cmds)
    eng.sinks[0].cmds.append(cmd^)
    var pl = PendingLayer(
        push_idx,
        0,
        ctm,
        vp,
        style.font_size,
        style.color,
        0,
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
    eng.sinks[0].layer_stack.append(pl^)
    var t = WalkTask(WT_EXIT_ELEMENT)
    t.pop_ancestor = False
    t.pop_use_cycle = False
    t.finish_layer = True
    eng.tasks.append(t^)


def _union_into(mut has: Bool, mut dst: SIMD[DType.float32, 4], add: SIMD[DType.float32, 4]):
    if has:
        dst[0] = min(dst[0], add[0])
        dst[1] = min(dst[1], add[1])
        dst[2] = max(dst[2], add[2])
        dst[3] = max(dst[3], add[3])
    else:
        has = True
        dst = add


def finish_layer(mut eng: CompileEngine, options: SvgOptions, mut budget: CompileBudget) raises:
    """Closes the innermost layer: builds its clip and filter plan, then queues its filter feImage
    and mask tasks (upstream order: filter images first, so the mask is popped first)."""
    var sink_idx = len(eng.sinks) - 1
    if len(eng.sinks[sink_idx].layer_stack) == 0:
        return
    var layer = eng.sinks[sink_idx].layer_stack.pop()

    var clip_idx = NONE_IDX
    if layer.has_clip_id:
        clip_idx = build_clip_plan(
            layer.doc_idx,
            eng.docs[layer.doc_idx],
            layer.clip_id,
            layer.owner_ctm,
            layer.has_bbox_local,
            layer.bbox_local,
            layer.vp,
            layer.font_size,
            budget,
            eng.res_guard,
            eng.arena,
        )
    var filter_idx = NONE_IDX
    var guarded_filter = NO_NODE
    var pending_fe = List[PendingFeImage]()
    if layer.has_filter_raw:
        var owner_bbox = Optional[Rect4]()
        if layer.has_bbox_local:
            owner_bbox = Optional(layer.bbox_local)
        var parsed = parse_filter_attr(
            layer.filter_raw,
            layer.doc_idx,
            eng.docs[layer.doc_idx].doc,
            eng.docs[layer.doc_idx].sheet,
            eng.docs[layer.doc_idx].defs,
            layer.owner_ctm,
            owner_bbox,
            layer.vp,
            layer.font_size,
            layer.current_color,
            layer.sub_depth,
            options,
            budget,
            eng.res_guard,
        )
        if parsed:
            var pf = parsed.take()
            guarded_filter = pf.guarded_filter_node
            pending_fe = pf.pending_images.copy()
            filter_idx = len(eng.arena.filters)
            eng.arena.filters.append(pf.plan.copy())
        # Release parse_filter_attr's temporary guard hold; the filter feImage task re-enters it on pop.
        if guarded_filter != NO_NODE:
            eng.res_guard.exit()

    eng.sinks[sink_idx].cmds[layer.push_cmd_idx].clip = clip_idx
    eng.sinks[sink_idx].cmds[layer.push_cmd_idx].filter = filter_idx
    eng.sinks[sink_idx].cmds[layer.push_cmd_idx].has_layer_bbox_root = layer.has_bbox_root
    eng.sinks[sink_idx].cmds[layer.push_cmd_idx].layer_bbox_root = layer.bbox_root
    eng.sinks[sink_idx].cmds.append(empty_cmd(CMD_POP_LAYER))

    var nl = len(eng.sinks[sink_idx].layer_stack)
    if nl > 0 and layer.has_bbox_root:
        var has_p = eng.sinks[sink_idx].layer_stack[nl - 1].has_bbox_root
        var pb = eng.sinks[sink_idx].layer_stack[nl - 1].bbox_root
        _union_into(has_p, pb, layer.bbox_root)
        eng.sinks[sink_idx].layer_stack[nl - 1].has_bbox_root = has_p
        eng.sinks[sink_idx].layer_stack[nl - 1].bbox_root = pb

    if len(pending_fe) > 0:
        var tf = WalkTask(WT_START_FILTER_IMAGES)
        tf.target = MaskTarget(
            sink_idx,
            layer.push_cmd_idx,
            layer.doc_idx,
            layer.owner_ctm,
            layer.has_bbox_local,
            layer.bbox_local,
            layer.vp,
            layer.font_size,
            layer.current_color,
            layer.sub_depth,
        )
        tf.filter_node = guarded_filter
        tf.pending_images = pending_fe^
        eng.tasks.append(tf^)

    if layer.has_mask_id:
        var t = WalkTask(WT_START_MASK)
        t.target = MaskTarget(
            sink_idx,
            layer.push_cmd_idx,
            layer.doc_idx,
            layer.owner_ctm,
            layer.has_bbox_local,
            layer.bbox_local,
            layer.vp,
            layer.font_size,
            layer.current_color,
            layer.sub_depth,
        )
        t.mask_id = layer.mask_id
        eng.tasks.append(t^)
