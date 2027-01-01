# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/shortcuts/keys.rs (the
# physical key table) and crates/rune-el/src/input/key_table.rs (modifier, named-key and punctuation
# aliases used by `Shortcut` parsing). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable physical key names and the alias tables `Shortcut` parses with.

Only the parse and name side is ported. The keycap labels (`Shortcut::keycaps`, `menu_keycaps`,
`shortcut_named_label`, `capital_keycap`) depend on the label hooks, which are not in rune_el yet.
The named keys that no shortcut can use (media, browser, lock and context-menu keys) are left out:
an unknown name and a removed name both fail to parse, so the results match upstream."""
from rune_core.key_code import KeyCode


enum ModName(Copyable, ImplicitlyCopyable, Equatable):
    """A modifier word of a shortcut: `mod`/`primary`, `ctrl`, `alt`, `shift`, `super`, `hyper`."""

    case Primary
    case Ctrl
    case Alt
    case Shift
    case Super
    case Hyper


def ascii_lower(s: String) -> String:
    """Lowercases ASCII letters only, as `str::to_ascii_lowercase` does."""
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=Span(out))


def modifier_named(name: String) -> Optional[ModName]:
    """Parses a lowercased modifier name (`mod`, `ctrl`, `option`, `cmd`, ...)."""
    if name == "mod" or name == "primary":
        return ModName.Primary
    if name == "ctrl" or name == "control":
        return ModName.Ctrl
    if name == "alt" or name == "option" or name == "opt":
        return ModName.Alt
    if name == "shift":
        return ModName.Shift
    if name == "super" or name == "cmd" or name == "command" or name == "meta" or name == "win" or name == "logo":
        return ModName.Super
    if name == "hyper":
        return ModName.Hyper
    return None


def canonical_named_alias(alias: String) -> Optional[String]:
    """Normalizes a lowercase named-key alias (`esc` to `escape`, `arrowleft` to `left`). None when
    `alias` is not an alias in the table; the caller then keeps the name as given."""
    if alias == "return":
        return String("enter")
    if alias == "esc":
        return String("escape")
    if alias == "del":
        return String("delete")
    if alias == "ins":
        return String("insert")
    if alias == "pgup":
        return String("pageup")
    if alias == "pgdn":
        return String("pagedown")
    if alias == "arrowleft":
        return String("left")
    if alias == "arrowright":
        return String("right")
    if alias == "arrowup":
        return String("up")
    if alias == "arrowdown":
        return String("down")
    if alias == "prtsc":
        return String("printscreen")
    return None


def _punctuation_pairs() -> List[Tuple[String, String]]:
    """(symbol, stable name) for the printable punctuation keys."""
    var t = List[Tuple[String, String]]()
    t.append((String("-"), String("minus")))
    t.append((String("="), String("equal")))
    t.append((String(","), String("comma")))
    t.append((String("."), String("period")))
    t.append((String("/"), String("slash")))
    t.append((String(";"), String("semicolon")))
    t.append((String("'"), String("quote")))
    t.append((String("["), String("bracketleft")))
    t.append((String("]"), String("bracketright")))
    t.append((String("\\"), String("backslash")))
    t.append((String("`"), String("backquote")))
    return t^


def punctuation_name(sym: String) -> Optional[String]:
    """Maps a US punctuation symbol (`-`, `[`) to its stable name (`minus`, `bracketleft`)."""
    if sym.byte_length() != 1:
        return None
    for p in _punctuation_pairs():
        if p[0] == sym:
            return p[1]
    return None


def punctuation_symbol(name: String) -> Optional[String]:
    """The symbol of a stable punctuation name (`minus` to `-`)."""
    for p in _punctuation_pairs():
        if p[1] == name:
            return p[0]
    return None


def key_table() -> List[Tuple[KeyCode, String]]:
    """Every physical key a shortcut can name, with its stable lowercase name (`keys.rs` RAW_KEYS)."""
    var t = List[Tuple[KeyCode, String]]()
    t.append((KeyCode.KeyA, String("a")))
    t.append((KeyCode.KeyB, String("b")))
    t.append((KeyCode.KeyC, String("c")))
    t.append((KeyCode.KeyD, String("d")))
    t.append((KeyCode.KeyE, String("e")))
    t.append((KeyCode.KeyF, String("f")))
    t.append((KeyCode.KeyG, String("g")))
    t.append((KeyCode.KeyH, String("h")))
    t.append((KeyCode.KeyI, String("i")))
    t.append((KeyCode.KeyJ, String("j")))
    t.append((KeyCode.KeyK, String("k")))
    t.append((KeyCode.KeyL, String("l")))
    t.append((KeyCode.KeyM, String("m")))
    t.append((KeyCode.KeyN, String("n")))
    t.append((KeyCode.KeyO, String("o")))
    t.append((KeyCode.KeyP, String("p")))
    t.append((KeyCode.KeyQ, String("q")))
    t.append((KeyCode.KeyR, String("r")))
    t.append((KeyCode.KeyS, String("s")))
    t.append((KeyCode.KeyT, String("t")))
    t.append((KeyCode.KeyU, String("u")))
    t.append((KeyCode.KeyV, String("v")))
    t.append((KeyCode.KeyW, String("w")))
    t.append((KeyCode.KeyX, String("x")))
    t.append((KeyCode.KeyY, String("y")))
    t.append((KeyCode.KeyZ, String("z")))
    t.append((KeyCode.Digit0, String("0")))
    t.append((KeyCode.Digit1, String("1")))
    t.append((KeyCode.Digit2, String("2")))
    t.append((KeyCode.Digit3, String("3")))
    t.append((KeyCode.Digit4, String("4")))
    t.append((KeyCode.Digit5, String("5")))
    t.append((KeyCode.Digit6, String("6")))
    t.append((KeyCode.Digit7, String("7")))
    t.append((KeyCode.Digit8, String("8")))
    t.append((KeyCode.Digit9, String("9")))
    t.append((KeyCode.F1, String("f1")))
    t.append((KeyCode.F2, String("f2")))
    t.append((KeyCode.F3, String("f3")))
    t.append((KeyCode.F4, String("f4")))
    t.append((KeyCode.F5, String("f5")))
    t.append((KeyCode.F6, String("f6")))
    t.append((KeyCode.F7, String("f7")))
    t.append((KeyCode.F8, String("f8")))
    t.append((KeyCode.F9, String("f9")))
    t.append((KeyCode.F10, String("f10")))
    t.append((KeyCode.F11, String("f11")))
    t.append((KeyCode.F12, String("f12")))
    t.append((KeyCode.F13, String("f13")))
    t.append((KeyCode.F14, String("f14")))
    t.append((KeyCode.F15, String("f15")))
    t.append((KeyCode.F16, String("f16")))
    t.append((KeyCode.F17, String("f17")))
    t.append((KeyCode.F18, String("f18")))
    t.append((KeyCode.F19, String("f19")))
    t.append((KeyCode.F20, String("f20")))
    t.append((KeyCode.F21, String("f21")))
    t.append((KeyCode.F22, String("f22")))
    t.append((KeyCode.F23, String("f23")))
    t.append((KeyCode.F24, String("f24")))
    t.append((KeyCode.Escape, String("escape")))
    t.append((KeyCode.Enter, String("enter")))
    t.append((KeyCode.Space, String("space")))
    t.append((KeyCode.Tab, String("tab")))
    t.append((KeyCode.Backspace, String("backspace")))
    t.append((KeyCode.Delete, String("delete")))
    t.append((KeyCode.Insert, String("insert")))
    t.append((KeyCode.Home, String("home")))
    t.append((KeyCode.End, String("end")))
    t.append((KeyCode.PageUp, String("pageup")))
    t.append((KeyCode.PageDown, String("pagedown")))
    t.append((KeyCode.ArrowLeft, String("left")))
    t.append((KeyCode.ArrowRight, String("right")))
    t.append((KeyCode.ArrowUp, String("up")))
    t.append((KeyCode.ArrowDown, String("down")))
    t.append((KeyCode.PrintScreen, String("printscreen")))
    t.append((KeyCode.Minus, String("minus")))
    t.append((KeyCode.Equal, String("equal")))
    t.append((KeyCode.Comma, String("comma")))
    t.append((KeyCode.Period, String("period")))
    t.append((KeyCode.Slash, String("slash")))
    t.append((KeyCode.Semicolon, String("semicolon")))
    t.append((KeyCode.Quote, String("quote")))
    t.append((KeyCode.BracketLeft, String("bracketleft")))
    t.append((KeyCode.BracketRight, String("bracketright")))
    t.append((KeyCode.Backslash, String("backslash")))
    t.append((KeyCode.Backquote, String("backquote")))
    return t^


def named(name: String) -> Optional[KeyCode]:
    """The physical key a stable lowercase name stands for."""
    for entry in key_table():
        if entry[1] == name:
            return entry[0]
    return None


def name_of_key(key: KeyCode) -> Optional[String]:
    """The stable lowercase name of a physical key, None when shortcuts do not support it."""
    for entry in key_table():
        if entry[0] == key:
            return entry[1]
    return None


def us_char(key: KeyCode) -> Optional[String]:
    """The character `key` types unshifted on a US layout: `a`, `7`, `[`. None for keys that type no
    single character (F1, Space, arrows)."""
    var name = name_of_key(key)
    if not name:
        return None
    var label = name.value()
    var sym = punctuation_symbol(label)
    if sym:
        label = sym.value()
    if label.byte_length() == 1:
        return label
    return None
