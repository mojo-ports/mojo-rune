# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/rows.rs (partial)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The rows every panel shares (partial, 150.5): the non-El parts of rows.rs.

Ported: the constants (`PAD`, `ROW`, text styles, `DIGITS`, choice metrics), `Id`, `touch`, `readout`, `Shape` and
`shape` (choice layout by width).

Deviations: `text_w` is `rune::text::measure`, which needs the FontSet (Codex-owned rune_text_fonts; blocked 69.16),
so `shape` takes the measured label widths as arguments (`label_w`, `title_w`). `Knob::title` is `knob_title`
(upstream also consults a per-knob note registry, not ported). `touch` stores the keyboard's knob as `Node.of_knob`
with `has_at`.

Not ported (blocked on rune_el builders that do not exist yet: `clip_rounded`, `truncate_fade`, `help`,
`on_hover_change_handler`, `on_drag_handler`, `on_secondary_press_local_handler`, `absolute`-row `w_frac` with `spacer`
inside `row`, `icon` catalog; and `rune::memo::layout_with`, `rune::text::measure`): `Ctx` (holds a `KnobsLens`), `hovers`,
`card`, `presets`, `slider`, `choice`, `choice_row`. `crates/rune_el/el_el.mojo` is being edited by another session, so
the builders were not added here."""
from rune_core.tok import TextStyle
from rune_knobs.drag import PANEL_PAD
from rune_knobs.knob import Knob
from rune_knobs.lib import Knobs
from rune_knobs.tree import Node

comptime PAD: Float32 = PANEL_PAD
comptime ROW: Float32 = 32.0
comptime MAX_SEGMENTED = 4
comptime OPT_PAD: Float32 = 7.0
comptime OPT_GAP: Float32 = 2.0
comptime WELL: Float32 = 2.0


def label_style() -> TextStyle:
    return TextStyle(12.0, 450.0).lh(16.0)


def value_style() -> TextStyle:
    return TextStyle(11.5, 450.0).lh(16.0).with_features(String("'tnum' 1"))


def title_style() -> TextStyle:
    return TextStyle(13.0, 600.0).lh(18.0).with_tracking(-0.13)


def chip_style() -> TextStyle:
    return TextStyle(12.0, 500.0).lh(16.0)


def digit_style() -> TextStyle:
    return TextStyle(8.5, 600.0).lh(10.0).with_features(String("'tnum' 1"))


def digit(j: Int) -> String:
    """Labels for the number keys `1`..=`9`."""
    return String(j + 1)


@fieldwise_init
struct Id(Copyable, ImplicitlyCopyable):
    """Which knob a row is: its group's name and index among the groups, and its own index."""

    var group: String
    var g: Int
    var i: Int


def touch(mut k: Knobs, id: Id):
    """Using a knob makes it the panel's group and the keyboard's knob."""
    if k.group != id.group:
        k.group = id.group
    k.cursor = id.i
    k.at = Node.of_knob(id.g, id.i)
    k.has_at = True
    k.kbd = True


def knob_title(d: Knob) -> String:
    """What the panel calls the knob."""
    if d.label.byte_length() == 0:
        return d.name
    return d.label


def _fmt(v: Float32, places: Int) -> String:
    var scale = Float64(1)
    for _ in range(places):
        scale *= 10.0
    var x = Float64(v)
    var neg = x < 0.0
    if neg:
        x = -x
    var n = Int(x * scale + 0.5)
    var whole = n // Int(scale)
    var frac = n % Int(scale)
    var out = String(whole)
    if places > 0:
        var f = String(frac)
        while f.byte_length() < places:
            f = String("0") + String(f)
        out += "." + f
    if neg and n != 0:
        var signed = String("-")
        signed += out
        out = signed
    return out


def readout(d: Knob, v: Float32) -> String:
    """The value as the row prints it: 0, 1 or 2 decimals by the knob's span."""
    var span = d.max - d.min
    if d.step >= 1.0 or span > 20.0:
        return _fmt(v, 0)
    elif span > 2.0:
        return _fmt(v, 1)
    return _fmt(v, 2)


enum Shape(Copyable, ImplicitlyCopyable, Equatable):
    """How a choice lays out at a card width."""

    case Segmented
    case Dropdown


def shape(d: Knob, w: Float32, dot: Bool, label_w: List[Float32], title_w: Float32) -> Shape:
    """`label_w[j]` is the width of option `j`'s label in `chip_style()`, `title_w` of the title in `label_style()`."""
    var n = len(d.labels)
    if n <= MAX_SEGMENTED:
        var inline_need = Float32(0.0)
        for j in range(n):
            inline_need += label_w[j] + 2.0 * OPT_PAD
        inline_need += OPT_GAP * Float32(max(n - 1, 0)) + 2.0 * WELL
        if dot:
            inline_need += 9.0
        if inline_need + title_w + (2.0 * PAD - 4.0) + 16.0 <= w:
            return Shape.Segmented
    return Shape.Dropdown
