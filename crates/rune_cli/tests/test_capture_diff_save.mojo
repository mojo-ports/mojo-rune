# Ported checks for crates/rune_cli/capture/diff.mojo and save.mojo (capture/mod.rs run_diff, run_save).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_json.value import Value

from rune_cli.capture.analyze import first_semantic_diff
from rune_cli.capture.diff import diff_report_json, diff_text
from rune_cli.capture.mod import resolve_save_path
from rune_cli.capture.save import (
    handle_save_response,
    save_error_message,
    save_request,
    save_success_line,
)
from rune_cli.capture.types import SemanticDiff
from rune_cli.json import sorted_object
from rune_cli.lib import CliError


def _node(id: UInt64, name: String) -> Value:
    var keys = List[String]()
    var items = List[Value]()
    keys.append("id")
    items.append(Value.uint(id))
    keys.append("name")
    items.append(Value.string(name))
    return sorted_object(keys^, items^)


def _snapshot(rev: UInt64, var nodes: List[Value]) -> Value:
    var keys = List[String]()
    var items = List[Value]()
    keys.append("revision")
    items.append(Value.uint(rev))
    keys.append("nodes")
    items.append(Value.array(nodes^))
    return sorted_object(keys^, items^)


def _removed_diff() -> SemanticDiff:
    return SemanticDiff(
        UInt64(3),
        UInt64(4),
        String("removed"),
        UInt64(7),
        Optional[String](String("button")),
        List[String](),
        String("capture node #7 present in expected snapshot is missing"),
    )


def test_identical_snapshots_have_no_divergence() raises:
    var a = List[Value]()
    a.append(_node(1, "root"))
    var b = List[Value]()
    b.append(_node(1, "root"))
    var diff = first_semantic_diff(_snapshot(2, a^), _snapshot(2, b^))
    assert_false(Bool(diff))


def test_removed_node_is_first_divergence() raises:
    var a = List[Value]()
    a.append(_node(1, "root"))
    a.append(_node(7, "button"))
    var b = List[Value]()
    b.append(_node(1, "root"))
    var diff = first_semantic_diff(_snapshot(3, a^), _snapshot(4, b^))
    assert_true(Bool(diff))
    var d = diff.value().copy()
    assert_equal(d.kind, "removed")
    assert_equal(d.capture_id, UInt64(7))
    assert_equal(d.expected_revision, UInt64(3))
    assert_equal(d.actual_revision, UInt64(4))
    assert_equal(d.detail, "capture node #7 present in expected snapshot is missing")


def test_diff_text_lines() raises:
    assert_equal(diff_text(None), "MATCHED: allowlisted semantic trees are identical.\n")
    assert_equal(
        diff_text(Optional[SemanticDiff](_removed_diff())),
        "DIVERGED (expected rev 3, actual rev 4): capture node #7 present in expected snapshot is missing\n",
    )


def test_diff_report_json_matched() raises:
    var report = diff_report_json(True, None, None, None)
    assert_true(report.get("matched").value().as_bool().value())
    assert_true(report.get("divergence").value().is_null())
    assert_true(report.get("baseFirstBadFrame").value().is_null())
    assert_true(report.get("otherFirstBadFrame").value().is_null())


def test_diff_report_json_divergence() raises:
    var report = diff_report_json(False, Optional[SemanticDiff](_removed_diff()), None, None)
    assert_false(report.get("matched").value().as_bool().value())
    var div = report.get("divergence").value().copy()
    assert_equal(div.get("kind").value().as_str().value(), "removed")
    assert_equal(div.get("captureId").value().as_u64().value(), UInt64(7))
    assert_equal(div.get("staticName").value().as_str().value(), "button")
    assert_equal(div.get("changedFields").value().len(), 0)


def test_save_request_shape() raises:
    var req = save_request(
        String("/tmp/a.runecap"),
        None,
        Optional[Int](4096),
        Optional[String](String("b1")),
    )
    assert_equal(req.get("jsonrpc").value().as_str().value(), "2.0")
    assert_equal(req.get("id").value().as_i64().value(), Int64(1))
    assert_equal(req.get("method").value().as_str().value(), "capture.save")
    var params = req.get("params").value().copy()
    assert_equal(params.get("path").value().as_str().value(), "/tmp/a.runecap")
    assert_equal(params.get("maxBytes").value().as_i64().value(), Int64(4096))
    assert_equal(params.get("buildId").value().as_str().value(), "b1")
    assert_false(Bool(params.get("window")))


def test_resolve_save_path_rejects_other_extensions() raises:
    var rejected = False
    try:
        _ = resolve_save_path(String("/tmp/a.txt"))
    except e:
        rejected = True
    assert_true(rejected)


def test_save_error_message_format() raises:
    var err = Value.object(
        [String("code"), String("message")],
        [Value.int(Int64(-32000)), Value.string(String("boom"))],
    )
    var resp = Value.object([String("error")], [err^])
    var msg = save_error_message(resp)
    assert_true(Bool(msg))
    assert_equal(msg.value(), "capture.save failed (-32000): boom")


def test_save_success_line_and_error_raise() raises:
    var result = Value.object(
        [String("bytes"), String("frames"), String("path"), String("retainedFrames"), String("truncated")],
        [
            Value.uint(UInt64(100)),
            Value.uint(UInt64(3)),
            Value.string(String("/tmp/a.runecap")),
            Value.uint(UInt64(3)),
            Value.boolean(False),
        ],
    )
    assert_equal(
        save_success_line(result),
        "Saved .runecap to /tmp/a.runecap (100 bytes, truncated=false, frames=3)",
    )
    var resp = Value.object([String("result")], [result^])
    handle_save_response(resp, False)

    var err = Value.object(
        [String("code"), String("message")],
        [Value.int(Int64(-1)), Value.string(String("nope"))],
    )
    var failed = Value.object([String("error")], [err^])
    var raised = False
    try:
        handle_save_response(failed, False)
    except e:
        raised = True
        assert_equal(String(e), "capture.save failed (-1): nope")
    assert_true(raised)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
