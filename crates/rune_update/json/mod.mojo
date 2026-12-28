# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/json/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Internal JSON helpers backed by rune_json (Value tree instead of Node/JsonWriter<dyn>).

Deviations:
- No JsonEncode/JsonDecode traits: typed accessors on `Obj` (`req_u32`, `opt_u64`, ...) and
  `TimingExtra` replace the generic `req::<T>` / `field` helpers (Mojo 1.3 has no dyn writer).
- Errors are `raise Error(...)` with the same messages as upstream.
- Decoding works on the owned `Value` tree from `parse_value`, not on `Node`.
- Objects with duplicate keys are resolved last-wins and sorted by key (BTreeMap order).
"""
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_json.tape import Kind
from rune_json.value import Value
from rune_json.writer import JsonWriter


def dedup_value(val: Value) -> Value:
    """Last-wins dedup of object keys at every depth; object keys end up sorted."""
    if val.kind() == Kind.Array:
        var items = List[Value]()
        for item in val.items:
            items.append(dedup_value(item.copy()))
        return Value.array(items^)
    if val.kind() == Kind.Object:
        var uk = List[String]()
        var uv = List[Value]()
        for i in range(len(val.keys)):
            var child = dedup_value(val.items[i].copy())
            var found = -1
            for j in range(len(uk)):
                if uk[j] == val.keys[i]:
                    found = j
            if found >= 0:
                uv[found] = child^
            else:
                uk.append(val.keys[i])
                uv.append(child^)
        # Insertion sort of (key, value) pairs: BTreeMap iteration order.
        for i in range(1, len(uk)):
            var j = i
            while j > 0 and uk[j] < uk[j - 1]:
                uk.swap_elements(j, j - 1)
                uv.swap_elements(j, j - 1)
                j -= 1
        return Value.object(uk^, uv^)
    return val.copy()


def parse_value(text: String) raises -> Value:
    """Parses JSON text into a deduplicated Value (`from_str::<Value>`)."""
    var tape = parse_with(List[UInt8](text.as_bytes()), ParseOptions())
    return dedup_value(node_to_value(tape, 0))


def to_string_value(val: Value) raises -> String:
    var w = JsonWriter.compact()
    w.value(dedup_value(val))
    return w.finish()


struct Obj(Movable):
    """Object view with last-wins duplicate keys, checked before field validation."""

    var fields: Dict[String, Value]
    var label: String

    def __init__(out self, val: Value, label: String) raises:
        if not val.is_object():
            raise Error("expected JSON object for " + label)
        self.fields = Dict[String, Value]()
        for i in range(len(val.keys)):
            self.fields[val.keys[i]] = val.items[i].copy()
        self.label = label

    def _get(self, key: String) raises -> Value:
        if key not in self.fields:
            raise Error(self.label + ": missing field '" + key + "'")
        return self.fields[key].copy()

    def req_str(self, key: String) raises -> String:
        var s = self._get(key).as_str()
        if not s:
            raise Error(self.label + "." + key + ": expected string")
        return s.value()

    def req_u64(self, key: String) raises -> UInt64:
        return _want_u64(self._get(key), self.label + "." + key)

    def req_u32(self, key: String) raises -> UInt32:
        var v = _want_u64(self._get(key), self.label + "." + key)
        if v > 0xFFFF_FFFF:
            raise Error(self.label + "." + key + ": expected u32 integer")
        return UInt32(v)

    def req_bool(self, key: String) raises -> Bool:
        var b = self._get(key).as_bool()
        if not b:
            raise Error(self.label + "." + key + ": expected boolean")
        return b.value()

    def opt_u64(self, key: String) raises -> Optional[UInt64]:
        if key not in self.fields or self.fields[key].is_null():
            return None
        return Optional[UInt64](_want_u64(self.fields[key].copy(), self.label + "." + key))

    def opt_str(self, key: String) raises -> Optional[String]:
        if key not in self.fields or self.fields[key].is_null():
            return None
        var s = self.fields[key].as_str()
        if not s:
            raise Error(self.label + "." + key + ": expected string")
        return Optional[String](s.value())

    def def_u32(self, key: String, default: UInt32) raises -> UInt32:
        if key not in self.fields:
            return default
        return self.req_u32(key)

    def single_entry(self) raises -> Tuple[String, Value]:
        if len(self.fields) != 1:
            raise Error(
                self.label + ": expected single-entry object, got " + String(len(self.fields)) + " keys"
            )
        for item in self.fields.items():
            return (String(item.key), item.value.copy())
        raise Error(self.label + ": unreachable")


def _want_u64(v: Value, what: String) raises -> UInt64:
    var u = v.as_u64()
    if not u:
        raise Error(what + ": expected u64 integer")
    return u.value()


struct TimingExtra(Copyable, Defaultable):
    """Unified telemetry fields in apply-timing.json; absent values serialize as null."""

    var click_epoch_us: Optional[UInt64]
    var verify_quick_us: Optional[UInt64]
    var full_hashes: Optional[UInt64]
    var full_dll_hashes: Optional[UInt64]
    var tx_mode: Optional[String]
    var helper_age_us: Optional[UInt64]
    var exit_wait_us: Optional[UInt64]
    var identify_staged_us: Optional[UInt64]
    var identify_prior_us: Optional[UInt64]
    var place_us: Optional[UInt64]
    var spawn_us: Optional[UInt64]
    var ready_wait_us: Optional[UInt64]
    var ready_source: Optional[String]
    var apply_done_epoch_us: Optional[UInt64]
    var pre_wait_us: Optional[UInt64]
    var warm_us: Optional[UInt64]
    var lock_us: Optional[UInt64]

    def __init__(out self):
        self.click_epoch_us = None
        self.verify_quick_us = None
        self.full_hashes = None
        self.full_dll_hashes = None
        self.tx_mode = None
        self.helper_age_us = None
        self.exit_wait_us = None
        self.identify_staged_us = None
        self.identify_prior_us = None
        self.place_us = None
        self.spawn_us = None
        self.ready_wait_us = None
        self.ready_source = None
        self.apply_done_epoch_us = None
        self.pre_wait_us = None
        self.warm_us = None
        self.lock_us = None


@fieldwise_init
struct TimingMark(Copyable):
    var name: String
    var wall: UInt64
    var delta: UInt64


def _field_opt_u64(mut w: JsonWriter, key: String, val: Optional[UInt64]) raises:
    if val:
        w.field_u64(key, val.value())
    else:
        w.field_null(key)


def _field_opt_str(mut w: JsonWriter, key: String, val: Optional[String]) raises:
    if val:
        w.field_str(key, val.value())
    else:
        w.field_null(key)


def _sorted_marks(marks: List[TimingMark]) -> List[TimingMark]:
    """Last-wins per name, sorted by name (BTreeMap order)."""
    var out = List[TimingMark]()
    for m in marks:
        var found = -1
        for j in range(len(out)):
            if out[j].name == m.name:
                found = j
        if found >= 0:
            out[found] = m.copy()
        else:
            out.append(m.copy())
    for i in range(1, len(out)):
        var j = i
        while j > 0 and out[j].name < out[j - 1].name:
            out.swap_elements(j, j - 1)
            j -= 1
    return out^


def encode_timing_json_pretty(
    pid: UInt32,
    wait_pid: UInt32,
    version: String,
    relaunch: Bool,
    ok: Bool,
    error: Optional[String],
    swapped_via: Optional[String],
    launched_via: Optional[String],
    entered_realtime_us: UInt64,
    marks: List[TimingMark],
    extra: Optional[TimingExtra],
) raises -> String:
    """Serializes `--apply-update` supervisor timing (`apply-timing.json`).

    Pass `extra=None` for the legacy schema (no unified keys); a default `TimingExtra()` emits
    the unified keys as explicit nulls. Windows-only keys appear only when set.
    """
    var w = JsonWriter.pretty_printer()
    w.begin_object()
    w.field_u64("pid", UInt64(pid))
    w.field_u64("wait_pid", UInt64(wait_pid))
    w.field_str("version", version)
    w.field_bool("relaunch", relaunch)
    w.field_bool("ok", ok)
    _field_opt_str(w, "error", error)
    _field_opt_str(w, "swapped_via", swapped_via)
    _field_opt_str(w, "launched_via", launched_via)
    w.field_u64("entered_realtime_us", entered_realtime_us)
    if extra:
        var e = extra.value().copy()
        _field_opt_u64(w, "click_epoch_us", e.click_epoch_us)
        _field_opt_u64(w, "verify_quick_us", e.verify_quick_us)
        _field_opt_u64(w, "full_hashes", e.full_hashes)
        _field_opt_u64(w, "full_dll_hashes", e.full_dll_hashes)
        _field_opt_str(w, "tx_mode", e.tx_mode)
        _field_opt_u64(w, "helper_age_us", e.helper_age_us)
        _field_opt_u64(w, "exit_wait_us", e.exit_wait_us)
        _field_opt_u64(w, "identify_staged_us", e.identify_staged_us)
        _field_opt_u64(w, "identify_prior_us", e.identify_prior_us)
        _field_opt_u64(w, "place_us", e.place_us)
        _field_opt_u64(w, "spawn_us", e.spawn_us)
        _field_opt_u64(w, "ready_wait_us", e.ready_wait_us)
        _field_opt_str(w, "ready_source", e.ready_source)
        _field_opt_u64(w, "apply_done_epoch_us", e.apply_done_epoch_us)
        if e.pre_wait_us:
            w.field_u64("pre_wait_us", e.pre_wait_us.value())
        if e.warm_us:
            w.field_u64("warm_us", e.warm_us.value())
        if e.lock_us:
            w.field_u64("lock_us", e.lock_us.value())
    var sorted = _sorted_marks(marks)
    w.key("marks_realtime_us")
    w.begin_object()
    for m in sorted:
        w.field_u64(m.name, m.wall)
    w.end_object()
    w.key("marks_delta_us")
    w.begin_object()
    for m in sorted:
        w.field_u64(m.name, m.delta)
    w.end_object()
    w.end_object()
    return w.finish()
