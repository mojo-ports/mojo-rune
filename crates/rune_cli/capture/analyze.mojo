# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/analyze.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Offline `.runecap` analyzers: first-bad-frame detection (parity with
`rune::rewind::capture::Runecap::first_bad_frame`) and first semantic-snapshot divergence.

Deviations from Rust:
- `BTreeMap` iteration (ascending id) is a sorted list of unique ids; a duplicate id keeps its last
  node, as `collect()` into a `BTreeMap` does.
- `rune_core::sort::small_sort_unstable_by` is an insertion sort over a copy (same median value).
- `find_first_bad_frame` returns `Optional[Value]` built with `rune_json` (`Value.object`).
- `first_semantic_diff` (Value form) takes `rune_json` values and compares fields with `opt_values_eq`.
"""

from std.math import isfinite

from rune_json.value import Value

from rune_cli.capture.mod import IDLE_GAP_THRESHOLD_MS
from rune_cli.json import opt_values_eq
from rune_cli.capture.types import (
    CliSemanticNode,
    CliSemanticSnapshot,
    RunecapPayload,
    SemanticDiff,
)


def _obj(var keys: List[String], var items: List[Value]) -> Value:
    return Value.object(keys^, items^)


def _unique_sorted_ids(ids: List[UInt64]) -> List[UInt64]:
    """Ascending unique ids (the key order of a `BTreeMap`)."""
    var sorted_ids = List[UInt64]()
    for id in ids:
        var seen = False
        for s in sorted_ids:
            if s == id:
                seen = True
                break
        if not seen:
            sorted_ids.append(id)
    _sort_u64(sorted_ids)
    return sorted_ids^


def _sort_u64(mut xs: List[UInt64]):
    for i in range(1, len(xs)):
        var j = i
        while j > 0 and xs[j - 1] > xs[j]:
            var t = xs[j - 1]
            xs[j - 1] = xs[j]
            xs[j] = t
            j -= 1


def _sort_f64(mut xs: List[Float64]):
    for i in range(1, len(xs)):
        var j = i
        while j > 0 and xs[j - 1] > xs[j]:
            var t = xs[j - 1]
            xs[j - 1] = xs[j]
            xs[j] = t
            j -= 1


def _last_node_index(nodes: List[CliSemanticNode], id: UInt64) -> Int:
    """Index of the last node with `id` (BTreeMap insert overwrites), or -1."""
    var found = -1
    for k in range(len(nodes)):
        if UInt64(nodes[k].id) == id:
            found = k
    return found


def _node_ids(nodes: List[CliSemanticNode]) -> List[UInt64]:
    var ids = List[UInt64]()
    for n in nodes:
        ids.append(UInt64(n.id))
    return ids^


def _missing_detail(id: UInt64) -> String:
    return "capture node #" + String(id) + " present in expected snapshot is missing"


def _added_detail(id: UInt64) -> String:
    return "unexpected capture node #" + String(id) + " added"


def _rel_ms_for(payload: RunecapPayload, obs_idx: UInt64) -> Value:
    """`rel_ms_for`: the retained frame's relative time, or null when outside the retained window."""
    var base = payload.coverage.dropped_oldest_frames
    if obs_idx < base:
        return Value.null()
    var k = Int(obs_idx - base)
    if k >= len(payload.frame_rel_ms):
        return Value.null()
    return Value.float(payload.frame_rel_ms[k])


def find_first_bad_frame(payload: RunecapPayload) -> Optional[Value]:
    """Earliest observed bad frame using true observed indices (`dropped_oldest_frames + local`),
    filtering idle gaps. Ties keep the first candidate considered (`idx < best` is strict)."""
    var base_frame = payload.coverage.dropped_oldest_frames
    var best_idx = UInt64(0)
    var best = Optional[Value]()

    if payload.first_jump:
        var jump = payload.first_jump.value().copy()
        var obs = base_frame + UInt64(jump.local_frame)
        var ids = List[Value]()
        for e in jump.element_ids:
            ids.append(Value.uint(UInt64(e)))
        var keys = List[String]()
        var items = List[Value]()
        keys.append("frameIndex")
        items.append(Value.uint(obs))
        keys.append("relMs")
        items.append(Value.float(jump.rel_ms))
        keys.append("kind")
        items.append(Value.string("geometry_jump"))
        keys.append("elementIds")
        items.append(Value.array(ids^))
        best = Optional[Value](_obj(keys^, items^))
        best_idx = obs

    var active = List[Float64]()
    for entry in payload.frame_intervals:
        var dt = entry[1]
        if isfinite(dt) and dt >= 0.0 and dt < IDLE_GAP_THRESHOLD_MS:
            active.append(dt)
    if len(active) > 0:
        var mid = len(active) // 2
        _sort_f64(active)
        var median = active[mid]
        var threshold = median * 2.5
        if threshold < 25.0:
            threshold = 25.0
        # Earliest (min frame index) interval above the threshold; `min_by_key` keeps the first minimum.
        var have = False
        var spike_idx = UInt64(0)
        var spike_dt = Float64(0.0)
        for entry in payload.frame_intervals:
            var fidx = entry[0]
            var dt = entry[1]
            if isfinite(dt) and dt < IDLE_GAP_THRESHOLD_MS and dt > threshold:
                if not have or fidx < spike_idx:
                    have = True
                    spike_idx = fidx
                    spike_dt = dt
        if have:
            var keys = List[String]()
            var items = List[Value]()
            keys.append("frameIndex")
            items.append(Value.uint(spike_idx))
            keys.append("relMs")
            items.append(_rel_ms_for(payload, spike_idx))
            keys.append("kind")
            items.append(Value.string("frame_interval_spike"))
            keys.append("intervalMs")
            items.append(Value.float(spike_dt))
            keys.append("medianMs")
            items.append(Value.float(median))
            if not best or spike_idx < best_idx:
                best = Optional[Value](_obj(keys^, items^))
                best_idx = spike_idx

    if len(payload.perf_observations) > 0:
        var earliest = 0
        for k in range(1, len(payload.perf_observations)):
            if payload.perf_observations[k].frame_index < payload.perf_observations[earliest].frame_index:
                earliest = k
        var perf = payload.perf_observations[earliest].copy()
        var obs_idx = UInt64(perf.frame_index)
        var keys = List[String]()
        var items = List[Value]()
        keys.append("frameIndex")
        items.append(Value.uint(obs_idx))
        keys.append("relMs")
        items.append(_rel_ms_for(payload, obs_idx))
        keys.append("kind")
        items.append(Value.string("perf_observation"))
        keys.append("observationKind")
        items.append(Value.string(perf.kind))
        keys.append("valueMs")
        if perf.value_ms:
            items.append(Value.float(Float64(perf.value_ms.value())))
        else:
            items.append(Value.null())
        keys.append("detailCode")
        items.append(Value.string(perf.detail_code))
        if not best or obs_idx < best_idx:
            best = Optional[Value](_obj(keys^, items^))

    return best^


def first_semantic_diff_typed(
    expected: CliSemanticSnapshot, actual: CliSemanticSnapshot
) -> Optional[SemanticDiff]:
    """First difference between two typed allowlisted snapshots: removed, then added, then updated
    (ascending id within each pass), as in the Rust version."""
    var exp_ids = _unique_sorted_ids(_node_ids(expected.nodes))
    var act_ids = _unique_sorted_ids(_node_ids(actual.nodes))

    for id in exp_ids:
        if _last_node_index(actual.nodes, id) < 0:
            var en = expected.nodes[_last_node_index(expected.nodes, id)].copy()
            return Optional[SemanticDiff](
                SemanticDiff(
                    expected.revision,
                    actual.revision,
                    String("removed"),
                    id,
                    en.static_name.copy(),
                    List[String](),
                    _missing_detail(id),
                )
            )
    for id in act_ids:
        if _last_node_index(expected.nodes, id) < 0:
            var an = actual.nodes[_last_node_index(actual.nodes, id)].copy()
            return Optional[SemanticDiff](
                SemanticDiff(
                    expected.revision,
                    actual.revision,
                    String("added"),
                    id,
                    an.static_name.copy(),
                    List[String](),
                    _added_detail(id),
                )
            )
    for id in act_ids:
        var ei = _last_node_index(expected.nodes, id)
        if ei < 0:
            continue
        var en = expected.nodes[ei].copy()
        var an = actual.nodes[_last_node_index(actual.nodes, id)].copy()
        var changed = List[String]()
        if en.parent != an.parent:
            changed.append("parent")
        if en.role != an.role:
            changed.append("role")
        if en.static_name != an.static_name:
            changed.append("static_name")
        if not en.same_rect(an):
            changed.append("rect")
        if en.opacity_q != an.opacity_q:
            changed.append("opacity")
        if not en.flags.same_as(an.flags):
            changed.append("flags")
        if len(changed) > 0:
            var names = String()
            for k in range(len(changed)):
                if k > 0:
                    names += ", "
                names += changed[k]
            var detail = "capture node #" + String(id) + " changed fields: " + names
            return Optional[SemanticDiff](
                SemanticDiff(
                    expected.revision,
                    actual.revision,
                    String("updated"),
                    id,
                    an.static_name.copy(),
                    changed^,
                    detail,
                )
            )
    return Optional[SemanticDiff]()


def _value_str(v: Optional[Value]) -> Optional[String]:
    if not v:
        return None
    return v.value().as_str()


def _value_u64_or_zero(v: Optional[Value]) -> UInt64:
    if not v:
        return UInt64(0)
    var n = v.value().as_u64()
    if not n:
        return UInt64(0)
    return n.value()


def _index_by_id(nodes: Value) -> List[Tuple[UInt64, Int]]:
    """Sorted unique `(id, index)` pairs of a JSON `nodes` array; the last duplicate wins."""
    var pairs = List[Tuple[UInt64, Int]]()
    for i in range(nodes.len()):
        var node = nodes.index(i)
        if not node:
            continue
        var id = node.value().get("id")
        if not id:
            continue
        var idv = id.value().as_u64()
        if not idv:
            continue
        var key = idv.value()
        var replaced = False
        for k in range(len(pairs)):
            if pairs[k][0] == key:
                pairs[k] = (key, i)
                replaced = True
                break
        if not replaced:
            pairs.append((key, i))
    # Insertion sort by id (ascending, the BTreeMap order).
    for a in range(1, len(pairs)):
        var b = a
        while b > 0 and pairs[b - 1][0] > pairs[b][0]:
            var t = pairs[b - 1]
            pairs[b - 1] = pairs[b]
            pairs[b] = t
            b -= 1
    return pairs^


def _find_index(pairs: List[Tuple[UInt64, Int]], id: UInt64) -> Int:
    for k in range(len(pairs)):
        if pairs[k][0] == id:
            return pairs[k][1]
    return -1


def first_semantic_diff(expected: Value, actual: Value) -> Optional[SemanticDiff]:
    """First difference between two serialized allowlisted snapshots (`{revision, nodes}` objects)."""
    var exp_rev = _value_u64_or_zero(expected.get("revision"))
    var act_rev = _value_u64_or_zero(actual.get("revision"))
    var exp_nodes = expected.get("nodes")
    var act_nodes = actual.get("nodes")
    var exp_arr = exp_nodes.value().copy() if exp_nodes else Value.array(List[Value]())
    var act_arr = act_nodes.value().copy() if act_nodes else Value.array(List[Value]())

    var exp_pairs = _index_by_id(exp_arr)
    var act_pairs = _index_by_id(act_arr)

    for p in exp_pairs:
        if _find_index(act_pairs, p[0]) < 0:
            var en = exp_arr.index(p[1]).value().copy()
            var name = _value_str(en.get("name"))
            return Optional[SemanticDiff](
                SemanticDiff(
                    exp_rev,
                    act_rev,
                    String("removed"),
                    p[0],
                    name^,
                    List[String](),
                    _missing_detail(p[0]),
                )
            )
    for p in act_pairs:
        if _find_index(exp_pairs, p[0]) < 0:
            var an = act_arr.index(p[1]).value().copy()
            var name = _value_str(an.get("name"))
            return Optional[SemanticDiff](
                SemanticDiff(
                    exp_rev,
                    act_rev,
                    String("added"),
                    p[0],
                    name^,
                    List[String](),
                    _added_detail(p[0]),
                )
            )
    for p in act_pairs:
        var ei = _find_index(exp_pairs, p[0])
        if ei < 0:
            continue
        var en = exp_arr.index(ei).value().copy()
        var an = act_arr.index(p[1]).value().copy()
        var changed = List[String]()
        var wires = List[String]()
        wires.append("p")
        wires.append("role")
        wires.append("name")
        wires.append("r")
        wires.append("o")
        wires.append("f")
        var labels = List[String]()
        labels.append("parent")
        labels.append("role")
        labels.append("static_name")
        labels.append("rect")
        labels.append("opacity")
        labels.append("flags")
        for w in range(len(wires)):
            if not opt_values_eq(en.get(wires[w]), an.get(wires[w])):
                changed.append(labels[w])
        if len(changed) > 0:
            var names = String()
            for k in range(len(changed)):
                if k > 0:
                    names += ", "
                names += changed[k]
            var name = _value_str(an.get("name"))
            var detail = "capture node #" + String(p[0]) + " changed fields: " + names
            return Optional[SemanticDiff](
                SemanticDiff(
                    exp_rev,
                    act_rev,
                    String("updated"),
                    p[0],
                    name^,
                    changed^,
                    detail,
                )
            )
    return Optional[SemanticDiff]()

