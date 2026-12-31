# Golden driver: prints preset results from the Mojo port of presets.rs in the same format as
# rust/main.rs (which includes upstream presets.rs). Mirrors it line for line.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/presets.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_knobs.knob import Knob
from rune_knobs.lib import DEFAULT, DEFAULT_LABEL, Group, Knobs, NamedValue, Preset
from rune_knobs.presets import active, apply, code, delete, drifted, reset, save


def _b(v: Bool) -> String:
    return "true" if v else "false"


def _dump(label: String, k: Knobs, g: Group):
    print(label)
    print(code(k, g))
    print("active=" + active(k, g))


def main():
    var a = Knob.new("A", 0.0, 10.0, 5.0)
    var b = Knob.new("B", -1.0, 1.0, 0.0)
    b.step = 0.5
    var c = Knob.choice("C", ["x", "y", "z"], 0)
    var knobs = List[Knob]()
    knobs.append(a.copy())
    knobs.append(b.copy())
    knobs.append(c.copy())
    var wide = List[NamedValue]()
    wide.append(NamedValue("A", 9.0))
    var presets = List[Preset]()
    presets.append(Preset("Wide", wide^))
    var g = Group("G", "g", knobs^, presets^, DEFAULT_LABEL, "")

    var k = Knobs.default()
    _dump("start", k, g)
    apply(k, g, "Wide")
    _dump("apply Wide", k, g)
    print("drifted Wide=" + _b(drifted(k, g, "Wide")))
    k.set(a, 2.0)
    print("drifted Wide=" + _b(drifted(k, g, "Wide")))
    reset(k, g)
    _dump("reset to Wide", k, g)
    reset(k, g)
    _dump("reset to Default", k, g)
    k.set(a, 3.0)
    var name = save(k, g)
    print("saved=" + name)
    _dump("save", k, g)
    apply(k, g, DEFAULT)
    _dump("apply Default", k, g)
    apply(k, g, name)
    _dump("apply saved", k, g)
    apply(k, g, "Missing")
    _dump("apply missing", k, g)
    delete(k, g, name)
    _dump("delete saved", k, g)
    k.set(c, 2.0)
    k.set(b, 0.3)
    _dump("set C and B", k, g)
