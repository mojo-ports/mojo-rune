# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/walk/cold.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outlined handlers for the deferred worklist kinds: markers, patterns, and mask chains."""

from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_engine import (
    ChildCtx,
    CompileEngine,
    CmdSink,
    MaskTarget,
    WT_FINISH_MASK,
    WT_FINISH_PATTERN,
    WT_POP_RESOURCE_GUARD,
    WT_PUSH_CMD,
    WT_RESTORE_CONTEXT,
    WT_START_MARKER,
    WT_START_MASK,
    WT_START_PATTERN,
    WT_START_FILTER_IMAGES,
    WT_START_FE_IMAGE,
    WT_FINISH_FE_IMAGE,
    WalkTask,
    exit_guards,
    push_isolated_children,
    push_sink,
    switch_context,
)
from rune_svg.compile_elements import start_fe_image, start_pattern
from rune_svg.compile_ir import CMD_POP_LAYER, CMD_PUSH_LAYER, DrawCmd, MaskPlan, NONE_IDX, empty_cmd
from rune_svg.compile_resources import prepare_mask_level, record_bbox
from rune_svg.compile_shapes import transform_rect_aabb
from rune_svg.limits import CompileBudget, SvgOptions
from rune_svg.xml_types import NO_NODE, NodeId


def run_cold_task(mut eng: CompileEngine, t: WalkTask, options: SvgOptions, mut budget: CompileBudget) raises:
    if t.kind == WT_POP_RESOURCE_GUARD:
        eng.res_guard.exit()
    elif t.kind == WT_PUSH_CMD:
        var n = len(eng.sinks)
        if n > 0:
            eng.sinks[n - 1].cmds.append(t.cmd.copy())
    elif t.kind == WT_RESTORE_CONTEXT:
        eng.ancestors = t.ancestors.copy()
        eng.use_cycle = t.use_cycle.copy()
    elif t.kind == WT_START_MARKER:
        if not eng.res_guard.enter(t.doc_idx, t.node, budget):
            return
        switch_context(eng, t.doc_idx, t.node)
        eng.tasks.append(WalkTask(WT_POP_RESOURCE_GUARD))
        if t.has_clip:
            var sink_idx = len(eng.sinks) - 1
            record_bbox(eng.sinks[sink_idx].layer_stack, t.clip_tf, t.clip_rect)
            var cmd = empty_cmd(CMD_PUSH_LAYER)
            cmd.opacity = 1.0
            cmd.blend_mode = BM_NORMAL
            cmd.has_rect_clip = True
            cmd.rect_clip = t.clip_rect
            cmd.rect_clip_tf = t.clip_tf
            cmd.has_layer_bbox_root = True
            cmd.layer_bbox_root = transform_rect_aabb(t.clip_tf, t.clip_rect)
            eng.sinks[sink_idx].cmds.append(cmd^)
            var pc = WalkTask(WT_PUSH_CMD)
            pc.cmd = empty_cmd(CMD_POP_LAYER)
            eng.tasks.append(pc^)
        var ctx = ChildCtx(t.doc_idx, t.ctm, t.vp, 1, t.sub_depth)
        push_isolated_children(eng, t.node, ctx, t.color)
    elif t.kind == WT_START_PATTERN:
        start_pattern(eng, t, budget)
    elif t.kind == WT_FINISH_PATTERN:
        var sub_cmds = eng.sinks.pop().cmds.copy()
        eng.res_guard.exit()
        eng.arena.patterns[t.pattern_idx].cmds = sub_cmds^
    elif t.kind == WT_START_MASK:
        _ = enqueue_mask(eng, t.target, t.mask_id, 1, budget)
    elif t.kind == WT_START_FILTER_IMAGES:
        if t.filter_node != NO_NODE:
            if not eng.res_guard.enter(t.target.doc_idx, t.filter_node, budget):
                return
            eng.tasks.append(WalkTask(WT_POP_RESOURCE_GUARD))
        var i = len(t.pending_images) - 1
        while i >= 0:
            var st = WalkTask(WT_START_FE_IMAGE)
            st.target = t.target.copy()
            st.pending_fe = t.pending_images[i].copy()
            eng.tasks.append(st^)
            i -= 1
    elif t.kind == WT_START_FE_IMAGE:
        start_fe_image(eng, t, options, budget)
    elif t.kind == WT_FINISH_FE_IMAGE:
        var sub_cmds = eng.sinks.pop().cmds.copy()
        var fi = eng.sinks[t.target.target_sink_idx].cmds[t.target.push_cmd_idx].filter
        eng.arena.filters[fi].prims[t.prim_idx].kind.cmds = sub_cmds^
        if t.pop_guard:
            eng.res_guard.exit()
    elif t.kind == WT_FINISH_MASK:
        var sub_cmds = eng.sinks.pop().cmds.copy()
        var plan = MaskPlan(
            t.mask_type,
            t.has_rect_user,
            t.rect_user,
            t.target.owner_ctm,
            sub_cmds^,
            NONE_IDX,
        )
        eng.arena.masks.append(plan^)
        var new_idx = len(eng.arena.masks) - 1
        _attach_mask_tail(eng, t.target.target_sink_idx, t.target.push_cmd_idx, new_idx)
        var continued = False
        if t.has_parent_mask_id:
            try:
                continued = enqueue_mask(eng, t.target, t.parent_mask_id, t.mask_chain_depth + 1, budget)
            except err:
                exit_guards(eng, t.mask_chain_depth)
                raise err
        if not continued:
            exit_guards(eng, t.mask_chain_depth)


def _attach_mask_tail(mut eng: CompileEngine, sink_idx: Int, push_cmd_idx: Int, new_idx: Int):
    """Appends a mask to the end of the PushLayer's mask chain (Rust attach_mask_tail)."""
    var head = eng.sinks[sink_idx].cmds[push_cmd_idx].mask
    if head == NONE_IDX:
        eng.sinks[sink_idx].cmds[push_cmd_idx].mask = new_idx
        return
    var cur = head
    while eng.arena.masks[cur].parent_mask != NONE_IDX:
        cur = eng.arena.masks[cur].parent_mask
    eng.arena.masks[cur].parent_mask = new_idx


def enqueue_mask(
    mut eng: CompileEngine,
    target: MaskTarget,
    mask_id: String,
    mask_chain_depth: Int,
    mut budget: CompileBudget,
) raises -> Bool:
    var prep_opt = prepare_mask_level(
        target.doc_idx,
        eng.docs[target.doc_idx],
        mask_id,
        target.owner_ctm,
        target.has_owner_bbox,
        target.owner_bbox,
        target.vp,
        target.font_size,
        budget,
        eng.res_guard,
    )
    if not prep_opt:
        return False
    var prep = prep_opt.value().copy()
    push_sink(eng)
    switch_context(eng, target.doc_idx, prep.mask_node)
    var fm = WalkTask(WT_FINISH_MASK)
    fm.target = target
    fm.mask_type = prep.mask_type
    fm.has_rect_user = True
    fm.rect_user = prep.rect_user
    fm.has_parent_mask_id = prep.has_parent_mask_id
    fm.parent_mask_id = prep.parent_mask_id
    fm.mask_chain_depth = mask_chain_depth
    eng.tasks.append(fm^)
    var ctx = ChildCtx(target.doc_idx, prep.content_ctm, target.vp, 1, target.sub_depth)
    push_isolated_children(eng, prep.mask_node, ctx, target.current_color)
    return True
