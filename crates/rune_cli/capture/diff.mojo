# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/mod.rs (run_diff)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rune capture diff`: compares two `.runecap` files by their first semantic difference.

Pure report builders (`diff_report_json`, `diff_text`) are separate from the file-reading `run_diff`,
so the output shape can be tested without a `.runecap` fixture. Exit code 4 on divergence is raised as
`CliError.with_code("", 4)`, as in the Rust version.
"""

from rune_json.value import Value

from rune_cli.args.mod import CaptureDiffArgs
from rune_cli.capture.analyze import find_first_bad_frame, first_semantic_diff_typed
from rune_cli.capture.mod import DecodedRunecap, escape_terminal_str, read_file
from rune_cli.capture.types import SemanticDiff
from rune_cli.json import sorted_object, write_pretty_stdout
from rune_cli.lib import CliError


def _opt_value(v: Optional[Value]) -> Value:
    """Rust `Option<Value>` in `json!`: `None` serializes as `null`."""
    if v:
        return v.value().copy()
    return Value.null()


def diff_report_json(
    matched: Bool,
    diff: Optional[SemanticDiff],
    base_first_bad: Optional[Value],
    other_first_bad: Optional[Value],
) -> Value:
    """`rune capture diff --json` payload: `matched`, `divergence`, and the first bad frame of each side."""
    var keys = List[String]()
    var items = List[Value]()
    keys.append("matched")
    items.append(Value.boolean(matched))
    keys.append("divergence")
    if diff:
        items.append(diff.value().to_json())
    else:
        items.append(Value.null())
    keys.append("baseFirstBadFrame")
    items.append(_opt_value(base_first_bad))
    keys.append("otherFirstBadFrame")
    items.append(_opt_value(other_first_bad))
    return sorted_object(keys^, items^)


def diff_text(diff: Optional[SemanticDiff]) -> String:
    """Human-readable result line (with trailing newline); the detail is terminal-escaped."""
    if diff:
        var d = diff.value().copy()
        return (
            "DIVERGED (expected rev "
            + String(d.expected_revision)
            + ", actual rev "
            + String(d.actual_revision)
            + "): "
            + escape_terminal_str(d.detail)
            + "\n"
        )
    return "MATCHED: allowlisted semantic trees are identical.\n"


def first_diff_of(base: DecodedRunecap, other: DecodedRunecap) -> Optional[SemanticDiff]:
    """First semantic difference between two decoded captures (`base` is the expected side)."""
    return first_semantic_diff_typed(base.payload.semantic, other.payload.semantic)


def _read(path: String) raises CliError -> DecodedRunecap:
    try:
        return read_file(path)
    except e:
        raise CliError.new(String(e))


def run_diff(opts: CaptureDiffArgs) raises CliError:
    """Reads both files, prints the JSON or text report, and fails with exit code 4 on divergence."""
    var base = _read(opts.base)
    var other = _read(opts.other)
    var diff = first_diff_of(base, other)
    if opts.json:
        var report = diff_report_json(
            not diff,
            diff.copy(),
            find_first_bad_frame(base.payload),
            find_first_bad_frame(other.payload),
        )
        try:
            write_pretty_stdout(report, "failed to serialize diff")
        except e:
            raise CliError.new(String(e))
    else:
        print(diff_text(diff), end="")
    if diff:
        raise CliError.with_code("", 4)
