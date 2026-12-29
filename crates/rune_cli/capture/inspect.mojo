# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/mod.rs (format_inspect_summary, run_inspect)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rune capture inspect`: offline human-readable and JSON summaries of a `.runecap` file.

Lives in its own module because `capture/analyze.mojo` imports `capture/mod.mojo` (for the idle-gap
constant), so `find_first_bad_frame` cannot be called from `mod.mojo` without an import cycle.

Deviations from Rust:
- Rust `{}` on an `f32`/`f64` is shortest round-trip text with no fractional part for integral values;
  `_num` reproduces that for the viewport and scale fields, other floats use Mojo's `String(Float64)`.
- `json!` objects are built as `rune_json` key/value lists and normalized with `sorted_object`.
- `run` (the `rune capture` dispatcher) is not in this module: its `Save` arm needs `send_inspect_rpc`
  (part 144.10).
"""

from std.math import floor

from rune_json.value import Value

from rune_cli.args.mod import CaptureInspectArgs
from rune_cli.capture.analyze import find_first_bad_frame
from rune_cli.capture.mod import DecodedRunecap, escape_terminal_str, read_file
from rune_cli.json import sorted_object, to_compact_lossy, write_pretty_stdout
from rune_cli.lib import CliError


def _bool_text(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def _num(x: Float64) -> String:
    """Rust `{}` for a float: integral values print without a fractional part."""
    if x == floor(x) and abs(x) < 1e15:
        return String(Int(x))
    return String(x)


def _opt_value(v: Optional[Value]) -> Value:
    """Rust `Option<Value>` in `json!`: `None` serializes as `null`."""
    if v:
        return v.value().copy()
    return Value.null()


def format_inspect_summary(decoded: DecodedRunecap) -> String:
    """Offline summary for `rune capture inspect`; control characters in untrusted strings are escaped."""
    var p = decoded.payload.copy()
    var id = p.identity.copy()
    var cov = p.coverage.copy()
    var trunc = p.truncation.copy()
    var out = String()

    out += (
        "Observed Diagnostic Capture (.runecap v" + String(decoded.header.version) + ", "
        + String(decoded.total_bytes) + " bytes)\n"
    )
    out += (
        "  kind: " + escape_terminal_str(p.capture_kind) + " | exact_replay_supported: "
        + _bool_text(p.exact_replay_supported) + "\n"
    )
    var build_id = String("none")
    if id.build_id:
        build_id = id.build_id.value()
    out += (
        "  build: rune " + escape_terminal_str(id.rune_version) + " ("
        + escape_terminal_str(id.target_os) + "/" + escape_terminal_str(id.target_arch)
        + ") build_id=" + escape_terminal_str(build_id) + "\n"
    )
    out += (
        "  viewport: " + _num(Float64(id.viewport_pt[0])) + "x" + _num(Float64(id.viewport_pt[1]))
        + " pt @ " + _num(Float64(id.device_scale)) + "x | frame " + String(id.presented_frame)
        + " | semantic revision " + String(id.commit_revision) + "\n"
    )
    out += (
        "  privacy: " + escape_terminal_str(p.privacy.mode) + " (strict_header="
        + _bool_text(decoded.header.is_privacy_strict()) + ")\n"
    )
    var reasons = List[Value]()
    for i in range(len(trunc.reasons)):
        reasons.append(Value.string(trunc.reasons[i]))
    out += (
        "  truncated: " + _bool_text(decoded.header.is_truncated()) + " (budget="
        + String(trunc.byte_budget) + " bytes, reasons="
        + escape_terminal_str(to_compact_lossy(Value.array(reasons^))) + ")\n"
    )
    out += (
        "  coverage: frames=" + String(cov.retained_frames) + "/" + String(cov.observed_frames)
        + " (dropped_oldest=" + String(cov.dropped_oldest_frames) + "), intervals="
        + String(cov.retained_intervals) + "/" + String(cov.observed_intervals)
        + ", semantic_nodes=" + String(cov.retained_semantic_nodes) + "/"
        + String(cov.observed_semantic_nodes) + ", deltas=" + String(cov.retained_semantic_deltas)
        + "/" + String(cov.observed_semantic_deltas) + "\n"
    )
    var bad = find_first_bad_frame(p)
    if bad:
        out += "  first_bad_frame: " + escape_terminal_str(to_compact_lossy(bad.value())) + "\n"
    else:
        out += "  first_bad_frame: none detected\n"
    if len(p.unsupported_features) > 0:
        var uf = List[Value]()
        for i in range(len(p.unsupported_features)):
            uf.append(p.unsupported_features[i].to_json())
        out += (
            "  unsupported_features: " + escape_terminal_str(to_compact_lossy(Value.array(uf^)))
            + "\n"
        )
    return out


def _read_capture(path: String) raises CliError -> DecodedRunecap:
    try:
        return read_file(path)
    except e:
        raise CliError.new(String(e))


def run_inspect(opts: CaptureInspectArgs) raises CliError:
    """Reads and validates the file, then prints the JSON summary or the text summary."""
    var decoded = _read_capture(opts.path)
    if opts.json:
        var uf = List[Value]()
        for i in range(len(decoded.payload.unsupported_features)):
            uf.append(decoded.payload.unsupported_features[i].to_json())
        var keys = List[String]()
        var items = List[Value]()
        keys.append("version")
        items.append(Value.int(Int64(decoded.header.version)))
        keys.append("bytes")
        items.append(Value.int(Int64(decoded.total_bytes)))
        keys.append("privacyStrict")
        items.append(Value.boolean(decoded.header.is_privacy_strict()))
        keys.append("truncated")
        items.append(Value.boolean(decoded.header.is_truncated()))
        keys.append("identity")
        items.append(decoded.payload.identity.to_json())
        keys.append("privacy")
        items.append(decoded.payload.privacy.to_json())
        keys.append("coverage")
        items.append(decoded.payload.coverage.to_json())
        keys.append("truncation")
        items.append(decoded.payload.truncation.to_json())
        keys.append("unsupportedFeatures")
        items.append(Value.array(uf^))
        keys.append("firstBadFrame")
        items.append(_opt_value(find_first_bad_frame(decoded.payload)))
        var report = sorted_object(keys^, items^)
        try:
            write_pretty_stdout(report, "failed to serialize summary")
        except e:
            raise CliError.new(String(e))
    else:
        print(format_inspect_summary(decoded), end="")
