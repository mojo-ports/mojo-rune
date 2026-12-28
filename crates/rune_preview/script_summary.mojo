# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/script_summary.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded summarization of Rune `--script` JSON documents into declared ActionStep metadata.

Upstream `parse_action_script_json(raw) -> Result<Vec<ActionStep>, String>` is
`parse_action_script_json` here; errors are raised as `Error(String)` with the upstream text.

Deviations: Rust `{:.0}` and `{}` float formatting are reproduced for values that fit in Int
(round-half-to-even for `{:.0}`); larger magnitudes fall back to Mojo's float String form.
A upstream `Node<'a>` is a (tape, index) pair; accessors take the tape first.
"""

from std.collections import Optional
from rune_json.cursor import (
    node_array_items,
    node_as_f64,
    node_as_str,
    node_get,
    node_is_array,
    node_is_null,
    node_is_object,
)
from rune_json.parser import ParseOptions, parse_with
from rune_json.tape import Tape, bytes_slice_to_string
from rune_preview.manifest import (
    MAX_ACTIONS,
    MAX_MANIFEST_BYTES,
    MAX_TEXT_FIELD_BYTES,
    ActionStep,
)


def parse_action_script_json(raw: String) raises -> List[ActionStep]:
    """Parses a `--script` JSON document (`[...]` or `{"events": [...]}`) into ActionSteps."""
    var n = raw.byte_length()
    if n > MAX_MANIFEST_BYTES:
        raise Error(
            "script JSON size " + String(n) + " exceeds maximum " + String(MAX_MANIFEST_BYTES)
        )
    var bytes = List[UInt8](capacity=n)
    for b in raw.as_bytes():
        bytes.append(b)
    var tape: Tape
    try:
        tape = parse_with(bytes, ParseOptions())
    except e:
        raise Error("invalid action script JSON: " + String(e))
    var root = 0
    var items = _event_items(tape, root)
    if len(items) > MAX_ACTIONS:
        raise Error(
            "script contains "
            + String(len(items))
            + " events, exceeding maximum "
            + String(MAX_ACTIONS)
        )

    var steps = List[ActionStep]()
    for index in range(len(items)):
        var obj = items[index]
        if not node_is_object(tape, obj):
            raise Error("script event [" + String(index) + "] must be a JSON object")
        var t_secs: Float64 = 0.0
        var tv = node_get(tape, obj, "t")
        if tv:
            if not node_is_null(tape, tv.value()):
                var f = node_as_f64(tape, tv.value())
                if not f:
                    raise Error(
                        "script event [" + String(index) + '] "t" must be a number'
                    )
                t_secs = f.value()
        if not (_is_finite(t_secs) and t_secs >= 0.0 and t_secs <= 86400.0):
            raise Error(
                "script event ["
                + String(index)
                + '] "t" must be in 0..=86400 seconds; got '
                + _rust_display(t_secs)
            )
        var target = _first_str(tape, obj, _target_keys())
        var target_s = Optional[String]()
        if target:
            target_s = Optional[String](_bound(target.value()))
        var detail = _summarize_action_detail(tape, obj)
        var detail_s = Optional[String]()
        if detail:
            detail_s = Optional[String](_bound(detail.value()))
        steps.append(
            ActionStep(
                index=index,
                t_secs=t_secs,
                kind=_bound(_infer_action_kind(tape, obj)),
                target=target_s,
                detail=detail_s,
            )
        )
    return steps^


def _event_items(tape: Tape, root: Int) raises -> List[Int]:
    """Element indices of a top-level array, or of the "events" array of an object."""
    if node_is_array(tape, root):
        return node_array_items(tape, root)
    if node_is_object(tape, root):
        var ev = node_get(tape, root, "events")
        if ev:
            if node_is_array(tape, ev.value()):
                return node_array_items(tape, ev.value())
        raise Error('script JSON object must contain an "events" array')
    raise Error('script JSON must be an array of events or {"events": [...]}')


def _target_keys() -> List[String]:
    var keys = List[String]()
    keys.append("target")
    keys.append("key")
    keys.append("focus_key")
    keys.append("path")
    keys.append("selector")
    keys.append("window")
    return keys^


def _known_kinds() -> List[String]:
    var keys = List[String]()
    for k in [
        "mark", "click", "press", "release", "move", "drag", "scroll", "wheel", "text", "paste",
        "resize", "prefer", "wait", "trigger", "focus_key", "shortcut", "physical", "modifier",
        "hold", "menu", "power", "open_url",
    ]:
        keys.append(String(k))
    return keys^


def _first_str(tape: Tape, obj: Int, keys: List[String]) -> Optional[String]:
    for k in keys:
        var v = node_get(tape, obj, k)
        if v:
            var s = node_as_str(tape, v.value())
            if s:
                return s
    return None


def _infer_action_kind(tape: Tape, obj: Int) -> String:
    """Kind from "type" / "kind" / "action" / "event", then from known keys, else "tap"."""
    var type_keys = List[String]()
    type_keys.append("type")
    type_keys.append("kind")
    type_keys.append("action")
    type_keys.append("event")
    for k in type_keys:
        var v = node_get(tape, obj, k)
        if v:
            var s = node_as_str(tape, v.value())
            if s:
                var trimmed = s.value().strip()
                if trimmed.byte_length() > 0:
                    return String(trimmed)
    for k in _known_kinds():
        if node_get(tape, obj, k):
            return k
    if node_get(tape, obj, "focus"):
        return "focus"
    if node_get(tape, obj, "key") or (node_get(tape, obj, "x") and node_get(tape, obj, "y")):
        return "tap"
    if node_get(tape, obj, "window"):
        return "window"
    return "tap"


def _finite_f64(tape: Tape, obj: Int, key: String) -> Optional[Float64]:
    var v = node_get(tape, obj, key)
    if v:
        var f = node_as_f64(tape, v.value())
        if f:
            if _is_finite(f.value()):
                return f
    return None


def _str_detail(tape: Tape, obj: Int, key: String) -> Optional[String]:
    var v = node_get(tape, obj, key)
    if v:
        return node_as_str(tape, v.value())
    return None


def _summarize_action_detail(tape: Tape, obj: Int) -> Optional[String]:
    var mark = _str_detail(tape, obj, "mark")
    if mark:
        return "mark: " + mark.value()
    var name = _str_detail(tape, obj, "name")
    if name:
        return "key: " + name.value()
    # Upstream: `obj.get("shortcut").or_else(|| obj.get("chord")).and_then(as_str)` (no fallback
    # to "chord" when "shortcut" is present but not a string).
    var sc = node_get(tape, obj, "shortcut")
    if not sc:
        sc = node_get(tape, obj, "chord")
    if sc:
        var chord = node_as_str(tape, sc.value())
        if chord:
            return "shortcut: " + chord.value()
    var text = _str_detail(tape, obj, "text")
    if text:
        return "text: " + rust_debug_str(text.value())
    var x = _finite_f64(tape, obj, "x")
    var y = _finite_f64(tape, obj, "y")
    if x and y:
        return "(" + _round0(x.value()) + ", " + _round0(y.value()) + ")"
    var dx = _finite_f64(tape, obj, "dx")
    var dy = _finite_f64(tape, obj, "dy")
    if dx and dy:
        return "delta (" + _round0(dx.value()) + ", " + _round0(dy.value()) + ")"
    var w = _finite_f64(tape, obj, "w")
    var h = _finite_f64(tape, obj, "h")
    if w and h:
        return _round0(w.value()) + "x" + _round0(h.value())
    return _str_detail(tape, obj, "detail")


def _is_finite(x: Float64) -> Bool:
    return x - x == 0.0


def _round0(x: Float64) -> String:
    """Rust `format!("{:.0}", x)`: round half to even; a negative value keeps its sign."""
    var neg = x < 0.0 or (x == 0.0 and (1.0 / x) < 0.0)
    var a = x if x >= 0.0 else -x
    var fl = Float64(Int(a))
    var frac = a - fl
    var r = fl
    if frac > 0.5 or (frac == 0.5 and fl - 2.0 * Float64(Int(fl / 2.0)) == 1.0):
        r = fl + 1.0
    var s = String(Int(r))
    if neg:
        return "-" + s
    return s


def _rust_display(x: Float64) -> String:
    """Rust `format!("{}", x)` for finite values that are integral and fit in Int."""
    if x == Float64(Int(x)) and x > -9.0e15 and x < 9.0e15:
        if x == 0.0 and (1.0 / x) < 0.0:
            return "-0"
        return String(Int(x))
    return String(x)


def rust_debug_str(s: String) -> String:
    """Rust `{:?}` for a str: quotes, backslashes, and ASCII control bytes escaped."""
    var out = List[UInt8]()
    out.append(0x22)
    var hex = "0123456789abcdef".as_bytes()
    for b in s.as_bytes():
        if b == 0:
            out.append(0x5C)
            out.append(0x30)
        elif b == 0x09:
            out.append(0x5C)
            out.append(0x74)
        elif b == 0x0A:
            out.append(0x5C)
            out.append(0x6E)
        elif b == 0x0D:
            out.append(0x5C)
            out.append(0x72)
        elif b == 0x22:
            out.append(0x5C)
            out.append(0x22)
        elif b == 0x5C:
            out.append(0x5C)
            out.append(0x5C)
        elif b < 0x20 or b == 0x7F:
            out.append(0x5C)
            out.append(0x75)
            out.append(0x7B)
            if b >= 0x10:
                out.append(hex[Int(b) >> 4])
            out.append(hex[Int(b) & 0xF])
            out.append(0x7D)
        else:
            out.append(b)
    out.append(0x22)
    return bytes_slice_to_string(out, 0, len(out))


def _bound(raw: String) -> String:
    """`raw` without NUL bytes, cut to at most MAX_TEXT_FIELD_BYTES on a char boundary."""
    var src = List[UInt8](capacity=raw.byte_length())
    for b in raw.as_bytes():
        if b != 0:
            src.append(b)
    if len(src) <= MAX_TEXT_FIELD_BYTES:
        return bytes_slice_to_string(src, 0, len(src))
    var end = MAX_TEXT_FIELD_BYTES
    while end > 0 and (src[end] & 0xC0) == 0x80:
        end -= 1
    return bytes_slice_to_string(src, 0, end)
