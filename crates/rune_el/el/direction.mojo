# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/direction.rs (El::dir, El::unmirrored,
# El::mirror_in_rtl, step, mirror_visual, mirror_side, mirror_anchor).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout direction: `dir` sets an element's direction, `step` resolves a child's flow from its parent's, and the
`mirror_*` helpers swap what a right-to-left element draws on its left and right.

Stored on `ElRare`: `dir`, `unmirrored`, `mirror_in_rtl`. Not ported: `text_byte_order` (no input or byte-order text),
`lang`, the input-field direction (`forced_dir`, placeholder and pills), `mirror_in_rtl` drawing (rotation and icon turns
are not stored), clip and mask flips, and the layout pass that calls these. Text direction uses
`rune_text_types.tt_direction.first_strong_char`, as upstream's `Direction::of` does.
"""
from rune_text_types.tt_direction import Direction, Flow, first_strong_char

from rune_el.el_el import El, ElAlign, ElNode
from rune_el.shared_types_86_1 import Anchor, Side


enum DirEffect(Copyable, ImplicitlyCopyable, Equatable):
    """What flattening does once a flow is known: `Keep` (left to right) or `Mirror` (right to left)."""

    case Keep
    case Mirror


enum Pin(Copyable, ImplicitlyCopyable, Equatable):
    """`Flowing` follows the parent's flow; `Physical` (`unmirrored`) stays where left-to-right layout puts it."""

    case Flowing
    case Physical


def dir[S: AnyType](var e: El[S], d: Direction) -> El[S]:
    """`El::dir`: `Ltr`, `Rtl` or `Auto` for this element; children with none take the parent's."""
    e.nodes[0].cold.rare.dir = Optional[Direction](d)
    return e^


def unmirrored[S: AnyType](var e: El[S]) -> El[S]:
    e.nodes[0].cold.rare.unmirrored = True
    return e^


def mirror_in_rtl[S: AnyType](var e: El[S]) -> El[S]:
    e.nodes[0].cold.rare.mirror_in_rtl = True
    return e^


def pin_of[S: AnyType](e: El[S], idx: Int) -> Pin:
    if e.nodes[idx].cold.rare.unmirrored:
        return Pin.Physical
    return Pin.Flowing


def _first_strong[S: AnyType](e: El[S], idx: Int) -> Optional[Direction]:
    """The first strong direction in the node's text, then its children's in order, skipping children that set `dir`."""
    if e.nodes[idx].has_text:
        var d = first_strong_char(e.nodes[idx].t_content, False)
        if d:
            return d
    for k in range(len(e.nodes[idx].children)):
        var ci = Int(e.nodes[idx].children[k])
        if e.nodes[ci].cold.rare.dir:
            continue
        var found = _first_strong(e, ci)
        if found:
            return found
    return Optional[Direction]()


def step[S: AnyType](e: El[S], idx: Int, parent: Flow) -> Flow:
    """The flow of node `idx` given its parent's: no `dir` takes the parent's, `Ltr` and `Rtl` set it, and `Auto` reads
    its first strong character, or the parent's flow when there is none."""
    var own = e.nodes[idx].cold.rare.dir.copy()
    if not own:
        return parent
    match own.value():
        case Direction.Ltr:
            return Flow.Ltr
        case Direction.Rtl:
            return Flow.Rtl
        case Direction.Auto:
            var first = _first_strong(e, idx)
            if not first:
                return parent
            if first.value() == Direction.Rtl:
                return Flow.Rtl
            return Flow.Ltr


def effect_of(flow: Flow) -> DirEffect:
    match flow:
        case Flow.Ltr:
            return DirEffect.Keep
        case Flow.Rtl:
            return DirEffect.Mirror


def mirror_side(s: Side) -> Side:
    """`Left` and `Right` swap; `Top` and `Bottom` stay."""
    match s:
        case Side.Left:
            return Side.Right
        case Side.Right:
            return Side.Left
        case _:
            return s


def mirror_anchor(var a: Anchor) -> Anchor:
    """An anchored overlay's side swaps like `mirror_side`; along `Top` or `Bottom` the `Start` and `End` alignment swap."""
    a.side = mirror_side(a.side)
    if a.side == Side.Top or a.side == Side.Bottom:
        match a.align:
            case ElAlign.Start:
                a.align = ElAlign.End
            case ElAlign.End:
                a.align = ElAlign.Start
            case _:
                pass
    return a^


def mirror_visual[S: AnyType](mut node: ElNode[S], pin: Pin):
    """Mirrors what a right-to-left node draws on its left and right: per-corner radii, the non-uniform border sides,
    and (unless `Physical`) horizontal shadow offsets. Call it when the node's flow is `Rtl`."""
    if node.radius != node.radius:
        var c = node.corners
        node.corners = SIMD[DType.float32, 4](c[1], c[0], c[3], c[2])
    if node.has_border_sides:
        var b = node.border_sides
        node.border_sides = SIMD[DType.float32, 4](b[0], b[3], b[2], b[1])
    if pin == Pin.Flowing:
        for i in range(len(node.shadows)):
            if node.shadows[i].x != 0.0:
                node.shadows[i].x = -node.shadows[i].x
