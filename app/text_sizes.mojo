"""Render two text leaves with different sizes in the same frame."""
from std.sys import argv
from color import Color
from el_el import col, text
from mini_runtime import BoxFrame, RGBA
from tok import TextStyle


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Usage: text_sizes.mojo output.png")
    var scene = (
        col[NoneType]().w_full().h_full().padding(8).gap(4).fill(Color.srgb(0x161616))
        .child(text[NoneType]("Small text").font(TextStyle(11, 400)))
        .child(text[NoneType]("Large text").font(TextStyle(20, 600)))
    )
    var frame = BoxFrame()
    var root = frame.add_element(scene)
    frame.write_frame(String(args[1]), root, 136, 64, 1, RGBA(0))
    for n in range(len(frame.nodes)):
        var rect = frame.store.layout(frame.slots[n])
        print(n, rect.x, rect.y, rect.w, rect.h)
