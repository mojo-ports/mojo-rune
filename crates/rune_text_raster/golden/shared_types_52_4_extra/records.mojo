# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Field and method snapshots for the animation types introduced by 52.4."""
from std.memory import bitcast
from rune_svg.geom import Transform
from rune_text_raster.shared.anim_types import AnimState, AnimatedQuad, PlaybackInput
from rune_text_raster.shared.anim_parse_types import CompiledAnim, DashArray, Op, PaintProps, Track
from rune_text_raster.shared.anim_overrides import NodeOverrides
from rune_text_raster.shared.anim_render_types import RenderScope, ResolvedPaint
from rune_text_raster.shared.animated_icons import AnimatedIcons
from rune_text_raster.shared.anim_slots import (
    EvalResult, PlanEntry, PlanTable, ProbedFrame, ProbedMeta, SlotEntry, SlotKey,
    SlotPair, SlotTable, evict_dynamic_entry, evict_dynamic_plans_for, make_quad, trim_slots,
)
from rune_text_raster.atlas.mod import AtlasGlyph
from rune_text_types.tt_icon_data import IconCacheKey
from rune_motion.playback import AnimPlayback


def f32bits(v: Float32) -> UInt32:
    return bitcast[DType.uint32](v)


def f64bits(v: Float64) -> UInt64:
    return bitcast[DType.uint64](v)


def dash2(a: Float32, b: Float32) -> DashArray:
    var out = DashArray.zeros(2)
    out.vals[0] = a
    out.vals[1] = b
    return out^


def sample_entry(last_len: Int, next_len: Int, used: Bool, last_use: UInt64) -> SlotEntry:
    var next: Optional[ProbedFrame] = None
    if next_len > 0:
        next = ProbedFrame(
            4.0, 3.5, True, AnimState.Finished(), List[UInt8](length=next_len, fill=0)
        )
    return SlotEntry(
        SlotPair(None, None), UInt8(0), UInt64(0), List[UInt8](length=last_len, fill=0),
        Float64(0.0), Float64(0.0), False, AnimPlayback.AUTO(), AnimState.Moving(), next^,
        False, last_use, used,
    )


def empty_plan(last_use: UInt64) -> PlanEntry:
    var compiled = CompiledAnim(List[Float32](), List[Op](), List[Track](), 0, False)
    return PlanEntry(compiled^, last_use)


def main() raises:
    var animations = AnimatedIcons()
    print(
        "animated", animations.plans.len(), animations.plan_bytes, animations.slots.len(),
        animations.cov_bytes, animations.use_clock, len(animations.scratch_cov),
        len(animations.scratch_probe_cov), len(animations.scratch_buf),
        animations.scratch_layers.depth(), len(animations.scratch_overrides),
        len(animations.scratch_scopes), Int(animations.has_any), animations.gauge.bytes(),
    )
    var key = SlotKey(IconCacheKey.Static(8), UInt32(0x81020030), UInt16(7), UInt32(0x3F800000), UInt64(99))
    var key_kind: Int
    match key.icon_key:
        case IconCacheKey.Static(_):
            key_kind = 0
        case IconCacheKey.Dynamic(_):
            key_kind = 1
    print("slot-key-record", key_kind, key.px_packed, key.stroke_scale, key.rate_bits, key.scope, AnimState.Moving().tag())
    var dynamic_key = SlotKey(IconCacheKey.Dynamic(UInt64(17)), UInt32(0x1020), UInt16(3), UInt32(0x40000000), UInt64(5))
    var dynamic_kind: Int
    match dynamic_key.icon_key:
        case IconCacheKey.Static(_):
            dynamic_kind = 0
        case IconCacheKey.Dynamic(_):
            dynamic_kind = 1
    print("slot-key-dynamic", dynamic_kind, dynamic_key.px_packed, dynamic_key.stroke_scale, dynamic_key.rate_bits, dynamic_key.scope)

    var ov = NodeOverrides()
    ov.apply_num(16, 0.5, True)
    ov.apply_num(16, 0.25, True)
    ov.apply_num(14, 0.25, False)
    ov.apply_dash(dash2(1.0, -4.0), True)
    ov.apply_dash(dash2(2.0, 1.0), True)
    ov.apply_transform(Transform(1.0, 0.0, 0.0, 1.0, 2.0, 3.0), True)
    ov.apply_transform(Transform(2.0, 0.0, 0.0, 4.0, 0.0, 0.0), False)
    var opt = ov.resolve_opt(14, None)
    var opt_bits: UInt32 = 0
    if opt:
        opt_bits = f32bits(opt.value())
    print("override", f32bits(ov.resolve(16, 2.0)), opt_bits, Int(ov.has_any), len(ov.transforms))
    var base_dash = dash2(10.0, 5.0)
    var rd = ov.resolve_dash(base_dash^)
    print("dash", rd.len, f32bits(rd.vals[0]), f32bits(rd.vals[1]))
    var tr = ov.resolve_transform(Transform.identity())
    if tr:
        var t = tr.value()
        print("transform", f32bits(t.xx), f32bits(t.xy), f32bits(t.yx), f32bits(t.yy), f32bits(t.x), f32bits(t.y), Int(True))
    else:
        print("transform", 0, 0, 0, 0, 0, 0, 0)
    var unsafe_ov = NodeOverrides()
    unsafe_ov.apply_transform(Transform(4097.0, 0.0, 0.0, 1.0, 0.0, 0.0), False)
    var unsafe_result = unsafe_ov.resolve_transform(Transform.identity())
    var unsafe_some = 0
    if unsafe_result:
        unsafe_some = 1
    print("unsafe-transform", unsafe_some)
    ov.clear()
    print("override-clear", Int(ov.has_any), len(ov.transforms))

    var paint_ov = NodeOverrides()
    paint_ov.apply_num(16, 0.5, True)
    paint_ov.apply_num(14, 0.2, False)
    paint_ov.apply_num(15, 0.1, True)
    paint_ov.apply_num(17, -2.0, True)
    paint_ov.apply_dash(dash2(2.0, 1.0), True)
    var props_dash = dash2(3.0, 2.0)
    var props = PaintProps(
        Optional[Bool](True), Optional[Bool](False), Optional[Float32](2.0), Optional[Int](1),
        Optional[Int](2), Optional[Int](0), Optional[Float32](6.0), Optional[Float32](0.4),
        Optional[Float32](0.8), Optional[DashArray](props_dash^), Optional[Float32](1.0),
    )
    var paint = ResolvedPaint()
    paint = paint.inherit(props, paint_ov)
    var fill = 2
    if paint.fill:
        fill = Int(paint.fill.value())
    print(
        "paint", fill, Int(paint.stroke), f32bits(paint.stroke_width), paint.fill_rule,
        paint.cap, paint.join, f32bits(paint.miter_limit), f32bits(paint.fill_opacity),
        f32bits(paint.stroke_opacity), paint.stroke_dasharray.len,
        f32bits(paint.stroke_dasharray.vals[0]), f32bits(paint.stroke_dasharray.vals[1]),
        f32bits(paint.stroke_dashoffset),
    )
    var scope = RenderScope(
        Transform(1.0, 0.5, -0.25, 2.0, 3.0, -4.0), True, paint^, True
    )
    print(
        "scope", f32bits(scope.ctm.xx), f32bits(scope.ctm.xy), f32bits(scope.ctm.yx),
        f32bits(scope.ctm.yy), f32bits(scope.ctm.x), f32bits(scope.ctm.y),
        Int(scope.paints), Int(scope.layer), f32bits(scope.paint.stroke_width),
    )

    var glyph = AtlasGlyph.new(2, 13, 17, 5, 6, -2, 4, False)
    var first = Optional[Tuple[AtlasGlyph, UInt64]]((glyph, UInt64(9)))
    var pair = SlotPair(first, None)
    var pair_glyph = pair.first.value()
    var has_first = 0
    var has_second = 0
    if pair.first:
        has_first = 1
    if pair.second:
        has_second = 1
    print(
        "pair", has_first, has_second, pair_glyph[0].x, pair_glyph[0].y,
        pair_glyph[0].w, pair_glyph[0].h, pair_glyph[0].left, pair_glyph[0].top,
        pair_glyph[0].page, pair_glyph[1], Int(pair_glyph[0].lcd),
    )
    var state = AnimState.WaitingUntil(3.0)
    var frame = ProbedFrame(4.0, 3.5, True, AnimState.Finished(), List[UInt8](length=5, fill=0))
    var meta = ProbedMeta(4.0, 3.5, True, AnimState.Finished())
    var result = EvalResult(state, Optional[ProbedMeta](meta), True)
    var entry = SlotEntry(
        pair, UInt8(1), UInt64(7), List[UInt8](length=4, fill=0), Float64(2.0),
        Float64(1.5), False, AnimPlayback.AUTO(), state, Optional[ProbedFrame](frame^),
        True, UInt64(12), True,
    )
    print(
        "slot-entry", entry.cur, entry.last_write_gen, entry.decoded_bytes(),
        Int(entry.pending_upload(UInt64(7))),
        Int(entry.matches_next(4.0, 3.5, True, AnimPlayback.AUTO(), 5)),
        Int(entry.can_reuse(2.1, 1.5, AnimPlayback.AUTO(), False)), entry.last_use,
        Int(entry.used), entry.slots.first.value()[1], Int(entry.changes_every_tick),
    )
    var next_frame = entry.next.take()
    print(
        "probed-frame", f64bits(next_frame.t), f64bits(next_frame.sample_t),
        Int(next_frame.hold_end), next_frame.raw_state.tag(), len(next_frame.cov),
    )
    print("probed-meta", f64bits(meta.t), f64bits(meta.sample_t), Int(meta.hold_end), meta.raw_state.tag())
    var has_probe = 0
    var probe_state_tag = 0
    if result.probed:
        has_probe = 1
        probe_state_tag = result.probed.value().raw_state.tag()
    print("eval-result", result.state.tag(), has_probe, probe_state_tag, Int(result.changes_every_tick))
    var compiled = CompiledAnim(List[Float32](), List[Op](), List[Track](), 0, False)
    var plan_entry = PlanEntry(compiled^, UInt64(19))
    print("plan-entry", plan_entry.plan.estimated_bytes(), plan_entry.last_use)

    var input = PlaybackInput.auto()
    print("playback-input", Int(input.playback.is_auto()), f64bits(input.clock.position()), Int(input.reduced_motion))
    var quad = make_quad(glyph, SIMD[DType.float32, 2](10.0, 20.0), UInt32(24))
    var animated_quad = AnimatedQuad(quad, AnimState.WaitingUntil(1.25), True)
    var waiting = Float64(0.0)
    match animated_quad.state:
        case AnimState.WaitingUntil(t):
            waiting = t
        case _:
            pass
    print(
        "animated-quad", animated_quad.quad.atlas_page(), animated_quad.state.tag(),
        f64bits(waiting), Int(animated_quad.changed), f32bits(animated_quad.quad.rect[2]),
    )
    print(
        "make-quad", f32bits(quad.rect[0]), f32bits(quad.rect[1]), f32bits(quad.rect[2]),
        f32bits(quad.rect[3]), f32bits(quad.uv[0]), f32bits(quad.uv[1]), quad.atlas_page(),
    )

    var static_key = IconCacheKey.Static(99)
    var plans = PlanTable()
    print("plan-table-empty", plans.len(), Int(plans.contains(static_key)), plans.last_use(static_key))
    var static_plan = empty_plan(UInt64(4))
    plans.insert(static_key, static_plan^)
    print(
        "plan-table-insert", plans.len(), Int(plans.contains(static_key)),
        plans.last_use(static_key), plans.estimated_bytes(static_key),
    )
    var removed_plan = plans.remove(static_key)
    var removed_last_use = UInt64(0)
    if removed_plan:
        var removed = removed_plan.take()
        removed_last_use = removed.last_use
    print("plan-table-remove", plans.len(), removed_last_use)

    var static_slot_key = SlotKey(static_key, UInt32(24), UInt16(0), UInt32(0), UInt64(0))
    var slots = SlotTable()
    var table_entry = sample_entry(2, 3, True, UInt64(7))
    slots.insert(static_slot_key, table_entry^)
    print(
        "slot-table-insert", slots.len(), Int(slots.is_used(static_slot_key)),
        slots.decoded_bytes(static_slot_key),
    )
    slots.clear_next(static_slot_key)
    print("slot-table-clear-next", slots.decoded_bytes(static_slot_key))
    var removed_slot = slots.remove(static_slot_key)
    var removed_slot_bytes = 0
    if removed_slot:
        var removed = removed_slot.take()
        removed_slot_bytes = removed.decoded_bytes()
    print("slot-table-remove", slots.len(), removed_slot_bytes)

    var dyn_key = IconCacheKey.Dynamic(UInt64(77))
    var dyn_slot_key = SlotKey(dyn_key, UInt32(0), UInt16(0), UInt32(0), UInt64(0))
    var evict_plans = PlanTable()
    var evict_plan = empty_plan(UInt64(1))
    evict_plans.insert(dyn_key, evict_plan^)
    var evict_slots = SlotTable()
    var evict_slot = sample_entry(3, 0, False, UInt64(1))
    evict_slots.insert(dyn_slot_key, evict_slot^)
    var plan_bytes = 56
    var cov_bytes = 3
    var changed = evict_dynamic_entry(UInt64(77), evict_plans, plan_bytes, evict_slots, cov_bytes)
    print("evict-entry", Int(changed), evict_plans.len(), evict_slots.len(), plan_bytes, cov_bytes)

    var k80 = IconCacheKey.Dynamic(UInt64(80))
    var k81 = IconCacheKey.Dynamic(UInt64(81))
    var sk80 = SlotKey(k80, UInt32(0), UInt16(0), UInt32(0), UInt64(0))
    var sk81 = SlotKey(k81, UInt32(0), UInt16(0), UInt32(0), UInt64(0))
    var plans_for_evict = PlanTable()
    var plan80 = empty_plan(UInt64(1))
    var plan81 = empty_plan(UInt64(2))
    plans_for_evict.insert(k80, plan80^)
    plans_for_evict.insert(k81, plan81^)
    var slots_for_evict = SlotTable()
    var slot80 = sample_entry(2, 0, False, UInt64(1))
    var slot81 = sample_entry(3, 0, True, UInt64(2))
    slots_for_evict.insert(sk80, slot80^)
    slots_for_evict.insert(sk81, slot81^)
    var plan_bytes_for_evict = 112
    var cov_bytes_for_evict = 5
    evict_dynamic_plans_for(
        plans_for_evict,
        plan_bytes_for_evict,
        slots_for_evict,
        cov_bytes_for_evict,
        IconCacheKey.Static(5),
        True,
        0,
        1,
        2,
        1024,
    )
    print(
        "evict-plans", plans_for_evict.len(), Int(plans_for_evict.contains(k80)),
        Int(plans_for_evict.contains(k81)), slots_for_evict.len(), plan_bytes_for_evict,
        cov_bytes_for_evict,
    )

    var trim_table = SlotTable()
    var trim80 = sample_entry(2, 3, True, UInt64(1))
    var trim81 = sample_entry(4, 0, False, UInt64(2))
    trim_table.insert(sk80, trim80^)
    trim_table.insert(sk81, trim81^)
    var trimmed_bytes = trim_slots(trim_table, False)
    var has_next = 0
    if trim_table.entries[0].next:
        has_next = 1
    print("trim-slots", trim_table.len(), trimmed_bytes, has_next)
