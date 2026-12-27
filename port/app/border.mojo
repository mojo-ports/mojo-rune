"""Render a rounded box with a visible border."""
from std.sys import argv
from rune_core.color import Color
from rune_el.el_el import col, el
from app.mini_runtime import BoxFrame, RGBA


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Usage: border.mojo output.png")
    var scene = (
        col[NoneType]().w_full().h_full().center().fill(Color.srgb(0x161616))
        .child(el[NoneType]().size(28, 20).radius(5).fill(Color.srgb(0xdddddd)).border(2, Color.srgb(0x226688)))
    )
    var frame = BoxFrame()
    var root = frame.add_element(scene)
    frame.write_frame(String(args[1]), root, 44, 36, 1, RGBA(0))
    for n in range(len(frame.nodes)):
        var rect = frame.store.layout(frame.slots[n])
        print(n, rect.x, rect.y, rect.w, rect.h)
