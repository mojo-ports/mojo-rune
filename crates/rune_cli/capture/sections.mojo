# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/sections.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Section-level zero-DOM JSON parsers for `.runecap` v1 payloads.

Deviations from Rust:
- Closure callbacks become iterator loops over `JsonCursor.seq_open` / `seq_next`, and the object
  key comes from `JsonCursor.object_key`. A key over the escaped-length cap is read as "" here, which
  matches no known field, so it is skipped exactly like an unknown key.
- `Option<Option<T>>` (a field that may be null and must be set at most once) is `Optional[Optional[T]]`;
  `flatten_opt` is Rust's `.flatten()`.
- `[T; N]` results are `List[T]`; `Result<T, String>` is `raises` with the same message text.
- Rust's `{code:?}` Debug of a string is written as a quoted string.
"""

from rune_cli.capture.limits import MAX_SEMANTIC_NODES
from rune_cli.capture.scan import JsonCursor, req, set_once
from rune_cli.capture.types import (
    CliCoverage,
    CliIdentity,
    CliOmitted,
    CliPrivacy,
    CliSemanticFlags,
    CliSemanticNode,
    CliTruncation,
)


def flatten_opt[T: Copyable & Deinitable](o: Optional[Optional[T]]) -> Optional[T]:
    """Rust `Option<Option<T>>::flatten`: a missing or null field is None."""
    if o:
        return o.value().copy()
    return Optional[T]()


def key_or_empty(mut cur: JsonCursor, ctx: String) raises -> String:
    """Object key and its ':'. "" when the escaped key is over the cap (matches no field)."""
    var k = cur.object_key(ctx)
    if k:
        return k.value().copy()
    return String()


def _is_valid_truncation_reason(code: String) -> Bool:
    return (
        code == "rewind_ring_evicted"
        or code == "timeline_budget"
        or code == "intervals_budget"
        or code == "perf_observations_budget"
        or code == "events_budget"
        or code == "semantic_deltas_budget"
        or code == "semantic_nodes_budget"
    )


def parse_i32_array[N: Int](mut cur: JsonCursor, ctx: String) raises -> List[Int32]:
    """Exactly N integers in a JSON array."""
    var out = List[Int32]()
    var n = 0
    var more = cur.seq_open(91, 93, ctx)
    while more:
        cur.check_array_index(n, N, ctx)
        out.append(cur.parse_i32())
        n += 1
        more = cur.seq_next(93, ctx)
    if n != N:
        raise Error(ctx + " expected " + String(N) + " integers, got " + String(n))
    return out^


def parse_opt_u32(mut cur: JsonCursor) raises -> Optional[UInt32]:
    if cur.parse_null():
        return Optional[UInt32]()
    return Optional[UInt32](cur.parse_u32())


def parse_opt_bool(mut cur: JsonCursor) raises -> Optional[Bool]:
    if cur.parse_null():
        return Optional[Bool]()
    return Optional[Bool](cur.parse_bool())


def parse_opt_f32(mut cur: JsonCursor) raises -> Optional[Float32]:
    if cur.parse_null():
        return Optional[Float32]()
    return Optional[Float32](cur.parse_f32())


def parse_semantic_flags(mut cur: JsonCursor) raises -> CliSemanticFlags:
    var bits = Optional[UInt32]()
    var expanded = Optional[Optional[Bool]]()
    var level = Optional[Optional[UInt32]]()
    var more = cur.seq_open(123, 125, "semanticNode.f")
    while more:
        var k = key_or_empty(cur, "semanticNode.f")
        if k == "b":
            set_once(bits, cur.parse_u32(), "semanticNode.f.b")
        elif k == "exp":
            set_once(expanded, parse_opt_bool(cur), "semanticNode.f.exp")
        elif k == "lvl":
            set_once(level, parse_opt_u32(cur), "semanticNode.f.lvl")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "semanticNode.f")
    return CliSemanticFlags(
        req(bits, "semanticNode.f.b"),
        flatten_opt(expanded),
        flatten_opt(level),
    )


def parse_semantic_node(mut cur: JsonCursor) raises -> CliSemanticNode:
    var id = Optional[UInt32]()
    var parent = Optional[Optional[UInt32]]()
    var role = Optional[String]()
    var static_name = Optional[Optional[String]]()
    var rect_q = Optional[List[Int32]]()
    var opacity_q = Optional[Int32]()
    var flags = Optional[CliSemanticFlags]()
    var more = cur.seq_open(123, 125, "semanticNode")
    while more:
        var k = key_or_empty(cur, "semanticNode")
        if k == "id":
            set_once(id, cur.parse_u32(), "semanticNode.id")
        elif k == "p":
            set_once(parent, parse_opt_u32(cur), "semanticNode.p")
        elif k == "role":
            set_once(role, cur.parse_string(), "semanticNode.role")
        elif k == "name":
            set_once(static_name, cur.parse_opt_string(), "semanticNode.name")
        elif k == "r":
            set_once(rect_q, parse_i32_array[4](cur, "semanticNode.r"), "semanticNode.r")
        elif k == "o":
            set_once(opacity_q, cur.parse_i32(), "semanticNode.o")
        elif k == "f":
            set_once(flags, parse_semantic_flags(cur), "semanticNode.f")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "semanticNode")
    return CliSemanticNode(
        req(id, "semanticNode.id"),
        flatten_opt(parent),
        req(role, "semanticNode.role"),
        flatten_opt(static_name),
        req(rect_q, "semanticNode.r"),
        req(opacity_q, "semanticNode.o"),
        req(flags, "semanticNode.f"),
    )


def _validate_updated_entry(mut cur: JsonCursor) raises:
    """One `delta.updated` entry: `{node, changedFields}`."""
    var has_node = Optional[Bool]()
    var has_fields = Optional[Bool]()
    var more = cur.seq_open(123, 125, "delta.updated[]")
    while more:
        var k = key_or_empty(cur, "delta.updated[]")
        if k == "node":
            _ = parse_semantic_node(cur)
            set_once(has_node, True, "updated.node")
        elif k == "changedFields":
            var n = 0
            var fm = cur.seq_open(91, 93, "updated.changedFields")
            while fm:
                cur.check_array_index(n, 16, "updated.changedFields")
                _ = cur.parse_string()
                n += 1
                fm = cur.seq_next(93, "updated.changedFields")
            set_once(has_fields, True, "updated.changedFields")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "delta.updated[]")
    _ = req(has_node, "updated.node")
    _ = req(has_fields, "updated.changedFields")


def validate_semantic_delta(mut cur: JsonCursor) raises:
    var base_revision = Optional[UInt64]()
    var revision = Optional[UInt64]()
    var added = Optional[Bool]()
    var updated = Optional[Bool]()
    var removed = Optional[Bool]()
    var more = cur.seq_open(123, 125, "semanticDelta")
    while more:
        var k = key_or_empty(cur, "semanticDelta")
        if k == "baseRevision":
            set_once(base_revision, cur.parse_u64(), "semanticDelta.baseRevision")
        elif k == "revision":
            set_once(revision, cur.parse_u64(), "semanticDelta.revision")
        elif k == "added":
            var n = 0
            var am = cur.seq_open(91, 93, "delta.added")
            while am:
                cur.check_array_index(n, Int(MAX_SEMANTIC_NODES), "delta.added")
                _ = parse_semantic_node(cur)
                n += 1
                am = cur.seq_next(93, "delta.added")
            set_once(added, True, "delta.added")
        elif k == "updated":
            var n = 0
            var um = cur.seq_open(91, 93, "delta.updated")
            while um:
                cur.check_array_index(n, Int(MAX_SEMANTIC_NODES), "delta.updated")
                _validate_updated_entry(cur)
                n += 1
                um = cur.seq_next(93, "delta.updated")
            set_once(updated, True, "delta.updated")
        elif k == "removed":
            var n = 0
            var rm = cur.seq_open(91, 93, "delta.removed")
            while rm:
                cur.check_array_index(n, Int(MAX_SEMANTIC_NODES), "delta.removed")
                _ = cur.parse_u32()
                n += 1
                rm = cur.seq_next(93, "delta.removed")
            set_once(removed, True, "delta.removed")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "semanticDelta")
    _ = req(base_revision, "semanticDelta.baseRevision")
    _ = req(revision, "semanticDelta.revision")
    _ = req(added, "delta.added")
    _ = req(updated, "delta.updated")
    _ = req(removed, "delta.removed")


def parse_identity(mut cur: JsonCursor) raises -> CliIdentity:
    var rune_version = Optional[String]()
    var target_os = Optional[String]()
    var target_arch = Optional[String]()
    var viewport_pt = Optional[List[Float32]]()
    var device_scale = Optional[Float32]()
    var dark_system = Optional[Bool]()
    var reduced_motion = Optional[Bool]()
    var commit_revision = Optional[UInt64]()
    var presented_frame = Optional[UInt64]()
    var window_label = Optional[Optional[String]]()
    var build_id = Optional[Optional[String]]()

    var more = cur.seq_open(123, 125, "identity")
    while more:
        var k = key_or_empty(cur, "identity")
        if k == "runeVersion":
            set_once(rune_version, cur.parse_string(), "identity.runeVersion")
        elif k == "targetOs":
            set_once(target_os, cur.parse_string(), "identity.targetOs")
        elif k == "targetArch":
            set_once(target_arch, cur.parse_string(), "identity.targetArch")
        elif k == "viewportPt":
            var vp = List[Float32]()
            var n = 0
            var vm = cur.seq_open(91, 93, "identity.viewportPt")
            while vm:
                cur.check_array_index(n, 2, "identity.viewportPt")
                vp.append(cur.parse_f32())
                n += 1
                vm = cur.seq_next(93, "identity.viewportPt")
            if n != 2:
                raise Error("viewportPt must have 2 elements")
            set_once(viewport_pt, vp, "identity.viewportPt")
        elif k == "deviceScale":
            set_once(device_scale, cur.parse_f32(), "identity.deviceScale")
        elif k == "darkSystem":
            set_once(dark_system, cur.parse_bool(), "identity.darkSystem")
        elif k == "reducedMotion":
            set_once(reduced_motion, cur.parse_bool(), "identity.reducedMotion")
        elif k == "commitRevision":
            set_once(commit_revision, cur.parse_u64(), "identity.commitRevision")
        elif k == "presentedFrame":
            set_once(presented_frame, cur.parse_u64(), "identity.presentedFrame")
        elif k == "windowLabel":
            set_once(window_label, cur.parse_opt_string(), "identity.windowLabel")
        elif k == "buildId":
            set_once(build_id, cur.parse_opt_string(), "identity.buildId")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "identity")

    return CliIdentity(
        req(rune_version, "identity.runeVersion"),
        req(target_os, "identity.targetOs"),
        req(target_arch, "identity.targetArch"),
        req(viewport_pt, "identity.viewportPt"),
        req(device_scale, "identity.deviceScale"),
        req(dark_system, "identity.darkSystem"),
        req(reduced_motion, "identity.reducedMotion"),
        req(commit_revision, "identity.commitRevision"),
        req(presented_frame, "identity.presentedFrame"),
        flatten_opt(window_label),
        flatten_opt(build_id),
    )


def _parse_omitted(mut cur: JsonCursor) raises -> CliOmitted:
    var ime_text_events = Optional[UInt64]()
    var key_events = Optional[UInt64]()
    var secure_events = Optional[UInt64]()
    var unmarked_keys = Optional[UInt64]()
    var secure_nodes = Optional[UInt64]()
    var external_payloads = Optional[UInt64]()
    var more = cur.seq_open(123, 125, "privacy.omitted")
    while more:
        var k = key_or_empty(cur, "privacy.omitted")
        if k == "imeTextEvents":
            set_once(ime_text_events, cur.parse_u64(), "imeTextEvents")
        elif k == "keyEvents":
            set_once(key_events, cur.parse_u64(), "keyEvents")
        elif k == "secureEvents":
            set_once(secure_events, cur.parse_u64(), "secureEvents")
        elif k == "unmarkedKeys":
            set_once(unmarked_keys, cur.parse_u64(), "unmarkedKeys")
        elif k == "secureNodes":
            set_once(secure_nodes, cur.parse_u64(), "secureNodes")
        elif k == "externalPayloads":
            set_once(external_payloads, cur.parse_u64(), "externalPayloads")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "privacy.omitted")
    return CliOmitted(
        req(ime_text_events, "privacy.omitted.imeTextEvents"),
        req(key_events, "privacy.omitted.keyEvents"),
        req(secure_events, "privacy.omitted.secureEvents"),
        req(unmarked_keys, "privacy.omitted.unmarkedKeys"),
        req(secure_nodes, "privacy.omitted.secureNodes"),
        req(external_payloads, "privacy.omitted.externalPayloads"),
    )


def parse_privacy(mut cur: JsonCursor) raises -> CliPrivacy:
    var mode = Optional[String]()
    var raw_text_excluded = Optional[Bool]()
    var dynamic_keys_excluded = Optional[Bool]()
    var secure_input_excluded = Optional[Bool]()
    var ime_text_events_excluded = Optional[Bool]()
    var external_effects_excluded = Optional[Bool]()
    var omitted = Optional[CliOmitted]()

    var more = cur.seq_open(123, 125, "privacy")
    while more:
        var k = key_or_empty(cur, "privacy")
        if k == "mode":
            set_once(mode, cur.parse_string(), "privacy.mode")
        elif k == "rawTextExcluded":
            set_once(raw_text_excluded, cur.parse_bool(), "rawTextExcluded")
        elif k == "dynamicKeysExcluded":
            set_once(dynamic_keys_excluded, cur.parse_bool(), "dynamicKeysExcluded")
        elif k == "secureInputExcluded":
            set_once(secure_input_excluded, cur.parse_bool(), "secureInputExcluded")
        elif k == "imeTextEventsExcluded":
            set_once(ime_text_events_excluded, cur.parse_bool(), "imeTextEventsExcluded")
        elif k == "externalEffectsExcluded":
            set_once(external_effects_excluded, cur.parse_bool(), "externalEffectsExcluded")
        elif k == "omitted":
            set_once(omitted, _parse_omitted(cur), "privacy.omitted")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "privacy")

    return CliPrivacy(
        req(mode, "privacy.mode"),
        req(raw_text_excluded, "privacy.rawTextExcluded"),
        req(dynamic_keys_excluded, "privacy.dynamicKeysExcluded"),
        req(secure_input_excluded, "privacy.secureInputExcluded"),
        req(ime_text_events_excluded, "privacy.imeTextEventsExcluded"),
        req(external_effects_excluded, "privacy.externalEffectsExcluded"),
        req(omitted, "privacy.omitted"),
    )


def parse_coverage(mut cur: JsonCursor) raises -> CliCoverage:
    var observed_frames = Optional[UInt64]()
    var retained_frames = Optional[UInt32]()
    var dropped_oldest_frames = Optional[UInt64]()
    var observed_window_secs = Optional[Float64]()
    var retained_window_secs = Optional[Float64]()
    var observed_elements = Optional[UInt64]()
    var retained_elements = Optional[UInt32]()
    var observed_semantic_nodes = Optional[UInt64]()
    var retained_semantic_nodes = Optional[UInt32]()
    var dropped_semantic_nodes = Optional[UInt64]()
    var observed_semantic_deltas = Optional[UInt64]()
    var retained_semantic_deltas = Optional[UInt32]()
    var dropped_semantic_deltas = Optional[UInt64]()
    var observed_intervals = Optional[UInt64]()
    var retained_intervals = Optional[UInt32]()
    var dropped_intervals = Optional[UInt64]()
    var observed_perf_observations = Optional[UInt64]()
    var retained_perf_observations = Optional[UInt32]()
    var dropped_perf_observations = Optional[UInt64]()
    var observed_events = Optional[UInt64]()
    var retained_events = Optional[UInt32]()
    var dropped_events = Optional[UInt64]()

    var more = cur.seq_open(123, 125, "coverage")
    while more:
        var k = key_or_empty(cur, "coverage")
        if k == "observedFrames":
            set_once(observed_frames, cur.parse_u64(), "observedFrames")
        elif k == "retainedFrames":
            set_once(retained_frames, cur.parse_u32(), "retainedFrames")
        elif k == "droppedOldestFrames":
            set_once(dropped_oldest_frames, cur.parse_u64(), "droppedOldestFrames")
        elif k == "observedWindowSecs":
            set_once(observed_window_secs, cur.parse_f64(), "observedWindowSecs")
        elif k == "retainedWindowSecs":
            set_once(retained_window_secs, cur.parse_f64(), "retainedWindowSecs")
        elif k == "observedElements":
            set_once(observed_elements, cur.parse_u64(), "observedElements")
        elif k == "retainedElements":
            set_once(retained_elements, cur.parse_u32(), "retainedElements")
        elif k == "observedSemanticNodes":
            set_once(observed_semantic_nodes, cur.parse_u64(), "observedSemanticNodes")
        elif k == "retainedSemanticNodes":
            set_once(retained_semantic_nodes, cur.parse_u32(), "retainedSemanticNodes")
        elif k == "droppedSemanticNodes":
            set_once(dropped_semantic_nodes, cur.parse_u64(), "droppedSemanticNodes")
        elif k == "observedSemanticDeltas":
            set_once(observed_semantic_deltas, cur.parse_u64(), "observedSemanticDeltas")
        elif k == "retainedSemanticDeltas":
            set_once(retained_semantic_deltas, cur.parse_u32(), "retainedSemanticDeltas")
        elif k == "droppedSemanticDeltas":
            set_once(dropped_semantic_deltas, cur.parse_u64(), "droppedSemanticDeltas")
        elif k == "observedIntervals":
            set_once(observed_intervals, cur.parse_u64(), "observedIntervals")
        elif k == "retainedIntervals":
            set_once(retained_intervals, cur.parse_u32(), "retainedIntervals")
        elif k == "droppedIntervals":
            set_once(dropped_intervals, cur.parse_u64(), "droppedIntervals")
        elif k == "observedPerfObservations":
            set_once(observed_perf_observations, cur.parse_u64(), "observedPerfObservations")
        elif k == "retainedPerfObservations":
            set_once(retained_perf_observations, cur.parse_u32(), "retainedPerfObservations")
        elif k == "droppedPerfObservations":
            set_once(dropped_perf_observations, cur.parse_u64(), "droppedPerfObservations")
        elif k == "observedEvents":
            set_once(observed_events, cur.parse_u64(), "observedEvents")
        elif k == "retainedEvents":
            set_once(retained_events, cur.parse_u32(), "retainedEvents")
        elif k == "droppedEvents":
            set_once(dropped_events, cur.parse_u64(), "droppedEvents")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "coverage")

    return CliCoverage(
        req(observed_frames, "coverage.observedFrames"),
        req(retained_frames, "coverage.retainedFrames"),
        req(dropped_oldest_frames, "coverage.droppedOldestFrames"),
        req(observed_window_secs, "coverage.observedWindowSecs"),
        req(retained_window_secs, "coverage.retainedWindowSecs"),
        req(observed_elements, "coverage.observedElements"),
        req(retained_elements, "coverage.retainedElements"),
        req(observed_semantic_nodes, "coverage.observedSemanticNodes"),
        req(retained_semantic_nodes, "coverage.retainedSemanticNodes"),
        req(dropped_semantic_nodes, "coverage.droppedSemanticNodes"),
        req(observed_semantic_deltas, "coverage.observedSemanticDeltas"),
        req(retained_semantic_deltas, "coverage.retainedSemanticDeltas"),
        req(dropped_semantic_deltas, "coverage.droppedSemanticDeltas"),
        req(observed_intervals, "coverage.observedIntervals"),
        req(retained_intervals, "coverage.retainedIntervals"),
        req(dropped_intervals, "coverage.droppedIntervals"),
        req(observed_perf_observations, "coverage.observedPerfObservations"),
        req(retained_perf_observations, "coverage.retainedPerfObservations"),
        req(dropped_perf_observations, "coverage.droppedPerfObservations"),
        req(observed_events, "coverage.observedEvents"),
        req(retained_events, "coverage.retainedEvents"),
        req(dropped_events, "coverage.droppedEvents"),
    )


def parse_truncation(mut cur: JsonCursor) raises -> CliTruncation:
    var truncated = Optional[Bool]()
    var byte_budget = Optional[Int]()
    var encoded_bytes = Optional[Int]()
    var reasons = Optional[List[String]]()

    var more = cur.seq_open(123, 125, "truncation")
    while more:
        var k = key_or_empty(cur, "truncation")
        if k == "truncated":
            set_once(truncated, cur.parse_bool(), "truncation.truncated")
        elif k == "byteBudget":
            var v = cur.parse_u64()
            if v > UInt64(9223372036854775807):
                raise Error("truncation.byteBudget overflows usize")
            set_once(byte_budget, Int(v), "truncation.byteBudget")
        elif k == "encodedBytes":
            var v = cur.parse_u64()
            if v > UInt64(9223372036854775807):
                raise Error("truncation.encodedBytes overflows usize")
            set_once(encoded_bytes, Int(v), "truncation.encodedBytes")
        elif k == "reasons":
            var list = List[String]()
            var n = 0
            var rm = cur.seq_open(91, 93, "truncation.reasons")
            while rm:
                cur.check_array_index(n, 16, "truncation.reasons")
                var code = cur.parse_string()
                if not _is_valid_truncation_reason(code):
                    raise Error("unknown truncation reason \"" + code + "\"")
                list.append(code^)
                n += 1
                rm = cur.seq_next(93, "truncation.reasons")
            set_once(reasons, list, "truncation.reasons")
        else:
            cur.skip_value()
        more = cur.seq_next(125, "truncation")

    return CliTruncation(
        req(truncated, "truncation.truncated"),
        req(byte_budget, "truncation.byteBudget"),
        req(encoded_bytes, "truncation.encodedBytes"),
        req(reasons, "truncation.reasons"),
    )


def validate_surface_counts(mut cur: JsonCursor) raises:
    if cur.parse_null():
        return
    var names = List[String]()
    for name in [
        "redraws",
        "unpaced",
        "presents",
        "skipped",
        "occluded",
        "timeouts",
        "outdated",
        "configures",
    ]:
        names.append(String(name))
    var seen = List[Bool]()
    for _ in range(len(names)):
        seen.append(False)
    var more = cur.seq_open(123, 125, "surfaceCounts")
    while more:
        var k = key_or_empty(cur, "surfaceCounts")
        var pos = -1
        for i in range(len(names)):
            if names[i] == k:
                pos = i
        if pos >= 0:
            if seen[pos]:
                raise Error("duplicate field \"surfaceCounts." + k + "\"")
            _ = cur.parse_u64()
            seen[pos] = True
        else:
            cur.skip_value()
        more = cur.seq_next(125, "surfaceCounts")
    for i in range(len(names)):
        if not seen[i]:
            raise Error("missing field \"surfaceCounts." + names[i] + "\"")


def validate_observed_event(mut cur: JsonCursor) raises:
    var tag = Optional[String]()
    var arg0 = Optional[Int64]()
    var arg1 = Optional[Int64]()
    var n = 0
    var more = cur.seq_open(91, 93, "observedEvent")
    while more:
        cur.check_array_index(n, 4, "observedEvent")
        if n == 0:
            _ = cur.parse_u32()
        elif n == 1:
            tag = Optional[String](cur.parse_string())
        elif n == 2:
            arg0 = Optional[Int64](cur.parse_i64())
        else:
            arg1 = Optional[Int64](cur.parse_i64())
        n += 1
        more = cur.seq_next(93, "observedEvent")
    if n != 4:
        raise Error("observedEvent must have 4 fields")
    var tag_s = req(tag, "observedEvent.kind")
    var a = req(arg0, "observedEvent.arg0")
    var b = req(arg1, "observedEvent.arg1")
    if (
        tag_s == "ptr_btn"
        or tag_s == "ptr_move"
        or tag_s == "wheel"
        or tag_s == "touch"
        or tag_s == "gesture"
        or tag_s == "focused"
        or tag_s == "occluded"
        or tag_s == "close_req"
    ):
        return
    if tag_s == "resized":
        if a < 0 or a > 0xFFFF_FFFF:
            raise Error("bad resized width")
        if b < 0 or b > 0xFFFF_FFFF:
            raise Error("bad resized height")
        return
    if tag_s == "scale":
        if a < 0 or a > 0xFFFF_FFFF:
            raise Error("bad scale_q")
        return
    raise Error("unknown observedEvent kind \"" + tag_s + "\"")
