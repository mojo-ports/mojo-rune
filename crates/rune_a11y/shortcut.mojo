# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/shortcut.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS shortcut hint parsing (`AXMenuItemCmd*`) and modifier normalization (`AXKeyShortcutsValue`).

Deviations: Rust `char` work is done on single-codepoint `String`s (`_chars`). Rust `Option<&str>`
and `Option<String>` returns are `Optional`. `char::to_uppercase` uses Mojo `String.upper()`.
Whitespace and control classes follow Rust's `char::is_whitespace` and `char::is_control`.
"""
from std.collections import Optional


comptime MOD_SHIFT: UInt32 = 1 << 0
comptime MOD_OPTION: UInt32 = 1 << 1
comptime MOD_CONTROL: UInt32 = 1 << 2
comptime MOD_NO_COMMAND: UInt32 = 1 << 3


@fieldwise_init
struct MacMenuCmd(Copyable, Movable):
    """Parsed single-chord menu shortcut mapped onto macOS `AXMenuItemCmd*` attributes."""

    var cmd_char: String
    var modifiers: UInt32
    var glyph: Optional[Int32]


@fieldwise_init
struct _Named(Copyable, Movable):
    var ch: String
    var glyph: Optional[Int32]


def _cp(v: UInt32) -> String:
    return chr(Int(v))


def _chars(s: String) -> List[String]:
    var out = List[String]()
    for c in s.codepoint_slices():
        out.append(String(c))
    return out^


def _join_from(chars: List[String], start: Int) -> String:
    var out = String()
    for i in range(start, len(chars)):
        out += chars[i]
    return out


def _join_range(chars: List[String], start: Int, end: Int) -> String:
    var out = String()
    for i in range(start, end):
        out += chars[i]
    return out


def _is_rust_ws(cp: UInt32) -> Bool:
    return (
        (cp >= 9 and cp <= 13)
        or cp == 32
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or (cp >= 0x2000 and cp <= 0x200A)
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _is_control(cp: UInt32) -> Bool:
    return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)


def _cp_of(c: String) -> UInt32:
    for cp in c.codepoints():
        return cp.to_u32()
    return 0


def _is_ascii(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 128:
            return False
    return True


def _has_rust_ws(s: String) -> Bool:
    for c in _chars(s):
        if _is_rust_ws(_cp_of(c)):
            return True
    return False


def _trim(s: String) -> String:
    var chars = _chars(s)
    var start = 0
    var end = len(chars)
    while start < end and _is_rust_ws(_cp_of(chars[start])):
        start += 1
    while end > start and _is_rust_ws(_cp_of(chars[end - 1])):
        end -= 1
    return _join_range(chars, start, end)


def _split_whitespace(s: String) -> List[String]:
    var out = List[String]()
    var cur = String()
    for c in _chars(s):
        if _is_rust_ws(_cp_of(c)):
            if cur.byte_length() > 0:
                out.append(cur)
                cur = String()
        else:
            cur += c
    if cur.byte_length() > 0:
        out.append(cur)
    return out^


def _mac_glyph_name(c: String) -> String:
    """Returns the macOS modifier name for a glyph, or "" if `c` is not a modifier glyph."""
    if c == "⌘":
        return "Command"
    if c == "⌥":
        return "Option"
    if c == "⌃":
        return "Control"
    if c == "⇧":
        return "Shift"
    return ""


def _all_glyphs(s: String) -> Bool:
    for c in _chars(s):
        if _mac_glyph_name(c) == "":
            return False
    return True


def _mac_mod_name(tok: String) -> String:
    """Maps a modifier word to its macOS name, or "" when unknown or not short ASCII."""
    if not _is_ascii(tok) or tok.byte_length() > 10:
        return ""
    var lower = tok.lower()
    if lower == "cmd" or lower == "command" or lower == "meta" or lower == "super":
        return "Command"
    if lower == "opt" or lower == "option" or lower == "alt":
        return "Option"
    if lower == "ctrl" or lower == "control":
        return "Control"
    if lower == "shift":
        return "Shift"
    return ""


def _apply_mod_name(name: String, mut modifiers: UInt32, mut has_cmd: Bool):
    if name == "Command":
        has_cmd = True
    elif name == "Option":
        modifiers |= MOD_OPTION
    elif name == "Control":
        modifiers |= MOD_CONTROL
    elif name == "Shift":
        modifiers |= MOD_SHIFT


def _strip_leading_glyphs(s: String, mut modifiers: UInt32, mut has_cmd: Bool) -> String:
    var chars = _chars(s)
    var i = 0
    while i < len(chars):
        var name = _mac_glyph_name(chars[i])
        if name == "":
            break
        _apply_mod_name(name, modifiers, has_cmd)
        i += 1
    return _join_from(chars, i)


def _parse_function_key(lower: String) -> Optional[_Named]:
    if not lower.startswith("f"):
        return None
    var num = String(lower[byte=1:])
    if num.byte_length() == 0 or num.startswith("0"):
        return None
    for b in num.as_bytes():
        if b < 48 or b > 57:
            return None
    # No leading zero, so more than two digits is always above 24.
    if num.byte_length() > 2:
        return None
    var n = 0
    for b in num.as_bytes():
        n = n * 10 + Int(b) - 48
    if n < 1 or n > 24:
        return None
    var glyph: Optional[Int32] = None
    if n <= 12:
        glyph = Optional[Int32](Int32(0x6F + (n - 1)))
    elif n <= 15:
        glyph = Optional[Int32](Int32(0x87 + (n - 13)))
    elif n <= 20:
        # Public `HIToolbox/Menus.h` stops at F19, while AppKit emits 0x93 for F20.
        glyph = Optional[Int32](Int32(0x8F + (n - 16)))
    return Optional[_Named](_Named(_cp(UInt32(0xF704 + n - 1)), glyph^))


def _named_key(key: String) -> Optional[_Named]:
    if key == "escape" or key == "esc" or key == "⎋":
        return Optional[_Named](_Named(_cp(0x1B), Optional[Int32](Int32(0x1B))))
    if key == "return" or key == "enter" or key == "↩" or key == "⏎":
        return Optional[_Named](_Named(_cp(0x0D), Optional[Int32](Int32(0x0B))))
    if key == "tab" or key == "⇥":
        return Optional[_Named](_Named(_cp(0x09), Optional[Int32](Int32(0x02))))
    if key == "backspace" or key == "⌫":
        return Optional[_Named](_Named(_cp(0x08), Optional[Int32](Int32(0x17))))
    if key == "space" or key == "␣":
        return Optional[_Named](_Named(_cp(0x20), Optional[Int32](Int32(0x09))))
    if key == "delete" or key == "del" or key == "⌦":
        return Optional[_Named](_Named(_cp(0xF728), Optional[Int32](Int32(0x0A))))
    if key == "insert" or key == "ins":
        return Optional[_Named](_Named(_cp(0xF727), None))
    if key == "home" or key == "↖":
        return Optional[_Named](_Named(_cp(0xF729), Optional[Int32](Int32(0x66))))
    if key == "end" or key == "↘":
        return Optional[_Named](_Named(_cp(0xF72B), Optional[Int32](Int32(0x69))))
    if key == "pageup" or key == "pgup" or key == "⇞":
        return Optional[_Named](_Named(_cp(0xF72C), Optional[Int32](Int32(0x62))))
    if key == "pagedown" or key == "pgdn" or key == "⇟":
        return Optional[_Named](_Named(_cp(0xF72D), Optional[Int32](Int32(0x6B))))
    if key == "up" or key == "arrowup" or key == "↑":
        return Optional[_Named](_Named(_cp(0xF700), Optional[Int32](Int32(0x68))))
    if key == "down" or key == "arrowdown" or key == "↓":
        return Optional[_Named](_Named(_cp(0xF701), Optional[Int32](Int32(0x6A))))
    if key == "left" or key == "arrowleft" or key == "←":
        return Optional[_Named](_Named(_cp(0xF702), Optional[Int32](Int32(0x64))))
    if key == "right" or key == "arrowright" or key == "→":
        return Optional[_Named](_Named(_cp(0xF703), Optional[Int32](Int32(0x65))))
    if key == "plus":
        return Optional[_Named](_Named("+", None))
    return None


def _parse_named_key(tok: String) -> Optional[_Named]:
    var key = tok
    if _is_ascii(tok):
        if tok.byte_length() > 10:
            return None
        var lower = tok.lower()
        var fkey = _parse_function_key(lower)
        if fkey:
            return fkey^
        key = lower
    return _named_key(key)


def parse_mac_menu_cmd(raw: String) -> Optional[MacMenuCmd]:
    """Parses a single-chord shortcut into macOS `AXMenuItemCmd*` fields."""
    var s = _trim(raw)
    if s.byte_length() == 0 or _has_rust_ws(s):
        return None
    var n = s.byte_length()
    var prefix: String
    var key_part: String
    if s.endswith("++"):
        var before = String(s[byte=0:n - 2])
        if before.byte_length() == 0:
            return None
        prefix = before
        key_part = "+"
    elif s.endswith("+"):
        var before = String(s[byte=0:n - 1])
        var glyphs_only = not ("+" in before) and _all_glyphs(before)
        if not (before.byte_length() == 0 or glyphs_only):
            return None
        prefix = before
        key_part = "+"
    elif "+" in s:
        var idx = s.rfind("+").value()
        var before = String(s[byte=0:idx])
        var after = String(s[byte=idx + 1:n])
        if before.byte_length() == 0 or after.byte_length() == 0:
            return None
        prefix = before
        key_part = after
    else:
        prefix = String()
        key_part = s

    var modifiers: UInt32 = 0
    var has_cmd = False
    if prefix.byte_length() > 0:
        for tok_slice in prefix.split("+"):
            var tok = String(tok_slice)
            if tok.byte_length() == 0:
                return None
            var name = _mac_mod_name(tok)
            if name != "":
                _apply_mod_name(name, modifiers, has_cmd)
            else:
                var rest = _strip_leading_glyphs(tok, modifiers, has_cmd)
                if rest.byte_length() != 0:
                    return None

    var key_tok = _strip_leading_glyphs(key_part, modifiers, has_cmd)
    var cmd_char: String
    var glyph: Optional[Int32] = None
    var named = _parse_named_key(key_tok)
    if named:
        var nk = named.value().copy()
        cmd_char = nk.ch
        glyph = nk.glyph
    else:
        var chars = _chars(key_tok)
        if len(chars) != 1:
            return None
        var ch_cp = _cp_of(chars[0])
        if _is_control(ch_cp) or _is_rust_ws(ch_cp):
            return None
        cmd_char = chars[0].upper()
    if not has_cmd:
        modifiers |= MOD_NO_COMMAND
    return Optional[MacMenuCmd](MacMenuCmd(cmd_char, modifiers, glyph^))


def _split_chord_parts(chord: String) -> List[String]:
    var parts = List[String]()
    var rest = chord
    while rest.byte_length() > 0:
        if rest.startswith("+"):
            parts.append("+")
            var after = String(rest[byte=1:rest.byte_length()])
            if after.startswith("+"):
                rest = String(after[byte=1:after.byte_length()])
            else:
                rest = after
        elif "+" in rest:
            var idx = rest.find("+").value()
            parts.append(String(rest[byte=0:idx]))
            var tail = String(rest[byte=idx + 1:rest.byte_length()])
            rest = tail
            if rest.byte_length() == 0:
                parts.append("+")
                break
        else:
            parts.append(rest)
            break
    return parts^


def _push_tok(mut out: String, mut first: Bool, tok: String):
    if not first:
        out += "+"
    out += tok
    first = False


def normalize_mac_key_shortcuts(raw: String) -> Optional[String]:
    """Normalizes a shortcut hint for macOS `AXKeyShortcutsValue` using macOS modifier names."""
    var trimmed = _trim(raw)
    if trimmed.byte_length() == 0:
        return None
    var out = String()
    for chord in _split_whitespace(trimmed):
        if out.byte_length() > 0:
            out += " "
        var first = True
        for part in _split_chord_parts(chord):
            var chars = _chars(part)
            var i = 0
            while i < len(chars):
                var name = _mac_glyph_name(chars[i])
                if name == "":
                    break
                _push_tok(out, first, name)
                i += 1
            var rem = _join_from(chars, i)
            if rem.byte_length() > 0:
                var mapped = _mac_mod_name(rem)
                if mapped == "":
                    mapped = rem
                _push_tok(out, first, mapped)
    if out.byte_length() == 0:
        return None
    return Optional[String](out^)
