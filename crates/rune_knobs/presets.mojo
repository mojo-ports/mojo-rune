# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/presets.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Presets: where a preset's values come from, and applying, saving, deleting and copying them.

Ported as free functions over `Knobs` (Mojo has no split `impl` blocks). `preset_src` becomes
a `(kind, index)` pair: kind 0 is a declared preset, 1 a saved one, 2 the defaults, and -1 no
preset. Every function here runs with the `panel` feature on (the Rust default)."""

from rune_knobs.knob import Knob
from rune_knobs.lib import DEFAULT, Group, Knobs, SavedPreset

comptime SRC_NONE: Int = -1
comptime SRC_DECLARED: Int = 0
comptime SRC_SAVED: Int = 1
comptime SRC_DEFAULT: Int = 2


def _declared(g: Group, name: String) -> Int:
    for i in range(len(g.presets)):
        if g.presets[i].name == name:
            return i
    return -1


def _saved(k: Knobs, g: Group, name: String) -> Int:
    if g.name not in k.saved:
        return -1
    var list = k.saved.get(g.name, List[SavedPreset]())
    for i in range(len(list)):
        if list[i].name == name:
            return i
    return -1


def _src_kind(k: Knobs, g: Group, name: String) -> Int:
    """Where preset `name` takes its values from: a declared preset, a saved one, the defaults,
    or `SRC_NONE`. Declared presets win over saved ones, as `preset_src` does."""
    if _declared(g, name) >= 0:
        return SRC_DECLARED
    if _saved(k, g, name) >= 0:
        return SRC_SAVED
    if name == DEFAULT:
        return SRC_DEFAULT
    return SRC_NONE


def _src_value(k: Knobs, g: Group, name: String, d: Knob) -> Float32:
    """`d`'s value in preset `name`: for a declared preset the last pair naming it (as `extend`
    leaves the map), or its default where the preset leaves it out."""
    var kind = _src_kind(k, g, name)
    if kind == SRC_DECLARED:
        var found = d.default
        var pi = _declared(g, name)
        for p in range(len(g.presets[pi].values)):
            if g.presets[pi].values[p].name == d.name:
                found = g.presets[pi].values[p].value
        return found
    if kind == SRC_SAVED:
        var list = k.saved.get(g.name, List[SavedPreset]())
        var si = _saved(k, g, name)
        if d.name in list[si].values:
            return list[si].values.get(d.name, d.default)
        return d.default
    return d.default


def preset(k: Knobs, g: Group, name: String) -> Optional[Dict[String, Float32]]:
    """A preset's values for every knob in `g`, defaults filled in; "Default" is the defaults.
    None when there is no such preset."""
    var out = Dict[String, Float32]()
    for d in g.knobs:
        out[d.name] = d.default
    var kind = _src_kind(k, g, name)
    if kind == SRC_DECLARED:
        var pi = _declared(g, name)
        for p in range(len(g.presets[pi].values)):
            out[g.presets[pi].values[p].name] = g.presets[pi].values[p].value
    elif kind == SRC_SAVED:
        var list = k.saved.get(g.name, List[SavedPreset]())
        var si = _saved(k, g, name)
        for kv in list[si].values.items():
            for d in g.knobs:
                if d.name == kv.key:
                    out[kv.key] = kv.value
    elif kind != SRC_DEFAULT:
        return None
    return Optional[Dict[String, Float32]](out^)


def apply(mut k: Knobs, g: Group, name: String):
    """Sets every knob in `g` to preset `name`, undoably; knobs at their default are removed."""
    var kind = _src_kind(k, g, name)
    if kind == SRC_NONE:
        return
    var vals = List[Float32]()
    for d in g.knobs:
        vals.append(_src_value(k, g, name, d))
    k.checkpoint()
    for i in range(len(g.knobs)):
        var d = g.knobs[i].copy()
        if vals[i] == d.default:
            _drop(k, d.name)
        else:
            k.set(d, vals[i])
    if name == DEFAULT:
        _drop_active(k, g.name)
    else:
        k.active[g.name] = name


def reset(mut k: Knobs, g: Group):
    """Back to the active preset, or, already there, to the defaults."""
    if g.name in k.active:
        var name = k.active.get(g.name, DEFAULT)
        if drifted(k, g, name):
            apply(k, g, name)
            return
    k.checkpoint()
    for d in g.knobs:
        _drop(k, d.name)
    _drop_active(k, g.name)


def active(k: Knobs, g: Group) -> String:
    """The preset `g` last applied ("Default" if none)."""
    return k.active.get(g.name, DEFAULT)


def drifted(k: Knobs, g: Group, name: String) -> Bool:
    """The values have moved off preset `name`."""
    if _src_kind(k, g, name) == SRC_NONE:
        return False
    for d in g.knobs:
        if abs(k.get(d) - d.clamp(_src_value(k, g, name, d))) > 1e-4:
            return True
    return False


def save(mut k: Knobs, g: Group) -> String:
    """Saves `g`'s values as a new preset ("Saved n", the first unused n) and makes it active."""
    var vals = Dict[String, Float32]()
    for d in g.knobs:
        vals[d.name] = k.get(d)
    if g.name not in k.saved:
        k.saved[g.name] = List[SavedPreset]()
    var list = k.saved.get(g.name, List[SavedPreset]())
    var n = 1
    var name = "Saved " + String(n)
    while _has_name(list, name):
        n += 1
        name = "Saved " + String(n)
    list.append(SavedPreset(name, vals^))
    k.saved[g.name] = list^
    k.active[g.name] = name
    return name


def delete(mut k: Knobs, g: Group, name: String):
    """Removes saved preset `name` from `g`, and clears it as active if it was."""
    if g.name in k.saved:
        var list = k.saved.get(g.name, List[SavedPreset]())
        var kept = List[SavedPreset]()
        for i in range(len(list)):
            if list[i].name != name:
                kept.append(list[i].copy())
        k.saved[g.name] = kept^
    if g.name in k.active and k.active.get(g.name, DEFAULT) == name:
        _drop_active(k, g.name)


def code(k: Knobs, g: Group) -> String:
    """`name = value` lines for `g`'s knobs; a choice adds its label."""
    var out = String()
    for i in range(len(g.knobs)):
        if i > 0:
            out += "\n"
        var d = g.knobs[i].copy()
        var v = k.get(d)
        var trimmed = _trim_three(v)
        out += d.name + " = " + trimmed
        if len(d.labels) > 0:
            out += " (" + d.labels[d.choice_index(v)] + ")"
    return out


def _has_name(list: List[SavedPreset], name: String) -> Bool:
    for i in range(len(list)):
        if list[i].name == name:
            return True
    return False


def _drop(mut k: Knobs, name: String):
    if name in k.values:
        _ = k.values.pop(name, 0.0)


def _drop_active(mut k: Knobs, group: String):
    if group in k.active:
        _ = k.active.pop(group, "")


def _trim_three(v: Float32) -> String:
    """`{v:.3}` with trailing zeros and a trailing dot removed; "-0" becomes "0"."""
    var scaled = Int(round(Float64(v) * 1000.0))
    var neg = scaled < 0
    if neg:
        scaled = -scaled
    var whole = scaled // 1000
    var frac = scaled % 1000
    var frac_s = String(frac)
    while frac_s.byte_length() < 3:
        var padded = "0" + frac_s
        frac_s = padded^
    while frac_s.byte_length() > 0 and frac_s.endswith("0"):
        var cut = String(frac_s[byte=0:frac_s.byte_length() - 1])
        frac_s = cut^
    var s = String(whole)
    if frac_s.byte_length() > 0:
        s += "." + frac_s
    if neg and s != "0":
        var signed = "-" + s
        s = signed^
    return s
