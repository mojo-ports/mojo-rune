# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/color_picker.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Headless colour-picker primitives: `Hsv` / `Hsva` (from hsv.mojo), localisable
`ColorPickerLabel`s, `HexDraft` commit tracking, 2D plane + 1D hue + 1D alpha keyboard and drag
math.

Ported in part 133.2: the label, hex-draft, key and value-step functions. Deferred (not in this
part):
- the drag steps (`plane_at`, `step_plane_drag`, `hue_at`, `step_hue_drag`, `alpha_at`,
  `step_alpha_drag`) need rune's `Drag` value, which has no Mojo port yet;
- the `ColorPicker` builder and its `wire_*` methods (upstream's `on_change` / `on_commit` closures
  and El wiring) need the Mojo El and Tx framework.
Upstream's label-closure override (`Rc<dyn Fn>`) becomes a plain `Optional[String]` the caller
resolves first (`resolve_label`).
"""
from std.math import floor
from rune_core.keys import Key, KeyEvent
from rune_core.machine import Effects
from rune_edit.single_line import TextEdit
from rune_headless.color_picker.hsv import Hsv, COLOR_STEP, clamp_unit, clamp_hue, snap_unit


enum ColorFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Active value input format shown by a colour picker's input switcher."""
    case Hex
    case Rgb

    def toggle(self) -> ColorFormat:
        """The other format (`Hex` <-> `Rgb`)."""
        if self == ColorFormat.Hex:
            return ColorFormat.Rgb
        return ColorFormat.Hex


union ColorPickerLabel(Copyable):
    """Localisable visible and accessible strings for a colour picker."""
    case Square()
    case SquareValue(UInt8, UInt8)  # saturation, brightness
    case Hue()
    case HueValue(UInt16)  # degrees
    case Alpha()
    case AlphaValue(UInt8)  # alpha percent
    case Hex()
    case HexPlaceholder()
    case Format(ColorFormat)
    case SwitchFormat(ColorFormat)
    case Red()
    case Green()
    case Blue()
    case RedShort()
    case GreenShort()
    case BlueShort()
    case Eyedropper()
    case EyedropperHelp()
    case Swatches()


def default_label(label: ColorPickerLabel) -> String:
    """The default English string for `label`."""
    match label:
        case ColorPickerLabel.Square():
            return "Saturation and brightness"
        case ColorPickerLabel.SquareValue(s, b):
            return "Saturation " + String(s) + "%, brightness " + String(b) + "%"
        case ColorPickerLabel.Hue():
            return "Hue"
        case ColorPickerLabel.HueValue(d):
            return String(d) + "°"
        case ColorPickerLabel.Alpha():
            return "Alpha"
        case ColorPickerLabel.AlphaValue(a):
            return String(a) + "%"
        case ColorPickerLabel.Hex():
            return "Hex"
        case ColorPickerLabel.HexPlaceholder():
            return "#rrggbb"
        case ColorPickerLabel.Format(f):
            if f == ColorFormat.Hex:
                return "Hex"
            return "RGB"
        case ColorPickerLabel.SwitchFormat(f):
            if f == ColorFormat.Hex:
                return "Switch to Hex"
            return "Switch to RGB"
        case ColorPickerLabel.Red():
            return "Red"
        case ColorPickerLabel.Green():
            return "Green"
        case ColorPickerLabel.Blue():
            return "Blue"
        case ColorPickerLabel.RedShort():
            return "R"
        case ColorPickerLabel.GreenShort():
            return "G"
        case ColorPickerLabel.BlueShort():
            return "B"
        case ColorPickerLabel.Eyedropper():
            return "Eyedropper"
        case ColorPickerLabel.EyedropperHelp():
            return "Pick a color"
        case ColorPickerLabel.Swatches():
            return "Suggested colors"


def _is_blank(s: String) -> Bool:
    for b in s.as_bytes():
        if b != 32 and b != 9 and b != 10 and b != 13:
            return False
    return True


def resolve_label(override: Optional[String], label: ColorPickerLabel) -> String:
    """`override` when it says something after trimming, else `default_label`. `override` is the
    caller's label-closure result (None when no closure is set or it returned None)."""
    if override:
        var text = override.value()
        if not _is_blank(text):
            return text
    return default_label(label)


enum HexDraft(Copyable, ImplicitlyCopyable, Equatable):
    """Whether a hex text buffer has been edited since it last synced or committed."""
    case Synced
    case Editing


enum HexEvent(Copyable, ImplicitlyCopyable, Equatable):
    """Events accepted by `step_hex`. `CommitAsked` carries upstream's `force` flag as the
    `force` argument of `step_hex`."""
    case Edited
    case CommitAsked
    case Settled


enum HexEffect(Copyable, ImplicitlyCopyable, Equatable):
    """Side effects emitted by `step_hex`."""
    case Commit


def step_hex(mut state: HexDraft, event: HexEvent, force: Bool = False) -> Effects[HexEffect]:
    """Advances a `HexDraft` machine for hex-field submit/blur commit deduplication."""
    if event == HexEvent.Edited:
        state = HexDraft.Editing
        return Effects[HexEffect].none()
    if event == HexEvent.CommitAsked:
        if force or state == HexDraft.Editing:
            return Effects[HexEffect].one(HexEffect.Commit)
        return Effects[HexEffect].none()
    state = HexDraft.Synced
    return Effects[HexEffect].none()


def sync_hex(mut edit: TextEdit, hsv: Hsv):
    """Writes `hsv`'s `#rrggbb` code into `edit` unless it already holds an equivalent code (e.g.
    `#abc`)."""
    var same = False
    var parsed = Hsv.from_hex(edit.text)
    if parsed:
        same = parsed.value().hex() == hsv.hex()
    if not same:
        edit.replace_text(hsv.hex())


enum ColorOutcome(Copyable, ImplicitlyCopyable, Equatable):
    """Lifecycle phase of a colour-picker emission."""
    case Live  # in-flight pointer drag down or move
    case Commit  # completed interaction: drag release, keyboard/assistive step, or swatch pick
    case Cancel  # drag cancelled via Escape or lost pointer (value restored to drag start)


def step_plane_key(ev: KeyEvent, cur: Hsv) -> Optional[Hsv]:
    """2D plane keyboard navigation (`Left`/`Right` saturation, `Up`/`Down` brightness, `Shift` or
    `PageUp`/`PageDown` for 10% steps). None if unhandled or `Cmd`/`Ctrl`/`Alt`."""
    if ev.mods.cmd or ev.mods.ctrl or ev.mods.alt:
        return None
    var step = COLOR_STEP * 10.0 if ev.mods.shift else COLOR_STEP
    var ds: Float32 = 0.0
    var dv: Float32 = 0.0
    match ev.key:
        case Key.Left():
            ds = -step
        case Key.Right():
            ds = step
        case Key.Up():
            dv = step
        case Key.Down():
            dv = -step
        case Key.PageUp():
            dv = COLOR_STEP * 10.0
        case Key.PageDown():
            dv = -COLOR_STEP * 10.0
        case _:
            return None
    return Optional[Hsv](Hsv(cur.h, snap_unit(cur.s + ds), snap_unit(cur.v + dv)))


def step_plane_saturation(cur: Hsv, delta: Int32) -> Hsv:
    """Steps saturation by `delta` 1% increments."""
    return Hsv(cur.h, snap_unit(cur.s + Float32(delta) * COLOR_STEP), cur.v)


def plane_saturation_limit(cur: Hsv, max: Bool) -> Hsv:
    """Sets saturation to `1.0` (`max`) or `0.0`."""
    return Hsv(cur.h, 1.0 if max else 0.0, cur.v)


def plane_saturation_percent(cur: Hsv, percent: Float64) -> Hsv:
    """Sets saturation from an assistive percentage in `0.0..=100.0`."""
    return Hsv(cur.h, clamp_unit(Float32(percent) / 100.0), cur.v)


def step_hue(cur: Hsv, delta: Int32) -> Hsv:
    """Steps hue by `delta` whole degrees, clamped to `0.0..=360.0`."""
    return Hsv(clamp_hue(_round_half_away(cur.h) + Float32(delta)), cur.s, cur.v)


def _round_half_away(x: Float32) -> Float32:
    var a = abs(x)
    var f = floor(a)
    var r = f + 1.0 if a - f >= 0.5 else f
    return -r if x < 0.0 else r


def hue_limit(cur: Hsv, max: Bool) -> Hsv:
    """Sets hue to `360.0` (`max`) or `0.0`."""
    return Hsv(360.0 if max else 0.0, cur.s, cur.v)


def hue_set(cur: Hsv, degrees: Float64) -> Hsv:
    """Sets hue to `degrees`, clamped to `0.0..=360.0`."""
    return Hsv(clamp_hue(Float32(degrees)), cur.s, cur.v)


def step_alpha_key(ev: KeyEvent, cur_alpha: Float32) -> Optional[Float32]:
    """1D alpha keyboard navigation (`Left`/`Down` -1%, `Right`/`Up` +1%, `Shift` or
    `PageUp`/`PageDown` for 10%, `Home` 0%, `End` 100%)."""
    if ev.mods.cmd or ev.mods.ctrl or ev.mods.alt:
        return None
    var step = COLOR_STEP * 10.0 if ev.mods.shift else COLOR_STEP
    match ev.key:
        case Key.Left() | Key.Down():
            return Optional[Float32](snap_unit(cur_alpha - step))
        case Key.Right() | Key.Up():
            return Optional[Float32](snap_unit(cur_alpha + step))
        case Key.PageUp():
            return Optional[Float32](snap_unit(cur_alpha + COLOR_STEP * 10.0))
        case Key.PageDown():
            return Optional[Float32](snap_unit(cur_alpha - COLOR_STEP * 10.0))
        case Key.Home():
            return Optional[Float32](0.0)
        case Key.End():
            return Optional[Float32](1.0)
        case _:
            return None


def step_alpha(cur_alpha: Float32, delta: Int32) -> Float32:
    """Steps alpha by `delta` 1% increments."""
    return snap_unit(cur_alpha + Float32(delta) * COLOR_STEP)


def alpha_limit(max: Bool) -> Float32:
    """`1.0` (`max`) or `0.0`."""
    return 1.0 if max else 0.0


def alpha_percent(percent: Float64) -> Float32:
    """An assistive alpha percentage (`0.0..=100.0`) as `0.0..=1.0`."""
    return clamp_unit(Float32(percent) / 100.0)
