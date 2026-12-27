"""Render a flex row and print its layout rectangles."""
from std.sys import argv
from rune_layout.length import Len
from app.mini_runtime import BoxFrame, BoxNode, RGBA
from rune_layout.style import LayoutStyle
from rune_layout.types import FlexDirection


def main() raises:
    var args = argv()
    if len(args) != 2:
        raise Error("Usage: boxes.mojo output.png")
    var frame = BoxFrame()
    var child_style = LayoutStyle.rune_base(FlexDirection.Row)
    child_style.set_size(Len.length(24), Len.length(20))
    var first = frame.add_box(BoxNode(
        child_style.copy(), List[Int](), RGBA(0.2, 0.6, 0.8, 1), RGBA(0), 0, RGBA(3),
    ))
    var second = frame.add_box(BoxNode(
        child_style^, List[Int](), RGBA(0.9, 0.7, 0.2, 1), RGBA(0.3, 0.2, 0.1, 1), 2, RGBA(0),
    ))
    var root_style = LayoutStyle.rune_base(FlexDirection.Row)
    root_style.set_size(Len.length(72), Len.length(40))
    root_style.set_gap(6, 0)
    root_style.set_padding_all(8)
    var children: List[Int] = [first, second]
    var root = frame.add_box(BoxNode(
        root_style^, children^, RGBA(0.1, 0.1, 0.1, 1), RGBA(0), 0, RGBA(0),
    ))
    frame.write_frame(String(args[1]), root, 72, 40, 1, RGBA(0))
    for n in [root, first, second]:
        var rect = frame.store.layout(frame.slots[n])
        print(n, rect.x, rect.y, rect.w, rect.h)
