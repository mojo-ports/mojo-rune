# Ported from Rune (https://github.com/anomalyco/rune), examples/hello/src/main.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Render the off or on resting frame of the Hello example."""
from std.sys import argv
from rune_el.el_el import El, col, el, text
from app.mini_runtime import BoxFrame, RGBA
from rune_core.tok import accent, theme, TextStyle


def view(on: Bool) -> El[Bool]:
    var colors = theme(True)
    var label = text[Bool](String("Lights on" if on else "Lights off")).font(TextStyle(13, 600)).color(colors.text)
    if on:
        label.set_ml(Float32(0.0172))
    var knob = (
        el[Bool]().key("knob").size(18, 18).radius(9).fill(colors.knob)
        .absolute(Float32(18) if on else Float32(2), 2)
    )
    var switch_color = accent(0, True) if on else colors.control_off
    var toggle = (
        el[Bool]().key("switch").role("switch").size(38, 22).radius(11)
        .fill(switch_color).child(knob^)
    )
    return col[Bool]().w_full().h_full().center().gap(16).fill(colors.bg).child(label^).child(toggle^)


def main() raises:
    var args = argv()
    if len(args) != 3 or (args[1] != "off" and args[1] != "on"):
        raise Error("Usage: hello.mojo off|on output.png")
    var frame = BoxFrame()
    var root = frame.add_element(view(args[1] == "on"))
    frame.write_frame(String(args[2]), root, 320, 200, 2, RGBA(0))
    for n in range(len(frame.nodes)):
        var rect = frame.store.layout(frame.slots[n])
        print(n, rect.x, rect.y, rect.w, rect.h)
