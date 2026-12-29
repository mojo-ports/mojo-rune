# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Top-level zero-DOM streaming JSON decoder for `.runecap` v1 payloads.

Deviations from Rust:
- Closure callbacks become iterator loops (see capture/scan.mojo and capture/sections.mojo).
  The `fill` helper is inlined: `ensure_unset` runs before the value is read, as in Rust.
- `HashSet<u32>` is `Set[UInt32]`. Rust's `pending.difference(known).next()` picks an arbitrary
  element of a hash set; here the smallest undeclared id is reported, so the message is stable.
- The payload is an owned `List[UInt8]` (Mojo cursors own their bytes), not a borrowed slice.
"""

from std.collections import Set

from rune_cli.capture.limits import (
    MAX_CAPTURE_ELEMENTS,
    MAX_CAPTURE_FRAMES,
    MAX_FRAME_INTERVALS,
    MAX_OBSERVED_EVENTS,
    MAX_PERF_OBSERVATIONS,
    MAX_SEMANTIC_DELTAS,
    MAX_SEMANTIC_NODES,
    MAX_UNSUPPORTED_FEATURES,
    RUNECAP_VERSION,
)
from rune_cli.capture.scan import JsonCursor, ensure_unset, req, set_once
from rune_cli.capture.sections import (
    key_or_empty,
    parse_coverage,
    parse_i32_array,
    parse_identity,
    parse_opt_f32,
    parse_opt_u32,
    parse_privacy,
    parse_semantic_node,
    parse_truncation,
    validate_observed_event,
    validate_semantic_delta,
    validate_surface_counts,
)
from rune_cli.capture.types import (
    CliCoverage,
    CliFirstJump,
    CliIdentity,
    CliPerfObservation,
    CliPrivacy,
    CliSemanticNode,
    CliSemanticSnapshot,
    CliTruncation,
    CliUnsupportedFeature,
    RunecapPayload,
)


def _undeclared_delta_id(id: UInt32) -> String:
    return "timelineDelta id " + String(id) + " not declared in timelineElements"


def _too_many_delta_ids() -> String:
    return "distinct timelineDelta ids exceed MAX_CAPTURE_ELEMENTS (" + String(MAX_CAPTURE_ELEMENTS) + ")"


def _popcount5(m: UInt8) -> Int:
    var n = 0
    var v = m
    while v != 0:
        n += Int(v & 1)
        v = v >> 1
    return n


def _parse_timeline_element(mut c: JsonCursor) raises -> UInt32:
    """One `timelineElements` entry; returns its id."""
    var id = Optional[UInt32]()
    var has_name = Optional[Bool]()
    var has_q = Optional[Bool]()
    var more = c.seq_open(123, 125, "timelineElement")
    while more:
        var k = key_or_empty(c, "timelineElement")
        if k == "id":
            set_once(id, c.parse_u32(), "timelineElement.id")
        elif k == "name":
            _ = c.parse_opt_string()
            set_once(has_name, True, "timelineElement.name")
        elif k == "q":
            if not c.parse_null():
                _ = parse_i32_array[5](c, "timelineElement.q")
            set_once(has_q, True, "timelineElement.q")
        else:
            c.skip_value()
        more = c.seq_next(125, "timelineElement")
    return req(id, "timelineElement.id")


def _parse_timeline_delta(
    mut c: JsonCursor,
    has_known: Bool,
    known: Set[UInt32],
    mut pending: Set[UInt32],
) raises -> Tuple[Optional[UInt32], Bool]:
    """Validates one `[id, mask, jump, values]` timeline delta; returns its id and jump flag."""
    var id = Optional[UInt32]()
    var mask = Optional[UInt8]()
    var jump = False
    var n = 0
    var more = c.seq_open(91, 93, "timelineDelta")
    while more:
        c.check_array_index(n, 4, "timelineDelta")
        if n == 0:
            var eid = c.parse_u32()
            if has_known and eid not in known:
                raise Error(_undeclared_delta_id(eid))
            # Before `timelineElements`, ids wait in `pending`, at most MAX_CAPTURE_ELEMENTS.
            var fresh = False
            if not has_known and eid not in pending:
                pending.add(eid)
                fresh = True
            if fresh and len(pending) > Int(MAX_CAPTURE_ELEMENTS):
                raise Error(_too_many_delta_ids())
            id = Optional[UInt32](eid)
        elif n == 1:
            var raw = c.parse_u64()
            if raw > 0x1F:
                raise Error("delta mask exceeds 5 bits")
            mask = Optional[UInt8](UInt8(raw))
        elif n == 2:
            jump = c.parse_u64() != 0
        else:
            if not mask:
                raise Error("missing delta mask")
            var need = _popcount5(mask.value())
            var vc = 0
            var vm = c.seq_open(91, 93, "timelineDelta.values")
            while vm:
                c.check_array_index(vc, need, "timelineDelta.values")
                _ = c.parse_i32()
                vc += 1
                vm = c.seq_next(93, "timelineDelta.values")
            if vc != need:
                raise Error("timelineDelta value count does not match mask popcount")
        n += 1
        more = c.seq_next(93, "timelineDelta")
    if n != 4:
        raise Error("timelineDelta must have 4 fields")
    return (id, jump)


def _parse_timeline_frame(
    mut c: JsonCursor,
    has_known: Bool,
    known: Set[UInt32],
    mut pending: Set[UInt32],
    need_jump: Bool,
) raises -> Tuple[Float64, List[UInt32]]:
    """Parses one `[relMs, deltas]` timeline frame; returns its relMs and first-jump ids."""
    var rel_ms = Optional[Float64]()
    var jump_ids = List[UInt32]()
    var jump_seen = Set[UInt32]()
    var n = 0
    var more = c.seq_open(91, 93, "timelineFrame")
    while more:
        c.check_array_index(n, 2, "timelineFrame")
        if n == 0:
            rel_ms = Optional[Float64](c.parse_f64())
        else:
            var dn = 0
            var dm = c.seq_open(91, 93, "timelineFrame.deltas")
            while dm:
                c.check_array_index(dn, Int(MAX_CAPTURE_ELEMENTS), "timelineFrame.deltas")
                var r = _parse_timeline_delta(c, has_known, known, pending)
                if need_jump and r[1]:
                    var eid = req(r[0], "timelineDelta.id")
                    if eid not in jump_seen:
                        jump_seen.add(eid)
                        jump_ids.append(eid)
                dn += 1
                dm = c.seq_next(93, "timelineFrame.deltas")
        n += 1
        more = c.seq_next(93, "timelineFrame")
    if n != 2:
        raise Error("timelineFrame must be [relMs, deltas]")
    return (req(rel_ms, "timelineFrame.relMs"), jump_ids^)


def _parse_semantic(mut c: JsonCursor) raises -> CliSemanticSnapshot:
    var revision = Optional[UInt64]()
    var nodes = Optional[List[CliSemanticNode]]()
    var more = c.seq_open(123, 125, "semantic")
    while more:
        var k = key_or_empty(c, "semantic")
        if k == "revision":
            set_once(revision, c.parse_u64(), "semantic.revision")
        elif k == "nodes":
            var list = List[CliSemanticNode]()
            var n = 0
            var nm = c.seq_open(91, 93, "semantic.nodes")
            while nm:
                c.check_array_index(n, Int(MAX_SEMANTIC_NODES), "semantic.nodes")
                list.append(parse_semantic_node(c))
                n += 1
                nm = c.seq_next(93, "semantic.nodes")
            set_once(nodes, list, "semantic.nodes")
        else:
            c.skip_value()
        more = c.seq_next(125, "semantic")
    return CliSemanticSnapshot(
        req(revision, "semantic.revision"),
        req(nodes, "semantic.nodes"),
    )


def _parse_frame_interval(mut c: JsonCursor) raises -> Tuple[UInt64, Float64]:
    """One `[frameIndex, dtMs]` frame interval."""
    var frame_index = Optional[UInt64]()
    var dt_ms = Optional[Float64]()
    var n = 0
    var more = c.seq_open(91, 93, "frameInterval")
    while more:
        c.check_array_index(n, 2, "frameInterval")
        if n == 0:
            frame_index = Optional[UInt64](c.parse_u64())
        else:
            var dt = c.parse_f32()
            if dt < 0.0:
                raise Error("invalid negative frameInterval dtMs")
            dt_ms = Optional[Float64](Float64(dt))
        n += 1
        more = c.seq_next(93, "frameInterval")
    if n != 2:
        raise Error("frameInterval must be [frameIndex, dtMs]")
    var fi = req(frame_index, "frameInterval.frameIndex")
    return (fi, req(dt_ms, "frameInterval.dtMs"))


def _parse_perf_observation(mut c: JsonCursor) raises -> CliPerfObservation:
    var frame_index = Optional[UInt32]()
    var kind = Optional[String]()
    var value_ms = Optional[Optional[Float32]]()
    var detail_code = Optional[String]()
    var more = c.seq_open(123, 125, "perfObservation")
    while more:
        var k = key_or_empty(c, "perfObservation")
        if k == "f":
            set_once(frame_index, c.parse_u32(), "perfObservation.f")
        elif k == "k":
            set_once(kind, c.parse_string(), "perfObservation.k")
        elif k == "ms":
            set_once(value_ms, parse_opt_f32(c), "perfObservation.ms")
        elif k == "d":
            set_once(detail_code, c.parse_string(), "perfObservation.d")
        else:
            c.skip_value()
        more = c.seq_next(125, "perfObservation")
    var vm = Optional[Float32]()
    if value_ms:
        vm = value_ms.value().copy()
    return CliPerfObservation(
        req(frame_index, "perfObservation.f"),
        req(kind, "perfObservation.k"),
        vm,
        req(detail_code, "perfObservation.d"),
    )


def _parse_unsupported_feature(mut c: JsonCursor) raises -> CliUnsupportedFeature:
    var name = Optional[String]()
    var count = Optional[UInt32]()
    var sample_id = Optional[Optional[UInt32]]()
    var more = c.seq_open(123, 125, "unsupportedFeature")
    while more:
        var k = key_or_empty(c, "unsupportedFeature")
        if k == "feature":
            set_once(name, c.parse_string(), "unsupportedFeature.feature")
        elif k == "count":
            set_once(count, c.parse_u32(), "unsupportedFeature.count")
        elif k == "sampleId":
            set_once(sample_id, parse_opt_u32(c), "unsupportedFeature.sampleId")
        else:
            c.skip_value()
        more = c.seq_next(125, "unsupportedFeature")
    var sid = Optional[UInt32]()
    if sample_id:
        sid = sample_id.value().copy()
    return CliUnsupportedFeature(
        req(name, "unsupportedFeature.feature"),
        req(count, "unsupportedFeature.count"),
        sid,
    )


def decode_payload(var bytes: List[UInt8]) raises -> RunecapPayload:
    """Decodes a validated `.runecap` v1 JSON payload into a bounded `RunecapPayload`."""
    var cur = JsonCursor(bytes^)

    # Every field is set at most once; the slots' types follow from what each key decodes.
    var schema_version = Optional[UInt16]()
    var capture_kind = Optional[String]()
    var exact_replay_supported = Optional[Bool]()
    var identity = Optional[CliIdentity]()
    var privacy = Optional[CliPrivacy]()
    var coverage = Optional[CliCoverage]()
    var truncation = Optional[CliTruncation]()
    var element_count = Optional[Int]()
    var has_known = False
    var element_ids = Set[UInt32]()
    var frame_rel_ms = Optional[List[Float64]]()
    var pending_delta_ids = Set[UInt32]()
    var first_jump = Optional[CliFirstJump]()
    var semantic = Optional[CliSemanticSnapshot]()
    var semantic_delta_count = Optional[Int]()
    var frame_intervals = Optional[List[Tuple[UInt64, Float64]]]()
    var has_surface_counts = Optional[Bool]()
    var perf_observations = Optional[List[CliPerfObservation]]()
    var has_observed_events = Optional[Bool]()
    var unsupported_features = Optional[List[CliUnsupportedFeature]]()

    var more = cur.seq_open(123, 125, "root")
    while more:
        var key = key_or_empty(cur, "root")
        if key == "schemaVersion":
            var v64 = cur.parse_u64()
            if v64 > 0xFFFF:
                raise Error("schemaVersion overflows u16")
            set_once(schema_version, UInt16(v64), key)
        elif key == "captureKind":
            set_once(capture_kind, cur.parse_string(), key)
        elif key == "exactReplaySupported":
            set_once(exact_replay_supported, cur.parse_bool(), key)
        elif key == "identity":
            set_once(identity, parse_identity(cur), key)
        elif key == "privacy":
            set_once(privacy, parse_privacy(cur), key)
        elif key == "coverage":
            set_once(coverage, parse_coverage(cur), key)
        elif key == "truncation":
            set_once(truncation, parse_truncation(cur), key)
        elif key == "timelineElements":
            ensure_unset(element_count, key)
            var ids = List[UInt32]()
            var n = 0
            var im = cur.seq_open(91, 93, key)
            while im:
                cur.check_array_index(n, Int(MAX_CAPTURE_ELEMENTS), key)
                ids.append(_parse_timeline_element(cur))
                n += 1
                im = cur.seq_next(93, key)
            element_count = Optional[Int](len(ids))
            element_ids = Set[UInt32]()
            for eid in ids:
                element_ids.add(eid)
            has_known = True
        elif key == "timelineFrames":
            ensure_unset(frame_rel_ms, key)
            var rels = List[Float64]()
            var n = 0
            var fm = cur.seq_open(91, 93, key)
            while fm:
                cur.check_array_index(n, Int(MAX_CAPTURE_FRAMES), key)
                var need_jump = not first_jump
                var r = _parse_timeline_frame(
                    cur, has_known, element_ids, pending_delta_ids, need_jump
                )
                rels.append(r[0])
                if need_jump and len(r[1]) > 0:
                    first_jump = Optional[CliFirstJump](
                        CliFirstJump(n, r[0], r[1].copy())
                    )
                n += 1
                fm = cur.seq_next(93, key)
            frame_rel_ms = Optional[List[Float64]](rels^)
        elif key == "semantic":
            ensure_unset(semantic, key)
            semantic = Optional[CliSemanticSnapshot](_parse_semantic(cur))
        elif key == "semanticDeltas":
            ensure_unset(semantic_delta_count, key)
            var n = 0
            var dm = cur.seq_open(91, 93, key)
            while dm:
                cur.check_array_index(n, Int(MAX_SEMANTIC_DELTAS), key)
                validate_semantic_delta(cur)
                n += 1
                dm = cur.seq_next(93, key)
            semantic_delta_count = Optional[Int](n)
        elif key == "frameIntervals":
            ensure_unset(frame_intervals, key)
            var list = List[Tuple[UInt64, Float64]]()
            var n = 0
            var fm = cur.seq_open(91, 93, key)
            while fm:
                cur.check_array_index(n, MAX_FRAME_INTERVALS, key)
                list.append(_parse_frame_interval(cur))
                n += 1
                fm = cur.seq_next(93, key)
            frame_intervals = Optional[List[Tuple[UInt64, Float64]]](list^)
        elif key == "surfaceCounts":
            validate_surface_counts(cur)
            set_once(has_surface_counts, True, key)
        elif key == "perfObservations":
            ensure_unset(perf_observations, key)
            var list = List[CliPerfObservation]()
            var n = 0
            var pm = cur.seq_open(91, 93, key)
            while pm:
                cur.check_array_index(n, MAX_PERF_OBSERVATIONS, key)
                list.append(_parse_perf_observation(cur))
                n += 1
                pm = cur.seq_next(93, key)
            perf_observations = Optional[List[CliPerfObservation]](list^)
        elif key == "observedEvents":
            ensure_unset(has_observed_events, key)
            var n = 0
            var em = cur.seq_open(91, 93, key)
            while em:
                cur.check_array_index(n, MAX_OBSERVED_EVENTS, key)
                validate_observed_event(cur)
                n += 1
                em = cur.seq_next(93, key)
            has_observed_events = Optional[Bool](True)
        elif key == "unsupportedFeatures":
            ensure_unset(unsupported_features, key)
            var list = List[CliUnsupportedFeature]()
            var n = 0
            var um = cur.seq_open(91, 93, key)
            while um:
                cur.check_array_index(n, MAX_UNSUPPORTED_FEATURES, key)
                list.append(_parse_unsupported_feature(cur))
                n += 1
                um = cur.seq_next(93, key)
            unsupported_features = Optional[List[CliUnsupportedFeature]](list^)
        else:
            cur.skip_value()
        more = cur.seq_next(125, "root")

    cur.finish()

    var sv = req(schema_version, "schemaVersion")
    if sv != RUNECAP_VERSION:
        raise Error(
            "unsupported .runecap schemaVersion "
            + String(sv)
            + " (supported: "
            + String(RUNECAP_VERSION)
            + ")"
        )

    var element_count_v = req(element_count, "timelineElements")
    var frame_rel_v = req(frame_rel_ms, "timelineFrames")
    # Smallest undeclared id, so the reported error is deterministic.
    var have_undeclared = False
    var first_undeclared = UInt32(0)
    for pid in pending_delta_ids:
        if pid not in element_ids and (not have_undeclared or pid < first_undeclared):
            first_undeclared = pid
            have_undeclared = True
    if have_undeclared:
        raise Error(_undeclared_delta_id(first_undeclared))
    _ = req(has_observed_events, "observedEvents")

    return RunecapPayload(
        req(capture_kind, "captureKind"),
        req(exact_replay_supported, "exactReplaySupported"),
        req(identity, "identity"),
        req(privacy, "privacy"),
        req(coverage, "coverage"),
        req(truncation, "truncation"),
        element_count_v,
        frame_rel_v^,
        first_jump.copy(),
        req(semantic, "semantic"),
        req(semantic_delta_count, "semanticDeltas"),
        req(frame_intervals, "frameIntervals"),
        req(perf_observations, "perfObservations"),
        req(unsupported_features, "unsupportedFeatures"),
    )
