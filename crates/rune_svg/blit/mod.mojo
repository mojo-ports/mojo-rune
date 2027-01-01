# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/mod.rs (exec module).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Software SVG rasterizer over a compiled draw list: layers, clip paths, masks, patterns, images.

Deviations from Rust:
- Pattern tiles and mask bodies are rendered by a recursive call to run_session, not by a heap
  worklist of RenderSession values. The order of operations per draw command is the same.
- The filter stage (Filter before ClipPath and Mask) runs `FilterExecState.step` in a loop inside
  `_run_filter`; each `<feImage>` sub-render is a recursive `_run_session` call, as for masks and
  patterns. Rust sums `suspended_saved_live` over the suspended session stack; here the sum is
  passed down as the `saved_live` argument of the recursive calls.
- The per-thread scratch pool lives in blit/pool.mojo (ThreadKey slot, re-entry fallback, caps);
  render_compiled checks a BlitPools out of it. Its rest and trim hooks are registered by the host.
"""

from rune_svg.blit.layer import apply_rect_clip, compute_layer_rect, draw_image
from rune_svg.blit.mask import apply_clip_plan, apply_rendered_mask
from rune_svg.blit.paint import BlitPools, PatternSpawn, composite_pattern_mask, run_fill_or_spawn, run_stroke_or_spawn
from rune_svg.blit.pattern import PatternSampler
from rune_svg.blit.pool import BlitPoolsGuard
from rune_svg.blit.pixmap import Pixmap
from rune_svg.blit_stub import BM_NORMAL
from rune_svg.compile_ir import CMD_DRAW_IMAGE, CMD_DRAW_PATH, CMD_POP_LAYER, CMD_PUSH_LAYER, NONE_IDX, Arena, CompiledSvg, DrawCmd
from rune_svg.compile_mod import compile_svg, fitted_svg_dimensions
from rune_svg.compile_shapes import concat_tf
from rune_svg.filter.blur import try_new_pixmap
from rune_svg.filter.mod import FilterExecState
from rune_svg.filter.plan import FilterPlan
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, SvgOptions


struct _Frame(Copyable, Movable):
    """One layer on a session's stack (Rust LayerFrame)."""

    var pixmap: Pixmap
    var charged: UInt64
    var ox: Int
    var oy: Int
    var layer_tf: Transform
    var opacity: Float32
    var blend: Int
    var has_rect_clip: Bool
    var rect_clip: SIMD[DType.float32, 4]
    var rect_clip_tf: Transform
    var clip: Int
    var mask: Int
    var filter: Int

    def __init__(
        out self,
        var pixmap: Pixmap,
        charged: UInt64,
        ox: Int,
        oy: Int,
        layer_tf: Transform,
        opacity: Float32,
        blend: Int,
        has_rect_clip: Bool,
        rect_clip: SIMD[DType.float32, 4],
        rect_clip_tf: Transform,
        clip: Int,
        mask: Int,
        filter: Int,
    ):
        self.pixmap = pixmap^
        self.charged = charged
        self.ox = ox
        self.oy = oy
        self.layer_tf = layer_tf
        self.opacity = opacity
        self.blend = blend
        self.has_rect_clip = has_rect_clip
        self.rect_clip = rect_clip
        self.rect_clip_tf = rect_clip_tf
        self.clip = clip
        self.mask = mask
        self.filter = filter


def render_compiled(
    compiled: CompiledSvg,
    width: UInt32,
    height: UInt32,
    root_tf: Transform,
    vp: SIMD[DType.float32, 2],
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
    mut budget: CompileBudget,
) raises -> Pixmap:
    """Renders a compiled SVG into a width x height premultiplied RGBA8 pixmap (Rust render_compiled)."""
    if not budget.fits_surface(width, height):
        raise Error("SVG exceeds decoded pixel budget")
    var root_charge = budget.charge_pixmap(width, height)
    var root_opt = Pixmap.new(width, height)
    if not root_opt:
        budget.release_bytes(root_charge)
        raise Error("empty SVG")
    var checkout = BlitPoolsGuard.acquire()
    return _run_session(
        compiled.cmds,
        root_tf,
        vp,
        root_opt.value().copy(),
        root_charge,
        compiled.arena,
        checkout.pools,
        current_color,
        stroke_scale,
        budget,
        UInt64(0),
    )


def _run_session(
    imm cmds: List[DrawCmd],
    root_tf: Transform,
    vp: SIMD[DType.float32, 2],
    var root_pm: Pixmap,
    root_charge: UInt64,
    imm arena: Arena,
    mut pools: BlitPools,
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
    mut budget: CompileBudget,
    saved_live: UInt64,
) raises -> Pixmap:
    """Runs one command list onto a root layer and returns that layer's pixmap."""
    var stack = List[_Frame]()
    stack.append(
        _Frame(
            root_pm^,
            root_charge,
            0,
            0,
            root_tf,
            1.0,
            BM_NORMAL,
            False,
            SIMD[DType.float32, 4](0.0),
            Transform.identity(),
            NONE_IDX,
            NONE_IDX,
            NONE_IDX,
        )
    )
    var skip_depth = 0
    for pc in range(len(cmds)):
        ref cmd = cmds[pc]
        if skip_depth > 0:
            if cmd.kind == CMD_PUSH_LAYER:
                skip_depth += 1
            elif cmd.kind == CMD_POP_LAYER:
                skip_depth -= 1
            continue
        var top = len(stack) - 1

        if cmd.kind == CMD_PUSH_LAYER:
            var bbox_opt = Optional[SIMD[DType.float32, 4]]()
            if cmd.has_layer_bbox_root:
                bbox_opt = Optional(cmd.layer_bbox_root)
            var filter_opt = Optional[FilterPlan]()
            if cmd.filter != NONE_IDX:
                filter_opt = Optional(arena.filters[cmd.filter].copy())
            var rect_opt = compute_layer_rect(
                bbox_opt,
                root_tf,
                stack[top].ox,
                stack[top].oy,
                stack[top].pixmap.width,
                stack[top].pixmap.height,
                filter_opt,
                budget,
            )
            if not rect_opt:
                skip_depth = 1
                continue
            var r = rect_opt.value()
            var lx0 = Int(r[0])
            var ly0 = Int(r[1])
            var lw_i = Int(r[2])
            var lh_i = Int(r[3])
            if lw_i <= 0 or lh_i <= 0:
                skip_depth = 1
                continue
            var lw = UInt32(lw_i)
            var lh = UInt32(lh_i)
            if lw > budget.max_side or lh > budget.max_side:
                raise Error("SVG layer exceeds maximum side")
            var charge = budget.charge_pixmap(lw, lh)
            var pm_opt = Pixmap.new(lw, lh)
            if not pm_opt:
                budget.release_bytes(charge)
                skip_depth = 1
                continue
            var layer_tf = concat_tf(
                Transform(1.0, 0.0, 0.0, 1.0, Float32(-lx0), Float32(-ly0)),
                root_tf,
            )
            stack.append(
                _Frame(
                    pm_opt.value().copy(),
                    charge,
                    lx0,
                    ly0,
                    layer_tf,
                    cmd.opacity,
                    cmd.blend_mode,
                    cmd.has_rect_clip,
                    cmd.rect_clip,
                    cmd.rect_clip_tf,
                    cmd.clip,
                    cmd.mask,
                    cmd.filter,
                )
            )

        elif cmd.kind == CMD_POP_LAYER:
            if len(stack) <= 1:
                continue
            var frame = stack.pop()
            if frame.has_rect_clip:
                apply_rect_clip(
                    frame.pixmap,
                    frame.rect_clip,
                    concat_tf(frame.layer_tf, frame.rect_clip_tf),
                    pools.scratch,
                    pools.mask_buf,
                    pools.path_builder,
                    pools.dev_path,
                )
            var charge = frame.charged
            var ox = frame.ox
            var oy = frame.oy
            var opacity = frame.opacity
            var blend = frame.blend
            var layer_tf = frame.layer_tf
            var clip = frame.clip
            var mask = frame.mask
            var filter = frame.filter
            var pm = frame.pixmap.copy()
            if filter != NONE_IDX:
                # Spec order: Filter, then ClipPath, then Mask, then composite.
                pm = _run_filter(
                    pm^,
                    arena.filters[filter],
                    layer_tf,
                    vp,
                    charge,
                    arena,
                    pools,
                    current_color,
                    stroke_scale,
                    budget,
                    saved_live,
                )
            var final_pm = _pop_stages(
                pm^,
                charge,
                clip,
                mask,
                layer_tf,
                vp,
                arena,
                pools,
                current_color,
                stroke_scale,
                budget,
                saved_live,
            )
            var dst = len(stack) - 1
            stack[dst].pixmap.composite_pixmap(
                final_pm,
                Int32(ox - stack[dst].ox),
                Int32(oy - stack[dst].oy),
                opacity,
                blend,
            )
            budget.release_bytes(charge)

        elif cmd.kind == CMD_DRAW_PATH:
            var dev_ctm = concat_tf(stack[top].layer_tf, cmd.ctm)
            # Rust order: stroke first when stroke_first, else fill first; the second pass runs
            # after the first, whether or not the first one spawned a pattern tile.
            for step in range(2):
                var is_fill = (step == 0) != cmd.stroke_first
                if is_fill and not cmd.has_fill:
                    continue
                if not is_fill and not cmd.has_stroke:
                    continue
                if is_fill:
                    var spawn = run_fill_or_spawn(
                        stack[top].pixmap,
                        cmd.path,
                        dev_ctm,
                        cmd.object_bbox,
                        cmd.fill,
                        cmd.crisp_edges,
                        vp,
                        current_color,
                        pools,
                        arena,
                        budget,
                    )
                    if spawn:
                        _finish_pattern(
                            spawn.value().copy(),
                            stack[top].pixmap,
                            arena,
                            pools,
                            current_color,
                            stroke_scale,
                            budget,
                            saved_live,
                        )
                else:
                    var spawn = run_stroke_or_spawn(
                        stack[top].pixmap,
                        cmd.path,
                        dev_ctm,
                        cmd.object_bbox,
                        cmd.stroke,
                        cmd.crisp_edges,
                        vp,
                        current_color,
                        stroke_scale,
                        pools,
                        arena,
                        budget,
                    )
                    if spawn:
                        _finish_pattern(
                            spawn.value().copy(),
                            stack[top].pixmap,
                            arena,
                            pools,
                            current_color,
                            stroke_scale,
                            budget,
                            saved_live,
                        )

        elif cmd.kind == CMD_DRAW_IMAGE:
            if cmd.image:
                var dev_ctm = concat_tf(stack[top].layer_tf, cmd.ctm)
                draw_image(
                    stack[top].pixmap,
                    cmd.image.value(),
                    cmd.image_dst,
                    dev_ctm,
                    cmd.opacity,
                    cmd.image_par,
                )

    # Rust takes the root frame; any unbalanced inner frames are dropped without a release.
    return stack[0].pixmap.copy()


def _finish_pattern(
    imm spawn: PatternSpawn,
    mut dst: Pixmap,
    imm arena: Arena,
    mut pools: BlitPools,
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
    mut budget: CompileBudget,
    saved_live: UInt64,
) raises:
    """Renders a pattern tile and composites it through the saved coverage."""
    var tile_vp = SIMD[DType.float32, 2](spawn.prep.tile_w, spawn.prep.tile_h)
    var tile_charge = spawn.prep.charged_bytes
    var result = _run_session(
        arena.patterns[spawn.pidx].cmds,
        spawn.prep.tile_root_tf,
        tile_vp,
        spawn.tile.copy(),
        tile_charge,
        arena,
        pools,
        current_color,
        stroke_scale,
        budget,
        saved_live,
    )
    var sampler = PatternSampler(spawn.prep.copy(), result^)
    composite_pattern_mask(dst, spawn.mask, spawn.x0, spawn.y0, spawn.x1, spawn.y1, sampler)
    budget.release_bytes(tile_charge)
    budget.release_bytes(spawn.mask_bytes)


def _run_filter(
    var pm: Pixmap,
    plan: FilterPlan,
    layer_tf: Transform,
    vp: SIMD[DType.float32, 2],
    layer_charge: UInt64,
    imm arena: Arena,
    mut pools: BlitPools,
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
    mut budget: CompileBudget,
    saved_live: UInt64,
) raises -> Pixmap:
    """Filter stage of a popped layer (Rust advance_pop_layer step 1 and FinishFilterImage)."""
    var fs = FilterExecState(pm^, plan, layer_tf, vp)
    fs.set_parent_saved_live(saved_live)
    while True:
        var out = fs.step(budget)
        if out.done:
            return out.pixmap.take()
        var sub = out.sub
        var scharge: UInt64
        try:
            scharge = budget.charge_pixmap(sub.width, sub.height)
        except e:
            fs.release_all_extra(budget)
            budget.release_bytes(layer_charge)
            raise e^
        var spm: Pixmap
        try:
            spm = try_new_pixmap(sub.width, sub.height)
        except e:
            fs.release_all_extra(budget)
            budget.release_bytes(scharge)
            budget.release_bytes(layer_charge)
            raise e^
        var result = _run_session(
            fs.plan.prims[sub.prim_idx].kind.cmds,
            sub.layer_tf,
            sub.vp,
            spm^,
            scharge,
            arena,
            pools,
            current_color,
            stroke_scale,
            budget,
            saved_live + fs.suspended_saved_live(),
        )
        fs.supply_sub_render(result^, scharge, budget)


def _pop_stages(
    var pm: Pixmap,
    charge: UInt64,
    clip: Int,
    mask: Int,
    layer_tf: Transform,
    vp: SIMD[DType.float32, 2],
    imm arena: Arena,
    mut pools: BlitPools,
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
    mut budget: CompileBudget,
    saved_live: UInt64,
) raises -> Pixmap:
    """ClipPath then Mask stages of a popped layer (Rust advance_pop_layer, steps 2 and 3)."""
    if clip != NONE_IDX:
        apply_clip_plan(
            pm,
            arena.clips,
            clip,
            layer_tf,
            pools.scratch,
            pools.dev_path,
            pools.mask_buf,
            budget,
        )
    var mi = mask
    var depth = 0
    while mi != NONE_IDX:
        depth += 1
        if depth > budget.max_xml_depth:
            budget.release_bytes(charge)
            raise Error("SVG mask nesting is too deep")
        ref mplan = arena.masks[mi]
        var mw = pm.width
        var mh = pm.height
        var mcharge = budget.charge_pixmap(mw, mh)
        var mpm_opt = Pixmap.new(mw, mh)
        if not mpm_opt:
            budget.release_bytes(mcharge)
            budget.release_bytes(charge)
            raise Error("SVG mask buffer allocation failed")
        var mask_pm = _run_session(
            mplan.cmds,
            layer_tf,
            vp,
            mpm_opt.value().copy(),
            mcharge,
            arena,
            pools,
            current_color,
            stroke_scale,
            budget,
            saved_live,
        )
        apply_rendered_mask(
            pm,
            mask_pm,
            mplan.mask_type,
            mplan.has_rect_user,
            mplan.rect_user,
            mplan.owner_ctm,
            layer_tf,
        )
        budget.release_bytes(mcharge)
        mi = mplan.parent_mask
    return pm^


def render_compiled_svg_pixmap(
    compiled: CompiledSvg, px: UInt32, options: SvgOptions
) raises -> Tuple[UInt32, UInt32, SIMD[DType.float32, 2], Pixmap]:
    """Renders a compiled SVG fitted to `px` on its longest side (Rust render_compiled_svg_pixmap)."""
    var fit = fitted_svg_dimensions(compiled.intrinsic[0], compiled.intrinsic[1], px)
    var w = fit[0]
    var h = fit[1]
    var k = fit[2]
    var scale_tf = Transform(k, 0.0, 0.0, k, 0.0, 0.0)
    var root_tf = concat_tf(scale_tf, compiled.root_vb_tf)
    var budget = compiled.budget_snapshot.tighten_for_render(options.budget)
    var pm = render_compiled(
        compiled,
        w,
        h,
        root_tf,
        compiled.viewport_size,
        options.current_color,
        options.stroke_scale,
        budget,
    )
    return (w, h, compiled.intrinsic, pm^)


def render_svg_rgba(
    bytes: List[UInt8], px: UInt32, options: SvgOptions
) raises -> Tuple[UInt32, UInt32, SIMD[DType.float32, 2], List[UInt8]]:
    """Compiles and renders an SVG fitted to `px`, returning straight-alpha RGBA8 (Rust render_svg_rgba)."""
    var compiled = compile_svg(bytes, options)
    var r = render_compiled_svg_pixmap(compiled, px, options)
    return (r[0], r[1], r[2], r[3].into_straight_rgba())
