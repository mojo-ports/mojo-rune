# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/walk.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pass 2 driver: the strictly iterative worklist loop over the flat command sinks."""

from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_cold import run_cold_task
from rune_svg.compile_defs import ancestor_chain
from rune_svg.compile_elements import enter_element
from rune_svg.compile_engine import (
    ChildCtx,
    CompileEngine,
    CmdSink,
    WT_ENTER,
    WT_EXIT_ELEMENT,
    WalkTask,
    finish_layer,
    push_children,
    push_root_layer,
    resolve_doc_root_style,
)
from rune_svg.compile_ir import DrawCmd
from rune_svg.compile_style import InheritedStyle, LocalProps
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgOptions
from rune_svg.xml_types import NO_NODE, NodeId
from rune_svg.compile_ir import Arena
from rune_svg.compile_resources import OwnedDoc


def compile_root(
    mut eng: CompileEngine,
    root_node: NodeId,
    initial_ctm: Transform,
    initial_vp: SIMD[DType.float32, 2],
    options: SvgOptions,
    mut budget: CompileBudget,
) raises -> Bool:
    var r = resolve_doc_root_style(eng, 0, root_node, initial_vp, options, budget)
    if not r:
        return False
    var pair = r.value().copy()
    var root_style = pair[0].copy()
    var root_local = pair[1].copy()
    var root_needs_layer = (
        root_local.opacity < 1.0
        or root_local.blend_mode != BM_NORMAL
        or root_local.has_clip_path_id
        or root_local.has_mask_id
        or root_local.has_filter_raw
    )
    if root_needs_layer:
        push_root_layer(eng, initial_ctm, initial_vp, root_style, root_local)
    var last = eng.docs[0].doc.nodes[root_node].last_child
    if last != NO_NODE:
        var ctx = ChildCtx(0, initial_ctm, initial_vp, 1, 0)
        var parent_has = root_local.is_default() == False
        push_children(eng, last, ctx, root_style.copy(), parent_has, root_local.copy())
    run(eng, options, budget)
    return True


def run(mut eng: CompileEngine, options: SvgOptions, mut budget: CompileBudget) raises:
    while len(eng.tasks) > 0:
        var t = eng.tasks.pop()
        if t.kind == WT_ENTER:
            enter_element(eng, t, options, budget)
        elif t.kind == WT_EXIT_ELEMENT:
            if t.pop_ancestor:
                _ = eng.ancestors.pop()
            if t.pop_use_cycle:
                _ = eng.use_cycle.pop()
            if t.finish_layer:
                finish_layer(eng, options, budget)
        else:
            run_cold_task(eng, t, options, budget)


def compile_tree_with(
    var root_doc: OwnedDoc,
    initial_ctm: Transform,
    initial_vp: SIMD[DType.float32, 2],
    options: SvgOptions,
    mut budget: CompileBudget,
) raises -> Tuple[List[DrawCmd], Arena]:
    """Compiles the tree rooted at root_doc into flat draw commands plus the plan arena."""
    var eng = CompileEngine()
    var root_node = root_doc.doc.root
    eng.docs.append(root_doc^)
    eng.sinks.append(CmdSink())
    eng.ancestors.append(root_node)
    var ok = compile_root(eng, root_node, initial_ctm, initial_vp, options, budget)
    var cmds = List[DrawCmd]()
    if ok:
        cmds = eng.sinks[0].cmds.copy()
    return (cmds^, eng.arena.copy())
