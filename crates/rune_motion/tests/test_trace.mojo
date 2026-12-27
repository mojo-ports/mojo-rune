# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/trace_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from std.collections import Set
from rune_motion.layer import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.trace import *
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, Rect, Sides, Transform, Vec2


def header() -> TraceHeader:
    return TraceHeader("test", 200.0, 100.0, 60.0, 1.0)


def spec(x: Float32, y: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, 20.0, 20.0))


def find_from(s: String, pat: String, start: Int) -> Int:
    """Byte index of `pat` in `s` at or after `start`, or -1."""
    var sb = s.as_bytes()
    var pb = pat.as_bytes()
    var n = len(sb)
    var m = len(pb)
    var i = start
    while i + m <= n:
        var ok = True
        for j in range(m):
            if sb[i + j] != pb[j]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1


def sub(s: String, a: Int, b: Int) -> String:
    return String(s[byte=a:b])


def lines_of(text: String) -> List[String]:
    var out = List[String]()
    var start = 0
    var n = text.byte_length()
    while start < n:
        var e = find_from(text, "\n", start)
        if e < 0:
            e = n
        out.append(sub(text, start, e))
        start = e + 1
    return out^


def ints_after(s: String, prefix: String) -> List[UInt32]:
    var out = List[UInt32]()
    var pos = 0
    var b = s.as_bytes()
    while True:
        var i = find_from(s, prefix, pos)
        if i < 0:
            break
        pos = i + prefix.byte_length()
        var v = UInt32(0)
        var any = False
        var k = pos
        while k < len(b) and b[k] >= 48 and b[k] <= 57:
            v = v * 10 + UInt32(Int(b[k]) - 48)
            any = True
            k += 1
        if any:
            out.append(v)
    return out^


def int_array(line: String, key: String) -> List[UInt32]:
    var pat = String('"') + key + String('":[')
    var start = find_from(line, pat, 0)
    var out = List[UInt32]()
    if start < 0:
        return out^
    var rest = sub(line, start + pat.byte_length(), line.byte_length())
    var end = find_from(rest, "]", 0)
    var b = rest.as_bytes()
    var v = UInt32(0)
    var any = False
    for k in range(end):
        if b[k] == 44:
            if any:
                out.append(v)
            v = 0
            any = False
        else:
            v = v * 10 + UInt32(Int(b[k]) - 48)
            any = True
    if any:
        out.append(v)
    return out^


def elem_ids(line: String) -> List[UInt32]:
    var pat = String('"e":[')
    var start = find_from(line, pat, 0)
    if start < 0:
        return List[UInt32]()
    var rest = sub(line, start + pat.byte_length(), line.byte_length())
    var end = find_from(rest, "]]", 0) + 1
    return ints_after(sub(rest, 0, end), "[")


@fieldwise_init
struct Meta(Copyable):
    var id: UInt32
    var nm: String


def meta_entries(line: String) -> List[Meta]:
    var pat = String('"m":[')
    var out = List[Meta]()
    var start = find_from(line, pat, 0)
    if start < 0:
        return out^
    var rest = sub(line, start + pat.byte_length(), line.byte_length())
    var end = find_from(rest, "}]", 0) + 1
    var body = sub(rest, 0, end)
    var pos = 0
    while pos < body.byte_length():
        var e = find_from(body, "},{", pos)
        if e < 0:
            e = body.byte_length()
        var obj = sub(body, pos, e)
        var id = ints_after(obj, '"id":')[0]
        var nm_pat = String('"nm":"')
        var ns = find_from(obj, nm_pat, 0) + nm_pat.byte_length()
        var ne = find_from(obj, '"', ns)
        out.append(Meta(id, sub(obj, ns, ne)))
        pos = e + 3
    return out^


def contains(s: String, pat: String) -> Bool:
    return find_from(s, pat, 0) >= 0


def starts_with(s: String, pat: String) -> Bool:
    return s.byte_length() >= pat.byte_length() and sub(s, 0, pat.byte_length()) == pat


def test_keyed_churn_prunes_maps_and_never_reuses_retired_ids() raises:
    var trace = MotionTrace.in_memory(header())
    var scene = Scene()
    scene.set_trace(Optional[MotionTrace](trace^))
    var root = NodeId(1)
    var pinned = NodeId(2)
    var toggle = NodeId(3)
    var ns = Optional[Tuple[String, String]](("rune", "test"))
    scene.insert(root, spec(0.0, 0.0), Mount.Initial)
    scene.trace_name(root, Optional[String]("root"))
    scene.trace_namespace(root, ns)
    scene.insert(pinned, spec(10.0, 0.0).with_parent(root), Mount.Initial)
    scene.trace_name(pinned, Optional[String]("pinned"))
    scene.trace_namespace(pinned, ns)

    var live_counts = List[Int]()
    var toggle_mounted = False
    var prev_row = Optional[NodeId]()
    for n in range(128):
        if prev_row:
            scene.unmount(prev_row.value())
        var row = NodeId(1000 + UInt64(n))
        scene.insert(row, spec(20.0, Float32(n)).with_parent(root), Mount.Initial)
        scene.trace_name(row, Optional[String]("row"))
        scene.trace_namespace(row, ns)
        prev_row = Optional[NodeId](row)
        var want_toggle = (n // 16) % 2 == 0
        if want_toggle and not toggle_mounted:
            scene.insert(toggle, spec(40.0, 0.0).with_parent(root), Mount.Initial)
            scene.trace_name(toggle, Optional[String]("toggle"))
            scene.trace_namespace(toggle, ns)
            toggle_mounted = True
        elif (not want_toggle) and toggle_mounted:
            scene.unmount(toggle)
            toggle_mounted = False
        _ = scene.frame_at(Float64(n) / 60.0)
        var live = scene.len()
        assert_equal(len(scene.trace_mut().value().ids), live)
        assert_equal(len(scene.trace_mut().value().described), live)
        assert_equal(len(scene.trace_mut().value().states), live)
        assert_equal(len(scene.trace_mut().value().names), live)
        assert_equal(len(scene.trace_mut().value().namespaces), live)
        live_counts.append(live)

    var text = scene.take_trace().value().contents()
    var all_lines = lines_of(text)
    assert_equal(len(all_lines) - 1, len(live_counts))
    var live = Set[UInt32]()
    var retired = Set[UInt32]()
    var described = Set[UInt32]()
    var toggle_ids = Set[UInt32]()
    for n in range(len(live_counts)):
        var line = all_lines[n + 1]
        var frame_metas = Set[UInt32]()
        var metas = meta_entries(line)
        for k in range(len(metas)):
            var id = metas[k].id
            assert_true(id not in retired)
            assert_true(id not in frame_metas)
            frame_metas.add(id)
            if metas[k].nm == "toggle":
                toggle_ids.add(id)
            described.add(id)
        var es = elem_ids(line)
        for k in range(len(es)):
            assert_true(es[k] not in retired)
            assert_true(es[k] in described)
            live.add(es[k])
        var gs = int_array(line, "g")
        for k in range(len(gs)):
            assert_true(gs[k] in live)
            live.remove(gs[k])
            assert_true(gs[k] not in retired)
            retired.add(gs[k])
        assert_equal(len(live), live_counts[n])
    assert_equal(len(toggle_ids), 4)
    assert_equal(len(retired), 127 + len(toggle_ids))
    assert_equal(len(live), 3)


def test_unmounting_an_untraced_node_does_not_allocate_or_emit_a_phantom_id() raises:
    var trace = MotionTrace.in_memory(header())
    var ghost = NodeId(77)
    _ = trace.name(ghost, Optional[String]("ghost"))
    _ = trace.namespace(ghost, Optional[Tuple[String, String]](("rune", "test")))
    trace.frame(0.0, List[Presented](), [ghost], List[MotionEvent](), List[IntentRecord]())
    assert_equal(len(trace.ids), 0)
    assert_equal(len(trace.described), 0)
    assert_equal(len(trace.names), 0)
    assert_equal(len(trace.namespaces), 0)
    assert_equal(trace.next_id, 1)
    var lines = lines_of(trace.contents())
    assert_true(not contains(lines[1], '"g":'))


def test_animated_exit_prunes_on_final_frame_and_remount_allocates_fresh_id() raises:
    var trace = MotionTrace.in_memory(header())
    var scene = Scene()
    scene.set_trace(Optional[MotionTrace](trace^))
    var item = NodeId(42)
    scene.insert(item, spec(0.0, 0.0).with_transition(Transition.opacity()), Mount.Initial)
    scene.trace_name(item, Optional[String]("toast"))
    scene.trace_namespace(item, Optional[Tuple[String, String]](("rune", "test")))
    _ = scene.frame_at(0.0)
    scene.remove(item)
    var t = Float64(0.0)
    while scene.contains(item):
        t += 1.0 / 60.0
        _ = scene.frame_at(t)
    assert_equal(len(scene.trace_mut().value().ids), 0)
    assert_equal(len(scene.trace_mut().value().described), 0)
    assert_equal(len(scene.trace_mut().value().states), 0)
    assert_equal(len(scene.trace_mut().value().names), 0)
    assert_equal(len(scene.trace_mut().value().namespaces), 0)
    t += 1.0 / 60.0
    scene.insert(item, spec(0.0, 0.0).with_transition(Transition.opacity()), Mount.Initial)
    scene.trace_name(item, Optional[String]("toast"))
    _ = scene.frame_at(t)
    var text = scene.take_trace().value().contents()
    var all_lines = lines_of(text)
    var metas = List[UInt32]()
    var gone = List[UInt32]()
    for k in range(1, len(all_lines)):
        var ms = meta_entries(all_lines[k])
        for j in range(len(ms)):
            if ms[j].nm == "toast":
                metas.append(ms[j].id)
        var gs = int_array(all_lines[k], "g")
        for j in range(len(gs)):
            gone.append(gs[j])
    assert_equal(len(metas), 2)
    assert_true(metas[0] == 1 and metas[1] == 2)
    assert_equal(len(gone), 1)
    assert_true(gone[0] == 1)


def test_non_finite_values_and_non_positive_hz_emit_finite_json_numbers() raises:
    var nanf = nan[DType.float32]()
    var inff = inf[DType.float32]()
    var nanr = nan[DType.float64]()
    var infr = inf[DType.float64]()
    assert_equal(r2(nanf), 0.0)
    assert_equal(r2(inff), 0.0)
    assert_equal(r2(-inff), 0.0)
    assert_equal(r3(nanr), 0.0)
    assert_equal(r3(infr), 0.0)
    assert_equal(r3(-infr), 0.0)
    assert_equal(r3(1e307), 1e307)
    var bad_hzs: List[Float32] = [0.0, -60.0, nanf, inff, -inff]
    for h in range(len(bad_hzs)):
        var hdr = TraceHeader("test", nanf, inff, bad_hzs[h], -inff)
        var trace = MotionTrace.in_memory(hdr)
        trace.set_time_scale(nanf)
        var inset = Sides(SIMD[DType.float32, 4](1.0, nanf, 0.0, 0.0))
        var item = Presented(
            NodeId(1),
            Optional[NodeId](),
            Rect(nanf, inff, -inff, 10.0),
            nanf,
            Transform.IDENTITY(),
            Vec2(0.0, 0.0),
            0.0,
            Corners(SIMD[DType.float32, 4](inff, 0.0, 0.0, 0.0)),
            Color.TRANSPARENT(),
            Mask(inset, Sides()),
            Phase.Present(),
            True,
            0,
            1.0,
        )
        var item2 = item
        item2.node = NodeId(2)
        item2.rect = Rect(inff, 1.0, inff, 10.0)
        var items = List[Presented]()
        items.append(item)
        items.append(item2)
        var ir = List[IntentRecord]()
        ir.append(IntentRecord(NodeId(1), 1, inff))
        ir.append(IntentRecord(NodeId(1), 1, Float32.max_finite))
        trace.frame(nanr, items, List[NodeId](), List[MotionEvent](), ir)
        trace.set_time_scale(inff)
        var ir2 = List[IntentRecord]()
        ir2.append(IntentRecord(NodeId(1), 1, nanf))
        trace.frame(Float64.max_finite, List[Presented](), List[NodeId](), List[MotionEvent](), ir2)
        trace.set_time_scale(-inff)
        trace.frame(0.0, List[Presented](), List[NodeId](), List[MotionEvent](), List[IntentRecord]())
        trace.set_time_scale(0.0)
        trace.frame(0.5, List[Presented](), List[NodeId](), List[MotionEvent](), List[IntentRecord]())
        var text = trace.contents()
        assert_true(not contains(text, "NaN") and not contains(text, "inf") and not contains(text, "Inf"))
        var lines = lines_of(text)
        assert_equal(len(lines), 5)
        assert_true(contains(lines[0], '"width":0,"height":0,"hz":60,"scale":1'))
        assert_true(starts_with(lines[1], '{"t":0,"n":1,"sc":1,'))
        assert_true(contains(lines[1], '"ai":[[1,0,0,0,10,1,0],[1,0,0,0,10,1,0]]'))
        assert_true(starts_with(lines[2], '{"t":0,"n":1,"sc":1,'))
        assert_equal(lines[3], '{"t":0,"n":1,"sc":1}')
        assert_equal(lines[4], '{"t":500,"n":30,"sc":0}')


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
